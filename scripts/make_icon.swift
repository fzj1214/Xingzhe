// 画「醒着」的 App 图标，输出 iconutil 需要的 .iconset 目录。
// 用法：swift scripts/make_icon.swift build/AppIcon.iconset
//
// 版式按 macOS 图标规范：1024 画布上主体 824×824 居中，连续圆角（超椭圆）轮廓，
// 主体下方一层柔和投影；底色是暖橙渐变，中间一只冒热气的白色杯子（SF Symbol）。
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.removeItem(at: outDir)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

/// 超椭圆 |x/a|^n + |y/b|^n = 1，n = 5 时接近 Apple 图标的连续圆角
func squircle(_ rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = rect.midX + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = rect.midY + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = g
    let ctx = g.cgContext
    let s = CGFloat(pixels)
    let body = CGRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
    let shape = squircle(body)

    // 投影：先用实色填一遍带阴影的轮廓，再在上面画渐变
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03,
                  color: NSColor.black.withAlphaComponent(0.30).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor(srgbRed: 0.93, green: 0.52, blue: 0.19, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 暖橙渐变底色（上浅下深），左上角再叠一层淡淡的高光
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let base = CGGradient(colorsSpace: space, colors: [
        NSColor(srgbRed: 1.00, green: 0.77, blue: 0.42, alpha: 1).cgColor,
        NSColor(srgbRed: 0.93, green: 0.50, blue: 0.17, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(base, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.minY), options: [])
    let glow = CGGradient(colorsSpace: space, colors: [
        NSColor.white.withAlphaComponent(0.28).cgColor,
        NSColor.white.withAlphaComponent(0).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: body.minX + body.width * 0.3, y: body.maxY - body.height * 0.2),
                           startRadius: 0, endCenter: CGPoint(x: body.minX + body.width * 0.3, y: body.maxY - body.height * 0.2),
                           endRadius: body.width * 0.75, options: [])
    ctx.restoreGState()

    // 杯子：白色 SF Symbol，带很浅的投影，视觉中心略低于几何中心
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.40, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "cup.and.heat.waves.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let size = symbol.size
        let origin = CGPoint(x: body.midX - size.width / 2, y: body.midY - size.height / 2 - s * 0.01)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.02,
                      color: NSColor(srgbRed: 0.55, green: 0.25, blue: 0.05, alpha: 0.35).cgColor)
        symbol.draw(in: CGRect(origin: origin, size: size))
        ctx.restoreGState()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, pixels) in entries {
    try render(pixels: pixels).write(to: outDir.appendingPathComponent("\(name).png"))
}
print("图标：\(entries.count) 个尺寸 -> \(outDir.path)")
