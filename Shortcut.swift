// 전역 단축키. 단축키 값(Shortcut)과 Carbon 으로 등록하기(HotKeys). Dranslate 에서 가져와 여러 개를 등록하게 바꿨다.
import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    /// 키 자리 번호(가상 키 코드)와 Carbon 보조 키 값.
    var keyCode: UInt32
    var mods: UInt32
    /// 화면에 보일 키 이름. 예: "E"
    var key: String

    static let cmd: UInt32 = 256, shift: UInt32 = 512, option: UInt32 = 2048, control: UInt32 = 4096


    var display: String {
        var s = ""
        if mods & Shortcut.control != 0 { s += "⌃" }
        if mods & Shortcut.option != 0 { s += "⌥" }
        if mods & Shortcut.shift != 0 { s += "⇧" }
        if mods & Shortcut.cmd != 0 { s += "⌘" }
        return s + key
    }

    /// ⌃, ⌥, ⌘ 가운데 하나는 있어야 한다. ⇧ 만으로는 글자를 칠 때 겹친다.
    var isUsable: Bool { mods & (Shortcut.cmd | Shortcut.option | Shortcut.control) != 0 }

    /// macOS 가 이미 쓰는 조합이면 그 쓰임새를 알려 준다.
    var systemUse: String? {
        let c = Shortcut.cmd, s = Shortcut.shift, o = Shortcut.option, ct = Shortcut.control
        let taken: [(UInt32, String, String, String)] = [
            (ct | c, "Q", "화면 잠금", "Lock Screen"), (ct | c, "F", "전체 화면", "Full screen"),
            (ct | c, "D", "사전에서 찾아보기", "Look Up"), (ct | c, "Space", "이모티콘", "Emoji & Symbols"),
            (c, "Space", "Spotlight", "Spotlight"), (c, "Tab", "앱 바꾸기", "App Switcher"),
            (c | s, "3", "화면 찍기", "Screenshot"), (c | s, "4", "화면 찍기", "Screenshot"),
            (c | s, "5", "화면 찍기", "Screenshot"), (o | c, "D", "Dock 가리기", "Hide Dock"),
            (o | c, "Esc", "강제 종료", "Force Quit"), (c, "Q", "앱 종료", "Quit"),
            (c, "W", "창 닫기", "Close window"), (c, "C", "복사", "Copy"), (c, "V", "붙여 넣기", "Paste"),
            (c, "X", "오려 두기", "Cut"), (c, "Z", "실행 취소", "Undo"), (c, "A", "전체 선택", "Select All"),
            (c, "H", "가리기", "Hide"), (c, "M", "창 작게", "Minimize"),
        ]
        return taken.first { $0.0 == mods && $0.1 == key }.map { T($0.2, $0.3) }
    }
}

/// Tacked가 단축키로 하는 일. 기본값은 iShot 과 같은 ⌥A, ⌥W. 나머지는 설정에서 정한다.
enum Action: String, CaseIterable, Identifiable {
    case capture, record, fullScreen, delayed, ocr
    var id: String { rawValue }
    var name: String {
        switch self {
        case .capture: return T("영역·창 캡처", "Capture Area or Window")
        case .record: return T("화면 녹화 시작·정지", "Start or Stop Recording")
        case .fullScreen: return T("전체 화면 캡처", "Capture Full Screen")
        case .delayed: return T("지연 캡처", "Delayed Capture")
        case .ocr: return T("텍스트 추출", "Extract Text")
        }
    }
    var standard: Shortcut? {
        switch self {
        case .capture: return Shortcut(keyCode: UInt32(kVK_ANSI_A), mods: Shortcut.option, key: "A")
        case .record: return Shortcut(keyCode: UInt32(kVK_ANSI_W), mods: Shortcut.option, key: "W")
        default: return nil
        }
    }
    /// 지운 단축키는 빈 값으로 저장해 기본값이 되살아나지 않게 한다.
    var shortcut: Shortcut? {
        get {
            guard let d = UserDefaults.standard.data(forKey: "shortcut." + rawValue) else { return standard }
            return try? JSONDecoder().decode(Shortcut.self, from: d)
        }
        nonmutating set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "shortcut." + rawValue) }
    }
}

/// 여러 전역 단축키를 Carbon RegisterEventHotKey 로 등록한다. 손쉬운 사용 권한이 필요 없다.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    var onPress: ((Action) -> Void)?
    private var refs: [Action: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    /// 등록에 실패한(다른 앱이 쓰고 있거나 macOS 가 막은) 동작.
    private(set) var failed: Set<Action> = []

    func registerAll() {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let all = Action.allCases
                if id.id == HotKeys.escapeID { DispatchQueue.main.async { HotKeys.shared.onEscape?() } }
                else if Int(id.id) < all.count { let a = all[Int(id.id)]; DispatchQueue.main.async { HotKeys.shared.onPress?(a) } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        for r in refs.values { UnregisterEventHotKey(r) }
        refs = [:]; failed = []
        for (i, a) in Action.allCases.enumerated() {
            guard let s = a.shortcut else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x5441_434B), id: UInt32(i))  // 'TACK'
            let st = RegisterEventHotKey(s.keyCode, s.mods, id, GetApplicationEventTarget(), 0, &ref)
            if st == noErr, let ref { refs[a] = ref } else { failed.insert(a); print("hotkey \(a.rawValue) \(s.display) failed: \(st)") }
        }
    }

    /// 고르는 화면이 떠 있는 동안만 Esc 를 잡는다. 다른 앱이 앞에 있어도 Esc 로 취소할 수 있게.
    static let escapeID: UInt32 = 99
    var onEscape: (() -> Void)?
    private var escapeRef: EventHotKeyRef?
    func grabEscape() {
        guard escapeRef == nil else { return }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x5441_434B), id: HotKeys.escapeID)
        if RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &ref) == noErr { escapeRef = ref }
    }
    func releaseEscape() {
        if let r = escapeRef { UnregisterEventHotKey(r) }
        escapeRef = nil; onEscape = nil
    }

    func unregisterAll() { for r in refs.values { UnregisterEventHotKey(r) }; refs = [:] }

    static let keyNames: [Int: String] = {
        let order = "ASDFHGZXCV_BQWERYT123465=97-80]OU[IP_LJ'K;\\,/NM.__`"
        var d: [Int: String] = [:]
        for (i, c) in order.enumerated() where c != "_" { d[i] = String(c) }
        return d
    }()

    /// 키보드 이벤트를 단축키로 바꾼다. 쓸 수 없는 키면 nil.
    static func shortcut(from e: NSEvent) -> Shortcut? {
        var mods: UInt32 = 0
        let f = e.modifierFlags
        if f.contains(.command) { mods |= Shortcut.cmd }
        if f.contains(.shift) { mods |= Shortcut.shift }
        if f.contains(.option) { mods |= Shortcut.option }
        if f.contains(.control) { mods |= Shortcut.control }
        let names: [Int: String] = [kVK_Space: "Space", kVK_Tab: "Tab", kVK_Return: "↩",
                                    kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
                                    kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        let code = Int(e.keyCode)
        // 한글 입력 상태에서도 같은 이름이 나오도록 글자가 아니라 키 자리로 이름을 정한다
        guard let key = names[code] ?? keyNames[code] else { return nil }
        let s = Shortcut(keyCode: UInt32(code), mods: mods, key: key)
        return s.isUsable ? s : nil
    }
}
