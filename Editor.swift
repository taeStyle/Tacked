// 3단계: 영역을 고른 뒤 뜨는 편집 화면과 미니 툴바.
// 고른 그림 위에 주석을 달고, Enter 로 복사하거나 ⌘S 로 저장(복사도 함께)한다.
// 화면에 그리는 코드와 결과 그림을 만드는 코드가 같은 함수(Marks.draw)를 써서 보이는 그대로 나온다.
import AppKit
import CoreImage

enum Tool: Int, CaseIterable {
    case rect, arrow, text, mosaic, number, highlight
    var symbol: String {
        switch self {
        case .rect: "rectangle"
        case .arrow: "arrow.up.right"
        case .text: "textformat"
        case .mosaic: "checkerboard.rectangle"
        case .number: "1.circle"
        case .highlight: "highlighter"
        }
    }
    var name: String {
        switch self {
        case .rect: T("사각형", "Rectangle")
        case .arrow: T("화살표", "Arrow")
        case .text: T("텍스트", "Text")
        case .mosaic: T("모자이크", "Mosaic")
        case .number: T("번호", "Number")
        case .highlight: T("형광펜", "Highlighter")
        }
    }
}

/// 주석 하나. 좌표는 편집 영역 안의 포인트(왼쪽 위 기준).
enum Mark {
    case rect(CGRect, NSColor)
    case arrow(CGPoint, CGPoint, NSColor)
    case text(String, CGPoint, NSColor)
    case mosaic(CGRect)
    case number(Int, CGPoint, NSColor)
    case highlight([CGPoint], NSColor)
}

let markColors: [NSColor] = [
    NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1),
    NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1),
    NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1),
    NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1),
    NSColor(srgbRed: 0.10, green: 0.10, blue: 0.10, alpha: 1),
]

enum Marks {
    static let textFont = NSFont.systemFont(ofSize: 20, weight: .bold)

    static func textAttrs(_ c: NSColor) -> [NSAttributedString.Key: Any] {
        let sh = NSShadow()
        sh.shadowColor = (c.brightnessComponentSafe < 0.4 ? NSColor.white : NSColor.black).withAlphaComponent(0.45)
        sh.shadowBlurRadius = 2
        sh.shadowOffset = .zero
        return [.font: textFont, .foregroundColor: c, .shadow: sh]
    }

    /// 뒤집힌(왼쪽 위 기준) 좌표에서 그림을 바로 서게 그린다.
    static func drawImage(_ img: CGImage, in r: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: r.minY + r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .none
        ctx.draw(img, in: r)
        ctx.restoreGState()
    }

    /// 주석 하나를 그린다. 현재 NSGraphicsContext 가 뒤집힌 ctx 여야 한다(글자 때문에).
    static func draw(_ m: Mark, pixelated: CGImage?, size: CGSize, _ ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        switch m {
        case .rect(let r, let c):
            ctx.setStrokeColor(c.cgColor)
            ctx.setLineWidth(3)
            ctx.setLineJoin(.round)
            ctx.addPath(CGPath(roundedRect: r.standardized, cornerWidth: 2, cornerHeight: 2, transform: nil))
            ctx.strokePath()
        case .arrow(let a, let b, let c):
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 1 else { return }
            let ang = atan2(b.y - a.y, b.x - a.x)
            let head = min(20, max(10, len * 0.4))
            let back = CGPoint(x: b.x - cos(ang) * head * 0.8, y: b.y - sin(ang) * head * 0.8)
            ctx.setStrokeColor(c.cgColor)
            ctx.setFillColor(c.cgColor)
            ctx.setLineWidth(4)
            ctx.setLineCap(.round)
            ctx.move(to: a); ctx.addLine(to: back); ctx.strokePath()
            ctx.move(to: b)
            ctx.addLine(to: CGPoint(x: b.x - cos(ang - 0.45) * head, y: b.y - sin(ang - 0.45) * head))
            ctx.addLine(to: CGPoint(x: b.x - cos(ang + 0.45) * head, y: b.y - sin(ang + 0.45) * head))
            ctx.closePath(); ctx.fillPath()
        case .text(let s, let p, let c):
            NSAttributedString(string: s, attributes: textAttrs(c)).draw(at: p)
        case .mosaic(let r):
            guard let pix = pixelated else { return }
            ctx.clip(to: r.standardized)
            drawImage(pix, in: CGRect(origin: .zero, size: size), ctx)
        case .number(let n, let p, let c):
            let d: CGFloat = 28
            let circle = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
            ctx.setFillColor(c.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: circle.insetBy(dx: 1, dy: 1))
            let t = NSAttributedString(string: "\(n)", attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .bold),
                .foregroundColor: c.brightnessComponentSafe > 0.75 ? NSColor.black : NSColor.white])
            let sz = t.size()
            t.draw(at: CGPoint(x: p.x - sz.width / 2, y: p.y - sz.height / 2))
        case .highlight(let pts, let c):
            guard let f = pts.first else { return }
            // 어두운 바탕에서도 보이게 곱하기 대신 반투명으로 칠한다
            ctx.setStrokeColor(c.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(18)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.move(to: f)
            for p in pts.dropFirst() { ctx.addLine(to: p) }
            if pts.count == 1 { ctx.addLine(to: f) }
            ctx.strokePath()
        }
    }

    /// 모자이크용: 그림 전체를 미리 픽셀화해 둔다. 모자이크 주석은 이 그림을 그 자리만 잘라 보여 준다.
    static func pixelate(_ img: CGImage, scale: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: img)
        let out = ci.clampedToExtent()
            .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(8, 9 * scale), kCIInputCenterKey: CIVector(x: 0, y: 0)])
            .cropped(to: ci.extent)
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(out, from: ci.extent)
    }

    /// 주석을 얹은 결과 그림. 주석이 없으면 원본 그대로.
    static func render(base: CGImage, scale: CGFloat, marks: [Mark], pixelated: CGImage?) -> CGImage {
        guard !marks.isEmpty else { return base }
        let w = base.width, h = base.height
        let spaces = [base.colorSpace, CGColorSpace(name: CGColorSpace.sRGB)].compactMap { $0 }
        for cs in spaces {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            let size = CGSize(width: CGFloat(w) / scale, height: CGFloat(h) / scale)
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: scale, y: -scale)
            drawImage(base, in: CGRect(origin: .zero, size: size), ctx)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            for m in marks { draw(m, pixelated: pixelated, size: size, ctx) }
            NSGraphicsContext.restoreGraphicsState()
            if let out = ctx.makeImage() { return out }
        }
        return base
    }
}

