import AVFoundation
import AppKit
import SwiftUI

struct VideoEditorSheet: View {
    let item: VideoTaskItem
    let info: MediaInfo
    let settings: CompressionSettings
    let onSave: (VideoEdit) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var edit: VideoEdit
    @State private var selectedAspect: CropAspectPreset = .original
    @State private var freeCropEnabled: Bool = false

    @State private var player: AVPlayer?
    @State private var timeObserver: Any?
    @State private var isPlaying = false
    @State private var isMuted = false
    @State private var currentTime: Double = 0
    @State private var filmstrip: [NSImage] = []

    init(
        item: VideoTaskItem,
        info: MediaInfo,
        settings: CompressionSettings,
        onSave: @escaping (VideoEdit) -> Void
    ) {
        self.item = item
        self.info = info
        self.settings = settings
        self.onSave = onSave
        _edit = State(initialValue: item.edit)
        _freeCropEnabled = State(initialValue: item.edit.isCropped)
    }

    private var postRotationSize: (width: Int, height: Int) {
        if edit.rotation.swapsDimensions {
            return (info.displayHeight, info.displayWidth)
        }
        return (info.displayWidth, info.displayHeight)
    }

    private var trimRange: (start: Double, end: Double) {
        edit.effectiveTrimRange(duration: info.duration)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            VStack(spacing: 14) {
                previewStage
                transportAndTransformBar
                timelineSection
            }
            .padding(16)

            Divider()
            footerBar
        }
        .frame(width: 820, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: setupPlayerAndFilmstrip)
        .onDisappear(perform: teardownPlayer)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "scissors")
                .foregroundStyle(Color.accentColor)
                .font(.headline)
            VStack(alignment: .leading, spacing: 2) {
                Text("预览与裁剪")
                    .font(.headline)
                Text(item.fileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()

            let outDims = settings.effectiveDimensions(for: info, edit: edit)
            Text("导出尺寸 \(outDims.width)×\(outDims.height)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Preview Stage with Interactive Crop Overlay

    private var previewStage: some View {
        GeometryReader { geo in
            let videoW = max(1.0, Double(postRotationSize.width))
            let videoH = max(1.0, Double(postRotationSize.height))
            let aspect = videoW / videoH
            let availW = max(100, geo.size.width)
            let availH = max(100, geo.size.height)

            let fittedSize: CGSize = {
                if availW / availH > aspect {
                    return CGSize(width: availH * aspect, height: availH)
                } else {
                    return CGSize(width: availW, height: availW / aspect)
                }
            }()

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.black)

                ZStack {
                    if let player {
                        RotatedAVPlayerView(player: player, rotation: edit.rotation)
                            .frame(width: fittedSize.width, height: fittedSize.height)
                    } else {
                        ProgressView()
                    }

                    if freeCropEnabled || edit.isCropped {
                        CropOverlayView(
                            cropRect: $edit.cropRect,
                            lockedAspect: selectedAspect.ratio,
                            frameSize: fittedSize,
                            videoPixelSize: postRotationSize
                        )
                        .frame(width: fittedSize.width, height: fittedSize.height)
                    }
                }
                .frame(width: fittedSize.width, height: fittedSize.height)
                .clipped()
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
        .frame(height: 336)
    }

    // MARK: - Transport, Rotation & Crop Preset Bar

    private var transportAndTransformBar: some View {
        VStack(spacing: 10) {
            // Row 1: Play / Pause, Timecode, Mute, Rotation
            HStack(spacing: 12) {
                Button {
                    togglePlayback()
                } label: {
                    Label(isPlaying ? "暂停" : "播放", systemImage: isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 68)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.space, modifiers: [])

                Text("\(Formatters.timecode(currentTime, showTenths: true)) / \(Formatters.timecode(info.duration, showTenths: true))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)

                if info.hasAudio {
                    Button {
                        isMuted.toggle()
                        player?.isMuted = isMuted
                    } label: {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(isMuted ? "取消静音" : "静音预览")
                }

                Spacer()

                // Rotation controls
                HStack(spacing: 6) {
                    Text("旋转")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        applyRotation(edit.rotation == .none ? .ccw90 : VideoRotation(rawValue: (edit.rotation.rawValue + 270) % 360) ?? .none)
                    } label: {
                        Image(systemName: "rotate.left")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("逆时针旋转 90°")

                    Button {
                        applyRotation(edit.rotation.nextClockwise)
                    } label: {
                        Image(systemName: "rotate.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("顺时针旋转 90°")

                    if edit.rotation != .none {
                        Text(edit.rotation.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }
            }

            // Row 2: Spatial Crop Aspect Presets
            HStack(spacing: 8) {
                Text("画面裁切")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(CropAspectPreset.allCases) { preset in
                    let active = (!freeCropEnabled && preset == .original && !edit.isCropped)
                        || (selectedAspect == preset && (preset != .original || !freeCropEnabled))
                    Button(preset.title) {
                        selectedAspect = preset
                        if preset == .original {
                            freeCropEnabled = false
                            edit.cropRect = .full
                        } else {
                            freeCropEnabled = true
                            edit.cropRect = preset.centeredCropRect(
                                frameWidth: postRotationSize.width,
                                frameHeight: postRotationSize.height
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(active ? .accentColor : .secondary)
                    .controlSize(.small)
                }

                Button("自由裁切") {
                    selectedAspect = .original
                    freeCropEnabled = true
                    if edit.cropRect.isFullFrame {
                        edit.cropRect = CropRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
                    }
                }
                .buttonStyle(.bordered)
                .tint(freeCropEnabled && selectedAspect == .original ? .accentColor : .secondary)
                .controlSize(.small)

                Spacer()

                if edit.isCropped {
                    let px = edit.cropRect.pixelRect(frameWidth: postRotationSize.width, frameHeight: postRotationSize.height)
                    Text("\(px.width)×\(px.height)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.purple)
                }
            }
        }
    }

    // MARK: - Timeline Trim Section

    private var timelineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("时间裁剪")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text("入点 \(Formatters.timecode(trimRange.start, showTenths: true))")
                    .font(.caption.monospacedDigit())
                Text("·")
                    .foregroundStyle(.secondary)
                Text("出点 \(Formatters.timecode(trimRange.end, showTenths: true))")
                    .font(.caption.monospacedDigit())
                Text("·")
                    .foregroundStyle(.secondary)
                Text("保留 \(Formatters.timecode(max(0, trimRange.end - trimRange.start), showTenths: true))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(edit.isTrimmed(duration: info.duration) ? Color.accentColor : .primary)

                Spacer()

                Button("设为入点") {
                    let newStart = min(currentTime, trimRange.end - 0.5)
                    edit.trimStart = max(0, newStart)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("设为出点") {
                    let newEnd = max(currentTime, trimRange.start + 0.5)
                    edit.trimEnd = min(info.duration, newEnd)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if edit.isTrimmed(duration: info.duration) {
                    Button("重置时间") {
                        edit.trimStart = 0
                        edit.trimEnd = nil
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            TimelineTrimBar(
                duration: max(0.1, info.duration),
                trimStart: Binding(
                    get: { trimRange.start },
                    set: { newStart in
                        edit.trimStart = max(0, min(newStart, trimRange.end - 0.5))
                        seek(to: edit.trimStart)
                    }
                ),
                trimEnd: Binding(
                    get: { trimRange.end },
                    set: { newEnd in
                        let clamped = min(info.duration, max(newEnd, trimRange.start + 0.5))
                        edit.trimEnd = abs(clamped - info.duration) < 0.05 ? nil : clamped
                        seek(to: clamped)
                    }
                ),
                currentTime: $currentTime,
                filmstrip: filmstrip,
                onScrub: { target in
                    seek(to: target)
                }
            )
            .frame(height: 54)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 12) {
            let estBytes = settings.estimatedOutputBytes(for: info, edit: edit)
            Text("预估导出大小：\(Formatters.bytes(estBytes))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer()

            if edit.hasAnyEdit(duration: info.duration) {
                Button("全部重置") {
                    edit = VideoEdit()
                    selectedAspect = .original
                    freeCropEnabled = false
                }
                .buttonStyle(.bordered)
            }

            Button("取消") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button("保存裁剪设置") {
                onSave(edit)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Player & Filmstrip Lifecycle

    private func setupPlayerAndFilmstrip() {
        let avPlayer = AVPlayer(url: item.sourceURL)
        avPlayer.actionAtItemEnd = .pause
        self.player = avPlayer

        let start = edit.effectiveTrimRange(duration: info.duration).start
        currentTime = start
        if start > 0 {
            avPlayer.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }

        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let sec = time.seconds
            guard sec.isFinite else { return }
            currentTime = sec
            let range = edit.effectiveTrimRange(duration: info.duration)
            if isPlaying && sec >= range.end - 0.03 {
                avPlayer.pause()
                isPlaying = false
                avPlayer.seek(to: CMTime(seconds: range.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                currentTime = range.start
            }
        }

        // Generate filmstrip frames asynchronously
        let sourceURL = item.sourceURL
        let duration = max(0.1, info.duration)
        Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: sourceURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 180, height: 120)
            let count = 10
            var images: [NSImage] = []
            for i in 0..<count {
                let fraction = (Double(i) + 0.5) / Double(count)
                let t = CMTime(seconds: duration * fraction, preferredTimescale: 600)
                if let cg = try? gen.copyCGImage(at: t, actualTime: nil) {
                    images.append(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
                }
            }
            let finalImages = images
            await MainActor.run {
                self.filmstrip = finalImages
            }
        }
    }

    private func teardownPlayer() {
        if let observer = timeObserver, let player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
    }

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            let range = trimRange
            if currentTime < range.start || currentTime >= range.end - 0.1 {
                seek(to: range.start)
            }
            player.play()
            isPlaying = true
        }
    }

    private func seek(to seconds: Double) {
        let clamped = max(0, min(info.duration, seconds))
        currentTime = clamped
        player?.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    private func applyRotation(_ newRotation: VideoRotation) {
        edit.rotation = newRotation
        if selectedAspect != .original {
            edit.cropRect = selectedAspect.centeredCropRect(
                frameWidth: postRotationSize.width,
                frameHeight: postRotationSize.height
            )
        } else if edit.isCropped {
            edit.cropRect = .full
            freeCropEnabled = false
        }
    }
}

// MARK: - Rotated AVPlayer NSViewRepresentable

private struct RotatedAVPlayerView: NSViewRepresentable {
    let player: AVPlayer
    let rotation: VideoRotation

    func makeNSView(context: Context) -> PlayerContainerNSView {
        let view = PlayerContainerNSView()
        view.playerLayer.player = player
        view.rotation = rotation
        return view
    }

    func updateNSView(_ nsView: PlayerContainerNSView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
        if nsView.rotation != rotation {
            nsView.rotation = rotation
        }
    }
}

private final class PlayerContainerNSView: NSView {
    let playerLayer = AVPlayerLayer()
    var rotation: VideoRotation = .none {
        didSet { layoutPlayerLayer() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layoutPlayerLayer()
    }

    private func layoutPlayerLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        if rotation.swapsDimensions {
            playerLayer.bounds = CGRect(x: 0, y: 0, width: bounds.height, height: bounds.width)
        } else {
            playerLayer.bounds = bounds
        }
        // In macOS standard coordinates (+Y up), negative angle rotates clockwise
        let radians = -CGFloat(rotation.rawValue) * .pi / 180.0
        playerLayer.setAffineTransform(CGAffineTransform(rotationAngle: radians))
        CATransaction.commit()
    }
}

// MARK: - Interactive Crop Overlay

private struct CropOverlayView: View {
    @Binding var cropRect: CropRect
    let lockedAspect: Double?
    let frameSize: CGSize
    let videoPixelSize: (width: Int, height: Int)

    @State private var dragStartRect: CropRect?

    private enum Handle {
        case topLeft, topRight, bottomLeft, bottomRight, move
    }

    var body: some View {
        let rect = CGRect(
            x: cropRect.x * frameSize.width,
            y: cropRect.y * frameSize.height,
            width: cropRect.width * frameSize.width,
            height: cropRect.height * frameSize.height
        )

        ZStack(alignment: .topLeading) {
            // Dimmed outer mask
            Path { path in
                path.addRect(CGRect(origin: .zero, size: frameSize))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // Active crop border + rule-of-thirds grid + drag-to-move hit area
            ZStack {
                Rectangle()
                    .fill(Color.white.opacity(0.001))

                // Rule of thirds lines
                Path { p in
                    let thirdW = rect.width / 3
                    let thirdH = rect.height / 3
                    p.move(to: CGPoint(x: thirdW, y: 0))
                    p.addLine(to: CGPoint(x: thirdW, y: rect.height))
                    p.move(to: CGPoint(x: thirdW * 2, y: 0))
                    p.addLine(to: CGPoint(x: thirdW * 2, y: rect.height))
                    p.move(to: CGPoint(x: 0, y: thirdH))
                    p.addLine(to: CGPoint(x: rect.width, y: thirdH))
                    p.move(to: CGPoint(x: 0, y: thirdH * 2))
                    p.addLine(to: CGPoint(x: rect.width, y: thirdH * 2))
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 0.75)

                Rectangle()
                    .strokeBorder(Color.white, lineWidth: 1.8)
            }
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .gesture(dragGesture(for: .move))

            // 4 corner handles
            cornerHandle(at: CGPoint(x: rect.minX, y: rect.minY), handle: .topLeft)
            cornerHandle(at: CGPoint(x: rect.maxX, y: rect.minY), handle: .topRight)
            cornerHandle(at: CGPoint(x: rect.minX, y: rect.maxY), handle: .bottomLeft)
            cornerHandle(at: CGPoint(x: rect.maxX, y: rect.maxY), handle: .bottomRight)
        }
    }

    private func cornerHandle(at point: CGPoint, handle: Handle) -> some View {
        Circle()
            .fill(Color.white)
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            .padding(6)
            .contentShape(Rectangle())
            .position(point)
            .gesture(dragGesture(for: handle))
    }

    private func dragGesture(for handle: Handle) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragStartRect == nil {
                    dragStartRect = cropRect
                }
                guard let start = dragStartRect, frameSize.width > 0, frameSize.height > 0 else { return }
                let dx = value.translation.width / frameSize.width
                let dy = value.translation.height / frameSize.height
                let minNorm = 0.12

                var next = start
                switch handle {
                case .move:
                    next.x = min(1.0 - start.width, max(0.0, start.x + dx))
                    next.y = min(1.0 - start.height, max(0.0, start.y + dy))

                case .bottomRight:
                    next.width = min(1.0 - start.x, max(minNorm, start.width + dx))
                    if let ratio = lockedAspect {
                        next = enforceAspect(rect: next, anchorRight: false, anchorBottom: false, targetRatio: ratio)
                    } else {
                        next.height = min(1.0 - start.y, max(minNorm, start.height + dy))
                    }

                case .topLeft:
                    let maxX = start.x + start.width - minNorm
                    let newX = min(maxX, max(0.0, start.x + dx))
                    next.width = (start.x + start.width) - newX
                    next.x = newX
                    if let ratio = lockedAspect {
                        next = enforceAspect(rect: next, anchorRight: true, anchorBottom: true, targetRatio: ratio)
                    } else {
                        let maxY = start.y + start.height - minNorm
                        let newY = min(maxY, max(0.0, start.y + dy))
                        next.height = (start.y + start.height) - newY
                        next.y = newY
                    }

                case .topRight:
                    next.width = min(1.0 - start.x, max(minNorm, start.width + dx))
                    if let ratio = lockedAspect {
                        next = enforceAspect(rect: next, anchorRight: false, anchorBottom: true, targetRatio: ratio)
                    } else {
                        let maxY = start.y + start.height - minNorm
                        let newY = min(maxY, max(0.0, start.y + dy))
                        next.height = (start.y + start.height) - newY
                        next.y = newY
                    }

                case .bottomLeft:
                    let maxX = start.x + start.width - minNorm
                    let newX = min(maxX, max(0.0, start.x + dx))
                    next.width = (start.x + start.width) - newX
                    next.x = newX
                    if let ratio = lockedAspect {
                        next = enforceAspect(rect: next, anchorRight: true, anchorBottom: false, targetRatio: ratio)
                    } else {
                        next.height = min(1.0 - start.y, max(minNorm, start.height + dy))
                    }
                }

                cropRect = next.clamped(minSize: minNorm)
            }
            .onEnded { _ in
                dragStartRect = nil
            }
    }

    private func enforceAspect(
        rect: CropRect,
        anchorRight: Bool,
        anchorBottom: Bool,
        targetRatio: Double
    ) -> CropRect {
        let frameAspect = Double(max(1, videoPixelSize.width)) / Double(max(1, videoPixelSize.height))
        var r = rect
        // (r.width * frameW) / (r.height * frameH) = targetRatio => r.height = r.width * frameAspect / targetRatio
        var desiredH = r.width * frameAspect / targetRatio
        let maxAvailH = anchorBottom ? (r.y + r.height) : (1.0 - r.y)
        if desiredH > maxAvailH {
            desiredH = maxAvailH
            let desiredW = desiredH * targetRatio / frameAspect
            if anchorRight {
                let right = r.x + r.width
                r.width = desiredW
                r.x = right - desiredW
            } else {
                r.width = desiredW
            }
        }
        if anchorBottom {
            let bottom = r.y + r.height
            r.height = desiredH
            r.y = bottom - desiredH
        } else {
            r.height = desiredH
        }
        return r
    }
}

// MARK: - Filmstrip Timeline Trim Bar

private struct TimelineTrimBar: View {
    let duration: Double
    @Binding var trimStart: Double
    @Binding var trimEnd: Double
    @Binding var currentTime: Double
    let filmstrip: [NSImage]
    let onScrub: (Double) -> Void

    private let handleWidth: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let trackWidth = max(1, geo.size.width - handleWidth * 2)
            let startX = CGFloat(trimStart / duration) * trackWidth
            let endX = CGFloat(trimEnd / duration) * trackWidth
            let playheadX = handleWidth + CGFloat(min(1, max(0, currentTime / duration))) * trackWidth

            ZStack(alignment: .leading) {
                // Filmstrip background
                HStack(spacing: 0) {
                    if filmstrip.isEmpty {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.16))
                    } else {
                        ForEach(Array(filmstrip.enumerated()), id: \.offset) { _, img in
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width / CGFloat(filmstrip.count), height: geo.size.height)
                                .clipped()
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))

                // Dimmed excluded regions
                Rectangle()
                    .fill(Color.black.opacity(0.62))
                    .frame(width: max(0, startX + handleWidth))

                Rectangle()
                    .fill(Color.black.opacity(0.62))
                    .frame(width: max(0, geo.size.width - (endX + handleWidth)))
                    .offset(x: endX + handleWidth)

                // Top & bottom active trim frame bars
                VStack(spacing: 0) {
                    Rectangle().fill(Color.accentColor).frame(height: 3)
                    Spacer()
                    Rectangle().fill(Color.accentColor).frame(height: 3)
                }
                .frame(width: max(0, endX - startX + handleWidth * 2))
                .offset(x: startX)
                .allowsHitTesting(false)

                // Scrub hit area across track
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let rel = Double((val.location.x - handleWidth) / trackWidth)
                                let sec = max(0, min(duration, rel * duration))
                                onScrub(sec)
                            }
                    )

                // Playhead indicator
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2.5, height: geo.size.height + 4)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .offset(x: playheadX - 1.25)
                    .allowsHitTesting(false)

                // Left trim handle
                trimHandle(isLeft: true)
                    .frame(width: handleWidth, height: geo.size.height)
                    .offset(x: startX)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let rel = Double((val.location.x - handleWidth / 2) / trackWidth)
                                trimStart = max(0, min(duration, rel * duration))
                            }
                    )

                // Right trim handle
                trimHandle(isLeft: false)
                    .frame(width: handleWidth, height: geo.size.height)
                    .offset(x: endX + handleWidth)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let rel = Double((val.location.x - handleWidth * 1.5) / trackWidth)
                                trimEnd = max(0, min(duration, rel * duration))
                            }
                    )
            }
        }
    }

    private func trimHandle(isLeft: Bool) -> some View {
        ZStack {
            UnevenRoundedRectangle(
                topLeadingRadius: isLeft ? 6 : 0,
                bottomLeadingRadius: isLeft ? 6 : 0,
                bottomTrailingRadius: isLeft ? 0 : 6,
                topTrailingRadius: isLeft ? 0 : 6
            )
            .fill(Color.accentColor)

            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.white)
                .frame(width: 3, height: 18)
        }
    }
}
