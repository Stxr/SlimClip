import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum MainTab: String, CaseIterable, Identifiable {
    case queue
    case history

    var id: String { rawValue }
}

@MainActor
final class AppState: ObservableObject {
    @Published var items: [VideoTaskItem] = []
    @Published var history: [HistoryRecord] = []
    @Published var activeTab: MainTab = .queue
    @Published var settings = CompressionSettings()
    @Published var isRunning = false
    @Published var statusBanner: String?

    let ffmpegAvailable: Bool
    private let engine = FFmpegEngine()
    private var batchTask: Task<Void, Never>?

    init() {
        self.ffmpegAvailable = BinaryLocator.ffmpegPath != nil && BinaryLocator.ffprobePath != nil
        self.history = HistoryStore.load()
    }

    // MARK: - Computed Totals

    var totalOriginalBytes: Int64 {
        items.reduce(0) { $0 + ($1.info?.fileSize ?? 0) }
    }

    var totalProjectedBytes: Int64 {
        items.reduce(0) { sum, item in
            if let out = item.outputSize, item.status == .completed {
                return sum + out
            }
            if let info = item.info {
                return sum + settings.estimatedOutputBytes(for: info, edit: item.edit)
            }
            return sum
        }
    }

    var totalSavingsPercent: Double {
        guard totalOriginalBytes > 0 else { return 0 }
        return max(0, (1.0 - Double(totalProjectedBytes) / Double(totalOriginalBytes)) * 100.0)
    }

    var actionableCount: Int {
        items.filter { item in
            switch item.status {
            case .ready, .cancelled, .failed:
                return item.info != nil
            default:
                return false
            }
        }.count
    }

    var completedCount: Int {
        items.filter { $0.status == .completed }.count
    }

    var allCompleted: Bool {
        !items.isEmpty && items.allSatisfy { $0.status == .completed }
    }

    var totalHistorySavedBytes: Int64 {
        history.reduce(0) { $0 + $1.savedBytes }
    }

    // MARK: - Queue Management

    func addURLs(_ urls: [URL]) {
        let discovered = VideoDiscovery.collectVideoURLs(from: urls)
        guard !discovered.isEmpty else { return }

        activeTab = .queue

        let existingPaths = Set(items.map { $0.sourceURL.standardizedFileURL.path })
        var addedIDs: [(UUID, URL)] = []

        for url in discovered {
            let stdPath = url.standardizedFileURL.path
            guard !existingPaths.contains(stdPath) else { continue }
            var item = VideoTaskItem(sourceURL: url)
            item.rotation = settings.defaultRotation
            items.append(item)
            addedIDs.append((item.id, url))
        }

        for (id, url) in addedIDs {
            Task {
                async let probeResult: Result<MediaInfo, Error> = {
                    do {
                        return .success(try await MediaProbe.probe(url: url))
                    } catch {
                        return .failure(error)
                    }
                }()
                async let thumb = MediaProbe.generateThumbnail(for: url)

                let (res, img) = await (probeResult, thumb)
                guard let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.items[idx].thumbnail = img
                switch res {
                case .success(let info):
                    self.items[idx].info = info
                    if self.items[idx].status == .probing {
                        self.items[idx].status = .ready
                    }
                case .failure(let err):
                    self.items[idx].status = .failed(err.localizedDescription)
                }
            }
        }
    }

    func removeItem(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if items[idx].status == .compressing { return }
        items.remove(at: idx)
    }