extension NSColor {
    var brightnessComponentSafe: CGFloat { (usingColorSpace(.sRGB) ?? self).brightnessComponent }
}

// MARK: - 편집 영역

/// 고른 그림을 그대로 보여 주고 그 위에 주석을 단다. 좌표는 왼쪽 위 기준.
final class EditorView: NSView, NSTextFieldDelegate {
    let base: CGImage
    let scale: CGFloat
    private(set) var pixelated: CGImage?
    var marks: [Mark] = [] { didSet { needsDisplay = true; onChange?() } }
    var tool: Tool = .rect { didSet { commitText(); window?.invalidateCursorRects(for: self); onChange?() } }
    var color: NSColor = markColors[0] { didSet { onChange?() } }
    var onChange: (() -> Void)?
    /// 이 캡처에서 처음 편집하려 할 때 부른다. 받은 함수를 부르면 편집을 이어 간다.
    var onFirstEdit: ((@escaping () -> Void) -> Void)?
    private var noticed = false
    private var draft: Mark?
    private var startPoint: CGPoint?
    private var field: NSTextField?

    init(frame: CGRect, base: CGImage, scale: CGFloat) {
        self.base = base; self.scale = scale
        super.init(frame: frame)
        pixelated = Marks.pixelate(base, scale: scale)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: tool == .text ? .iBeam : .crosshair) }

    private var nextNumber: Int {
        marks.reduce(1) { n, m in if case .number = m { return n + 1 }; return n }
    }

    override func draw(_ dirty: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Marks.drawImage(base, in: bounds, ctx)
        for m in marks { Marks.draw(m, pixelated: pixelated, size: bounds.size, ctx) }
        if let d = draft { Marks.draw(d, pixelated: pixelated, size: bounds.size, ctx) }
    }

    private func point(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }

    private func box(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    override func mouseDown(with e: NSEvent) {
        let hadField = field != nil
        commitText()
        let p = point(e)
        if !noticed, !Output.hideEditNotice, let ask = onFirstEdit {
            // 확인하면 번호와 글자는 누른 자리에 바로 넣는다. 끌어서 그리는 도구는 다시 끌면 된다
            ask { [weak self] in
                self?.noticed = true
                self?.place(at: p)
            }
            return
        }
        switch tool {
        case .text where hadField: break
        case .text, .number: place(at: p)
        default:
            startPoint = p
            draft = make(p, p)
        }
    }

    /// 한 번 눌러서 넣는 주석(번호, 글자).
    private func place(at p: CGPoint) {
        switch tool {
        case .text: beginText(at: p)
        case .number: marks.append(.number(nextNumber, p, color))
        default: break
        }
    }

    override func mouseDragged(with e: NSEvent) {
        guard let s = startPoint else { return }
        let p = point(e)
        if case .highlight(var pts, let c) = draft {
            // Shift 를 누르면 곧은 줄
            if e.modifierFlags.contains(.shift) { pts = [s, CGPoint(x: p.x, y: s.y)] } else { pts.append(p) }
            draft = .highlight(pts, c)
        } else {
            draft = make(s, p)
        }
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        defer { draft = nil; startPoint = nil; needsDisplay = true }
        guard let d = draft else { return }
        switch d {
        case .rect(let r, _), .mosaic(let r): if r.width < 3 && r.height < 3 { return }
        case .arrow(let a, let b, _): if hypot(b.x - a.x, b.y - a.y) < 6 { return }
        default: break
        }
        marks.append(d)
    }

    private func make(_ a: CGPoint, _ b: CGPoint) -> Mark? {
        switch tool {
        case .rect: .rect(box(a, b), color)
        case .arrow: .arrow(a, b, color)
        case .mosaic: .mosaic(box(a, b))
        case .highlight: .highlight([a], color)
        default: nil
        }
    }

    func undo() {
        if field != nil { discardText(); return }
        if !marks.isEmpty { marks.removeLast() }
    }

    // 글자: 누른 자리에 입력 칸을 띄우고, Return 이나 다른 곳을 누르면 주석이 된다.
    private func beginText(at p: CGPoint) {
        let f = NSTextField(frame: CGRect(x: p.x - 2, y: p.y - 14, width: 60, height: 28))
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = Marks.textFont
        f.textColor = color
        f.delegate = self
        f.cell?.isScrollable = true
        f.placeholderString = T("글자", "Text")
        addSubview(f)
        field = f
        window?.makeFirstResponder(f)
    }

    func controlTextDidChange(_ n: Notification) {
        guard let f = field else { return }
        let w = NSAttributedString(string: f.stringValue, attributes: Marks.textAttrs(color)).size().width
        f.frame.size.width = max(60, w + 16)
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { discardText(); return true }
        if sel == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        return false
    }

    func controlTextDidEndEditing(_ n: Notification) { commitText() }

    func commitText() {
        guard let f = field else { return }
        field = nil
        let s = f.stringValue.trimmingCharacters(in: .whitespaces)
        // 입력 칸 안의 글자 자리와 같은 곳에 그린다
        let h = NSAttributedString(string: "가", attributes: Marks.textAttrs(color)).size().height
        let p = CGPoint(x: f.frame.minX + 2, y: f.frame.midY - h / 2)
        f.removeFromSuperview()
        if !s.isEmpty { marks.append(.text(s, p, f.textColor ?? color)) }
        window?.makeFirstResponder(superview)
    }

    private func discardText() {
        guard let f = field else { return }
        field = nil
        f.removeFromSuperview()
        window?.makeFirstResponder(superview)
    }

    var isEditingText: Bool { field != nil }

    /// 결과 그림(주석 포함).
    func result() -> CGImage {
        commitText()
        return Marks.render(base: base, scale: scale, marks: marks, pixelated: pixelated)
    }
}

