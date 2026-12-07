import AppKit
import Foundation

// MARK: - Compression Presets & Options

enum CompressionPreset: String, CaseIterable, Identifiable {
    case balanced
    case webCompatible
    case archiveHQ
    case compact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .balanced: return "智能平衡"
        case .webCompatible: return "网络通用"
        case .archiveHQ: return "高清收藏"
        case .compact: return "极限轻量"
        }
    }

    var badge: String? {
        switch self {
        case .balanced: return "默认推荐"
        case .webCompatible: return "H.264"
        case .archiveHQ: return "10-bit"
        case .compact: return "省空间"
        }
    }

    var subtitle: String {
        switch self {
        case .balanced:
            return "Apple 硬件加速 HEVC，画质接近原片，体积约省 80%"
        case .webCompatible:
            return "H.264 8-bit 编码，浏览器 / 微信 / 电视全平台兼容"
        case .archiveHQ:
            return "高码率 HEVC 10-bit，大屏观看几乎无损感，约省 65%"
        case .compact:
            return "紧凑码率 HEVC，适合发群聊或云盘分享，约省 88%"
        }
    }

    var usesHEVC: Bool {
        self != .webCompatible
    }

    var fileSuffix: String {
        switch self {
        case .balanced: return "slim"
        case .webCompatible: return "web"
        case .archiveHQ: return "hq"
        case .compact: return "lite"
        }
    }
}

enum TargetResolution: String, CaseIterable, Identifiable {
    case original
    case uhd4K
    case qhd2K
    case fhd1080

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "保持原分辨率"
        case .uhd4K: return "4K (2160p)"
        case .qhd2K: return "2K (1440p)"
        case .fhd1080: return "1080p"
        }
    }

    var shortLabel: String {
        switch self {
        case .original: return "原样"
        case .uhd4K: return "4K"
        case .qhd2K: return "2K"
        case .fhd1080: return "1080p"
        }
    }

    /// Maximum long-edge pixels (handles both 16:9 landscape and 9:16 portrait cleanly).
    var maxLongEdge: Int? {
        switch self {
        case .original: return nil
        case .uhd4K: return 3840
        case .qhd2K: return 2560
        case .fhd1080: return 1920
        }
    }

    var fileSuffix: String? {
        switch self {
        case .original: return nil
        case .uhd4K: return "4k"
        case .qhd2K: return "2k"
        case .fhd1080: return "1080p"
        }
    }
}

enum TargetFrameRate: String, CaseIterable, Identifiable {
    case original
    case cap30

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "保持原帧率"
        case .cap30: return "限制 30fps（更省体积）"
        }
    }
}

enum AudioOption: String, CaseIterable, Identifiable {
    case standard128
    case high192
    case mute

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard128: return "AAC 128k（推荐）"
        case .high192: return "AAC 192k（高音质）"
        case .mute: return "去除音轨"
        }
    }

    var bitrateKbps: Int {
        switch self {
        case .standard128: return 128
        case .high192: return 192
        case .mute: return 0
        }
    }
}

enum VideoRotation: Int, CaseIterable, Identifiable, Codable {
    case none = 0
    case cw90 = 90
    case rotate180 = 180
    case ccw90 = 270

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .none: return "原方向"
        case .cw90: return "顺时针 90°"
        case .rotate180: return "旋转 180°"
        case .ccw90: return "逆时针 90°"
        }
    }

    var shortBadge: String {
        switch self {
        case .none: return ""
        case .cw90: return "↻ 90°"
        case .rotate180: return "↻ 180°"
        case .ccw90: return "↺ 90°"
        }
    }

    var nextClockwise: VideoRotation {
        switch self {
        case .none: return .cw90
        case .cw90: return .rotate180
        case .rotate180: return .ccw90
        case .ccw90: return .none
        }
    }

    var swapsDimensions: Bool {
        self == .cw90 || self == .ccw90
    }

    var ffmpegFilter: String? {
        switch self {
        case .none: return nil
        case .cw90: return "transpose=1"
        case .rotate180: return "hflip,vflip"
        case .ccw90: return "transpose=2"
        }
    }

    var fileSuffix: String? {
        switch self {
        case .none: return nil
        case .cw90: return "rot90"
        case .rotate180: return "rot180"
        case .ccw90: return "rot270"
        }
    }
}

enum ResolutionTier: String {
    case uhd4K = "4K"
    case qhd2K = "2K"
    case fhd1080 = "1080p"
    case hd720 = "720p"
    case sd = "SD"

    static func classify(width: Int, height: Int) -> ResolutionTier {
        let longEdge = max(width, height)
        let shortEdge = min(width, height)
        if longEdge >= 3200 || shortEdge >= 1800 { return .uhd4K }
        if longEdge >= 2200 || shortEdge >= 1200 { return .qhd2K }
        if longEdge >= 1600 || shortEdge >= 900 { return .fhd1080 }
        if longEdge >= 1100 || shortEdge >= 640 { return .hd720 }
        return .sd
    }
}

