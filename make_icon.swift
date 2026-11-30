// 生成 Vela 黑白灰极简抽象双帆应用图标 (纯中性黑白灰, 无彩色饱和度)
// 用法: swift make_icon.swift <iconset目录> <输出.icns>

import AppKit
import CoreGraphics

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func makeSquirclePath(in rect: CGRect, cornerRadius r: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY
    let c = min(r * 1.16, min(rect.width, rect.height) * 0.5)
    let p1 = r * 0.56, p2 = r * 0.16

    path.move(to: CGPoint(x: minX + c, y: maxY))
    path.addLine(to: CGPoint(x: maxX - c, y: maxY))
    path.addCurve(to: CGPoint(x: maxX, y: maxY - c),
                  control1: CGPoint(x: maxX - p1, y: maxY),
                  control2: CGPoint(x: maxX, y: maxY - p2))

    path.addLine(to: CGPoint(x: maxX, y: minY + c))
    path.addCurve(to: CGPoint(x: maxX - c, y: minY),
                  control1: CGPoint(x: maxX, y: minY + p1),
                  control2: CGPoint(x: maxX - p2, y: minY))

    path.addLine(to: CGPoint(x: minX + c, y: minY))
    path.addCurve(to: CGPoint(x: minX, y: minY + c),
                  control1: CGPoint(x: minX + p1, y: minY),
                  control2: CGPoint(x: minX, y: minY + p2))

    path.addLine(to: CGPoint(x: minX, y: maxY - c))
    path.addCurve(to: CGPoint(x: minX + c, y: maxY),
                  control1: CGPoint(x: minX, y: maxY - p1),
                  control2: CGPoint(x: minX + p2, y: maxY))
    path.closeSubpath()
    return path
}

func gray(_ w: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [w, w, w, a])!
}

func renderAppIcon(size: Int) -> NSBitmapImageRep {
    let s = CGFloat(size) / 1024.0
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let cs = CGColorSpace(name: CGColorSpace.sRGB)!

    // 1. macOS HIG 安全区: 824x824 居中于 1024x1024
    let inset: CGFloat = 100.0 * s
    let bgRect = CGRect(x: inset, y: inset, width: CGFloat(size) - inset * 2, height: CGFloat(size) - inset * 2)
    let cornerRadius: CGFloat = 186.0 * s
    let squircle = makeSquirclePath(in: bgRect, cornerRadius: cornerRadius)

    // 外部投影
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14 * s), blur: 28 * s, color: gray(0, 0.34))
    ctx.addPath(squircle)
    ctx.setFillColor(gray(0.06, 1))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. 纯中性哑光石墨黑渐变底
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let bgGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            gray(0.185),
            gray(0.095),
            gray(0.048),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 512 * s, y: bgRect.maxY),
        end: CGPoint(x: 512 * s, y: bgRect.minY),
        options: []
    )

    // 柔和中性灰顶部漫反射高光 (无彩色, 增加立体金属质感)
    let sheen = CGGradient(
        colorsSpace: cs,
        colors: [
            gray(1.0, 0.09),
            gray(1.0, 0.02),
            gray(1.0, 0.00),
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    )!
    ctx.drawRadialGradient(
        sheen,
        startCenter: CGPoint(x: 512 * s, y: 820 * s),
        startRadius: 0,
        endCenter: CGPoint(x: 512 * s, y: 660 * s),
        endRadius: 520 * s,
        options: [.drawsAfterEndLocation]
    )

    // 3. 抽象极简黑白灰渐变双帆
    // 副帆 (左): 银灰到深石墨渐变
    let jib = CGMutablePath()
    jib.move(to: CGPoint(x: 452 * s, y: 668 * s))
    jib.addQuadCurve(to: CGPoint(x: 278 * s, y: 318 * s),
                     control: CGPoint(x: 324 * s, y: 492 * s))
    jib.addLine(to: CGPoint(x: 452 * s, y: 318 * s))
    jib.closeSubpath()

    ctx.saveGState()
    ctx.addPath(jib)
    ctx.clip()
    let jibGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            gray(0.64),
            gray(0.44),
            gray(0.28),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        jibGrad,
        start: CGPoint(x: 452 * s, y: 668 * s),
        end: CGPoint(x: 278 * s, y: 318 * s),
        options: []
    )
    ctx.restoreGState()

    // 主帆 (右): 皓白到银灰渐变
    let main = CGMutablePath()
    main.move(to: CGPoint(x: 506 * s, y: 772 * s))
    main.addQuadCurve(to: CGPoint(x: 754 * s, y: 296 * s),
                      control: CGPoint(x: 716 * s, y: 576 * s))
    main.addQuadCurve(to: CGPoint(x: 506 * s, y: 318 * s),
                      control: CGPoint(x: 626 * s, y: 324 * s))
    main.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: -4 * s, height: -4 * s), blur: 18 * s, color: gray(0, 0.34))
    ctx.addPath(main)
    ctx.setFillColor(gray(1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(main)
    ctx.clip()
    let mainGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            gray(1.00),
            gray(0.92),
            gray(0.76),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        mainGrad,
        start: CGPoint(x: 510 * s, y: 772 * s),
        end: CGPoint(x: 750 * s, y: 296 * s),
        options: []
    )
    ctx.restoreGState()

    // 4. 极细中性白内描边微光
    ctx.saveGState()
    let borderInset: CGFloat = max(1.0, 2.5 * s)
    let innerRect = bgRect.insetBy(dx: borderInset, dy: borderInset)
    let innerSquircle = makeSquirclePath(in: innerRect, cornerRadius: max(1, cornerRadius - borderInset))
    ctx.addPath(innerSquircle)
    ctx.setLineWidth(max(1.0, 3.0 * s))
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let rimGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            gray(1, 0.24),
            gray(1, 0.05),
            gray(1, 0.02),
            gray(1, 0.10),
        ] as CFArray,
        locations: [0.0, 0.24, 0.78, 1.0]
    )!
    ctx.drawLinearGradient(
        rimGrad,
        start: CGPoint(x: 512 * s, y: bgRect.maxY),
        end: CGPoint(x: 512 * s, y: bgRect.minY),
        options: []
    )
    ctx.restoreGState()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png"),
]
for (px, name) in sizes {
    let rep = renderAppIcon(size: px)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: outDir + "/" + name))
}
print("已生成 iconset: \(outDir)")

guard CommandLine.arguments.count > 2 else { exit(0) }
let icnsPath = CommandLine.arguments[2]
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", outDir, "-o", icnsPath]
try! proc.run()
proc.waitUntilExit()
if proc.terminationStatus == 0 {
    print("已通过 iconutil 生成 icns: \(icnsPath)")
} else {
    fputs("iconutil 生成失败 (exit \(proc.terminationStatus))\n", stderr)
    exit(proc.terminationStatus)
}
