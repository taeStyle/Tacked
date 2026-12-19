// 5단계: 화면 녹화. 영역이나 화면 전체를 시스템 소리·마이크와 함께 MP4 로 저장한다.
// macOS 15 의 ScreenCaptureKit 녹화 출력(SCRecordingOutput)을 써서 소리와 화면을 macOS 가 한 파일로 맞춰 준다.
import AppKit
import AVFoundation
import ScreenCaptureKit

@MainActor
enum RecordSettings {
    static var systemAudio: Bool {
        get { UserDefaults.standard.object(forKey: "rec.system") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "rec.system") }
    }
    static var microphone: Bool {
        get { UserDefaults.standard.object(forKey: "rec.mic") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "rec.mic") }
    }
    static var showClicks: Bool {
        get { UserDefaults.standard.object(forKey: "rec.clicks") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "rec.clicks") }
    }
    static var revealWhenDone: Bool {
        get { UserDefaults.standard.object(forKey: "rec.reveal") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "rec.reveal") }
    }
    static var fps: Int {
        get { UserDefaults.standard.object(forKey: "rec.fps") as? Int ?? 30 }
        set { UserDefaults.standard.set(newValue, forKey: "rec.fps") }
    }
}

/// 녹화하는 영역 둘레에 그리는 빨간 테두리. 마우스는 그대로 통과하고, 녹화에는 찍히지 않는다(우리 앱은 빼고 찍으니까).
final class RecordFrame: NSPanel {
    let view = RecordFrameView()
    init(global r: CGRect) {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let pad: CGFloat = 4
        let f = CGRect(x: r.minX - pad, y: primary - r.maxY - pad, width: r.width + pad * 2, height: r.height + pad * 2)
        super.init(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = view
        setFrame(f, display: true)
    }
}

final class RecordFrameView: NSView {
    var count: Int? { didSet { needsDisplay = true } }
    var paused = false { didSet { needsDisplay = true } }
    override func draw(_ dirty: CGRect) {
        let red = paused ? NSColor.systemYellow : NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)
        red.setStroke()
        let p = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2))
        p.lineWidth = 2
        p.setLineDash([8, 5], count: 2, phase: 0)
        p.stroke()
        if let n = count {
            let d: CGFloat = 120
            let c = CGRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
            NSColor.black.withAlphaComponent(0.6).setFill()
            NSBezierPath(ovalIn: c).fill()
            let t = NSAttributedString(string: "\(n)", attributes: [.font: NSFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: NSColor.white])
            let s = t.size()
            t.draw(at: CGPoint(x: c.midX - s.width / 2, y: c.midY - s.height / 2))
        }
    }
}

/// 녹화 영역 바로 밖에 뜨는 작은 조작판: [일시정지/이어서] [정지] 경과 시간.
/// 메뉴 막대 아이콘이 메뉴 막대 관리 앱에 숨겨져 있어도 여기서 멈출 수 있다. 녹화에는 찍히지 않는다.
final class RecordControls: NSPanel {
    let pause: NSButton
    private let stop: NSButton
    private let time = NSTextField(labelWithString: "0:00")

    init(near r: CGRect, target: AnyObject, pauseAction: Selector, stopAction: Selector) {
        pause = NSButton(image: NSImage(), target: target, action: pauseAction)
        stop = NSButton(image: NSImage(systemSymbolName: "stop.fill", accessibilityDescription: nil)!, target: target, action: stopAction)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let bg = NSVisualEffectView()
        bg.material = .hudWindow; bg.blendingMode = .behindWindow; bg.state = .active
        bg.appearance = NSAppearance(named: .darkAqua)
        bg.wantsLayer = true; bg.layer?.cornerRadius = 10; bg.layer?.masksToBounds = true
        for b in [pause, stop] {
            b.isBordered = false
            b.contentTintColor = .white
            b.widthAnchor.constraint(equalToConstant: 28).isActive = true
            b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
        stop.contentTintColor = NSColor(srgbRed: 1, green: 0.3, blue: 0.27, alpha: 1)
        stop.toolTip = T("녹화 멈추기 (⌥W)", "Stop recording (⌥W)")
        time.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        time.textColor = .white
        let sv = NSStackView(views: [pause, stop, time])
        sv.spacing = 4
        sv.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 12)
        sv.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(sv)
        NSLayoutConstraint.activate([
            sv.leadingAnchor.constraint(equalTo: bg.leadingAnchor), sv.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            sv.topAnchor.constraint(equalTo: bg.topAnchor), sv.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
        ])
        contentView = bg
        update(0, paused: false)
        let size = CGSize(width: max(sv.fittingSize.width, 130), height: sv.fittingSize.height)

        // 자리: 영역 아래 가운데. 화면 밖이면 위, 그것도 안 되면 영역 안쪽 아래(녹화에는 안 찍힌다)
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: r.midX, y: primary - r.midY)) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        var o = CGPoint(x: r.midX - size.width / 2, y: primary - r.maxY - 12 - size.height)
        if o.y < vf.minY + 4 { o.y = primary - r.minY + 12 }
        if o.y + size.height > vf.maxY - 4 { o.y = primary - r.maxY + 16 }
        o.x = min(max(o.x, vf.minX + 4), vf.maxX - size.width - 4)
        setFrame(CGRect(origin: o, size: size), display: true)
    }

    func update(_ t: TimeInterval, paused: Bool) {
        let name = paused ? "play.fill" : "pause.fill"
        pause.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        pause.toolTip = paused ? T("이어서 녹화", "Resume") : T("일시정지", "Pause")
        time.stringValue = Recorder.clock(t) + (paused ? T(" 일시정지", " paused") : "")
        time.textColor = paused ? .systemYellow : .white
    }
}

