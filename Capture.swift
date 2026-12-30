// 2단계: 캡처 엔진. 화면마다 먼저 한 장 찍어 얼려 두고, 그 그림 위에서 영역이나 창을 고른다.
// 영역은 얼린 그림을 잘라서 만들기 때문에 고른 자리와 결과가 픽셀 단위로 같다.
// 창은 ScreenCaptureKit 으로 그 창만 따로 찍어서, 다른 창에 가려진 부분도 나온다.
import AppKit
import ScreenCaptureKit

/// 좌표는 모두 왼쪽 위가 (0,0)인 전역 좌표(포인트)를 쓴다. CGDisplayBounds, CGWindowList 와 같다.
struct Frozen {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let bounds: CGRect       // 이 화면의 전역 좌표(왼쪽 위 기준, 포인트)
    let image: CGImage?      // 이 화면 전체를 픽셀로 찍은 그림. 화면을 멈추지 않고 고를 때는 nil
    let scale: CGFloat

    init(screen: NSScreen, displayID: CGDirectDisplayID, bounds: CGRect, image: CGImage?) {
        self.screen = screen; self.displayID = displayID; self.bounds = bounds; self.image = image
        scale = image.map { CGFloat($0.width) / bounds.width } ?? screen.backingScaleFactor
    }

    /// 화면 안의 사각형(전역 좌표)을 얼린 그림에서 잘라 낸다.
    func crop(_ rect: CGRect) -> CGImage? {
        guard let image else { return nil }
        let r = rect.intersection(bounds)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        let px = CGRect(x: (r.minX - bounds.minX) * scale, y: (r.minY - bounds.minY) * scale,
                        width: r.width * scale, height: r.height * scale).integral
        return image.cropping(to: px)
    }
}

/// 마우스 아래에서 고를 수 있는 창.
struct PickWindow {
    let id: CGWindowID
    let frame: CGRect   // 전역 좌표(왼쪽 위 기준)
}

@MainActor
enum Capture {
    /// 마지막으로 고른 영역(전역 좌표). ⌥A 뒤 D 로 다시 찍는다.
    static var lastRect: CGRect? {
        get { UserDefaults.standard.string(forKey: "lastRect").map { NSRectFromString($0) }.flatMap { $0.isEmpty ? nil : $0 } }
        set { UserDefaults.standard.set(newValue.map { NSStringFromRect($0) }, forKey: "lastRect") }
    }

    static func displayID(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    /// 화면들을 한 장씩 찍는다. Tacked의 창(안내 표시 등)은 빼고 찍는다.
    /// 사이트 스크린샷용: TACKED_DEMO_IMAGE=그림 이면 실제 화면 대신 그 그림을 위쪽 가운데에 깐 화면을 쓴다.
    static var demoImage: CGImage? {
        guard let p = ProcessInfo.processInfo.environment["TACKED_DEMO_IMAGE"] else { return nil }
        return NSImage(contentsOfFile: p)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    static func freeze(_ screens: [NSScreen]) async throws -> [Frozen] {
        if let src = demoImage {
            return screens.map { s in
                let id = displayID(s)
                let W = Int(s.frame.width * s.backingScaleFactor), H = Int(s.frame.height * s.backingScaleFactor)
                let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.setFillColor(CGColor(srgbRed: 0.957, green: 0.941, blue: 0.91, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
                ctx.draw(src, in: CGRect(x: (W - src.width) / 2, y: H - src.height, width: src.width, height: src.height))
                return Frozen(screen: s, displayID: id, bounds: CGDisplayBounds(id), image: ctx.makeImage()!)
            }
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mine = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        var out: [Frozen] = []
        for s in screens {
            let id = displayID(s)
            guard let d = content.displays.first(where: { $0.displayID == id }) else { continue }
            let filter = SCContentFilter(display: d, excludingApplications: mine, exceptingWindows: [])
            let c = SCStreamConfiguration()
            c.width = Int((CGFloat(d.width) * s.backingScaleFactor).rounded())
            c.height = Int((CGFloat(d.height) * s.backingScaleFactor).rounded())
            c.captureResolution = .best
            c.showsCursor = false
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c)
            out.append(Frozen(screen: s, displayID: id, bounds: CGDisplayBounds(id), image: img))
        }
        return out
    }

    /// 화면을 멈추지 않고 고를 때: 그림 없이 화면 정보만.
    static func live(_ screens: [NSScreen]) -> [Frozen] {
        screens.map { s in let id = displayID(s); return Frozen(screen: s, displayID: id, bounds: CGDisplayBounds(id), image: nil) }
    }

    /// 돋보기용 필터(화면마다 하나, 우리 앱 창은 빼고).
    static func filters() async -> [CGDirectDisplayID: SCContentFilter] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return [:] }
        let mine = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        var out: [CGDirectDisplayID: SCContentFilter] = [:]
        for d in content.displays { out[d.displayID] = SCContentFilter(display: d, excludingApplications: mine, exceptingWindows: []) }
        return out
    }

    /// 돋보기에 보일 작은 조각: 점 g(전역 좌표)를 가운데로 n×n 픽셀.
    static let loupePixels = 31
    static func loupe(_ f: Frozen, at g: CGPoint, filter: SCContentFilter) async throws -> CGImage {
        let side = CGFloat(loupePixels) / f.scale
        var o = CGPoint(x: g.x - f.bounds.minX - side / 2, y: g.y - f.bounds.minY - side / 2)
        o.x = min(max(o.x, 0), f.bounds.width - side); o.y = min(max(o.y, 0), f.bounds.height - side)
        let c = SCStreamConfiguration()
        c.sourceRect = CGRect(origin: o, size: CGSize(width: side, height: side))
        c.width = loupePixels; c.height = loupePixels
        c.captureResolution = .best
        c.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c)
    }

    /// 지금 화면에 보이는 보통 창들. 앞에 있는 창부터.
    static func windows() -> [PickWindow] {
        let me = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 40, r.height > 40 else { return nil }
            return PickWindow(id: id, frame: r)
        }
    }