// MARK: - 미니 툴바

final class Toolbar: NSVisualEffectView {
    private unowned let editor: EditorView
    private var toolButtons: [NSButton] = []
    private var colorButtons: [NSButton] = []
    private var undoButton: NSButton!
    private let actions: (close: () -> Void, save: () -> Void, copy: () -> Void, pin: () -> Void, text: () -> Void)

    init(editor: EditorView, close: @escaping () -> Void, save: @escaping () -> Void, copy: @escaping () -> Void,
         pin: @escaping () -> Void, text: @escaping () -> Void) {
        self.editor = editor
        self.actions = (close, save, copy, pin, text)
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true

        var items: [NSView] = []
        for t in Tool.allCases {
            let b = button(t.symbol, tip: "\(t.name) (\(t.rawValue + 1))", tag: t.rawValue, action: #selector(pickTool))
            toolButtons.append(b); items.append(b)
        }
        items.append(gap())
        for (i, _) in markColors.enumerated() {
            let b = NSButton(frame: .zero)
            b.isBordered = false
            b.tag = i
            b.target = self
            b.action = #selector(pickColor)
            b.widthAnchor.constraint(equalToConstant: 20).isActive = true
            b.heightAnchor.constraint(equalToConstant: 28).isActive = true
            colorButtons.append(b); items.append(b)
        }
        items.append(gap())
        undoButton = button("arrow.uturn.backward", tip: T("되돌리기 (⌘Z)", "Undo (⌘Z)"), action: #selector(undo))
        items.append(undoButton)
        items.append(gap())
        items.append(button("pin", tip: T("화면에 띄워 두기 (P)", "Pin to screen (P)"), action: #selector(pinTapped)))
        items.append(button("text.viewfinder", tip: T("텍스트 추출 (T)", "Extract text (T)"), action: #selector(textTapped)))
        items.append(gap())
        items.append(button("xmark", tip: T("닫기 (Esc)", "Close (Esc)"), action: #selector(Toolbar.closeTapped)))
        items.append(button("square.and.arrow.down", tip: T("파일로 저장하고 복사 (⌘S)", "Save to a file and copy (⌘S)"), action: #selector(Toolbar.saveTapped)))
        let copy = button("doc.on.doc.fill", tip: T("클립보드에 복사 (Enter)", "Copy to clipboard (Enter)"), action: #selector(copyOut))
        copy.contentTintColor = NSColor(red: 1, green: 0.62, blue: 0.25, alpha: 1)
        items.append(copy)

        let stack = NSStackView(views: items)
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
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

    private func button(_ symbol: String, tip: String, tag: Int = 0, action: Selector) -> NSButton {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        let b = NSButton(image: img ?? NSImage(), target: self, action: action)
        b.isBordered = false
        b.toolTip = tip
        b.tag = tag
        b.contentTintColor = .white
        b.wantsLayer = true
        b.layer?.cornerRadius = 6
        b.widthAnchor.constraint(equalToConstant: 30).isActive = true
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    private func gap() -> NSView {
        let v = NSBox()
        v.boxType = .separator
        v.widthAnchor.constraint(equalToConstant: 9).isActive = true
        v.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return v
    }

    private func dot(_ c: NSColor, selected: Bool) -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            if selected {
                NSColor.white.setStroke()
                let ring = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)); ring.lineWidth = 1.5; ring.stroke()
            }
            c.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 4, dy: 4)).fill()
            return true
        }
    }

    func refresh() {
        for b in toolButtons {
            b.layer?.backgroundColor = b.tag == editor.tool.rawValue ? NSColor.white.withAlphaComponent(0.22).cgColor : nil
        }
        for b in colorButtons {
            let c = markColors[b.tag]
            b.image = dot(c, selected: c == editor.color)
            b.toolTip = T("색", "Color")
        }
        undoButton.isEnabled = !editor.marks.isEmpty
    }

    @objc private func pickTool(_ b: NSButton) { editor.tool = Tool(rawValue: b.tag) ?? .rect }
    @objc private func pickColor(_ b: NSButton) { editor.color = markColors[b.tag] }
    @objc private func undo() { editor.undo() }
    @objc private func closeTapped() { actions.close() }
    @objc private func saveTapped() { actions.save() }
    @objc private func copyOut() { actions.copy() }
    @objc private func pinTapped() { actions.pin() }
    @objc private func textTapped() { actions.text() }
}

// MARK: - 저장 안내

/// 처음 편집할 때 뜨는 안내. 화면 전체를 덮어 뒤쪽 클릭을 막고, 카드만 보인다.
final class EditNotice: NSView {
    let card = NSVisualEffectView()
    let checkbox = NSButton(checkboxWithTitle: T("앞으로 보지 않기", "Don't show this again"), target: nil, action: nil)
    private let onConfirm: (Bool) -> Void

    /// onConfirm 에는 "앞으로 보지 않기"를 골랐는지를 넘긴다.
    init(frame: CGRect, onConfirm: @escaping (Bool) -> Void) {
        self.onConfirm = onConfirm
        super.init(frame: frame)
        card.material = .hudWindow
        card.blendingMode = .behindWindow
        card.state = .active
        card.appearance = NSAppearance(named: .darkAqua)
        card.wantsLayer = true
        card.layer?.cornerRadius = 11
        card.layer?.masksToBounds = true

        let title = NSTextField(labelWithString: T("편집한 뒤에는 저장 버튼을 눌러 주세요", "Press Save when you finish editing"))
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        let body = NSTextField(wrappingLabelWithString: T(
            "지금 클립보드에는 편집 전 그림이 있어요. 메뉴의 저장(⌘S)을 누르면 편집한 그림이 파일로 저장되고 클립보드에도 복사돼요.",
            "The clipboard has the picture without your edits. Save (⌘S) in the toolbar saves the edited picture to a file and copies it too."))
        body.font = .systemFont(ofSize: 12.5)
        body.textColor = .secondaryLabelColor
        body.isSelectable = false
        body.preferredMaxLayoutWidth = 320
        let ok = NSButton(title: T("확인", "OK"), target: self, action: #selector(confirm))
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [checkbox, spacer, ok])
        let stack = NSStackView(views: [title, body, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(14, after: body)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 14, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            body.widthAnchor.constraint(equalToConstant: 320), row.widthAnchor.constraint(equalToConstant: 320),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor), stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor), stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
        card.setFrameSize(stack.fittingSize)
        addSubview(card)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    // 뒤쪽(고르는 화면)으로 넘기지 않는다
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}

    @objc func confirm() { onConfirm(checkbox.state == .on) }
}
