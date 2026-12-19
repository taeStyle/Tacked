// 4단계: 핀(찍은 그림을 다른 창 위에 띄워 두기)과 텍스트 추출(OCR).
import AppKit
import Vision

// MARK: - 텍스트 추출

enum OCR {
    /// 그림 속 글자를 읽는다. 한국어와 영어를 함께 읽고, 줄마다 한 줄로 돌려준다.
    static func read(_ img: CGImage) async -> String {
        await withCheckedContinuation { (k: CheckedContinuation<String, Never>) in
            let req = VNRecognizeTextRequest { r, _ in
                let lines = (r.results as? [VNRecognizedTextObservation] ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                k.resume(returning: lines.joined(separator: "\n"))
            }
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            req.recognitionLanguages = ["ko-KR", "en-US"]
            DispatchQueue.global(qos: .userInitiated).async {
                do { try VNImageRequestHandler(cgImage: img).perform([req]) }
                catch { k.resume(returning: "") }
            }
        }
    }

    /// 읽은 글자를 클립보드에 넣고 사용자에게 보일 한 줄을 돌려준다.
    @MainActor
    static func copyText(of img: CGImage) async -> String {
        let text = await read(img)
        print("ocr \(text.count) chars"); fflush(stdout)
        guard !text.isEmpty else { return T("글자를 찾지 못했어요", "No text found") }
        if Output.testFolder == nil {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } else if let f = Output.testFolder {
            try? text.write(to: f.appendingPathComponent("ocr.txt"), atomically: true, encoding: .utf8)
        }
        return T("글자 \(text.count)자를 복사했어요", "Copied \(text.count) characters")
    }
}

// MARK: - 핀

/// 화면에 띄워 둔 그림 하나. 끌어서 옮기고, 스크롤이나 핀치로 크기를 바꾸고, 두 번 누르거나 Esc 로 닫는다.
final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
enum Pins {
    static var all: [PinPanel] = []

    /// rect 는 전역 좌표(왼쪽 위 기준, 포인트). 찍은 자리에 그대로 띄운다.
    static func pin(_ img: CGImage, scale: CGFloat, at rect: CGRect) {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let size = CGSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        let frame = CGRect(x: rect.minX, y: primary - rect.minY - size.height, width: size.width, height: size.height)
        let p = PinPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = PinView(frame: CGRect(origin: .zero, size: size), image: img, scale: scale)
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        p.makeKey()
        all.append(p)
        print("pinned \(Int(size.width))x\(Int(size.height))"); fflush(stdout)
    }

    static func close(_ p: PinPanel) {
        p.orderOut(nil)
        all.removeAll { $0 === p }
    }

    static func closeAll() { for p in all { p.orderOut(nil) }; all = [] }
}

final class PinView: NSView {
    let image: CGImage
    let scale: CGFloat
    private var zoom: CGFloat = 1
    private var natural: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }

    init(frame: CGRect, image: CGImage, scale: CGFloat) {
        self.image = image; self.scale = scale
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        toolTip = T("끌어서 옮기기 · 스크롤로 크기 · 두 번 누르거나 Esc 로 닫기 · 오른쪽 클릭: 메뉴",
                    "Drag to move · Scroll to resize · Double-click or Esc to close · Right-click: menu")
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func draw(_ dirty: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = zoom == 1 ? .none : .high
        ctx.draw(image, in: bounds)
        NSColor.white.withAlphaComponent(0.35).setStroke()
        let b = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)); b.lineWidth = 1; b.stroke()
    }

    private var panel: PinPanel? { window as? PinPanel }

    override func mouseDown(with e: NSEvent) {
        window?.makeKey()
        if e.clickCount == 2, let p = panel { Pins.close(p); return }
        super.mouseDown(with: e)
    }

    override func scrollWheel(with e: NSEvent) { setZoom(zoom * (1 + e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.04))) }
    override func magnify(with e: NSEvent) { setZoom(zoom * (1 + e.magnification)) }

    /// 크기를 바꿀 때 왼쪽 위 모서리는 그대로 둔다.
    private func setZoom(_ z: CGFloat) {
        guard let w = window else { return }
        zoom = min(max(z, 0.2), 4)
        let s = CGSize(width: (natural.width * zoom).rounded(), height: (natural.height * zoom).rounded())
        let top = w.frame.maxY
        w.setFrame(CGRect(x: w.frame.minX, y: top - s.height, width: s.width, height: s.height), display: true)
    }

    override func keyDown(with e: NSEvent) {
        let cmd = e.modifierFlags.contains(.command)
        switch (cmd, e.keyCode, e.charactersIgnoringModifiers?.lowercased() ?? "") {
        case (_, 53, _): closePin()
        case (true, _, "c"): copyImage()
        case (true, _, "s"): saveImage()
        case (false, _, "t"): extractText()
        case (false, _, "0"): setZoom(1)
        default: super.keyDown(with: e)
        }
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, e.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: e) }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "c": copyImage(); return true
        case "s": saveImage(); return true
        case "w": closePin(); return true
        default: return super.performKeyEquivalent(with: e)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        func add(_ t: String, _ s: Selector, _ k: String = "") {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.target = self; m.addItem(i)
        }
        add(T("복사", "Copy"), #selector(copyImage), "c")
        add(T("파일로 저장", "Save to a File"), #selector(saveImage), "s")
        add(T("텍스트 추출", "Extract Text"), #selector(extractText))
        m.addItem(.separator())
        let op = NSMenuItem(title: T("투명도", "Opacity"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for v in [100, 75, 50, 25] {
            let i = NSMenuItem(title: "\(v)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            i.target = self; i.tag = v
            i.state = Int(((window?.alphaValue ?? 1) * 100).rounded()) == v ? .on : .off
            sub.addItem(i)
        }
        op.submenu = sub
        m.addItem(op)
        add(T("원래 크기", "Actual Size"), #selector(actualSize), "0")
        m.addItem(.separator())
        add(T("닫기", "Close"), #selector(closePin), "w")
        if Pins.all.count > 1 { add(T("핀 모두 닫기", "Close All Pins"), #selector(closeAll)) }
        return m
    }

    @objc private func copyImage() { HUD.shared.show(Output.deliver(image, scale: scale, copy: true, save: false)) }
    @objc private func saveImage() { HUD.shared.show(Output.deliver(image, scale: scale, copy: false, save: true)) }
    @objc private func extractText() { Task { @MainActor in HUD.shared.show(await OCR.copyText(of: image)) } }
    @objc private func setOpacity(_ i: NSMenuItem) { window?.alphaValue = CGFloat(i.tag) / 100 }
    @objc private func actualSize() { setZoom(1) }
    @objc private func closePin() { if let p = panel { Pins.close(p) } }
    @objc private func closeAll() { Pins.closeAll() }
}
