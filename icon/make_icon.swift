// icon/AppIcon.png(1024px)를 그린다: 남색 둥근 사각형 위에 흰 선택 모서리 4개와, 오른쪽 위에 꽂힌 빨간 압정.
// 실행: swift icon/make_icon.swift
import AppKit

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
// 좌표: 아래가 0. macOS 아이콘 격자처럼 824px 판을 가운데 둔다.
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
let platePath = CGPath(roundedRect: plate, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(platePath); ctx.setFillColor(rgb(0x2E3A8C)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(platePath); ctx.clip()
let g = CGGradient(colorsSpace: cs, colors: [rgb(0x4B5BE0), rgb(0x2B3394)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(g, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
ctx.restoreGState()

// 캡처 영역: 흰 모서리 괄호 4개 + 안쪽 옅은 판
let r = CGRect(x: 215, y: 215, width: 480, height: 420)
ctx.setFillColor(rgb(0xFFFFFF, 0.14))
ctx.addPath(CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil)); ctx.fillPath()
ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.setLineWidth(34); ctx.setLineCap(.round); ctx.setLineJoin(.round)
let L: CGFloat = 110
for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
    ctx.move(to: CGPoint(x: x + dx * L, y: y)); ctx.addLine(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x, y: y + dy * L))
}
ctx.strokePath()

// 압정: 오른쪽 위 모서리에 비스듬히 꽂힌다. 바늘 끝이 모서리, 머리는 바깥 위쪽.
let tip = CGPoint(x: r.maxX - 30, y: r.maxY - 30)
let k: CGFloat = 0.72            // 압정 크기
let ang: CGFloat = .pi / 4            // 바늘이 오른쪽 위로 뻗는 방향
let dir = CGPoint(x: cos(ang), y: sin(ang))
func at(_ d: CGFloat) -> CGPoint { CGPoint(x: tip.x + dir.x * d * k, y: tip.y + dir.y * d * k) }
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: rgb(0x000000, 0.35))
// 바늘
ctx.setStrokeColor(rgb(0xE6E8EF)); ctx.setLineWidth(16 * k); ctx.setLineCap(.round)
ctx.move(to: tip); ctx.addLine(to: at(95)); ctx.strokePath()
// 목(좁은 원통)과 머리(둥근 원판)를 바늘 방향으로 돌려 그린다
ctx.translateBy(x: at(95).x, y: at(95).y); ctx.rotate(by: ang - .pi / 2); ctx.scaleBy(x: k, y: k)
ctx.setFillColor(rgb(0xE5372F))
ctx.addPath(CGPath(roundedRect: CGRect(x: -95, y: 0, width: 190, height: 36), cornerWidth: 18, cornerHeight: 18, transform: nil)); ctx.fillPath()
ctx.addPath(CGPath(roundedRect: CGRect(x: -48, y: 30, width: 96, height: 90), cornerWidth: 22, cornerHeight: 22, transform: nil)); ctx.fillPath()
let head = CGRect(x: -115, y: 110, width: 230, height: 70)
ctx.addPath(CGPath(roundedRect: head, cornerWidth: 35, cornerHeight: 35, transform: nil)); ctx.fillPath()
ctx.restoreGState()
// 머리 윗면 빛
ctx.saveGState()
ctx.translateBy(x: at(95).x, y: at(95).y); ctx.rotate(by: ang - .pi / 2); ctx.scaleBy(x: k, y: k)
ctx.setFillColor(rgb(0xFF7A70))
ctx.addPath(CGPath(roundedRect: CGRect(x: -95, y: 150, width: 150, height: 18), cornerWidth: 9, cornerHeight: 9, transform: nil)); ctx.fillPath()
ctx.setFillColor(rgb(0xFF6A60))
ctx.addPath(CGPath(roundedRect: CGRect(x: -30, y: 45, width: 20, height: 62), cornerWidth: 10, cornerHeight: 10, transform: nil)); ctx.fillPath()
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon/AppIcon.png")
try! rep.representation(using: .png, properties: [:])!.write(to: out)
print("wrote \(out.path)")