    /// 창 하나만 찍는다(그림자 없이). 다른 창에 가려진 부분도 나온다.
    static func captureWindow(_ id: CGWindowID, scale: CGFloat) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let w = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.noWindow }
        let c = SCStreamConfiguration()
        c.width = Int((w.frame.width * scale).rounded())
        c.height = Int((w.frame.height * scale).rounded())
        c.captureResolution = .best
        c.showsCursor = false
        c.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c)
    }

    enum CaptureError: Error { case noWindow }
}

// MARK: - 캡처 결과 내보내기

enum AfterCapture: String, CaseIterable, Identifiable {
    case toolbar, copy, save, both
    var id: String { rawValue }
    var name: String {
        switch self {
        case .toolbar: T("툴바 보여 주기", "Show the toolbar")
        case .copy: T("바로 복사", "Copy right away")
        case .save: T("바로 저장", "Save right away")
        case .both: T("바로 복사하고 저장", "Copy and save right away")
        }
    }
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case png, jpg
    var id: String { rawValue }
}

@MainActor
enum Output {
    /// 개발할 때: TACKED_OUT=폴더 를 주면 그 폴더에만 저장하고 클립보드는 건드리지 않는다.
    static let testFolder = ProcessInfo.processInfo.environment["TACKED_OUT"].map { URL(fileURLWithPath: $0) }

    /// 영역을 고른 뒤: 툴바를 띄우거나, 툴바 없이 바로 복사·저장.
    static var after: AfterCapture {
        get { UserDefaults.standard.string(forKey: "after").flatMap(AfterCapture.init) ?? .toolbar }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "after") }
    }
    static var format: ImageFormat {
        get { UserDefaults.standard.string(forKey: "format").flatMap(ImageFormat.init) ?? .png }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "format") }
    }
    /// 고르는 동안 화면을 멈출지. 끄면(기본) 영상도 계속 움직이고, 손을 뗀 순간을 찍는다.
    static var freezeScreen: Bool {
        get { UserDefaults.standard.object(forKey: "freeze") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "freeze") }
    }
    /// 편집을 시작할 때 뜨는 저장 안내를 "앞으로 보지 않기"로 껐는지.
    static var hideEditNotice: Bool {
        get { UserDefaults.standard.object(forKey: "hideEditNotice") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "hideEditNotice") }
    }
    /// 기본은 데스크탑(macOS 기본 캡처와 같은 곳).
    static var folder: URL {
        get { testFolder ?? UserDefaults.standard.url(forKey: "folder") ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0] }
        set { UserDefaults.standard.set(newValue, forKey: "folder") }
    }
    static var delay: Int {
        get { UserDefaults.standard.object(forKey: "delay") as? Int ?? 3 }
        set { UserDefaults.standard.set(newValue, forKey: "delay") }
    }

    /// 그림을 파일 데이터로. Retina 그림은 포인트 크기를 함께 적어 미리보기에서 실제 크기로 보이게 한다.
    static func data(_ img: CGImage, scale: CGFloat, as f: ImageFormat) -> Data? {
        let rep = NSBitmapImageRep(cgImage: img)
        rep.size = NSSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        return f == .png ? rep.representation(using: .png, properties: [:])
                         : rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    static func fileName(_ f: ImageFormat, date: Date = Date()) -> String {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Tacked" + " " + d.string(from: date) + "." + f.rawValue
    }

    /// 툴바 없이 바로 내보낼 때: 설정대로 복사·저장한다.
    @discardableResult
    static func deliver(_ img: CGImage, scale: CGFloat) -> String {
        let a = after
        return deliver(img, scale: scale, copy: a != .save, save: a == .save || a == .both)
    }

    /// 복사하고/저장한다. 사용자에게 보일 한 줄을 돌려준다.
    @discardableResult
    static func deliver(_ img: CGImage, scale: CGFloat, copy: Bool, save: Bool) -> String {
        print("captured \(img.width)x\(img.height) @\(scale)"); fflush(stdout)
        var done: [String] = []
        let copy = copy && testFolder == nil
        if copy, let png = data(img, scale: scale, as: .png) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(png, forType: .png)
            done.append(T("복사했어요", "Copied"))
        }
        if save, let d = data(img, scale: scale, as: format) {
            let url = folder.appendingPathComponent(fileName(format))
            do { try d.write(to: url); done.append(T("저장했어요", "Saved")); lastFile = url }
            catch { done.append(T("저장하지 못했어요", "Couldn't save")) }
        }
        let size = "\(Int(CGFloat(img.width) / scale)) × \(Int(CGFloat(img.height) / scale))"
        return ([size] + done).joined(separator: " · ")
    }

    static var lastFile: URL?
}

// MARK: - 고르는 화면

/// 화면마다 하나씩 띄우는 투명한 창. 얼린 그림을 깔고 그 위에서 고른다.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // 투명한 곳도 클릭을 뒤 앱으로 넘기지 않고 직접 받는다
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
    }
}

