import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var state: AppState
    @State private var isDropTargeted = false
    @State private var editingTarget: EditingTarget?

    private struct EditingTarget: Identifiable {
        let id: UUID
    }

    var body: some View {
        HStack(spacing: 0) {
            queuePane
                .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            inspectorPane
                .frame(width: 316)
                .frame(maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor))
        }
        .frame(minWidth: 840, minHeight: 580)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop(providers:))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                    .background(Color.accentColor.opacity(0.06).clipShape(RoundedRectangle(cornerRadius: 12)))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $editingTarget) { target in
            if let item = state.items.first(where: { $0.id == target.id }),
               let info = item.info {
                VideoEditorSheet(
                    item: item,
                    info: info,
                    settings: state.settings
                ) { updatedEdit in
                    state.updateItemEdit(id: target.id, edit: updatedEdit)
                }
            }
        }
    }

    // MARK: - Left Queue & History Pane

    private var queuePane: some View {
        VStack(spacing: 0) {
            if !state.ffmpegAvailable {
                ffmpegMissingBanner
            }

            topTabBar
            Divider()

            switch state.activeTab {
            case .queue:
                if state.items.isEmpty {
                    emptyDropZone
                } else {
                    queueListContent
                }
            case .history:
                historyContent
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var topTabBar: some View {
        HStack(spacing: 12) {
            Picker("视图", selection: $state.activeTab) {
                Text(state.items.isEmpty ? "待处理队列" : "待处理队列 (\(state.items.count))")
                    .tag(MainTab.queue)
                Text(state.history.isEmpty ? "历史记录" : "历史记录 (\(state.history.count))")
                    .tag(MainTab.history)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)

            if let banner = state.statusBanner, state.activeTab == .queue {
                Text(banner)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.12), in: Capsule())
            }

            Spacer()

            if state.activeTab == .queue {
                Button {
                    state.pickFiles()
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if state.completedCount > 0 && !state.isRunning {
                    Button("清除已完成") {
                        state.clearCompleted()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if !state.items.isEmpty {
                    Button("清空") {
                        state.clearQueue()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(state.isRunning)
                }
            } else {
                if !state.history.isEmpty {
                    Text("累计节省 \(Formatters.bytes(state.totalHistorySavedBytes))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.12), in: Capsule())

                    Button("清空历史") {
                        state.clearHistory()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var queueListContent: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(state.items) { item in
                    VideoRowView(
                        item: item,
                        settings: state.settings,
                        isBatchRunning: state.isRunning,
                        onOpenEditor: {
                            if item.info != nil && !state.isRunning {
                                editingTarget = EditingTarget(id: item.id)
                            }
                        },
                        onRotate: { state.rotateItemClockwise(id: item.id) },
                        onRemove: { state.removeItem(id: item.id) },
                        onReveal: { url in state.revealInFinder(url) },
                        onPlay: { url in state.openInDefaultPlayer(url) }
                    )
                }
            }
            .padding(16)
        }
    }

    private var historyContent: some View {
        Group {
            if state.history.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary.opacity(0.6))
                    Text("暂无压缩历史")
                        .font(.title3.weight(.semibold))
                    Text("完成视频压缩后，记录会自动保存在这里，方便随时回看和定位导出文件。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(state.history) { record in
                            HistoryRowView(
                                record: record,
                                onPlay: { state.openInDefaultPlayer(record.outputURL) },
                                onReveal: { state.revealInFinder(record.outputURL) },
                                onDelete: { state.removeHistoryRecord(id: record.id) }
                            )
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private var ffmpegMissingBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("未检测到 ffmpeg / ffprobe，请在终端运行 brew install ffmpeg 后重启本应用。")
                .font(.callout)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
    }

    private var emptyDropZone: some View {
        VStack(spacing: 18) {
            Spacer()

            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.1))
                    .frame(width: 84, height: 84)
                Image(systemName: "film.stack")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(spacing: 6) {
                Text("拖入视频文件或文件夹")
                    .font(.title2.weight(.semibold))
                Text("支持 4K / 2K / 1080p 相机与无人机素材（自动跳过 DJI .LRF 代理文件）")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                Button {
                    state.pickFiles()
                } label: {
                    Label("选择视频或文件夹…", systemImage: "plus.circle.fill")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

            HStack(spacing: 18) {
                featureChip(icon: "bolt.fill", text: "Apple 硬件加速")
                featureChip(icon: "aspectratio", text: "4K / 2K / 1080p")
                featureChip(icon: "checkmark.shield", text: "绝不覆盖原文件")
            }
            .padding(.top, 6)

            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func featureChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Right Inspector Pane

    private var inspectorPane: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    presetSection
                    resolutionSection
                    optionsSection
                    outputSection
                }
                .padding(16)
            }
            .disabled(state.isRunning)

            Divider()

            bottomActionBar
        }
    }

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("压缩模式")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if state.settings != CompressionSettings() {
                    Button("恢复默认") {
                        state.settings = CompressionSettings()
                        state.setDefaultRotation(.none)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            VStack(spacing: 7) {
                ForEach(CompressionPreset.allCases) { preset in
                    PresetCard(
                        preset: preset,
                        isSelected: state.settings.preset == preset
                    ) {
                        state.settings.preset = preset
                    }
                }
            }
        }
    }

    private var resolutionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("目标分辨率")
                .font(.subheadline.weight(.semibold))

            Picker("目标分辨率", selection: $state.settings.targetResolution) {
                ForEach(TargetResolution.allCases) { res in
                    Text(res.shortLabel).tag(res)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text("按长边等比缩放，支持横屏/竖屏，不会放大原本更小的视频。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("细节设置")
                .font(.subheadline.weight(.semibold))

            VStack(spacing: 10) {
                HStack {
                    Text("导出旋转")
                        .font(.callout)
                    Spacer()
                    Picker(
                        "导出旋转",
                        selection: Binding(
                            get: { state.settings.defaultRotation },
                            set: { state.setDefaultRotation($0) }
                        )
                    ) {
                        ForEach(VideoRotation.allCases) { rot in
                            Text(rot.title).tag(rot)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                }

                Divider()

                HStack {
                    Text("帧率")
                        .font(.callout)
                    Spacer()
                    Picker("帧率", selection: $state.settings.targetFrameRate) {
                        ForEach(TargetFrameRate.allCases) { fps in
                            Text(fps.title).tag(fps)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                }

                Divider()

                HStack {
                    Text("音频")
                        .font(.callout)
                    Spacer()
                    Picker("音频", selection: $state.settings.audioOption) {
                        ForEach(AudioOption.allCases) { opt in
                            Text(opt.title).tag(opt)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                }

                Divider()

                VStack(alignment: .leading, spacing: 3) {
                    Toggle(isOn: $state.settings.preserve10Bit) {
                        Text("保留 10-bit 色彩（如原片支持）")
                            .font(.callout)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!state.settings.preset.usesHEVC)

                    if !state.settings.preset.usesHEVC {
                        Text("网络通用模式使用 H.264 8-bit 以确保最高兼容性")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(11)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("输出位置")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                Text(state.settings.customOutputDirectory?.lastPathComponent ?? "原文件同目录（默认）")
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()

                if state.settings.customOutputDirectory != nil {
                    Button {
                        state.settings.customOutputDirectory = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("恢复输出到原文件同目录")
                }

                Button("更改…") {
                    state.pickOutputFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(10)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
    }

    private var bottomActionBar: some View {
        VStack(spacing: 10) {
            if !state.items.isEmpty && state.totalOriginalBytes > 0 {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.allCompleted ? "实际压缩结果" : "预估压缩结果")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 5) {
                            Text(Formatters.bytes(state.totalOriginalBytes))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(Formatters.bytes(state.totalProjectedBytes))
                                .font(.callout.weight(.semibold).monospacedDigit())
                        }
                    }

                    Spacer()

                    Text(String(format: "-%.0f%%", state.totalSavingsPercent))
                        .font(.callout.weight(.bold).monospacedDigit())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.14), in: Capsule())
                }
            }

            if state.isRunning {
                Button(role: .destructive) {
                    state.stopCompression()
                } label: {
                    Label("停止压缩", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .keyboardShortcut(".", modifiers: .command)
            } else {
                Button {
                    state.startCompression()
                } label: {
                    Label(startButtonTitle, systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(state.items.isEmpty || !state.ffmpegAvailable || (state.actionableCount == 0 && !state.allCompleted))
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(16)
    }

    private var startButtonTitle: String {
        if state.items.isEmpty {
            return "开始压缩"
        }
        if state.actionableCount == 0 && state.allCompleted {
            return "用当前参数重新压缩"
        }
        return "开始压缩（\(state.actionableCount)）"
    }

    // MARK: - Drag & Drop

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var found = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            found = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                }
                if let url = resolvedURL {
                    Task { @MainActor in
                        state.addURLs([url])
                    }
                }
            }
        }
        return found
    }
}

// MARK: - Preset Card

private struct PresetCard: View {
    let preset: CompressionPreset
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.6))
                        .font(.callout)

                    Text(preset.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)

                    if let badge = preset.badge {
                        Text(badge)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(preset == .balanced ? Color.accentColor : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                (preset == .balanced ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.14)),
                                in: Capsule()
                            )
                    }

                    Spacer()
                }

                Text(preset.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 22)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.1)
                    : Color(nsColor: .windowBackgroundColor).opacity(0.75),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Queue Row

private struct VideoRowView: View {
    let item: VideoTaskItem
    let settings: CompressionSettings
    let isBatchRunning: Bool
    let onOpenEditor: () -> Void
    let onRotate: () -> Void
    let onRemove: () -> Void
    let onReveal: (URL) -> Void
    let onPlay: (URL) -> Void

    var body: some View {
        HStack(spacing: 12) {
            thumbnailView

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(item.fileName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let info = item.info, info.extraDataStreamCount > 0 {
                        Text("自动清理相机数据轨")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }

                    Spacer()
                }

                if let info = item.info {
                    Text(info.summaryLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    statusDetailView(info: info)
                } else if case .failed(let msg) = item.status {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在读取视频信息…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            trailingActions
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var borderColor: Color {
        switch item.status {
        case .compressing: return Color.accentColor.opacity(0.6)
        case .completed: return Color.green.opacity(0.35)
        case .failed: return Color.red.opacity(0.4)
        default: return Color.primary.opacity(0.07)
        }
    }

    private var thumbnailView: some View {
        Button(action: onOpenEditor) {
            ZStack {
                Color.black.opacity(0.85)

                if let img = item.thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .rotationEffect(.degrees(Double(item.rotation.rawValue)))
                        .animation(.easeInOut(duration: 0.18), value: item.rotation)
                        .frame(
                            width: item.rotation.swapsDimensions ? 56 : 84,
                            height: item.rotation.swapsDimensions ? 84 : 56
                        )
                } else {
                    Image(systemName: "film")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 84, height: 56)
            .overlay(alignment: .bottomLeading) {
                if let info = item.info {
                    Text(info.resolutionTier.rawValue)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                }
            }
            .overlay(alignment: .topTrailing) {
                if item.rotation != .none {
                    Text(item.rotation.shortBadge)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.5)
                        .background(Color.accentColor.opacity(0.92), in: RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(item.info == nil || isBatchRunning)
        .help("点击预览、时间裁剪或裁切画面")
    }

    @ViewBuilder
    private func statusDetailView(info: MediaInfo) -> some View {
        switch item.status {
        case .ready, .cancelled:
            let est = settings.estimatedOutputBytes(for: info, edit: item.edit)
            let pct = info.fileSize > 0 ? max(0, (1.0 - Double(est) / Double(info.fileSize)) * 100.0) : 0
            let effDims = settings.effectiveDimensions(for: info, edit: item.edit)
            let effTier = ResolutionTier.classify(width: effDims.width, height: effDims.height)

            HStack(spacing: 6) {
                Text(Formatters.bytes(info.fileSize))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("预估 \(Formatters.bytes(est))")
                    .font(.caption.weight(.medium).monospacedDigit())
                Text(String(format: "(-%.0f%%)", pct))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.blue)

                if effTier != info.resolutionTier {
                    Text("\(info.resolutionTier.rawValue) → \(effTier.rawValue)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.purple.opacity(0.12), in: Capsule())
                }

                if item.edit.isTrimmed(duration: info.duration) {
                    let r = item.edit.effectiveTrimRange(duration: info.duration)
                    Text("✂ \(Formatters.timecode(r.start))–\(Formatters.timecode(r.end))")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.13), in: Capsule())
                }

                if item.edit.isCropped {
                    Text("已裁切")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.indigo)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.indigo.opacity(0.12), in: Capsule())
                }

                if item.status == .cancelled {
                    Text("已取消")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

        case .compressing:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: item.progress)
                    .progressViewStyle(.linear)
                HStack(spacing: 8) {
                    Text(String(format: "%.0f%%", item.progress * 100))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                    if !item.speedText.isEmpty {
                        Text("速度 \(item.speedText)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let eta = item.etaSeconds {
                        Text("剩余约 \(Formatters.duration(eta))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

        case .completed:
            HStack(spacing: 6) {
                Text(Formatters.bytes(info.fileSize))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(Formatters.bytes(item.outputSize ?? 0))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)

                if let savings = item.compressionSavingsPercent {
                    Text(String(format: "-%.1f%%", savings))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.14), in: Capsule())
                }

                if let elapsed = item.elapsedSeconds {
                    Text("用时 \(Formatters.duration(elapsed))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

        case .failed(let msg):
            Text("失败：\(msg)")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)

        case .probing:
            EmptyView()
        }
    }

    @ViewBuilder
    private var trailingActions: some View {
        HStack(spacing: 7) {
            if item.status != .compressing && !isBatchRunning, let info = item.info {
                let hasTrimOrCrop = item.edit.isTrimmed(duration: info.duration) || item.edit.isCropped
                Button(action: onOpenEditor) {
                    Image(systemName: "scissors")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(hasTrimOrCrop ? Color.accentColor : Color.secondary)
                        .padding(5)
                        .background(
                            (hasTrimOrCrop ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.1)),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .help("预览与裁剪（时间段 / 画面比例）")

                Button {
                    onRotate()
                } label: {
                    Image(systemName: "rotate.right")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(item.rotation == .none ? Color.secondary : Color.accentColor)
                        .padding(5)
                        .background(
                            (item.rotation == .none ? Color.secondary.opacity(0.1) : Color.accentColor.opacity(0.14)),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .help("顺时针旋转 90°（当前：\(item.rotation.title)）")
            }

            if item.status == .completed, let outURL = item.outputURL {
                Button {
                    onPlay(outURL)
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("播放压缩后的视频")

                Button {
                    onReveal(outURL)
                } label: {
                    Image(systemName: "folder.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("在访达中显示")
            } else if item.status == .compressing {
                ProgressView()
                    .controlSize(.small)
            }

            if item.status != .compressing && !isBatchRunning {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("移出队列")
            }
        }
    }
}

// MARK: - History Row

private struct HistoryRowView: View {
    let record: HistoryRecord
    let onPlay: () -> Void
    let onReveal: () -> Void
    let onDelete: () -> Void

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df
    }()

    var body: some View {
        let exists = record.outputExists

        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(exists ? Color.green.opacity(0.12) : Color.secondary.opacity(0.12))
                    .frame(width: 44, height: 44)
                Image(systemName: exists ? "checkmark.circle.fill" : "doc.questionmark")
                    .font(.title3)
                    .foregroundStyle(exists ? .green : .secondary)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(record.outputFileName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    Text(Self.dateFormatter.string(from: record.date))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    tagChip(record.presetTitle, color: .secondary)

                    let resLabel = record.sourceResolution == record.outputResolution
                        ? record.outputResolution
                        : "\(record.sourceResolution) → \(record.outputResolution)"
                    tagChip(resLabel, color: .purple)

                    if record.rotation != .none {
                        tagChip(record.rotation.shortBadge, color: .blue)
                    }

                    if record.wasTrimmed == true {
                        tagChip("已剪辑", color: .orange)
                    }

                    if record.wasCropped == true {
                        tagChip("已裁切", color: .indigo)
                    }

                    Text("用时 \(Formatters.duration(record.elapsedSeconds))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if !exists {
                        Text("文件已移动或删除")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }

                HStack(spacing: 6) {
                    Text(Formatters.bytes(record.originalSize))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(Formatters.bytes(record.outputSize))
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Text(String(format: "-%.1f%%", record.savingsPercent))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.14), in: Capsule())
                }
            }

            HStack(spacing: 6) {
                Button(action: onPlay) {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(exists ? Color.accentColor : Color.secondary.opacity(0.4))
                }
                .buttonStyle(.plain)
                .disabled(!exists)
                .help("播放导出视频")

                Button(action: onReveal) {
                    Image(systemName: "folder.circle.fill")
                        .font(.title3)
                        .foregroundStyle(exists ? Color.secondary : Color.secondary.opacity(0.4))
                }
                .buttonStyle(.plain)
                .disabled(!exists)
                .help("在访达中显示")

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.callout)
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("删除此条历史")
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func tagChip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
    }
}
