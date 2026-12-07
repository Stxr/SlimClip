import Foundation

struct CompressionProgress: Sendable {
    let progress: Double
    let speedText: String
    let etaSeconds: Double?
}

struct CompressionResult: Sendable {
    let outputURL: URL
    let outputSize: Int64
    let elapsedSeconds: Double
}

enum FFmpegError: LocalizedError {
    case ffmpegNotFound
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .ffmpegNotFound:
            return "未找到 ffmpeg，请先运行 brew install ffmpeg"
        case .cancelled:
            return "已取消"
        case .failed(let msg):
            return msg
        }
    }
}

final class FFmpegEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var currentProcess: Process?
    private var isCancelledFlag = false

    static func buildArguments(
        inputURL: URL,
        tempOutputURL: URL,
        info: MediaInfo,
        settings: CompressionSettings,
        edit: VideoEdit = VideoEdit()
    ) -> [String] {
        var args: [String] = [
            "-y",
            "-hide_banner",
            "-loglevel", "error",
            "-progress", "pipe:1",
            "-nostats"
        ]

        // Frame-accurate trim when re-encoding: -ss before -i for fast seek, -t after -i for exact duration
        let isTrimmed = edit.isTrimmed(duration: info.duration)
        let trimRange = edit.effectiveTrimRange(duration: info.duration)
        if isTrimmed && trimRange.start > 0.05 {
            args += ["-ss", String(format: "%.3f", trimRange.start)]
        }

        args += ["-i", inputURL.path]

        if isTrimmed {
            let trimmedDur = max(0.1, trimRange.end - trimRange.start)
            args += ["-t", String(format: "%.3f", trimmedDur)]
        }

        args += [
            "-map_metadata", "0",
            "-map", "0:v:0"
        ]

        let includeAudio = info.hasAudio && settings.audioOption != .mute
        if includeAudio {
            args += ["-map", "0:a:0"]
        } else {
            args += ["-an"]
        }

        // Video filter chain: rotation -> spatial crop -> resolution scale (never upscales)
        var videoFilters: [String] = []
        if let rotFilter = edit.rotation.ffmpegFilter {
            videoFilters.append(rotFilter)
        }

        let rotW = edit.rotation.swapsDimensions ? info.displayHeight : info.displayWidth
        let rotH = edit.rotation.swapsDimensions ? info.displayWidth : info.displayHeight

        let preScaleW: Int
        let preScaleH: Int
        if edit.isCropped {
            let px = edit.cropRect.pixelRect(frameWidth: rotW, frameHeight: rotH)
            videoFilters.append("crop=\(px.width):\(px.height):\(px.x):\(px.y)")
            preScaleW = px.width
            preScaleH = px.height
        } else {
            preScaleW = rotW
            preScaleH = rotH
        }

        let dims = settings.effectiveDimensions(for: info, edit: edit)
        let needsScale = dims.width != preScaleW || dims.height != preScaleH
        if needsScale, let maxLong = settings.targetResolution.maxLongEdge {
            let scaleExpr = "scale='if(gte(iw,ih),min(iw,\(maxLong)),-2)':'if(gte(iw,ih),-2,min(ih,\(maxLong)))'"
            videoFilters.append(scaleExpr)
        }

        if !videoFilters.isEmpty {
            args += ["-vf", videoFilters.joined(separator: ",")]
        }

        // Frame rate cap
        if settings.targetFrameRate == .cap30 && info.frameRate > 31.0 {
            args += ["-r", "30"]
        }

        let targetMbps = settings.targetVideoBitrateMbps(for: info, edit: edit)
        let targetKbps = max(500, Int((targetMbps * 1000.0).rounded()))

        if settings.preset.usesHEVC {
            let use10Bit = settings.preserve10Bit && info.is10Bit
            let maxKbps = Int((Double(targetKbps) * 1.4).rounded())
            args += [
                "-c:v", "hevc_videotoolbox",
                "-profile:v", use10Bit ? "main10" : "main",
                "-pix_fmt", use10Bit ? "p010le" : "yuv420p",
                "-b:v", "\(targetKbps)k",
                "-maxrate", "\(maxKbps)k",
                "-tag:v", "hvc1"
            ]
            // Preserve color space metadata accurately for HEVC (both SDR BT.709 and HDR BT.2020/HLG/PQ)
            if let cp = info.colorPrimaries { args += ["-color_primaries", cp] }
            if let trc = info.colorTransfer { args += ["-color_trc", trc] }
            if let cs = info.colorSpace { args += ["-colorspace", cs] }
        } else {
            // Universal Web H.264 8-bit
            let bufKbps = targetKbps * 2
            let tier = ResolutionTier.classify(width: dims.width, height: dims.height)
            let fps = settings.effectiveFrameRate(for: info)
            let level: String = {
                if tier == .uhd4K { return fps >= 45 ? "5.2" : "5.1" }
                if tier == .qhd2K { return "5.0" }
                return fps >= 45 ? "4.2" : "4.1"
            }()

            args += [
                "-c:v", "libx264",
                "-preset", tier == .uhd4K ? "veryfast" : "medium",
                "-crf", "24",
                "-maxrate", "\(targetKbps)k",
                "-bufsize", "\(bufKbps)k",
                "-pix_fmt", "yuv420p",
                "-profile:v", "high",
                "-level", level
            ]
            if !info.isHDR {
                args += [
                    "-color_primaries", info.colorPrimaries ?? "bt709",
                    "-color_trc", info.colorTransfer ?? "bt709",
                    "-colorspace", info.colorSpace ?? "bt709"
                ]
            }
        }

        if includeAudio {
            args += [
                "-c:a", "aac",
                "-b:a", "\(settings.audioOption.bitrateKbps)k",
                "-ac", "2"
            ]
        }

        args += [
            "-movflags", "+faststart",
            tempOutputURL.path
        ]

        return args
    }

    func cancelCurrent() {
        lock.lock()
        isCancelledFlag = true
        let proc = currentProcess
        lock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    func compress(
        inputURL: URL,
        outputURL: URL,
        info: MediaInfo,
        settings: CompressionSettings,
        edit: VideoEdit = VideoEdit(),
        onProgress: @escaping @Sendable (CompressionProgress) -> Void
    ) async throws -> CompressionResult {
        guard let ffmpeg = BinaryLocator.ffmpegPath else {
            throw FFmpegError.ffmpegNotFound
        }

        let startTime = Date()
        let tempURL = outputURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(outputURL.deletingPathExtension().lastPathComponent).slimclip.tmp.mp4")

        try? FileManager.default.removeItem(at: tempURL)

        let args = Self.buildArguments(
            inputURL: inputURL,
            tempOutputURL: tempURL,
            info: info,
            settings: settings,
            edit: edit
        )
        let expectedDuration = edit.effectiveDuration(sourceDuration: info.duration)

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: ffmpeg)
                process.arguments = args

                let stdout = Pipe()
                let stderr = Pipe()
                process.standardOutput = stdout
                process.standardError = stderr

                self.lock.lock()
                self.isCancelledFlag = false
                self.currentProcess = process
                self.lock.unlock()

                // Collect stderr asynchronously to prevent pipe deadlock
                var stderrData = Data()
                let stderrGroup = DispatchGroup()
                stderrGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    stderrData = stderr.fileHandleForReading.readDataToEndOfFile()
                    stderrGroup.leave()
                }

                do {
                    try process.run()
                } catch {
                    self.clearProcess()
                    try? FileManager.default.removeItem(at: tempURL)
                    continuation.resume(throwing: FFmpegError.failed("无法启动 ffmpeg：\(error.localizedDescription)"))
                    return
                }

                // Read progress key=value stream line by line
                let handle = stdout.fileHandleForReading
                var buffer = Data()
                var currentOutTimeSec: Double = 0
                var currentSpeedText: String = ""
                var currentSpeedValue: Double = 0
                let totalDuration = max(0.1, expectedDuration)

                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)

                    while let newlineRange = buffer.range(of: Data([0x0A])) {
                        let lineData = buffer.subdata(in: buffer.startIndex..<newlineRange.lowerBound)
                        buffer.removeSubrange(buffer.startIndex...newlineRange.lowerBound)

                        guard let line = String(data: lineData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                              let eqIdx = line.firstIndex(of: "=") else { continue }

                        let key = String(line[..<eqIdx])
                        let val = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)

                        switch key {
                        case "out_time_us", "out_time_ms":
                            if let micros = Double(val), micros >= 0 {
                                currentOutTimeSec = micros / 1_000_000.0
                            }
                        case "speed":
                            if val != "N/A" && !val.isEmpty {
                                currentSpeedText = val
                                let numStr = val.replacingOccurrences(of: "x", with: "")
                                currentSpeedValue = Double(numStr) ?? 0
                            }
                        case "progress":
                            let pct = val == "end" ? 1.0 : min(0.99, max(0.0, currentOutTimeSec / totalDuration))
                            let eta: Double? = {
                                guard val != "end", currentSpeedValue > 0.05 else { return nil }
                                let rem = max(0, totalDuration - currentOutTimeSec)
                                return rem / currentSpeedValue
                            }()
                            onProgress(CompressionProgress(
                                progress: pct,
                                speedText: currentSpeedText,
                                etaSeconds: eta
                            ))
                        default:
                            break
                        }
                    }
                }

                process.waitUntilExit()
                stderrGroup.wait()

                let wasCancelled: Bool = {
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    let flag = self.isCancelledFlag
                    self.currentProcess = nil
                    return flag
                }()

                if wasCancelled {
                    try? FileManager.default.removeItem(at: tempURL)
                    continuation.resume(throwing: FFmpegError.cancelled)
                    return
                }

                guard process.terminationStatus == 0 else {
                    try? FileManager.default.removeItem(at: tempURL)
                    let errMsg = String(data: stderrData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "编码失败（退出码 \(process.terminationStatus)）"
                    continuation.resume(throwing: FFmpegError.failed(errMsg.isEmpty ? "编码失败（退出码 \(process.terminationStatus)）" : errMsg))
                    return
                }

                do {
                    if FileManager.default.fileExists(atPath: outputURL.path) {
                        try FileManager.default.removeItem(at: outputURL)
                    }
                    try FileManager.default.moveItem(at: tempURL, to: outputURL)
                    let attrs = try FileManager.default.attributesOfItem(atPath: outputURL.path)
                    let outSize = (attrs[.size] as? Int64) ?? 0
                    let elapsed = Date().timeIntervalSince(startTime)
                    continuation.resume(returning: CompressionResult(
                        outputURL: outputURL,
                        outputSize: outSize,
                        elapsedSeconds: elapsed
                    ))
                } catch {
                    try? FileManager.default.removeItem(at: tempURL)
                    continuation.resume(throwing: FFmpegError.failed("保存输出文件失败：\(error.localizedDescription)"))
                }
            }
        }
    }

    private func clearProcess() {
        lock.lock()
        currentProcess = nil
        lock.unlock()
    }
}
