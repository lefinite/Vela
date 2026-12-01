// 生成 Vela DMG 安装窗口高颜值 Retina 背景图 (纯中性黑白灰极简风格，与 AppIcon 一脉相承)
// 用法: swift scripts/make_dmg_bg.swift <输出目录>
// 输出: background.png (1x 660x400), background@2x.png (2x 1320x800), background.tiff (HiDPI 多分辨率)

import AppKit
import CoreGraphics

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "assets/dmg"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let logicalW: CGFloat = 660
let logicalH: CGFloat = 400

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
}

func gray(_ w: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    rgba(w, w, w, a)
}

func roundedRectPath(_ rect: CGRect, radius r: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

func renderBackground(scale: CGFloat) -> NSBitmapImageRep {
    let pxW = Int(logicalW * scale)
    let pxH = Int(logicalH * scale)

    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: logicalW, height: logicalH)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // 翻转坐标系为左上角原点 (x 向右, y 向下), 方便与 Finder 坐标精确对齐
    // 注: rep.size 已设为 (logicalW, logicalH), NSGraphicsContext 已自动应用 scale 缩放
    ctx.translateBy(x: 0, y: logicalH)
    ctx.scaleBy(x: 1, y: -1)

    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let canvas = CGRect(x: 0, y: 0, width: logicalW, height: logicalH)

    // 1. 纯净瑞士银白底色渐变
    let bgGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            rgba(0.976, 0.980, 0.986, 1.0),
            rgba(0.945, 0.951, 0.961, 1.0),
            rgba(0.918, 0.925, 0.938, 1.0),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: logicalW * 0.5, y: 0),
        end: CGPoint(x: logicalW * 0.5, y: logicalH),
        options: []
    )

    // 顶部柔和漫反射高光
    let topGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            rgba(1.0, 1.0, 1.0, 0.85),
            rgba(1.0, 1.0, 1.0, 0.25),
            rgba(1.0, 1.0, 1.0, 0.0),
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    )!
    ctx.drawRadialGradient(
        topGlow,
        startCenter: CGPoint(x: logicalW * 0.5, y: -20),
        startRadius: 0,
        endCenter: CGPoint(x: logicalW * 0.5, y: 40),
        endRadius: 360,
        options: [.drawsAfterEndLocation]
    )

    // 2. 极克制的精密微点阵 (中间区域微弱可见, 向边缘淡出)
    let step: CGFloat = 22
    let cx = logicalW * 0.5
    let cy: CGFloat = 212
    for gx in stride(from: step, to: logicalW, by: step) {
        for gy in stride(from: step, to: logicalH, by: step) {
            let dx = (gx - cx) / 300
            let dy = (gy - cy) / 180
            let dist = sqrt(dx * dx + dy * dy)
            let alpha = max(0, (1.0 - dist * 0.95)) * 0.065
            if alpha > 0.005 {
                ctx.setFillColor(rgba(0.12, 0.14, 0.18, alpha))
                ctx.fillEllipse(in: CGRect(x: gx - 0.85, y: gy - 0.85, width: 1.7, height: 1.7))
            }
        }
    }

    // 3. 顶部品牌标识: 极简双帆微标 + Vela 字标
    let brandY: CGFloat = 52
    let titleText = "Vela" as NSString
    let titleFont = NSFont.systemFont(ofSize: 22, weight: .semibold)
    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: titleFont,
        .foregroundColor: NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: 1.0),
        .kern: -0.4,
    ]
    let titleSize = titleText.size(withAttributes: titleAttrs)
    let markSize: CGFloat = 22
    let gap: CGFloat = 9
    let totalBrandW = markSize + gap + titleSize.width
    let brandStartX = (logicalW - totalBrandW) * 0.5

    // 绘制迷你双帆微标 (深石墨质感, 与 AppIcon 同源几何)
    let mRect = CGRect(x: brandStartX, y: brandY - markSize * 0.5, width: markSize, height: markSize)
    let ms = markSize / 1024.0
    ctx.saveGState()
    // 迷你圆角黑底徽章
    let badgePath = roundedRectPath(mRect, radius: 5.5)
    ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: gray(0, 0.18))
    ctx.addPath(badgePath)
    ctx.setFillColor(gray(0.10))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.clip()
    let badgeGrad = CGGradient(
        colorsSpace: cs,
        colors: [gray(0.20), gray(0.08)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        badgeGrad,
        start: CGPoint(x: mRect.midX, y: mRect.minY),
        end: CGPoint(x: mRect.midX, y: mRect.maxY),
        options: []
    )
    // 映射原图标坐标 (原图标 y 向上, 这里 y 向下)
    func pt(_ ix: CGFloat, _ iy: CGFloat) -> CGPoint {
        CGPoint(x: mRect.minX + ix * ms, y: mRect.minY + (1024.0 - iy) * ms)
    }
    // 副帆
    let jib = CGMutablePath()
    jib.move(to: pt(452, 668))
    jib.addQuadCurve(to: pt(278, 318), control: pt(324, 492))
    jib.addLine(to: pt(452, 318))
    jib.closeSubpath()
    ctx.addPath(jib)
    ctx.setFillColor(gray(0.56))
    ctx.fillPath()
    // 主帆
    let mainSail = CGMutablePath()
    mainSail.move(to: pt(506, 772))
    mainSail.addQuadCurve(to: pt(754, 296), control: pt(716, 576))
    mainSail.addQuadCurve(to: pt(506, 318), control: pt(626, 324))
    mainSail.closeSubpath()
    ctx.addPath(mainSail)
    ctx.setFillColor(gray(0.96))
    ctx.fillPath()
    ctx.restoreGState()

    // 绘制 Vela 字标 (NSString 绘制需临时切回正坐标系)
    ctx.saveGState()
    ctx.translateBy(x: 0, y: logicalH)
    ctx.scaleBy(x: 1, y: -1)
    let flippedTitleY = logicalH - (brandY + titleSize.height * 0.5) + 1.0
    titleText.draw(at: CGPoint(x: brandStartX + markSize + gap, y: flippedTitleY), withAttributes: titleAttrs)
    ctx.restoreGState()

    // 4. 中央双托盘 + 引导箭头
    let cardW: CGFloat = 178
    let cardH: CGFloat = 186
    let cardY: CGFloat = 122 // 托盘中心 y = 215, 图标放 (182, 202), 名称文字自然落在托盘下部留白
    let leftCenterX: CGFloat = 182
    let rightCenterX: CGFloat = 478

    let leftCard = CGRect(x: leftCenterX - cardW * 0.5, y: cardY, width: cardW, height: cardH)
    let rightCard = CGRect(x: rightCenterX - cardW * 0.5, y: cardY, width: cardW, height: cardH)

    // 4a. 左侧托盘 (Vela.app) — 纯白磨砂实体卡片
    let leftPath = roundedRectPath(leftCard, radius: 28)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 26, color: rgba(0.08, 0.10, 0.14, 0.08))
    ctx.addPath(leftPath)
    ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.86))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(leftPath)
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.95))
    ctx.setLineWidth(1.5)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    let leftOuterStroke = roundedRectPath(leftCard.insetBy(dx: -0.5, dy: -0.5), radius: 28.5)
    ctx.addPath(leftOuterStroke)
    ctx.setStrokeColor(rgba(0.10, 0.12, 0.16, 0.07))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()

    // 4b. 右侧托盘 (Applications) — 虚线落位槽
    let rightPath = roundedRectPath(rightCard, radius: 28)
    ctx.saveGState()
    ctx.addPath(rightPath)
    ctx.setFillColor(rgba(0.98, 0.985, 0.992, 0.48))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(roundedRectPath(rightCard.insetBy(dx: 1, dy: 1), radius: 27))
    ctx.setStrokeColor(rgba(0.16, 0.19, 0.24, 0.22))
    ctx.setLineWidth(1.5)
    ctx.setLineDash(phase: 0, lengths: [6, 5])
    ctx.strokePath()
    ctx.restoreGState()

    // 4c. 中间连接轨迹 + 极简圆形箭头徽章
    let arrowCenterY: CGFloat = 215
    let trackLeftX = leftCard.maxX + 14
    let trackRightX = rightCard.minX - 14
    let midX = logicalW * 0.5

    // 细连接虚线
    ctx.saveGState()
    ctx.move(to: CGPoint(x: trackLeftX, y: arrowCenterY))
    ctx.addLine(to: CGPoint(x: trackRightX, y: arrowCenterY))
    ctx.setStrokeColor(rgba(0.16, 0.19, 0.24, 0.18))
    ctx.setLineWidth(1.5)
    ctx.setLineDash(phase: 0, lengths: [3, 4])
    ctx.strokePath()
    ctx.restoreGState()

    // 圆形玻璃徽章
    let pillR: CGFloat = 22
    let pillRect = CGRect(x: midX - pillR, y: arrowCenterY - pillR, width: pillR * 2, height: pillR * 2)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 16, color: rgba(0.08, 0.10, 0.14, 0.10))
    ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.96))
    ctx.fillEllipse(in: pillRect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(rgba(0.10, 0.12, 0.16, 0.08))
    ctx.setLineWidth(1.0)
    ctx.strokeEllipse(in: pillRect)
    ctx.restoreGState()

    // 徽章内向右箭头 (干净几何线条)
    ctx.saveGState()
    ctx.setStrokeColor(rgba(0.12, 0.14, 0.17, 0.85))
    ctx.setLineWidth(2.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: midX - 7.5, y: arrowCenterY))
    ctx.addLine(to: CGPoint(x: midX + 6.5, y: arrowCenterY))
    ctx.move(to: CGPoint(x: midX + 1.5, y: arrowCenterY - 5.5))
    ctx.addLine(to: CGPoint(x: midX + 7.2, y: arrowCenterY))
    ctx.addLine(to: CGPoint(x: midX + 1.5, y: arrowCenterY + 5.5))
    ctx.strokePath()
    ctx.restoreGState()

    // 5. 极细外框微光 (让画布在 Finder 窗口内更整洁)
    ctx.saveGState()
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.5))
    ctx.setLineWidth(1.0)
    ctx.stroke(canvas.insetBy(dx: 0.5, dy: 0.5))
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let png1xPath = "\(outDir)/background.png"
let png2xPath = "\(outDir)/background@2x.png"
let tiffPath = "\(outDir)/background.tiff"

let rep1x = renderBackground(scale: 1.0)
try! rep1x.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: png1xPath))

let rep2x = renderBackground(scale: 2.0)
try! rep2x.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: png2xPath))

// 用系统自带 tiffutil 合成真正的多分辨率 HiDPI TIFF, Finder 在 Retina 与非 Retina 屏下均完美对齐
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
proc.arguments = ["-cathidpicheck", png1xPath, png2xPath, "-out", tiffPath]
try! proc.run()
proc.waitUntilExit()

if proc.terminationStatus == 0 {
    print("已生成 DMG 背景图: \(tiffPath) (1x + 2x Retina)")
} else {
    fputs("tiffutil 合成失败 (exit \(proc.terminationStatus))\n", stderr)
    exit(proc.terminationStatus)
}