@MainActor
final class Overlay {
    static var current: Overlay?
    private var panels: [OverlayPanel] = []
    private var views: [OverlayView] = []
    let frozen: [Frozen]
    let windows: [PickWindow]
    let onDone: (CGImage?, CGFloat, String?) -> Void
    private var cursorPushed = false
    private var busy = false
    /// 편집 중이면: 그 화면의 고르는 창, 편집 영역, 툴바
    private var editing: (view: OverlayView, editor: EditorView, toolbar: Toolbar)?
    /// 첫 편집 때 띄운 저장 안내
    private var notice: EditNotice?
    var isEditing: Bool { editing != nil || recordUI != nil }
    /// 녹화(⌥W)로 열었으면: 영역을 고른 뒤 녹화 막대를 띄운다.
    var recordMode = false
    /// 화면을 멈추지 않을 때 돋보기가 쓰는 필터와 갱신 상태
    var loupeFilters: [CGDirectDisplayID: SCContentFilter] = [:]
    private var loupeBusy = false
    private var loupeWanted: OverlayView?
    private var loupeTimer: Timer?
    private var recordUI: (view: OverlayView, shown: NSView, bar: RecordBar, rect: CGRect)?
    /// 텍스트 추출 단축키로 열었으면: 고르자마자 글자를 읽어 복사한다(툴바 없이).
    var ocrOnly = false

    init(frozen: [Frozen], windows: [PickWindow], onDone: @escaping (CGImage?, CGFloat, String?) -> Void) {
        self.frozen = frozen; self.windows = windows; self.onDone = onDone
    }

    /// 화면을 얼리고 고르는 화면을 띄운다.
    /// fullScreen 이면 마우스가 있는 화면 전체를 고른 채로 시작한다.
    static func start(fullScreen: Bool = false, ocr: Bool = false, record: Bool = false, onDone: @escaping (CGImage?, CGFloat, String?) -> Void) {
        guard current == nil else { return }
        let wins = Capture.windows()
        Task { @MainActor in
            do {
                let frozen = (Output.freezeScreen || Capture.demoImage != nil) && !record
                let f = frozen ? try await Capture.freeze(NSScreen.screens) : Capture.live(NSScreen.screens)
                let o = Overlay(frozen: f, windows: wins, onDone: onDone)
                if record { o.loupeFilters = await Capture.filters() }
                o.ocrOnly = ocr
                o.recordMode = record
                current = o
                o.show()
                if fullScreen {
                    let m = NSEvent.mouseLocation
                    let primary = NSScreen.screens.first?.frame.height ?? 0
                    let g = CGPoint(x: m.x, y: primary - m.y)
                    if let f = f.first(where: { $0.bounds.contains(g) }) ?? f.first { o.finishArea(f.bounds) }
                }
            } catch {
                onDone(nil, 1, T("화면을 찍지 못했어요: ", "Couldn't capture the screen: ") + error.localizedDescription)
            }
        }
    }