struct CompressionSettings: Equatable {
    var preset: CompressionPreset = .balanced
    var targetResolution: TargetResolution = .original
    var targetFrameRate: TargetFrameRate = .original
    var audioOption: AudioOption = .standard128
    var defaultRotation: VideoRotation = .none
    var preserve10Bit: Bool = true
    var customOutputDirectory: URL? = nil

    func effectiveDimensions(for info: MediaInfo, rotation: VideoRotation = .none) -> (width: Int, height: Int) {
        let w = rotation.swapsDimensions ? info.displayHeight : info.displayWidth
        let h = rotation.swapsDimensions ? info.displayWidth : info.displayHeight
        guard let maxLong = targetResolution.maxLongEdge else { return (w, h) }
        let currentLong = max(w, h)
        guard currentLong > maxLong else { return (w, h) }
        let scale = Double(maxLong) / Double(currentLong)
        let newW = max(2, Int((Double(w) * scale).rounded()) & ~1)
        let newH = max(2, Int((Double(h) * scale).rounded()) & ~1)
        return (newW, newH)
    }

    func effectiveFrameRate(for info: MediaInfo) -> Double {
        switch targetFrameRate {
        case .original:
            return info.frameRate
        case .cap30:
            return info.frameRate > 31.0 ? 30.0 : info.frameRate
        }
    }

    /// Computes target video bitrate in Mbps (or maxrate for H.264 CRF mode).
    func targetVideoBitrateMbps(for info: MediaInfo) -> Double {
        let dims = effectiveDimensions(for: info)
        let tier = ResolutionTier.classify(width: dims.width, height: dims.height)
        let fps = effectiveFrameRate(for: info)
        let isHighFPS = fps >= 45.0

        let baseMbps: Double
        switch (preset, tier) {
        case (.balanced, .uhd4K):      baseMbps = isHighFPS ? 15.0 : 11.0
        case (.balanced, .qhd2K):      baseMbps = isHighFPS ? 9.0  : 6.5
        case (.balanced, .fhd1080):    baseMbps = isHighFPS ? 5.0  : 3.5
        case (.balanced, _):           baseMbps = isHighFPS ? 2.8  : 2.0

        case (.archiveHQ, .uhd4K):     baseMbps = isHighFPS ? 24.0 : 18.0
        case (.archiveHQ, .qhd2K):     baseMbps = isHighFPS ? 15.0 : 11.0
        case (.archiveHQ, .fhd1080):   baseMbps = isHighFPS ? 8.5  : 6.0
        case (.archiveHQ, _):          baseMbps = isHighFPS ? 4.5  : 3.5

        case (.compact, .uhd4K):       baseMbps = isHighFPS ? 8.5  : 6.5
        case (.compact, .qhd2K):       baseMbps = isHighFPS ? 5.5  : 4.0
        case (.compact, .fhd1080):     baseMbps = isHighFPS ? 3.2  : 2.2
        case (.compact, _):            baseMbps = isHighFPS ? 1.8  : 1.2

        case (.webCompatible, .uhd4K):   baseMbps = isHighFPS ? 13.0 : 10.0
        case (.webCompatible, .qhd2K):   baseMbps = isHighFPS ? 8.5  : 6.5
        case (.webCompatible, .fhd1080): baseMbps = isHighFPS ? 5.5  : 4.0
        case (.webCompatible, _):        baseMbps = isHighFPS ? 3.5  : 2.5
        }

        // Avoid inflating already-small files
        let sourceVideoMbps = max(0.5, Double(info.videoBitrate) / 1_000_000.0)
        return min(baseMbps, max(1.0, sourceVideoMbps * 0.85))
    }

    func estimatedOutputBytes(for info: MediaInfo) -> Int64 {
        guard info.duration > 0 else { return info.fileSize }
        let videoMbps = targetVideoBitrateMbps(for: info)
        // H.264 CRF mode averages ~85% of maxrate on typical footage
        let avgVideoBps = (preset == .webCompatible ? videoMbps * 0.88 : videoMbps) * 1_000_000.0
        let audioBps = (info.hasAudio && audioOption != .mute)
            ? Double(audioOption.bitrateKbps) * 1000.0
            : 0.0
        let totalBytes = ((avgVideoBps + audioBps) / 8.0) * info.duration * 1.01
        return min(Int64(totalBytes), info.fileSize)
    }