    func rotateItemClockwise(id: UUID) {
        guard !isRunning, let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].rotation = items[idx].rotation.nextClockwise
        if items[idx].status == .completed {
            items[idx].status = .ready
            items[idx].progress = 0
            items[idx].outputURL = nil
            items[idx].outputSize = nil
            items[idx].elapsedSeconds = nil
        }
    }

    func updateItemEdit(id: UUID, edit: VideoEdit) {
        guard !isRunning, let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].edit = edit
        if items[idx].status == .completed {
            items[idx].status = .ready
            items[idx].progress = 0
            items[idx].outputURL = nil
            items[idx].outputSize = nil
            items[idx].elapsedSeconds = nil
        }
    }

    func setDefaultRotation(_ rotation: VideoRotation) {
        settings.defaultRotation = rotation
        guard !isRunning else { return }
        for idx in items.indices where items[idx].status != .compressing && items[idx].status != .completed {
            items[idx].rotation = rotation
        }
    }

    func removeHistoryRecord(id: UUID) {
        history.removeAll { $0.id == id }
        HistoryStore.save(history)
    }

    func clearHistory() {
        history.removeAll()
        HistoryStore.save(history)
    }

    func clearQueue() {
        guard !isRunning else { return }
        items.removeAll()
        statusBanner = nil
    }

    func clearCompleted() {
        items.removeAll { $0.status == .completed }
    }

    func resetAllToReady() {
        guard !isRunning else { return }
        for idx in items.indices where items[idx].info != nil {
            items[idx].status = .ready
            items[idx].progress = 0
            items[idx].speedText = ""
            items[idx].etaSeconds = nil
            items[idx].outputURL = nil
            items[idx].outputSize = nil
            items[idx].elapsedSeconds = nil
        }
    }

    // MARK: - Compression Control

    func startCompression() {
        guard !isRunning, ffmpegAvailable else { return }

        // If all items were already completed and user clicks start again, re-queue them with current settings
        if actionableCount == 0 && allCompleted {
            resetAllToReady()
        }

        let targetIDs = items.compactMap { item -> UUID? in
            switch item.status {
            case .ready, .cancelled, .failed:
                return item.info != nil ? item.id : nil
            default:
                return nil
            }
        }
        guard !targetIDs.isEmpty else { return }

        let snapshotSettings = settings
        isRunning = true
        statusBanner = nil

        batchTask = Task {
            var succeeded = 0
            var failed = 0

            for id in targetIDs {
                if Task.isCancelled { break }
                guard let idx = self.items.firstIndex(where: { $0.id == id }),
                      let info = self.items[idx].info else { continue }

                let inputURL = self.items[idx].sourceURL
                let itemEdit = self.items[idx].edit
                let outputURL = snapshotSettings.makeOutputURL(
                    for: inputURL,
                    edit: itemEdit,
                    sourceDuration: info.duration
                )

                self.items[idx].status = .compressing
                self.items[idx].progress = 0
                self.items[idx].speedText = ""
                self.items[idx].etaSeconds = nil
                self.items[idx].outputURL = outputURL
                self.items[idx].outputSize = nil

                do {
                    let result = try await self.engine.compress(
                        inputURL: inputURL,
                        outputURL: outputURL,
                        info: info,
                        settings: snapshotSettings,
                        edit: itemEdit
                    ) { prog in
                        Task { @MainActor [weak self] in
                            guard let self,
                                  let currentIdx = self.items.firstIndex(where: { $0.id == id }) else { return }
                            self.items[currentIdx].progress = prog.progress
                            self.items[currentIdx].speedText = prog.speedText
                            self.items[currentIdx].etaSeconds = prog.etaSeconds
                        }
                    }

                    if let doneIdx = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[doneIdx].status = .completed
                        self.items[doneIdx].progress = 1.0
                        self.items[doneIdx].outputURL = result.outputURL
                        self.items[doneIdx].outputSize = result.outputSize
                        self.items[doneIdx].elapsedSeconds = result.elapsedSeconds
                        self.items[doneIdx].etaSeconds = nil
                    }

                    let outDims = snapshotSettings.effectiveDimensions(for: info, edit: itemEdit)
                    let outTier = ResolutionTier.classify(width: outDims.width, height: outDims.height)
                    let record = HistoryRecord(
                        id: UUID(),
                        date: Date(),
                        sourcePath: inputURL.path,
                        outputPath: result.outputURL.path,
                        originalSize: info.fileSize,
                        outputSize: result.outputSize,
                        duration: itemEdit.effectiveDuration(sourceDuration: info.duration),
                        elapsedSeconds: result.elapsedSeconds,
                        sourceResolution: info.resolutionTier.rawValue,
                        outputResolution: outTier.rawValue,
                        presetTitle: snapshotSettings.preset.title,
                        rotation: itemEdit.rotation,
                        wasTrimmed: itemEdit.isTrimmed(duration: info.duration),
                        wasCropped: itemEdit.isCropped
                    )
                    self.history.insert(record, at: 0)
                    HistoryStore.save(self.history)
                    succeeded += 1
                } catch FFmpegError.cancelled {
                    if let cIdx = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[cIdx].status = .cancelled
                        self.items[cIdx].etaSeconds = nil
                    }
                    break
                } catch {
                    if let fIdx = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[fIdx].status = .failed(error.localizedDescription)
                        self.items[fIdx].etaSeconds = nil
                    }
                    failed += 1
                }
            }

            self.isRunning = false
            self.batchTask = nil

            if succeeded > 0 && failed == 0 {
                self.statusBanner = "已完成 \(succeeded) 个视频压缩"
            } else if succeeded > 0 && failed > 0 {
                self.statusBanner = "完成 \(succeeded) 个，失败 \(failed) 个"
            }
        }
    }

    func stopCompression() {
        guard isRunning else { return }
        batchTask?.cancel()
        engine.cancelCurrent()
    }

    // MARK: - Native Panels & Finder

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.title = "选择要压缩的视频或文件夹"
        panel.prompt = "添加到队列"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .video, .folder]
        if panel.runModal() == .OK {
            addURLs(panel.urls)
        }
    }

    func pickOutputFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择压缩后的输出文件夹"
        panel.prompt = "选择此目录"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            settings.customOutputDirectory = url
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openInDefaultPlayer(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}