    private func show() {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        for f in frozen {
            let p = OverlayPanel(frame: f.screen.frame)
            let v = OverlayView(frame: CGRect(origin: .zero, size: f.screen.frame.size), frozen: f, overlay: self)
            p.contentView = v
            p.setFrame(f.screen.frame, display: false)
            panels.append(p); views.append(v)
            _ = primary
        }
        for p in panels { p.orderFrontRegardless() }
        // 마우스가 있는 화면의 창이 키보드(Esc, D)를 받는다
        let mouse = NSEvent.mouseLocation
        (panels.first { $0.frame.contains(mouse) } ?? panels.first)?.makeKey()
        HotKeys.shared.onEscape = { [weak self] in self?.escape() }
        HotKeys.shared.grabEscape()
        NSCursor.crosshair.push(); cursorPushed = true
        for v in views { v.refreshHover() }
        // 화면이 계속 움직이니 돋보기도 1초에 15번 새로 찍는다
        if recordMode, !loupeFilters.isEmpty {
            loupeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshLoupe() }
            }
        }
    }

    /// 마우스가 있는 화면의 돋보기 조각을 새로 찍는다. 한 번에 하나씩만.
    func refreshLoupe(_ v: OverlayView? = nil) {
        guard recordMode, !isEditing, !loupeFilters.isEmpty else { return }
        let target = v ?? views.first { $0.mouseHere }
        guard let target else { return }
        loupeWanted = target
        guard !loupeBusy else { return }
        loupeBusy = true
        Task { @MainActor in
            while let t = loupeWanted, !isEditing, Overlay.current === self {
                loupeWanted = nil
                guard let m = t.mouse, let f = loupeFilters[t.frozen.displayID] else { continue }
                if let img = try? await Capture.loupe(t.frozen, at: m, filter: f) {
                    t.loupe = (img, m)
                    t.needsDisplay = true
                }
            }
            loupeBusy = false
        }
    }

    /// 창을 모두 닫고 결과를 넘긴다.
    func finish(_ img: CGImage?, scale: CGFloat, _ msg: String? = nil) {
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
        editing = nil; recordUI = nil; notice = nil
        loupeTimer?.invalidate(); loupeTimer = nil
        HotKeys.shared.releaseEscape()
        for p in panels { p.orderOut(nil) }
        panels = []; views = []
        Overlay.current = nil
        onDone(img, scale, msg)
    }

    func cancel() { finish(nil, scale: 1) }

    /// Esc: 안내가 떠 있으면 안내만 닫고, 글자를 입력하던 중이면 그 글자만 지우고, 아니면 취소한다.
    func escape() {
        if notice != nil { closeNotice(); return }
        if let e = editing?.editor, e.isEditingText { e.undo() } else { cancel() }
    }

    /// 전역 좌표의 영역을 그 영역이 가장 많이 걸친 화면의 얼린 그림에서 잘라 낸다.
    func finishArea(_ rect: CGRect) {
        guard let f = frozen.max(by: { area($0.bounds.intersection(rect)) < area($1.bounds.intersection(rect)) }) else { cancel(); return }
        let r = rect.intersection(f.bounds)
        Capture.lastRect = r
        if recordMode { showRecordBar(nil, scale: f.scale, rect: r); return }
        if f.image != nil {
            guard let img = f.crop(r) else { cancel(); return }
            present(img, scale: f.scale, rect: r)
            return
        }
        // 화면을 멈추지 않았으면 지금 이 순간을 찍는다(우리 창은 빼고 찍혀서 어두운 막은 안 나온다)
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let now = try await Capture.freeze([f.screen]).first, let img = now.crop(r) else { cancel(); return }
                present(img, scale: now.scale, rect: r)
            } catch {
                finish(nil, scale: 1, T("화면을 찍지 못했어요: ", "Couldn't capture the screen: ") + error.localizedDescription)
            }
        }
    }

    func finishWindow(_ w: PickWindow, scale: CGFloat) {
        if recordMode { finishArea(w.frame); return }
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let img = try await Capture.captureWindow(w.id, scale: scale)
                Capture.lastRect = w.frame
                present(img, scale: scale, rect: w.frame)
            } catch {
                finish(nil, scale: 1, T("창을 찍지 못했어요", "Couldn't capture the window"))
            }
        }
    }

    /// 고른 그림을 툴바로 편집하거나(기본), 설정에 따라 바로 내보낸다.
    private func present(_ img: CGImage, scale: CGFloat, rect: CGRect) {
        if recordMode { showRecordBar(img, scale: scale, rect: rect); return }
        if ocrOnly {
            finish(nil, scale: 1)
            HUD.shared.show(T("글자를 읽는 중…", "Reading text…"), seconds: 120)
            Task { @MainActor in HUD.shared.show(await OCR.copyText(of: img)) }
            return
        }
        guard Output.after == .toolbar || Overlay.forceToolbar else {
            finish(nil, scale: 1, Output.deliver(img, scale: scale)); return
        }
        guard let i = views.indices.max(by: { area(views[$0].frozen.bounds.intersection(rect)) < area(views[$1].frozen.bounds.intersection(rect)) }) else { cancel(); return }
        let v = views[i]
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
        let local = rect.offsetBy(dx: -v.frozen.bounds.minX, dy: -v.frozen.bounds.minY)
        let size = CGSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        let editor = EditorView(frame: CGRect(origin: local.origin, size: size), base: img, scale: scale)
        var toolbar: Toolbar!
        toolbar = Toolbar(editor: editor,
                          close: { [weak self] in self?.cancel() },
                          save: { [weak self] in self?.export(copy: false) },
                          copy: { [weak self] in self?.export(copy: true) },
                          pin: { [weak self] in self?.pinOut() },
                          text: { [weak self] in self?.textOut() })
        editor.onChange = { [weak toolbar] in toolbar?.refresh() }
        editor.onFirstEdit = { [weak self] proceed in self?.showNotice(then: proceed) }
        v.addSubview(editor)
        v.addSubview(toolbar)
        toolbar.setFrameOrigin(Overlay.toolbarOrigin(toolbar.frame.size, for: editor.frame, in: v.bounds))
        editing = (v, editor, toolbar)
        for x in views { x.needsDisplay = true }
        v.window?.makeKey()
        v.window?.makeFirstResponder(v)
        v.window?.invalidateCursorRects(for: editor)
        // 툴바를 먼저 화면에 보인 다음, 고른 그림을 바로 붙여넣을 수 있게 복사해 둔다(큰 그림은 PNG 로 만드는 데 시간이 걸린다)
        v.window?.displayIfNeeded()
        CATransaction.flush()
        Output.deliver(img, scale: scale, copy: true, save: false)
    }

    /// 첫 편집 전에: 편집한 뒤에는 저장해야 한다고 알린다. 확인하면 proceed 로 편집을 이어 간다.
    private func showNotice(then proceed: @escaping () -> Void) {
        guard let (v, _, tb) = editing, notice == nil else { return }
        let n = EditNotice(frame: v.bounds) { [weak self] hide in
            if hide { Output.hideEditNotice = true }
            self?.closeNotice()
            proceed()
        }
        n.card.setFrameOrigin(Overlay.noticeOrigin(n.card.frame.size, toolbar: tb.frame, in: v.bounds))
        v.addSubview(n)
        notice = n
        v.window?.invalidateCursorRects(for: n)
    }

    private func closeNotice() {
        guard let n = notice else { return }
        notice = nil
        n.removeFromSuperview()
        if let (v, e, _) = editing {
            v.window?.makeFirstResponder(v)
            v.window?.invalidateCursorRects(for: e)
        }
    }

    /// 안내 자리: 툴바 바로 아래. 자리가 없으면 위. 툴바의 저장 버튼을 가리지 않는다.
    static func noticeOrigin(_ s: CGSize, toolbar t: CGRect, in b: CGRect) -> CGPoint {
        var y = t.maxY + 8
        if y + s.height > b.maxY - 4 { y = t.minY - s.height - 8 }
        let x = min(max(t.maxX - s.width, b.minX + 4), b.maxX - s.width - 4)
        return CGPoint(x: x, y: y)
    }

    /// 툴바 자리: 영역 아래 오른쪽 끝. 자리가 없으면 위, 그것도 없으면 영역 안쪽 아래.
    static func toolbarOrigin(_ s: CGSize, for r: CGRect, in b: CGRect) -> CGPoint {
        var y = r.maxY + 8
        if y + s.height > b.maxY - 4 { y = r.minY - s.height - 8 }
        if y < b.minY + 4 { y = min(r.maxY, b.maxY) - s.height - 10 }
        let x = min(max(r.maxX - s.width, b.minX + 4), b.maxX - s.width - 4)
        return CGPoint(x: x, y: y)
    }

    /// 편집한 그림을 복사하고 닫는다. 저장이면 파일로도 남긴다(클립보드에 편집 전 그림이 남지 않게).
    func export(copy: Bool) {
        guard let e = editing?.editor else { return }
        let img = e.result()
        finish(nil, scale: 1, Output.deliver(img, scale: e.scale, copy: true, save: !copy))
    }

    /// 편집한 그림을 찍은 자리에 띄워 둔다.
    func pinOut() {
        guard let (v, e, _) = editing else { return }
        let img = e.result()
        let rect = e.frame.offsetBy(dx: v.frozen.bounds.minX, dy: v.frozen.bounds.minY)
        finish(nil, scale: 1)
        Pins.pin(img, scale: e.scale, at: rect)
    }

    /// 편집한 그림에서 글자를 읽어 복사하고 닫는다.
    func textOut() {
        guard let e = editing?.editor else { return }
        let img = e.result()
        finish(nil, scale: 1)
            HUD.shared.show(T("글자를 읽는 중…", "Reading text…"), seconds: 120)
        Task { @MainActor in HUD.shared.show(await OCR.copyText(of: img)) }
    }

    /// 녹화할 영역을 밝게 보여 주고 그 옆에 녹화 막대를 띄운다.
    private func showRecordBar(_ img: CGImage?, scale: CGFloat, rect: CGRect) {
        guard let v = views.max(by: { area($0.frozen.bounds.intersection(rect)) < area($1.frozen.bounds.intersection(rect)) }) else { cancel(); return }
        let r = rect.intersection(v.frozen.bounds)
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
        let local = r.offsetBy(dx: -v.frozen.bounds.minX, dy: -v.frozen.bounds.minY)
        let shown = NSView(frame: local)
        shown.wantsLayer = true
        // 녹화할 자리는 구멍을 뚫어 실제 화면이 그대로 움직여 보이게 한다
        v.hole = local
        shown.layer?.borderColor = NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1).cgColor
        shown.layer?.borderWidth = 2
        let bar = RecordBar(onStart: { [weak self] in self?.startRecording() }, onClose: { [weak self] in self?.cancel() })
        v.addSubview(shown)
        v.addSubview(bar)
        bar.setFrameOrigin(Overlay.toolbarOrigin(bar.frame.size, for: local, in: v.bounds))
        recordUI = (v, shown, bar, r)
        for x in views { x.needsDisplay = true }
        v.window?.makeKey()
        v.window?.makeFirstResponder(v)
    }

    func startRecording() {
        guard let u = recordUI else { return }
        let f = u.view.frozen
        finish(nil, scale: 1)
        Recorder.begin(rect: u.rect, displayID: f.displayID, scale: f.scale)
    }

    /// 아직 주석이 없으면 다시 고르기로 돌아간다.
    func reselect() {
        if let u = recordUI { u.shown.removeFromSuperview(); u.bar.removeFromSuperview(); u.view.hole = nil; recordUI = nil }
        guard let e = editing else {
            NSCursor.crosshair.push(); cursorPushed = true
            for v in views { v.refreshHover() }
            return
        }
        e.editor.removeFromSuperview(); e.toolbar.removeFromSuperview()
        editing = nil
        NSCursor.crosshair.push(); cursorPushed = true
        for v in views { v.refreshHover() }
    }

    var editorIsEmpty: Bool { editing.map { $0.editor.marks.isEmpty && !$0.editor.isEditingText } ?? true }

    /// 편집 중 키보드. 처리했으면 true.
    func editKey(_ e: NSEvent) -> Bool {
        if recordUI != nil {
            switch e.keyCode {
            case 53: cancel()
            case 36, 76: startRecording()
            default: return false
            }
            return true
        }
        if let n = notice {   // 안내가 떠 있으면 Enter 는 확인, Esc 는 닫기, 나머지는 막는다
            switch e.keyCode {
            case 53: closeNotice()
            case 36, 76: n.confirm()
            default: break
            }
            return true
        }
        guard let ed = editing?.editor else { return false }
        let cmd = e.modifierFlags.contains(.command)
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        switch (cmd, e.keyCode, ch) {
        case (_, 53, _): cancel()                                   // Esc
        case (false, 36, _), (false, 76, _), (true, _, "c"): export(copy: true)   // Enter, ⌘C
        case (true, _, "s"): export(copy: false)                    // ⌘S
        case (true, _, "z"): ed.undo()
        case (false, _, "p"): pinOut()
        case (false, _, "t"): textOut()
        case (false, _, let c) where Int(c).map({ (1...Tool.allCases.count).contains($0) }) == true:
            ed.tool = Tool(rawValue: Int(c)! - 1)!
        default: return false
        }
        return true
    }

    func demoLoupe(to folder: URL) {
        guard let v = views.first(where: { $0.mouseHere }), let m = v.mouse else { print("demo: no mouse"); return }
        let p = CGPoint(x: m.x - v.frozen.bounds.minX, y: m.y - v.frozen.bounds.minY)
        let area = CGRect(x: p.x - 200, y: p.y - 200, width: 400, height: 420).intersection(v.bounds)
        v.display()
        if let rep = v.bitmapImageRepForCachingDisplay(in: area) {
            v.cacheDisplay(in: area, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("loupe.png"))
        }
        print("demo: loupe \(v.loupe != nil)"); fflush(stdout)
    }

    /// 확인용(-demo-notice): 번호 도구로 영역을 눌러 안내를 띄우고, 안내의 동작을 차례로 확인한다.
    func demoNotice(to folder: URL) {
        guard let (v, ed, tb) = editing, let w = v.window else { print("demo: not editing"); return }
        let saved = UserDefaults.standard.object(forKey: "hideEditNotice")
        defer { UserDefaults.standard.set(saved, forKey: "hideEditNotice"); fflush(stdout) }
        Output.hideEditNotice = false
        let p = CGPoint(x: ed.bounds.width * 0.3, y: ed.bounds.height * 0.3)
        func click() {
            ed.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: ed.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        func check(_ s: String, _ ok: Bool) { print("demo: \(ok ? "ok" : "FAIL") \(s)") }
        ed.tool = .number
        check("picking a tool shows nothing", notice == nil)
        click()
        check("first click shows the notice, no mark", notice != nil && ed.marks.isEmpty)
        guard let n = notice else { return }
        check("notice is on screen and clear of the toolbar", !n.card.frame.intersects(tb.frame) && v.bounds.contains(n.card.frame))
        v.display()
        let area = n.card.frame.union(tb.frame).insetBy(dx: -20, dy: -20).intersection(v.bounds)
        if let rep = v.bitmapImageRepForCachingDisplay(in: area) {
            v.cacheDisplay(in: area, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("notice.png"))
        }
        escape()
        check("Esc closes only the notice", notice == nil && editing != nil && ed.marks.isEmpty)
        click(); notice?.confirm()
        var placed = false
        if case .number(1, let q, _)? = ed.marks.first { placed = hypot(q.x - p.x, q.y - p.y) < 1 }
        check("confirm places the number where clicked", placed && notice == nil && !Output.hideEditNotice)
        click()
        check("second click goes straight through", notice == nil && ed.marks.count == 2)
        reselect(); finishAgain(ed, in: v)
        guard let e2 = editing?.editor else { return }
        e2.tool = .text
        e2.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: e2.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        check("a new capture asks again", notice != nil)
        notice?.checkbox.state = .on
        notice?.confirm()
        check("text field opens, choice remembered", e2.isEditingText && Output.hideEditNotice)
    }
    private func finishAgain(_ ed: EditorView, in v: OverlayView) {
        present(ed.base, scale: ed.scale, rect: ed.frame.offsetBy(dx: v.frozen.bounds.minX, dy: v.frozen.bounds.minY))
    }

    /// 확인용(-demo-edit): 편집 화면에 주석을 하나씩 달고 화면과 결과 그림을 파일로 남긴다.
    static var forceToolbar = false
    func demo(to folder: URL) {
        guard let (v, ed, tb) = editing else { print("demo: not editing"); return }
        let w = ed.bounds.width, h = ed.bounds.height
        if Capture.demoImage != nil {   // 사이트 스크린샷용 주석(글 페이지 위)
            let ko = ProcessInfo.processInfo.environment["TACKED_DEMO_LANG"] != "en"
            ed.marks = [
                .highlight([CGPoint(x: 30, y: 120), CGPoint(x: 560, y: 120)], markColors[1]),
                .mosaic(CGRect(x: 25, y: ko ? 162 : 218, width: ko ? 420 : 500, height: 36)),
                .rect(CGRect(x: 22, y: ko ? 497 : 553, width: 720, height: 56), markColors[0]),
                .arrow(CGPoint(x: 900, y: ko ? 400 : 456), CGPoint(x: 752, y: ko ? 505 : 561), markColors[0]),
                .text(ko ? "이거면 돼요" : "Use this one", CGPoint(x: 800, y: ko ? 350 : 406), markColors[0]),
                .number(1, CGPoint(x: ko ? 700 : 770, y: ko ? 475 : 531), markColors[3]),
                .number(2, CGPoint(x: ko ? 700 : 770, y: ko ? 623 : 678), markColors[3]),
            ]
        } else {
        ed.marks = [
            .rect(CGRect(x: w * 0.05, y: h * 0.1, width: w * 0.25, height: h * 0.25), markColors[0]),
            .arrow(CGPoint(x: w * 0.45, y: h * 0.6), CGPoint(x: w * 0.32, y: h * 0.38), markColors[0]),
            .text("Tacked 테스트", CGPoint(x: w * 0.5, y: h * 0.62), markColors[3]),
            .mosaic(CGRect(x: w * 0.6, y: h * 0.1, width: w * 0.3, height: h * 0.2)),
            .number(1, CGPoint(x: w * 0.1, y: h * 0.8), markColors[0]),
            .number(2, CGPoint(x: w * 0.18, y: h * 0.8), markColors[0]),
            .highlight([CGPoint(x: w * 0.4, y: h * 0.85), CGPoint(x: w * 0.8, y: h * 0.85)], markColors[1]),
        ]
        }
        tb.refresh()
        v.display()
        let out = ed.result()
        if let d = Output.data(out, scale: ed.scale, as: .png) { try? d.write(to: folder.appendingPathComponent("render.png")) }
        let area = ed.frame.union(tb.frame).insetBy(dx: -20, dy: -20).intersection(v.bounds)
        if let rep = v.bitmapImageRepForCachingDisplay(in: area) {
            v.cacheDisplay(in: area, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("view.png"))
        }
        print("demo: editor \(ed.frame) toolbar \(tb.frame) render \(out.width)x\(out.height)"); fflush(stdout)
        Task { @MainActor in _ = await OCR.copyText(of: out) }
        pinOut()
    }

    func finishLast() {
        guard let r = Capture.lastRect else { return }
        finishArea(r)
    }

    private func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }

    /// 다른 화면들도 마우스를 따라 다시 그린다.
    func redrawAll() { for v in views { v.needsDisplay = true } }
}