    func makeOutputURL(for sourceURL: URL, rotation: VideoRotation = .none) -> URL {
        let directory = customOutputDirectory ?? sourceURL.deletingLastPathComponent()
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        var parts = [baseName]
        if let resSuffix = targetResolution.fileSuffix {
            parts.append(resSuffix)
        }
        if let rotSuffix = rotation.fileSuffix {
            parts.append(rotSuffix)
        }
        parts.append(preset.fileSuffix)
        let candidateBase = parts.joined(separator: "_")

        var candidate = directory.appendingPathComponent("\(candidateBase).mp4")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(candidateBase)_\(counter).mp4")
            counter += 1
        }
        return candidate
    }
}

// MARK: - Media Info & Task State

struct MediaInfo: Equatable {
    let width: Int
    let height: Int
    let rotation: Int
    let frameRate: Double
    let codecName: String
    let profile: String
    let pixelFormat: String
    let colorPrimaries: String?
    let colorTransfer: String?
    let colorSpace: String?
    let duration: Double
    let videoBitrate: Int64
    let totalBitrate: Int64
    let fileSize: Int64
    let hasAudio: Bool
    let audioCodec: String?
    let audioBitrate: Int64
    let encoderTag: String?
    let extraDataStreamCount: Int

    var isPortraitRotated: Bool {
        abs(rotation) == 90 || abs(rotation) == 270
    }

    var displayWidth: Int {
        isPortraitRotated ? height : width
    }

    var displayHeight: Int {
        isPortraitRotated ? width : height
    }

    var resolutionTier: ResolutionTier {
        ResolutionTier.classify(width: displayWidth, height: displayHeight)
    }

    var is10Bit: Bool {
        pixelFormat.contains("10") || profile.localizedCaseInsensitiveContains("10")
    }

    var isHDR: Bool {
        let trc = colorTransfer?.lowercased() ?? ""
        return trc.contains("smpte2084") || trc.contains("arib-std-b67") || trc.contains("pq") || trc.contains("hlg")
    }

    var orientationLabel: String {
        displayHeight > displayWidth ? "竖屏" : "横屏"
    }

    var formattedDuration: String {
        let totalSeconds = Int(duration.rounded())
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    var formattedFPS: String {
        if abs(frameRate - frameRate.rounded()) < 0.1 {
            return "\(Int(frameRate.rounded()))fps"
        }
        return String(format: "%.2ffps", frameRate)
    }

    var summaryLine: String {
        var parts = [
            "\(resolutionTier.rawValue) \(orientationLabel)",
            formattedFPS,
            codecName.uppercased() + (is10Bit ? " 10-bit" : ""),
            formattedDuration,
            String(format: "%.1f Mbps", Double(videoBitrate) / 1_000_000.0)
        ]
        if let tag = encoderTag, !tag.isEmpty {
            parts.append(tag)
        }
        return parts.joined(separator: " · ")
    }
}

enum TaskStatus: Equatable {
    case probing
    case ready
    case compressing
    case completed
    case failed(String)
    case cancelled
}

struct VideoTaskItem: Identifiable {
    let id = UUID()
    let sourceURL: URL
    var info: MediaInfo?
    var thumbnail: NSImage?
    var rotation: VideoRotation = .none
    var status: TaskStatus = .probing
    var progress: Double = 0
    var speedText: String = ""
    var etaSeconds: Double?
    var outputURL: URL?
    var outputSize: Int64?
    var elapsedSeconds: Double?

    var fileName: String {
        sourceURL.lastPathComponent
    }

    var compressionSavingsPercent: Double? {
        guard let original = info?.fileSize, original > 0, let out = outputSize else { return nil }
        return (1.0 - Double(out) / Double(original)) * 100.0
    }
}

struct HistoryRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let date: Date
    let sourcePath: String
    let outputPath: String
    let originalSize: Int64
    let outputSize: Int64
    let duration: Double
    let elapsedSeconds: Double
    let sourceResolution: String
    let outputResolution: String
    let presetTitle: String
    let rotation: VideoRotation

    var sourceFileName: String {
        URL(fileURLWithPath: sourcePath).lastPathComponent
    }

    var outputFileName: String {
        URL(fileURLWithPath: outputPath).lastPathComponent
    }

    var outputURL: URL {
        URL(fileURLWithPath: outputPath)
    }

    var outputExists: Bool {
        FileManager.default.fileExists(atPath: outputPath)
    }

    var savedBytes: Int64 {
        max(0, originalSize - outputSize)
    }

    var savingsPercent: Double {
        guard originalSize > 0 else { return 0 }
        return (1.0 - Double(outputSize) / Double(originalSize)) * 100.0
    }
}

// MARK: - Formatting Helpers

enum Formatters {
    static func bytes(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: count)
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "--" }
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s)秒" }
        let m = s / 60
        let rem = s % 60
        return "\(m)分\(rem)秒"
    }
}
