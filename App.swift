// Tacked 1단계: 메뉴 막대 앱, 설정 창, 전역 단축키, 화면 기록 권한 확인과 안내.
// 캡처·녹화 자체는 2단계부터. 지금은 단축키를 누르면 무엇이 눌렸는지만 잠깐 보여 준다.
import AppKit
import SwiftUI
import ServiceManagement

@main enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

let appName = "Tacked"

// MARK: - 화면 기록 권한

enum ScreenPermission {
    /// 지금 화면을 기록할 수 있는지. 허용한 뒤에는 앱을 다시 켜야 true 가 된다.
    static var granted: Bool { CGPreflightScreenCaptureAccess() }

    /// macOS 에 허용을 묻는다. 처음 한 번은 시스템 창이 뜨고, 목록에 Tacked가 올라간다.
    static func request() { _ = CGRequestScreenCaptureAccess() }

    static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(u)
        }
    }

    /// 허용을 반영하려고 앱을 새로 띄우고 지금 것은 끈다.
    @MainActor static func relaunch() {
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

// MARK: - 앱

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var permissionWindow: NSWindow?
    private let hud = HUD.shared
    private var menu: NSMenu!

    /// 녹화 중에는 메뉴 막대 아이콘이 빨간 정지 버튼과 경과 시간이 되고, 누르면 멈춘다.
    private var recView: NSStackView?
    private var pauseIcon: NSImageView?
    private var stopIcon: NSImageView?
    private var timeLabel: NSTextField?

    /// 녹화 중에는 메뉴 막대 아이콘 하나 안에 [일시정지] [■ 경과 시간]을 그린다.
    /// 메뉴 막대 아이콘은 안의 버튼이 클릭을 받지 못하고 아이콘 전체가 받으므로, 누른 자리로 어느 쪽인지 가린다.
    private func showRecording(_ t: TimeInterval?, paused: Bool) {
        guard let b = item.button else { return }
        if let t {
            if recView == nil {
                let pause = NSImageView(), stop = NSImageView()
                let time = NSTextField(labelWithString: "")
                time.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                let sv = NSStackView(views: [pause, stop, time])
                sv.spacing = 5
                b.image = nil; b.title = ""
                b.addSubview(sv)
                // 누르면 일시정지·멈추기 메뉴가 뜬다(메뉴 막대 관리 앱을 거쳐도 그대로 된다)
                b.action = nil
                b.toolTip = T("눌러서 일시정지하거나 멈춰요", "Click to pause or stop")
                recView = sv; pauseIcon = pause; stopIcon = stop; timeLabel = time
            }
            let name = paused ? "play.circle.fill" : "pause.circle.fill"
            let pimg = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
            pimg?.isTemplate = true
            pauseIcon?.image = pimg
            pauseIcon?.contentTintColor = .labelColor
            stopIcon?.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
                    .applying(.init(paletteColors: [.white, NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)])))
            timeLabel?.stringValue = Recorder.clock(t) + (paused ? T(" 일시정지", " paused") : "")
            timeLabel?.textColor = paused ? .systemYellow : .labelColor
            if let sv = recView {
                let size = sv.fittingSize
                let h = NSStatusBar.system.thickness
                item.length = size.width + 8
                sv.frame = CGRect(x: 4, y: (h - size.height) / 2, width: size.width, height: size.height)
            }
        } else {
            recView?.removeFromSuperview()
            recView = nil; pauseIcon = nil; stopIcon = nil; timeLabel = nil
            let img = NSImage(systemSymbolName: "scissors", accessibilityDescription: appName)
            img?.isTemplate = true
            b.image = img
            b.title = ""
            b.toolTip = nil
            b.action = nil
            item.length = NSStatusItem.squareLength
        }
    }

    @objc private func stopRecording() { print("menu stop"); Recorder.current?.stop() }
    @objc private func togglePause() { Recorder.current?.togglePause() }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Finder 나 open 으로 켜면 출력이 사라지니, 문제를 볼 수 있게 ~/Library/Logs/Tacked.log 에 남긴다
        if isatty(1) == 0 {
            let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Tacked.log").path
            freopen(log, "a", stdout)
            print("--- launch \(Date())")
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "scissors", accessibilityDescription: appName)
        img?.isTemplate = true
        item.button?.image = img
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.menu = menu
        Recorder.onState = { [weak self] t, paused in self?.showRecording(t, paused: paused) }

        HotKeys.shared.onPress = { [weak self] a in self?.run(a) }
        HotKeys.shared.registerAll()
        NotificationCenter.default.addObserver(forName: .shortcutsChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { HotKeys.shared.registerAll() }
        }

        if Output.testFolder == nil { Updates.start() }   // 자동 업데이트(하루에 한 번 확인)
        if !ScreenPermission.granted { showPermission() }
        // 확인용: TACKED_OUT=폴더 … -demo-edit → 화면 전체를 편집 화면으로 열고 주석을 달아 view.png, render.png 를 남긴다
        if CommandLine.arguments.contains("-demo-edit"), let out = Output.testFolder {
            Overlay.forceToolbar = true
            Overlay.start(fullScreen: true) { _, _, _ in }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                Overlay.current?.demo(to: out)
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { Overlay.current?.cancel(); NSApp.terminate(nil) }
            }
        }
        // 확인용: TACKED_OUT=폴더 … -demo-notice → 저장 안내의 동작을 확인하고 notice.png 를 남긴다
        if CommandLine.arguments.contains("-demo-notice"), let out = Output.testFolder {
            Overlay.forceToolbar = true
            Overlay.start(fullScreen: true) { _, _, _ in }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                Overlay.current?.demoNotice(to: out)
                Overlay.current?.cancel(); NSApp.terminate(nil)
            }
        }
        // 사이트 스크린샷: TACKED_OUT=폴더 TACKED_DEMO_IMAGE=그림 … -demo-shot → 그림 위 한 영역을 골라 주석을 달고 view.png 를 남긴다
        if CommandLine.arguments.contains("-demo-shot"), let out = Output.testFolder {
            Overlay.forceToolbar = true
            Overlay.start { _, _, _ in }
            let sc = NSScreen.screens.first!
            let ox = CGDisplayBounds(Capture.displayID(sc)).minX + (sc.frame.width - 1440) / 2
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                Overlay.current?.finishArea(CGRect(x: ox + 130, y: 120, width: 1000, height: 720))
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    Overlay.current?.demo(to: out)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Overlay.current?.cancel(); NSApp.terminate(nil) }
                }
            }
        }
        // 확인용: TACKED_OUT=폴더 … -demo-record → 마우스가 있는 화면 가운데 800×500 을 5초 녹화하고 끝낸다
        if CommandLine.arguments.contains("-demo-record"), Output.testFolder != nil {
            let m = NSEvent.mouseLocation
            let sc = NSScreen.screens.first { $0.frame.contains(m) } ?? NSScreen.main!
            let id = Capture.displayID(sc)
            let b = CGDisplayBounds(id)
            Recorder.begin(rect: CGRect(x: b.midX - 400, y: b.midY - 250, width: 800, height: 500), displayID: id, scale: sc.backingScaleFactor)
            // 7초에 일시정지, 9초에 이어서, 12초에 멈춘다
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { Recorder.current?.demoClickPause() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { Recorder.current?.togglePause() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { Recorder.current?.stop() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { NSApp.terminate(nil) }
        }
        // 확인용: TACKED_OUT=폴더 … -demo-loupe → 고르는 화면을 열고 커서 둘레를 loupe.png 로 남긴다
        if CommandLine.arguments.contains("-demo-loupe"), let out = Output.testFolder {
            Overlay.start { _, _, _ in }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                Overlay.current?.demoLoupe(to: out)
                Overlay.current?.cancel(); NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("-press"), let a = CommandLine.arguments.last.flatMap(Action.init) { run(a) }
    }

    /// 이미 켜진 앱을 Finder나 open 으로 다시 열면: 권한이 없으면 안내 창, 있으면 설정 창.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if ScreenPermission.granted { openSettings() } else { showPermission() }
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let r = Recorder.current {
            let p = NSMenuItem(title: r.paused ? T("▶ 이어서 녹화", "▶ Resume Recording") : T("⏸ 일시정지", "⏸ Pause Recording"),
                               action: #selector(togglePause), keyEquivalent: "")
            p.target = self
            menu.addItem(p)
            let s = NSMenuItem(title: T("■ 녹화 멈추고 저장", "■ Stop and Save"), action: #selector(stopRecording), keyEquivalent: "")
            s.target = self
            menu.addItem(s)
            return
        }
        for a in [Action.capture, .fullScreen, .delayed, .ocr, .record] {
            let i = NSMenuItem(title: a.name, action: #selector(menuAction(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = a.rawValue
            if let s = a.shortcut { i.title += "   " + s.display }
            menu.addItem(i)
            if a == .ocr { menu.addItem(.separator()) }
        }
        menu.addItem(.separator())
        if !ScreenPermission.granted {
            let p = NSMenuItem(title: T("화면 기록 허용하기…", "Allow Screen Recording…"), action: #selector(openPermission), keyEquivalent: "")
            p.target = self
            menu.addItem(p)
        }
        if !Pins.all.isEmpty {
            let c = NSMenuItem(title: T("핀 모두 닫기", "Close All Pins") + " (\(Pins.all.count))", action: #selector(closePins), keyEquivalent: "")
            c.target = self
            menu.addItem(c)
            menu.addItem(.separator())
        }
        let s = NSMenuItem(title: T("설정…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        s.target = self
        menu.addItem(s)
        menu.addItem(Updates.menuItem())
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: T("\(appName) 종료", "Quit \(appName)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let a = Action(rawValue: raw) { run(a) }
    }

    /// 단축키나 메뉴로 부른 동작. 권한이 없으면 안내 창부터.
    func run(_ a: Action) {
        print("action \(a.rawValue)"); fflush(stdout)
        guard ScreenPermission.granted else { showPermission(); return }
        switch a {
        case .capture:
            Overlay.start { [weak self] img, scale, msg in self?.done(img, scale, msg) }
        case .fullScreen where Output.after == .toolbar:
            Overlay.start(fullScreen: true) { [weak self] img, scale, msg in self?.done(img, scale, msg) }
        case .fullScreen:
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main!
            Task { @MainActor in
                do {
                    let f = try await Capture.freeze([screen])
                    if let f = f.first { done(f.image, f.scale, nil) }
                } catch { done(nil, 1, error.localizedDescription) }
            }
        case .delayed:
            countdown(Output.delay) { Overlay.start { [weak self] img, scale, msg in self?.done(img, scale, msg) } }
        case .ocr:
            Overlay.start(ocr: true) { [weak self] img, scale, msg in self?.done(img, scale, msg) }
        case .record:
            if let r = Recorder.current { r.stop() }
            else { Overlay.start(record: true) { [weak self] img, scale, msg in self?.done(img, scale, msg) } }
        }
    }

    /// 캡처가 끝나면 설정대로 복사·저장하고 한 줄로 알려 준다.
    private func done(_ img: CGImage?, _ scale: CGFloat, _ msg: String?) {
        if let img { hud.show(Output.deliver(img, scale: scale)) }
        else if let msg { hud.show(msg) }
    }

    /// 지연 캡처: 남은 초를 보여 주다가 0이 되면 시작한다. 그동안 메뉴나 툴팁을 열어 둘 수 있다.
    private func countdown(_ n: Int, then: @escaping () -> Void) {
        guard n > 0 else { hud.hideNow(); then(); return }
        hud.show(T("\(n)초 뒤에 찍어요", "Capturing in \(n)s"), seconds: 1.2)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.countdown(n - 1, then: then) }
    }

    @objc private func openPermission() { showPermission() }
    @objc private func closePins() { Pins.closeAll() }

    func showPermission() {
        if permissionWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = appName
            w.contentView = NSHostingView(rootView: PermissionView())
            w.isReleasedWhenClosed = false
            w.center()
            permissionWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        permissionWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = T("\(appName) 설정", "\(appName) Settings")
            w.contentView = NSHostingView(rootView: SettingsRoot())
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

extension Notification.Name {
    static let shortcutsChanged = Notification.Name("shortcutsChanged")
}

// MARK: - 권한 안내 창

struct PermissionView: View {
    @State private var asked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(T("화면 기록 허용이 필요해요", "Screen Recording permission needed"), systemImage: "rectangle.dashed.badge.record")
                .font(.title3.bold())
            Text(T("화면을 캡처하고 녹화하려면 macOS에서 \(appName)의 화면 기록을 허용해야 해요. 캡처한 화면은 이 Mac 밖으로 보내지 않아요.",
                   "To capture and record your screen, macOS needs you to allow Screen Recording for \(appName). Captures never leave this Mac."))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                step(1, T("아래 '허용하러 가기'를 눌러요.", "Click \"Open System Settings\" below."))
                step(2, T("시스템 설정 → 개인정보 보호 및 보안 → 화면 및 시스템 오디오 기록에서 \(appName)을 켜요.",
                          "In System Settings → Privacy & Security → Screen & System Audio Recording, turn on \(appName)."))
                step(3, T("허용은 앱을 다시 켠 뒤부터 적용돼요. '다시 시작'을 눌러요.",
                          "The permission takes effect after a restart. Click \"Restart\"."))
            }
            HStack {
                Spacer()
                Button(T("다시 시작", "Restart")) { ScreenPermission.relaunch() }
                    .disabled(!asked)
                Button(T("허용하러 가기", "Open System Settings")) {
                    ScreenPermission.request()
                    ScreenPermission.openSettings()
                    asked = true
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func step(_ n: Int, _ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.callout.bold()).foregroundStyle(.secondary)
            Text(s).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 설정 창

struct SettingsRoot: View {
    @AppStorage(Lang.key) private var language = Lang.auto.rawValue
    var body: some View { SettingsView().id(language) }
}

struct SettingsView: View {
    @AppStorage(Lang.key) private var language = Lang.auto.rawValue
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var granted = ScreenPermission.granted
    @State private var version = 0

    var body: some View {
        Form {
            Section {
                if granted {
                    Label(T("화면 기록이 허용되어 있어요", "Screen Recording is allowed"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    HStack {
                        Label(T("화면 기록 허용이 필요해요", "Screen Recording permission needed"), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(T("허용하러 가기", "Open System Settings")) { ScreenPermission.request(); ScreenPermission.openSettings() }
                        Button(T("다시 시작", "Restart")) { ScreenPermission.relaunch() }
                    }
                }
            }
            Section(T("단축키", "Shortcuts")) {
                ForEach(Action.allCases) { a in ShortcutRow(action: a) }
                    .id(version)
                Text(T("⌥ 하나만 쓰는 단축키를 쓰면 다른 앱에서 ⌥A(å), ⌥W(∑) 같은 특수문자를 칠 수 없어요.",
                       "Option-only shortcuts stop you from typing characters like å (⌥A) and ∑ (⌥W) in other apps."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            CaptureSettings()
            RecordSettingsView()
            Section(T("일반", "General")) {
                Toggle(T("로그인할 때 열기", "Open at login"), isOn: $login)
                    .onChange(of: login) { _, on in
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                        catch { login = SMAppService.mainApp.status == .enabled }
                    }
                Picker(T("언어", "Language"), selection: Binding(get: { Lang(rawValue: language) ?? .auto }, set: { Lang.choice = $0; language = $0.rawValue })) {
                    ForEach(Lang.allCases) { Text($0.name).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(NotificationCenter.default.publisher(for: .shortcutsChanged)) { _ in version += 1 }
    }
}

/// 단축키 한 줄: 이름, 지금 키(눌러서 새로 녹화), 지우기, 기본값.
struct ShortcutRow: View {
    let action: Action
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack {
            Text(action.name)
            Spacer()
            if HotKeys.shared.failed.contains(action) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help(T("이 단축키를 등록하지 못했어요. 다른 앱이 쓰고 있을 수 있어요.", "Couldn't register this shortcut. Another app may be using it."))
            }
            Button(recording ? T("키를 누르세요…", "Press keys…") : (action.shortcut?.display ?? T("없음", "None"))) {
                recording ? stop() : start()
            }
            .monospaced()
            if action.shortcut != nil {
                Button { set(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(T("단축키 지우기", "Clear shortcut"))
            } else if action.standard != nil {
                Button(T("기본값", "Default")) { set(action.standard) }
            }
        }
        .onDisappear { stop() }
    }

    private func set(_ s: Shortcut?) {
        action.shortcut = s
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
    }

    private func start() {
        recording = true
        HotKeys.shared.unregisterAll()  // 녹화하는 동안 지금 단축키가 먼저 먹지 않게
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }  // Esc: 그만두기
            if let s = HotKeys.shortcut(from: e) { stop(); set(s) }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        HotKeys.shared.registerAll()
    }
}

// MARK: - 잠깐 뜨는 표시

/// 화면 가운데 아래쪽에 1.5초 동안 짧은 글을 띄운다.
@MainActor
final class HUD {
    static let shared = HUD()
    private var panel: NSPanel?
    private var hide: DispatchWorkItem?

    func hideNow() { hide?.cancel(); panel?.orderOut(nil) }

    func show(_ text: String, seconds: Double = 1.5) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        let size = label.intrinsicContentSize
        let rect = CGRect(x: 0, y: 0, width: size.width + 36, height: size.height + 20)
        let p = panel ?? NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let bg = NSView(frame: rect)
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        bg.layer?.cornerRadius = 10
        label.frame = CGRect(x: 18, y: 10, width: size.width, height: size.height)
        bg.addSubview(label)
        p.contentView = bg
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            p.setFrame(CGRect(x: f.midX - rect.width / 2, y: f.minY + f.height * 0.18, width: rect.width, height: rect.height), display: true)
        }
        p.orderFrontRegardless()
        panel = p
        hide?.cancel()
        let w = DispatchWorkItem { [weak p] in p?.orderOut(nil) }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
}

// MARK: - 캡처 설정

struct CaptureSettings: View {
    @State private var after = Output.after
    @State private var freeze = Output.freezeScreen
    @State private var format = Output.format
    @State private var folder = Output.folder
    @State private var delay = Output.delay

    var body: some View {
        Section(T("캡처한 뒤", "After capture")) {
            Picker(T("영역을 고르면", "After picking an area"), selection: $after) {
                ForEach(AfterCapture.allCases) { Text($0.name).tag($0) }
            }
            .onChange(of: after) { _, v in Output.after = v }
            Toggle(T("고르는 동안 화면 멈추기", "Freeze the screen while picking"), isOn: $freeze)
                .onChange(of: freeze) { _, v in Output.freezeScreen = v }
            Text(freeze ? T("⌥A 를 누른 순간의 화면을 찍어요. 영상은 멈춘 채로 보여요.", "Captures the screen as it was when you pressed ⌥A. Videos look paused.")
                        : T("영상도 계속 움직이고, 손을 뗀 순간의 화면을 찍어요.", "Videos keep playing; captures the moment you let go."))
                .font(.caption).foregroundStyle(.secondary)
            if after == .toolbar {
                Text(T("고른 영역은 바로 복사돼요. 편집한 뒤에는 ⌘S 로 저장하고 복사하거나, Enter 로 복사만 해요. 주석은 숫자 키 1–6 으로 골라요.",
                       "The area is copied right away. After editing, ⌘S saves and copies, Enter only copies. Pick annotation tools with keys 1–6."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            do {
                Picker(T("형식", "Format"), selection: $format) {
                    ForEach(ImageFormat.allCases) { Text($0.rawValue.uppercased()).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: format) { _, v in Output.format = v }
                HStack {
                    Text(T("저장할 곳", "Save to"))
                    Spacer()
                    Text(folder.lastPathComponent).foregroundStyle(.secondary)
                    Button(T("바꾸기…", "Change…")) { pick() }
                }
            }
            Picker(T("지연 캡처", "Delayed capture"), selection: $delay) {
                ForEach([3, 5, 10], id: \.self) { Text(T("\($0)초", "\($0) s")).tag($0) }
            }
            .onChange(of: delay) { _, v in Output.delay = v }
        }
    }

    private func pick() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = folder
        p.prompt = T("고르기", "Choose")
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { folder = u; Output.folder = u }
    }
}

struct RecordSettingsView: View {
    @State private var system = RecordSettings.systemAudio
    @State private var mic = RecordSettings.microphone
    @State private var clicks = RecordSettings.showClicks
    @State private var reveal = RecordSettings.revealWhenDone
    @State private var fps = RecordSettings.fps

    var body: some View {
        Section(T("녹화", "Recording")) {
            Toggle(T("시스템 소리 녹음", "Record system audio"), isOn: $system).onChange(of: system) { _, v in RecordSettings.systemAudio = v }
            Toggle(T("마이크 녹음", "Record the microphone"), isOn: $mic).onChange(of: mic) { _, v in RecordSettings.microphone = v }
            Toggle(T("마우스 클릭 표시", "Show mouse clicks"), isOn: $clicks).onChange(of: clicks) { _, v in RecordSettings.showClicks = v }
            Picker(T("초당 프레임", "Frame rate"), selection: $fps) {
                Text("30").tag(30); Text("60").tag(60)
            }
            .pickerStyle(.segmented)
            .onChange(of: fps) { _, v in RecordSettings.fps = v }
            Toggle(T("끝나면 Finder에서 보여 주기", "Show in Finder when done"), isOn: $reveal).onChange(of: reveal) { _, v in RecordSettings.revealWhenDone = v }
            Text(T("⌥W 로 영역을 고르고 Enter 를 누르면 바로 시작해요. 메뉴 막대의 빨간 버튼이나 ⌥W 로 멈춰요. MP4 로 저장해요.",
                   "Pick an area with ⌥W and press Enter to start recording. Stop with the red menu bar button or ⌥W. Saved as MP4."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
