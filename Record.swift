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
    override func draw(_ dirty: CGRect) {
        let red = NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)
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

@MainActor
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, SCStreamOutput {
    static var current: Recorder?
    /// 메뉴 막대 표시를 바꾸는 곳(AppDelegate 가 정한다). nil 이면 녹화가 끝난 것.
    static var onState: ((TimeInterval?) -> Void)?
    static var isBusy: Bool { current != nil }

    private let frame: RecordFrame
    private let rect: CGRect           // 전역 좌표(왼쪽 위 기준)
    private let displayID: CGDirectDisplayID
    private let scale: CGFloat
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var url: URL?
    private var started: Date?
    private var timer: Timer?
    private var counting = true
    private var finished: CheckedContinuation<Void, Never>?
    private let sink = DispatchQueue(label: "tacked.record.sink")

    private init(rect: CGRect, displayID: CGDirectDisplayID, scale: CGFloat) {
        self.rect = rect; self.displayID = displayID; self.scale = scale
        frame = RecordFrame(global: rect)
    }

    /// 테두리를 띄우고 3초 센 뒤 녹화를 시작한다.
    static func begin(rect: CGRect, displayID: CGDirectDisplayID, scale: CGFloat) {
        guard current == nil else { return }
        let r = Recorder(rect: rect, displayID: displayID, scale: scale)
        current = r
        r.frame.orderFrontRegardless()
        onState?(0)
        r.countdown(3)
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
            let oc = SCRecordingOutputConfiguration()
            oc.outputURL = file
            oc.outputFileType = .mp4
            oc.videoCodecType = .h264
            let out = SCRecordingOutput(configuration: oc, delegate: self)

            let s = SCStream(filter: filter, configuration: c, delegate: self)
            // 녹화 출력만 써도 되지만, 받을 곳이 없다는 경고가 쌓이지 않게 빈 출력을 붙여 둔다
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: sink)
            if c.capturesAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: sink) }
            if mic { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sink) }
            try s.addRecordingOutput(out)
            try await s.startCapture()
            stream = s; output = out; url = file
            started = Date()
            print("recording \(c.width)x\(c.height) audio=\(c.capturesAudio) mic=\(mic) → \(file.path)"); fflush(stdout)
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { if let t = self?.started { Recorder.onState?(Date().timeIntervalSince(t)) } }
            }
            Recorder.onState?(0)
        } catch {
            close()
            HUD.shared.show(T("녹화를 시작하지 못했어요: ", "Couldn't start recording: ") + error.localizedDescription, seconds: 3)
        }
    }

    enum Fail: Error { case noDisplay }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {}

    /// 녹화를 멈추고 파일을 마무리한다. 3초 세는 중이면 그냥 취소한다.
    func stop() {
        counting = false
        guard let s = stream else { close(); HUD.shared.show(T("녹화를 취소했어요", "Recording canceled")); return }
        let length = started.map { Date().timeIntervalSince($0) } ?? 0
        timer?.invalidate()
        HUD.shared.show(T("녹화를 저장하는 중…", "Saving the recording…"), seconds: 30)
        Task {
            try? await s.stopCapture()
            // 파일이 다 써질 때까지 기다린다(최대 5초)
            await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
                finished = k
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.resumeFinished() }
            }
            let file = url
            close()
            let ok = file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            print("recorded \(Int(length))s ok=\(ok)"); fflush(stdout)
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
        stream = nil; output = nil
        Recorder.current = nil
        Recorder.onState?(nil)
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
        Task { @MainActor in if Recorder.current === self, self.stream != nil { self.stop() } }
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
        start.toolTip = T("3초 뒤에 시작해요 (Enter)", "Starts in 3 seconds (Enter)")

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