/// 얼린 그림을 어둡게 깔고, 마우스 아래 창이나 고른 영역만 밝게 보인다. 좌표는 왼쪽 위 기준.
final class OverlayView: NSView {
    let frozen: Frozen
    unowned let overlay: Overlay
    private var start: CGPoint?       // 전역 좌표
    private var current: CGPoint?     // 전역 좌표
    private var hover: PickWindow?
    private(set) var mouse: CGPoint?  // 전역 좌표
    /// 돋보기 조각과 그것을 찍은 자리(화면을 멈추지 않을 때)
    var loupe: (image: CGImage, at: CGPoint)?
    /// 녹화할 자리: 어둡게 덮지 않고 비워 둔다
    var hole: CGRect? { didSet { needsDisplay = true } }
    var mouseHere: Bool { mouse.map { frozen.bounds.contains($0) } ?? false }

    init(frame: CGRect, frozen: Frozen, overlay: Overlay) {
        self.frozen = frozen; self.overlay = overlay
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with event: NSEvent) { (overlay.isEditing ? NSCursor.arrow : NSCursor.crosshair).set() }

    /// 이 창 안의 점(왼쪽 위 기준) → 전역 좌표
    private func global(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + frozen.bounds.minX, y: p.y + frozen.bounds.minY) }
    private func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -frozen.bounds.minX, dy: -frozen.bounds.minY) }

    private var selection: CGRect? {
        guard let s = start, let c = current else { return nil }
        let r = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(s.x - c.x), height: abs(s.y - c.y))
        // 픽셀 경계에 맞춘다
        let k = frozen.scale
        return CGRect(x: (r.minX * k).rounded() / k, y: (r.minY * k).rounded() / k,
                      width: (r.width * k).rounded() / k, height: (r.height * k).rounded() / k)
    }

    func refreshHover() {
        // NSEvent.mouseLocation 은 왼쪽 아래 기준이라 뒤집는다
        let m = NSEvent.mouseLocation
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let g = CGPoint(x: m.x, y: primary - m.y)
        mouse = g
        hover = overlay.windows.first { $0.frame.contains(g) }
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        guard start == nil, !overlay.isEditing else { return }
        refreshHover()
        overlay.redrawAll()
        if mouseHere { overlay.refreshLoupe(self) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        // 편집 중 영역 밖을 누르면: 주석이 없을 때만 다시 고른다
        if overlay.isEditing {
            guard overlay.editorIsEmpty else { return }
            overlay.reselect()
        }
        let p = global(convert(event.locationInWindow, from: nil))
        start = p; current = p
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard start != nil else { return }
        current = global(convert(event.locationInWindow, from: nil))
        mouse = current
        needsDisplay = true
        overlay.refreshLoupe(self)
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        current = global(convert(event.locationInWindow, from: nil))
        guard let r = selection else { return }
        if r.width < 4 && r.height < 4 {
            // 클릭: 마우스 아래 창, 창이 없으면 이 화면 전체
            start = nil; current = nil
            if let w = hover { overlay.finishWindow(w, scale: frozen.scale) }
            else { overlay.finishArea(frozen.bounds) }
        } else {
            start = nil; current = nil
            overlay.finishArea(r)
        }
    }

    override func rightMouseDown(with event: NSEvent) { overlay.cancel() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if overlay.isEditing, window?.firstResponder === self, overlay.editKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if overlay.isEditing { if !overlay.editKey(event) { super.keyDown(with: event) }; return }
        switch event.keyCode {
        case 53: overlay.cancel()                                   // Esc
        case 2: overlay.finishLast()                                // D: 마지막 영역
        case 49: overlay.finishArea(frozen.bounds)                  // Space: 이 화면 전체
        default: super.keyDown(with: event)
        }
    }

    override func draw(_ dirty: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // 뒤집힌 좌표에서 그림이 거꾸로 그려지지 않게 그림만 다시 뒤집는다
        func drawImage(clip: CGRect?) {
            ctx.saveGState()
            if let c = clip { ctx.clip(to: c) }
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .none
            if let img = frozen.image { ctx.draw(img, in: bounds) }
            ctx.restoreGState()
        }
        drawImage(clip: nil)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.fill(bounds)
        // 비워 둔 자리도 아주 옅게 칠해 둔다. 완전히 투명하면 macOS 가 클릭을 뒤 앱으로 넘긴다
        let faint = NSColor.black.withAlphaComponent(0.01).cgColor
        if let h = hole { ctx.clear(h); ctx.setFillColor(faint); ctx.fill(h) }
        if overlay.isEditing { return }   // 편집 영역은 EditorView 가 그린다

        let accent = NSColor(red: 0.76, green: 0.34, blue: 0.05, alpha: 1).cgColor
        var lit: CGRect?
        if let s = selection, start != nil, s.width >= 4 || s.height >= 4 { lit = local(s) }
        else if start == nil, let h = hover { lit = local(h.frame).intersection(bounds) }
        if let r = lit, !r.isNull {
            if frozen.image != nil { drawImage(clip: flip(r)) } else { ctx.clear(r); ctx.setFillColor(faint); ctx.fill(r) }
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(2)
            ctx.stroke(r.insetBy(dx: -1, dy: -1))
            // 크기(포인트) 표시
            let size = selection.map { "\(Int($0.width)) × \(Int($0.height))" } ?? "\(Int(r.width)) × \(Int(r.height))"
            label(size, near: r, ctx: ctx)
        } else if start == nil, let m = mouse, frozen.bounds.contains(m) {
            let hint = T("드래그: 영역 · 클릭: 창 · Space: 화면 전체 · D: 마지막 영역 · Esc: 취소",
                         "Drag: area · Click: window · Space: full screen · D: last area · Esc: cancel")
            label(hint, near: CGRect(x: bounds.midX, y: 24, width: 0, height: 0), ctx: ctx, center: true)
        }
        drawLoupe(ctx)
    }

    /// 커서 옆 돋보기: 커서 둘레를 픽셀 단위로 크게 보여 주고 가운데 픽셀에 네모를 친다.
    private func drawLoupe(_ ctx: CGContext) {
        // 돋보기는 녹화 영역을 고를 때만 띄운다
        guard overlay.recordMode, let m = mouse, mouseHere else { return }
        let n = Capture.loupePixels
        var piece: CGImage?
        if frozen.image != nil {
            let side = CGFloat(n) / frozen.scale
            piece = frozen.crop(CGRect(x: m.x - side / 2, y: m.y - side / 2, width: side, height: side))
        } else if let l = loupe, hypot(l.at.x - m.x, l.at.y - m.y) < 40 {
            piece = l.image
        }
        guard let img = piece else { return }
        let size: CGFloat = 126
        let p = CGPoint(x: m.x - frozen.bounds.minX, y: m.y - frozen.bounds.minY)
        var box = CGRect(x: p.x + 24, y: p.y + 24, width: size, height: size)
        if box.maxX > bounds.maxX - 4 { box.origin.x = p.x - 24 - size }
        if box.maxY > bounds.maxY - 34 { box.origin.y = p.y - 24 - size - 26 }
        ctx.saveGState()
        let path = CGPath(roundedRect: box, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.addPath(path); ctx.clip()
        ctx.setFillColor(NSColor.black.cgColor); ctx.fill(box)
        let cell = size / CGFloat(n)
        let drawRect = CGRect(x: box.minX, y: box.minY, width: CGFloat(img.width) * cell, height: CGFloat(img.height) * cell)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: drawRect.minY + drawRect.maxY); ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .none
        ctx.draw(img, in: drawRect)
        ctx.restoreGState()
        // 가운데 십자선과 가운데 픽셀
        let mid = CGPoint(x: box.minX + CGFloat(n / 2) * cell, y: box.minY + CGFloat(n / 2) * cell)
        ctx.setFillColor(NSColor(srgbRed: 0.2, green: 0.6, blue: 1, alpha: 0.35).cgColor)
        ctx.fill(CGRect(x: box.minX, y: mid.y, width: size, height: cell))
        ctx.fill(CGRect(x: mid.x, y: box.minY, width: cell, height: size))
        ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1.5)
        ctx.stroke(CGRect(x: mid.x, y: mid.y, width: cell, height: cell).insetBy(dx: -0.75, dy: -0.75))
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1.5)
        ctx.addPath(path); ctx.strokePath()
        // 아래에 좌표(이 화면 기준 포인트)
        let t = NSAttributedString(string: "\(Int(p.x)), \(Int(p.y))", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
        let ts = t.size()
        let lb = CGRect(x: box.midX - ts.width / 2 - 7, y: box.maxY + 5, width: ts.width + 14, height: ts.height + 4)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: lb, xRadius: 5, yRadius: 5).fill()
        t.draw(at: CGPoint(x: lb.minX + 7, y: lb.minY + 2))
    }

    /// 뒤집힌 좌표의 사각형을 그림 그리기용(뒤집기 전) 좌표로. clip 은 뒤집기 전 좌표에 건다.
    private func flip(_ r: CGRect) -> CGRect { r }

    private func label(_ s: String, near r: CGRect, ctx: CGContext, center: Bool = false) {
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white]
        let t = NSAttributedString(string: s, attributes: a)
        let sz = t.size()
        var o = center ? CGPoint(x: r.minX - sz.width / 2 - 8, y: r.minY)
                       : CGPoint(x: r.minX, y: r.minY - sz.height - 10)
        if o.y < 4 { o.y = r.minY + 6 }
        let box = CGRect(x: o.x, y: o.y, width: sz.width + 16, height: sz.height + 6)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        t.draw(at: CGPoint(x: box.minX + 8, y: box.minY + 3))
    }
}
