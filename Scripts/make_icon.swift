// 앱 아이콘(.iconset PNG들)을 AppKit 으로 직접 그린다. 외부 이미지/도구 불필요.
// 사용: make_icon <출력 .iconset 디렉터리>
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS 아이콘 그리드: 1024 캔버스 중 824 영역, 모서리 반경 ≈ 185
    let inset = s * 100 / 1024
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.2237
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // 그림자
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = s * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.008)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor(calibratedRed: 0.10, green: 0.70, blue: 0.40, alpha: 1).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    // 배경 그라데이션
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.20, green: 0.84, blue: 0.48, alpha: 1),
        NSColor(calibratedRed: 0.05, green: 0.62, blue: 0.36, alpha: 1),
    ])!
    gradient.draw(in: path, angle: -90)

    // 책 심볼
    let symbolNames = ["character.book.closed.fill", "book.closed.fill"]
    let pointSize = rect.width * 0.52
    var drewSymbol = false
    for name in symbolNames {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { continue }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        guard let img = base.withSymbolConfiguration(config) else { continue }
        let imgSize = img.size
        let scale = min(rect.width * 0.58 / imgSize.width, rect.height * 0.58 / imgSize.height)
        let w = imgSize.width * scale, h = imgSize.height * scale
        let target = NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        img.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1)
        drewSymbol = true
        break
    }
    if !drewSymbol {
        let text = "사전" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: rect.width * 0.34, weight: .heavy),
            .foregroundColor: NSColor.white,
        ]
        let ts = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: rect.midX - ts.width / 2, y: rect.midY - ts.height / 2), withAttributes: attrs)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, size) in specs {
    let url = URL(fileURLWithPath: outDir).appendingPathComponent("\(name).png")
    try! render(size: size).write(to: url)
}
print("iconset written to \(outDir)")