@MainActor
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, SCStreamOutput {
    static var current: Recorder?
    /// 메뉴 막대 표시를 바꾸는 곳(AppDelegate 가 정한다). nil 이면 녹화가 끝난 것.
    /// (경과 시간, 일시정지 중인지). 경과 시간이 nil 이면 녹화가 끝난 것.
    static var onState: ((TimeInterval?, Bool) -> Void)?
    static var isBusy: Bool { current != nil }

    private let frame: RecordFrame
    private var controls: RecordControls?
    private let rect: CGRect           // 전역 좌표(왼쪽 위 기준)
    private let displayID: CGDirectDisplayID
    private let scale: CGFloat
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var url: URL?                 // 마지막에 저장할 파일
    private var parts: [URL] = []         // 일시정지할 때마다 끊긴 조각 파일들
    private var partDir: URL?
    private var segStart: Date?           // 지금 조각을 시작한 때(일시정지 중이면 nil)
    private var recorded: TimeInterval = 0 // 앞 조각들의 길이 합
    private(set) var paused = false
    private var started = false           // 첫 조각이 시작됐는지
    private var filter: SCContentFilter?
    private var config: SCStreamConfiguration?
    private var elapsed: TimeInterval { recorded + (segStart.map { Date().timeIntervalSince($0) } ?? 0) }
    private var timer: Timer?
    private var counting = true
    private var finished: CheckedContinuation<Void, Never>?
    private let sink = DispatchQueue(label: "tacked.record.sink")

    private init(rect: CGRect, displayID: CGDirectDisplayID, scale: CGFloat) {
        self.rect = rect; self.displayID = displayID; self.scale = scale
        frame = RecordFrame(global: rect)
    }

    /// 테두리를 띄우고 바로 녹화를 시작한다.
    static func begin(rect: CGRect, displayID: CGDirectDisplayID, scale: CGFloat) {
        guard current == nil else { return }
        let r = Recorder(rect: rect, displayID: displayID, scale: scale)
        current = r
        r.frame.orderFrontRegardless()
        onState?(0, false)
        r.countdown(0)
    }

    private func countdown(_ n: Int) {
        guard counting else { return }
        if n == 0 {
            frame.view.count = nil
            Task { await start() }
            return
        }
        frame.view.count = n
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.countdown(n - 1) }
    }

    private func start() async {
        do {
            if RecordSettings.microphone, AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
                let ok = await AVCaptureDevice.requestAccess(for: .audio)
                if !ok { HUD.shared.show(T("마이크 허용이 없어서 마이크 없이 녹화해요", "No microphone access, recording without it"), seconds: 2.5) }
            }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let d = content.displays.first(where: { $0.displayID == displayID }) else { throw Fail.noDisplay }
            let mine = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: d, excludingApplications: mine, exceptingWindows: [])

            let bounds = CGDisplayBounds(displayID)
            let local = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY).intersection(CGRect(origin: .zero, size: bounds.size))
            let c = SCStreamConfiguration()
            c.sourceRect = local
            // H.264 는 가로세로가 짝수여야 한다
            c.width = Int((local.width * scale).rounded()) & ~1
            c.height = Int((local.height * scale).rounded()) & ~1
            c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(RecordSettings.fps))
            c.showsCursor = true
            c.showMouseClicks = RecordSettings.showClicks
            c.capturesAudio = RecordSettings.systemAudio
            c.excludesCurrentProcessAudio = true
            c.sampleRate = 48000
            c.channelCount = 2
            let mic = RecordSettings.microphone && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            c.captureMicrophone = mic
            if mic { c.microphoneCaptureDeviceID = AVCaptureDevice.default(for: .audio)?.uniqueID }

            let file = Output.folder.appendingPathComponent(Output.fileName(.png).replacingOccurrences(of: ".png", with: ".mp4"))
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tacked-rec-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            partDir = dir
            self.filter = filter; config = c; url = file
            try await startPart()
            started = true
            print("recording \(c.width)x\(c.height) audio=\(c.capturesAudio) mic=\(mic) → \(file.path)"); fflush(stdout)
            let ctl = RecordControls(near: rect, target: self, pauseAction: #selector(pauseTapped), stopAction: #selector(stopTapped))
            ctl.orderFrontRegardless()
            controls = ctl
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let r = self, r.started { Recorder.onState?(r.elapsed, r.paused); r.controls?.update(r.elapsed, paused: r.paused) }
                }
            }
            Recorder.onState?(0, false)
        } catch {
            close()
            HUD.shared.show(T("녹화를 시작하지 못했어요: ", "Couldn't start recording: ") + error.localizedDescription, seconds: 3)
        }
    }

    enum Fail: Error { case noDisplay }

    @objc private func pauseTapped() { print("pauseTapped"); togglePause() }
    func demoClickPause() { controls?.pause.performClick(nil) }
    @objc private func stopTapped() { print("stopTapped"); stop() }

    /// 새 조각 파일에 쓰는 녹화 출력을 만든다.
    private func newPart() -> SCRecordingOutput {
        let u = (partDir ?? FileManager.default.temporaryDirectory).appendingPathComponent("part-\(parts.count).mp4")
        parts.append(u)
        let oc = SCRecordingOutputConfiguration()
        oc.outputURL = u
        oc.outputFileType = .mp4
        oc.videoCodecType = .h264
        return SCRecordingOutput(configuration: oc, delegate: self)
    }

    /// 새 조각: 스트림을 새로 만들어 새 파일에 녹화를 시작한다.
    private func startPart() async throws {
        guard let filter, let c = config else { throw Fail.noDisplay }
        let out = newPart()
        let s = SCStream(filter: filter, configuration: c, delegate: self)
        // 녹화 출력만 써도 되지만, 받을 곳이 없다는 경고가 쌓이지 않게 빈 출력을 붙여 둔다
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: sink)
        if c.capturesAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: sink) }
        if c.captureMicrophone { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sink) }
        try s.addRecordingOutput(out)
        try await s.startCapture()
        stream = s; output = out
        segStart = Date()
    }

    private var toggling = false

    /// 일시정지: 스트림을 멈춰 지금 조각 파일을 닫는다. 다시 누르면 새 조각으로 이어서 녹화한다.
    func togglePause() {
        print("togglePause paused=\(paused) started=\(started) toggling=\(toggling)"); fflush(stdout)
        guard started, !toggling else { return }
        toggling = true
        if paused {
            Task {
                defer { toggling = false }
                do { try await startPart() } catch {
                    HUD.shared.show(T("다시 시작하지 못했어요: ", "Couldn't resume: ") + error.localizedDescription, seconds: 3); return
                }
                paused = false
                frame.view.paused = false
                HUD.shared.show(T("이어서 녹화해요", "Recording resumed"))
                refresh()
            }
        } else {
            recorded = elapsed; segStart = nil; paused = true
            frame.view.paused = true
            let s = stream
            stream = nil; output = nil
            refresh()
            HUD.shared.show(T("일시정지했어요 · ▶ 를 누르면 이어서 녹화해요", "Paused · press ▶ to resume"), seconds: 2)
            Task {
                defer { toggling = false }
                try? await s?.stopCapture()
            }
        }
    }

    private func refresh() {
        Recorder.onState?(elapsed, paused)
        controls?.update(elapsed, paused: paused)
    }

    /// 조각들을 한 파일로 잇는다. 조각이 하나면 옮기기만 한다.
    private static func join(_ parts: [URL], to out: URL) async throws {
        let ok = parts.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !ok.isEmpty else { throw Fail.noDisplay }
        if ok.count == 1 { try FileManager.default.moveItem(at: ok[0], to: out); return }
        let comp = AVMutableComposition()
        var at = CMTime.zero
        for u in ok {
            let a = AVURLAsset(url: u)
            let d = try await a.load(.duration)
            guard d > .zero else { continue }
            try await comp.insertTimeRange(CMTimeRange(start: .zero, duration: d), of: a, at: at)
            at = at + d
        }
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { throw Fail.noDisplay }
        try await ex.export(to: out, as: .mp4)
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {}

    /// 녹화를 멈추고 파일을 마무리한다. 3초 세는 중이면 그냥 취소한다.
    func stop() {
        print("stop called"); fflush(stdout)
        counting = false
        guard started else { close(); HUD.shared.show(T("녹화를 취소했어요", "Recording canceled")); return }
        let s = stream
        let length = elapsed
        let wasPaused = paused || s == nil
        timer?.invalidate()
        HUD.shared.show(T("녹화를 저장하는 중…", "Saving the recording…"), seconds: 30)
        Task {
            try? await s?.stopCapture()
            // 일시정지 직후라면 앞 조각이 닫힐 틈을 조금 준다
            if wasPaused { try? await Task.sleep(nanoseconds: 500_000_000) }
            // 파일이 다 써질 때까지 기다린다(최대 5초). 일시정지 중이면 조각은 이미 닫혀 있다
            if !wasPaused {
                await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
                    finished = k
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.resumeFinished() }
                }
            }
            let file = url
            let pieces = parts, dir = partDir
            close()
            var ok = false
            if let f = file {
                do { try await Recorder.join(pieces, to: f); ok = true }
                catch { print("join failed: \(error)"); fflush(stdout) }
            }
            if let dir { try? FileManager.default.removeItem(at: dir) }
            print("recorded \(Int(length))s parts=\(pieces.count) ok=\(ok)"); fflush(stdout)
            if ok, let f = file {
                HUD.shared.show(T("녹화를 저장했어요 · ", "Recording saved · ") + Recorder.clock(length))
                if RecordSettings.revealWhenDone && Output.testFolder == nil { NSWorkspace.shared.activateFileViewerSelecting([f]) }
            } else {
                HUD.shared.show(T("녹화를 저장하지 못했어요", "Couldn't save the recording"), seconds: 3)
            }
        }
    }

    private func resumeFinished() { finished?.resume(); finished = nil }

    private func close() {
        timer?.invalidate()
        frame.orderOut(nil)
        controls?.orderOut(nil); controls = nil
        stream = nil; output = nil
        Recorder.current = nil
        Recorder.onState?(nil, false)
    }

    nonisolated func recordingOutputDidFinishRecording(_ o: SCRecordingOutput) {
        Task { @MainActor in self.resumeFinished() }
    }

    nonisolated func recordingOutput(_ o: SCRecordingOutput, didFailWithError error: Error) {
        print("recording failed: \(error)"); fflush(stdout)
        Task { @MainActor in self.resumeFinished() }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("stream stopped: \(error)"); fflush(stdout)
        // 일시정지로 일부러 멈춘 스트림이면 무시한다. 지금 녹화 중인 스트림이 멈췄을 때만 끝낸다
        let id = ObjectIdentifier(stream)
        Task { @MainActor in
            if Recorder.current === self, let cur = self.stream, ObjectIdentifier(cur) == id { self.stop() }
        }
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - 녹화 전 패널

/// 영역을 고른 뒤 뜨는 작은 막대: 시스템 소리, 마이크 켜고 끄기, 녹화 시작.
final class RecordBar: NSVisualEffectView {
    private var system: NSButton!
    private var mic: NSButton!
    private let onStart: () -> Void
    private let onClose: () -> Void

    init(onStart: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onStart = onStart; self.onClose = onClose
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true

        system = toggle(T("시스템 소리", "System audio"), "speaker.wave.2.fill", #selector(toggleSystem))
        mic = toggle(T("마이크", "Microphone"), "mic.fill", #selector(toggleMic))
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)!, target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.contentTintColor = .white
        close.toolTip = T("닫기 (Esc)", "Close (Esc)")
        let start = NSButton(title: T("● 녹화 시작", "● Record"), target: self, action: #selector(startTapped))
        start.bezelStyle = .rounded
        start.bezelColor = NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)
        start.keyEquivalent = "\r"
        start.toolTip = T("바로 시작해요 (Enter)", "Starts right away (Enter)")

        let stack = NSStackView(views: [system, mic, close, start])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setFrameSize(stack.fittingSize)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func toggle(_ title: String, _ symbol: String, _ sel: Selector) -> NSButton {
        let b = NSButton(title: title, image: NSImage(systemSymbolName: symbol, accessibilityDescription: title)!, target: self, action: sel)
        b.imagePosition = .imageLeading
        b.isBordered = false
        b.font = .systemFont(ofSize: 12, weight: .medium)
        return b
    }

    private func refresh() {
        for (b, on) in [(system!, RecordSettings.systemAudio), (mic!, RecordSettings.microphone)] {
            b.contentTintColor = on ? .white : NSColor.white.withAlphaComponent(0.35)
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                .foregroundColor: on ? NSColor.white : NSColor.white.withAlphaComponent(0.35),
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .strikethroughStyle: on ? 0 : NSUnderlineStyle.single.rawValue])
            b.toolTip = (on ? T("켜짐 · 누르면 꺼요", "On · click to turn off") : T("꺼짐 · 누르면 켜요", "Off · click to turn on"))
        }
    }

    @objc private func toggleSystem() { RecordSettings.systemAudio.toggle(); refresh() }
    @objc private func toggleMic() { RecordSettings.microphone.toggle(); refresh() }
    @objc private func startTapped() { onStart() }
    @objc private func closeTapped() { onClose() }
}
