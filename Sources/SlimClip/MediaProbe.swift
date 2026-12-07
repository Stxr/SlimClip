import AVFoundation
import AppKit
import Foundation

enum BinaryLocator {
    static let searchPaths = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin"
    ]

    static func find(_ name: String) -> String? {
        for dir in searchPaths {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/\(name)"
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    static var ffmpegPath: String? { find("ffmpeg") }
    static var ffprobePath: String? { find("ffprobe") }
}

enum VideoDiscovery {
    static let supportedExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "mts", "m2ts", "avi", "webm"
    ]

    static func collectVideoURLs(from urls: [URL]) -> [URL] {
        var result: [URL] = []
        let fm = FileManager.default

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) {
                    for case let child as URL in enumerator {
                        if isSupportedVideo(child) {
                            result.append(child)
                        }
                    }
                }
            } else if isSupportedVideo(url) {
                result.append(url)
            }
        }

        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func isSupportedVideo(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.hasPrefix(".") || name.hasPrefix("._") { return false }
        let ext = url.pathExtension.lowercased()
        // Explicitly skip DJI low-res proxy .LRF files
        if ext == "lrf" { return false }
        return supportedExtensions.contains(ext)
    }
}

enum MediaProbeError: LocalizedError {
    case ffprobeNotFound
    case executionFailed(String)
    case noVideoStream

    var errorDescription: String? {
        switch self {
        case .ffprobeNotFound:
            return "未找到 ffprobe，请先运行 brew install ffmpeg"
        case .executionFailed(let msg):
            return "媒体解析失败：\(msg)"
        case .noVideoStream:
            return "该文件不包含可识别的视频流"
        }
    }
}

enum MediaProbe {
    private struct ProbeOutput: Decodable {
        let streams: [ProbeStream]?
        let format: ProbeFormat?
    }

    private struct ProbeStream: Decodable {
        let codec_type: String?
        let codec_name: String?
        let profile: String?
        let width: Int?
        let height: Int?
        let pix_fmt: String?
        let color_primaries: String?
        let color_transfer: String?
        let color_space: String?
        let r_frame_rate: String?
        let avg_frame_rate: String?
        let duration: String?
        let bit_rate: String?
        let disposition: ProbeDisposition?
        let tags: [String: String]?
        let side_data_list: [ProbeSideData]?
    }

    private struct ProbeDisposition: Decodable {
        let attached_pic: Int?
    }

    private struct ProbeSideData: Decodable {
        let side_data_type: String?
        let rotation: Int?
    }

    private struct ProbeFormat: Decodable {
        let duration: String?
        let size: String?
        let bit_rate: String?
        let tags: [String: String]?
    }

    static func probe(url: URL) async throws -> MediaInfo {
        guard let ffprobe = BinaryLocator.ffprobePath else {
            throw MediaProbeError.ffprobeNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: ffprobe)
                    process.arguments = [
                        "-v", "error",
                        "-print_format", "json",
                        "-show_format",
                        "-show_streams",
                        url.path
                    ]

                    let stdout = Pipe()
                    let stderr = Pipe()
                    process.standardOutput = stdout
                    process.standardError = stderr

                    try process.run()
                    let data = stdout.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()

                    guard process.terminationStatus == 0 else {
                        let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "退出码 \(process.terminationStatus)"
                        continuation.resume(throwing: MediaProbeError.executionFailed(msg))
                        return
                    }

                    let decoded = try JSONDecoder().decode(ProbeOutput.self, from: data)
                    let streams = decoded.streams ?? []

                    guard let video = streams.first(where: {
                        $0.codec_type == "video" && ($0.disposition?.attached_pic ?? 0) == 0
                    }) else {
                        continuation.resume(throwing: MediaProbeError.noVideoStream)
                        return
                    }

                    let audio = streams.first(where: { $0.codec_type == "audio" })
                    let extraCount = streams.filter {
                        $0.codec_type == "data" || ($0.disposition?.attached_pic ?? 0) == 1
                    }.count

                    let rotation = parseRotation(stream: video)
                    let fps = parseFrameRate(video.avg_frame_rate) ?? parseFrameRate(video.r_frame_rate) ?? 30.0

                    let fileSize: Int64 = {
                        if let s = decoded.format?.size, let v = Int64(s) { return v }
                        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                        return (attrs?[.size] as? Int64) ?? 0
                    }()

                    let duration = Double(decoded.format?.duration ?? video.duration ?? "0") ?? 0
                    let totalBitrate = Int64(decoded.format?.bit_rate ?? "0") ?? (duration > 0 ? Int64(Double(fileSize * 8) / duration) : 0)
                    let audioBitrate = Int64(audio?.bit_rate ?? "0") ?? 0
                    let videoBitrate = Int64(video.bit_rate ?? "0") ?? max(0, totalBitrate - audioBitrate)

                    let encoderTag = decoded.format?.tags?["encoder"]
                        ?? decoded.format?.tags?["com.apple.quicktime.model"]

                    let info = MediaInfo(
                        width: video.width ?? 1920,
                        height: video.height ?? 1080,
                        rotation: rotation,
                        frameRate: fps,
                        codecName: video.codec_name ?? "unknown",
                        profile: video.profile ?? "",
                        pixelFormat: video.pix_fmt ?? "yuv420p",
                        colorPrimaries: normalizedColorTag(video.color_primaries),
                        colorTransfer: normalizedColorTag(video.color_transfer),
                        colorSpace: normalizedColorTag(video.color_space),
                        duration: duration,
                        videoBitrate: videoBitrate,
                        totalBitrate: totalBitrate,
                        fileSize: fileSize,
                        hasAudio: audio != nil,
                        audioCodec: audio?.codec_name,
                        audioBitrate: audioBitrate,
                        encoderTag: encoderTag,
                        extraDataStreamCount: extraCount
                    )
                    continuation.resume(returning: info)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func generateThumbnail(for url: URL) async -> NSImage? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 240, height: 240)
                let time = CMTime(seconds: 0.5, preferredTimescale: 600)
                if let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) {
                    continuation.resume(returning: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
                } else if let cgImage = try? generator.copyCGImage(at: .zero, actualTime: nil) {
                    continuation.resume(returning: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func parseRotation(stream: ProbeStream) -> Int {
        if let side = stream.side_data_list {
            for item in side {
                if let rot = item.rotation, rot != 0 {
                    return rot
                }
            }
        }
        if let rotStr = stream.tags?["rotate"], let rot = Int(rotStr) {
            return rot
        }
        return 0
    }

    private static func parseFrameRate(_ raw: String?) -> Double? {
        guard let raw, !raw.isEmpty, raw != "0/0" else { return nil }
        let parts = raw.split(separator: "/")
        if parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den > 0 {
            let val = num / den
            return val > 0 && val < 240 ? val : nil
        }
        if let val = Double(raw), val > 0 && val < 240 {
            return val
        }
        return nil
    }

    private static func normalizedColorTag(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.lowercased() != "unknown" else { return nil }
        return value
    }
}
