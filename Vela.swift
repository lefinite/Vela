// Vela (船帆座) —— macOS 菜单栏「后台服务 / APP」一瞥 + 实时网速 + 一键关闭
//
// 统计所有非系统进程, 分两个 Tab 展示:
//   - 后台服务: 非 .app 形态的自启服务、本地监听服务、后台脚本与常驻进程
//   - APP:     所有非系统的 .app 应用 (含菜单栏常驻/隐藏图标应用, 整棵进程树合并统计)
//
// 程序名字的翻译: 同目录下「程序名称.txt」, 每行 "关键字 = 中文名",
// 关键字匹配程序的完整命令或服务标签(不分大小写), 每次打开面板都重新读取。
//
// 编译: swiftc -O Vela.swift -o Vela.app/Contents/MacOS/Vela
// 签名: codesign --force --deep --sign - Vela.app
// 调试: Vela --debug-scan   (只打印扫描结果后退出, 不进菜单栏)

import AppKit
import CoreText
import Darwin
import ServiceManagement

// ---------- 极轻量网速采样 (纯 getifaddrs 系统调用, 零子进程, <0.05% CPU) ----------

final class NetSpeedMonitor {
    private var timer: DispatchSourceTimer?
    private var lastRx: UInt64 = 0
    private var lastTx: UInt64 = 0
    private var lastTime: TimeInterval = 0
    var onUpdate: ((_ txPerSec: Double, _ rxPerSec: Double) -> Void)?

    // 仅统计物理/活跃非回环网卡 (en*/pdp_ip*), 避免 VPN utun 重复计数
    private static func readBytes() -> (rx: UInt64, tx: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(first) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0
            if isUp, let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               let namePtr = cur.pointee.ifa_name, let dataPtr = cur.pointee.ifa_data {
                let name = String(cString: namePtr)
                if name.hasPrefix("en") || name.hasPrefix("pdp_ip") {
                    let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    rx &+= UInt64(data.ifi_ibytes)
                    tx &+= UInt64(data.ifi_obytes)
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return (rx, tx)
    }

    func start() {
        guard timer == nil else { return }
        let snap = Self.readBytes()
        lastRx = snap.rx
        lastTx = snap.tx
        lastTime = ProcessInfo.processInfo.systemUptime
        onUpdate?(0, 0)

        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        t.schedule(deadline: .now() + 2.0, repeating: 2.0, leeway: .milliseconds(300))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let dt = now - self.lastTime
            guard dt > 0.2 else { return }
            let cur = Self.readBytes()
            let dRx = cur.rx >= self.lastRx ? Double(cur.rx - self.lastRx) : 0
            let dTx = cur.tx >= self.lastTx ? Double(cur.tx - self.lastTx) : 0
            self.lastRx = cur.rx
            self.lastTx = cur.tx
            self.lastTime = now
            let txRate = dTx / dt
            let rxRate = dRx / dt
            DispatchQueue.main.async { [weak self] in
                self?.onUpdate?(txRate, rxRate)
            }
        }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return String(format: "%.0f B/s", bytesPerSec)
        }
        let kb = bytesPerSec / 1024.0
        if kb < 100 {
            return String(format: "%.1f K/s", kb)
        }
        if kb < 1024 {
            return String(format: "%.0f K/s", kb)
        }
        let mb = kb / 1024.0
        if mb < 100 {
            return String(format: "%.1f M/s", mb)
        }
        if mb < 1024 {
            return String(format: "%.0f M/s", mb)
        }
        return String(format: "%.1f G/s", mb / 1024.0)
    }

    static func formatRateParts(_ bytesPerSec: Double) -> (num: String, unit: String) {
        if bytesPerSec < 1024 {
            return (String(format: "%.0f", bytesPerSec), "B/s")
        }
        let kb = bytesPerSec / 1024.0
        if kb < 100 {
            return (String(format: "%.1f", kb), "K/s")
        }
        if kb < 1024 {
            return (String(format: "%.0f", kb), "K/s")
        }
        let mb = kb / 1024.0
        if mb < 100 {
            return (String(format: "%.1f", mb), "M/s")
        }
        if mb < 1024 {
            return (String(format: "%.0f", mb), "M/s")
        }
        return (String(format: "%.1f", mb / 1024.0), "G/s")
    }

    static let iconChoices: [(symbol: String, name: String)] = [
        ("vela-sail", "抽象双帆"),
        ("vela", "几何 V"),
        ("hexagon", "六边形"),
        ("leaf", "轻盈叶"),
        ("speedometer", "仪表盘"),
        ("bolt.circle", "闪电"),
    ]

    // 绘制 Vela 抽象极简双帆单色矢量图标 (与黑白灰 AppIcon 完全同源, isTemplate=true)
    static func makeVelaSailIcon(pointSize: CGFloat = 15) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let img = NSImage(size: size, flipped: false) { _ in
            let s = pointSize / 16.0

            let jib = NSBezierPath()
            jib.move(to: NSPoint(x: 7.1 * s, y: 11.4 * s))
            jib.curve(to: NSPoint(x: 2.4 * s, y: 2.4 * s),
                      controlPoint1: NSPoint(x: 3.6 * s, y: 7.0 * s),
                      controlPoint2: NSPoint(x: 2.4 * s, y: 2.4 * s))
            jib.line(to: NSPoint(x: 7.1 * s, y: 2.4 * s))
            jib.close()
            NSColor.black.withAlphaComponent(0.50).setFill()
            jib.fill()

            let main = NSBezierPath()
            main.move(to: NSPoint(x: 8.3 * s, y: 14.0 * s))
            main.curve(to: NSPoint(x: 14.4 * s, y: 2.0 * s),
                       controlPoint1: NSPoint(x: 13.5 * s, y: 9.2 * s),
                       controlPoint2: NSPoint(x: 14.4 * s, y: 2.0 * s))
            main.curve(to: NSPoint(x: 8.3 * s, y: 2.6 * s),
                       controlPoint1: NSPoint(x: 11.2 * s, y: 2.8 * s),
                       controlPoint2: NSPoint(x: 8.3 * s, y: 2.6 * s))
            main.close()
            NSColor.black.setFill()
            main.fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    // 绘制 Vela 抽象极简双翼 V 形几何矢量图标
    static func makeVelaBrandIcon(pointSize: CGFloat = 15) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let img = NSImage(size: size, flipped: false) { _ in
            let s = pointSize / 16.0

            let left = NSBezierPath()
            left.move(to: NSPoint(x: 1.8 * s, y: 12.8 * s))
            left.line(to: NSPoint(x: 4.8 * s, y: 12.8 * s))
            left.line(to: NSPoint(x: 7.9 * s, y: 5.4 * s))
            left.line(to: NSPoint(x: 6.4 * s, y: 2.0 * s))
            left.close()
            NSColor.black.withAlphaComponent(0.50).setFill()
            left.fill()

            let right = NSBezierPath()
            right.move(to: NSPoint(x: 7.7 * s, y: 2.0 * s))
            right.line(to: NSPoint(x: 12.2 * s, y: 13.8 * s))
            right.line(to: NSPoint(x: 14.6 * s, y: 13.8 * s))
            right.line(to: NSPoint(x: 9.3 * s, y: 2.0 * s))
            right.close()
            NSColor.black.setFill()
            right.fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    static func resolveIcon(symbol: String, pointSize: CGFloat, weight: NSFont.Weight = .medium) -> NSImage? {
        if symbol == "vela-sail" {
            return makeVelaSailIcon(pointSize: pointSize)
        }
        if symbol == "vela" {
            return makeVelaBrandIcon(pointSize: pointSize)
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: "Vela")?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
    }

    // 仿 Lemon 紧凑菜单栏样式: 箭头紧贴数值、单位略小、窄竖线分隔、无多余留白
    static func makeMenuBarImage(showIcon: Bool, iconSymbol: String, showNetSpeed: Bool, tx: Double, rx: Double) -> NSImage {
        let h: CGFloat = 22
        let padX: CGFloat = 2
        let iconW: CGFloat = showIcon ? 15 : 0
        let sepW: CGFloat = (showIcon && showNetSpeed) ? 9 : 0    // 4pt + 1pt + 4pt
        let netW: CGFloat = showNetSpeed ? 47 : 0
        let totalW = max(20, padX + iconW + sepW + netW + padX)

        let img = NSImage(size: NSSize(width: totalW, height: h), flipped: false) { _ in
            var x = padX

            if showIcon {
                if let sym = resolveIcon(symbol: iconSymbol, pointSize: 14, weight: .medium) {
                    let s = sym.size
                    sym.draw(in: NSRect(x: x + (iconW - s.width) / 2, y: (h - s.height) / 2,
                                        width: s.width, height: s.height))
                }
                x += iconW
            }

            if showIcon && showNetSpeed {
                NSColor.black.withAlphaComponent(0.65).setFill()
                NSRect(x: x + 4, y: 4, width: 1, height: h - 8).fill()
                x += sepW
            }

            if showNetSpeed {
                let numFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
                let unitFont = NSFont.systemFont(ofSize: 8.0, weight: .medium)
                let upSym = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 5.5, weight: .semibold))
                let downSym = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 5.5, weight: .semibold))

                func drawRow(sym: NSImage?, parts: (num: String, unit: String), centerY: CGFloat) {
                    if let sym {
                        let s = sym.size
                        // 对齐 SF Symbol 可视墨水中线并下校 0.5pt，与数字精确上下居中且落整数像素保持锐利
                        let symY = centerY - sym.alignmentRect.midY - 0.5
                        sym.draw(in: NSRect(x: x, y: symY, width: s.width, height: s.height))
                    }
                    let attr = NSMutableAttributedString(string: parts.num, attributes: [
                        .font: numFont,
                        .foregroundColor: NSColor.black,
                    ])
                    attr.append(NSAttributedString(string: " " + parts.unit, attributes: [
                        .font: unitFont,
                        .foregroundColor: NSColor.black,
                    ]))
                    // 直接用 CoreText 精确定位基线，避免向下取整和 NSAttributedString.draw 的隐含行框偏移
                    if let ctx = NSGraphicsContext.current?.cgContext {
                        let line = CTLineCreateWithAttributedString(attr)
                        let baselineY = centerY - numFont.capHeight / 2
                        ctx.saveGState()
                        ctx.textMatrix = .identity
                        ctx.textPosition = CGPoint(x: x + 7.5, y: baselineY)
                        CTLineDraw(line, ctx)
                        ctx.restoreGState()
                    }
                }

                // 两行以 22pt 菜单栏中线 (11.0) 上下对称排布
                drawRow(sym: upSym, parts: formatRateParts(tx), centerY: 15.5)
                drawRow(sym: downSym, parts: formatRateParts(rx), centerY: 6.5)
            }

            return true
        }
        img.isTemplate = true
        return img
    }
}

// ---------- 数据模型 ----------

enum ServiceCategory: Int {
    case background = 0  // 后台服务
    case app = 1         // APP
}

struct ServiceInfo {
    var name: String         // 展示名 (优先用「程序名称.txt」里的中文名)
    var pid: pid_t
    var childCount: Int      // 子进程数量 (不含自身)
    var category: ServiceCategory
    var isLaunchd: Bool      // true=开机自启服务 false=手动/常规进程
    var label: String        // launchd 的 label, 非 launchd 为空
    var cmd: String          // 完整命令 (提示框用)
    var iconPath: String?    // .app 路径 (用于加载真实应用图标)
    var ports: String        // 监听端口, 提示框用
    var memText: String      // "91 MB" / "1.20 GB"
    var upText: String       // "2天23小时"
    var summaryLine: String  // 调试用摘要
    var detailFooter: String // 调试用尾注
    var tooltip: String      // 调试用纯文本
    var cpu: Double          // 进程树总 CPU%
    var rssKB: Double        // 进程树总内存 (KB), 比例条 & 排序用
    var matchedNicknameKey: String? // 命中的「程序名称.txt」关键字, 用于右键重命名/恢复默认
}

// ---------- 详情浮窗 ----------
// 复用单个 NSPanel + 毛玻璃背景, 悬停行时在面板旁展示完整命令/端口/时长

final class DetailTip: NSObject {
    static let shared = DetailTip()
    private var panel: NSPanel?
    private var effectView: NSVisualEffectView?
    private var textField: NSTextField?
    private var work: DispatchWorkItem?
    private var isVisible = false

    func schedule(service: ServiceInfo, beside anchorView: NSView) {
        cancel()
        let delay: TimeInterval = isVisible ? 0.10 : 0.32
        let w = DispatchWorkItem { [weak self] in self?.show(service: service, beside: anchorView) }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func cancel() { work?.cancel(); work = nil }

    func hide() {
        cancel()
        panel?.orderOut(nil)
        isVisible = false
    }

    private static func makeRoundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 2
        let img = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }

    private func ensurePanel() -> (NSPanel, NSVisualEffectView, NSTextField) {
        if let p = panel, let ev = effectView, let tf = textField {
            return (p, ev, tf)
        }
        let radius: CGFloat = 10
        let ev = NSVisualEffectView(frame: .zero)
        ev.material = .popover
        ev.blendingMode = .behindWindow
        ev.state = .active
        ev.maskImage = Self.makeRoundedMask(radius: radius)
        ev.wantsLayer = true
        ev.layer?.cornerRadius = radius
        ev.layer?.masksToBounds = true
        ev.layer?.borderWidth = 0.5
        ev.layer?.borderColor = NSColor.separatorColor.cgColor

        let tf = NSTextField(wrappingLabelWithString: "")
        tf.isEditable = false
        tf.isSelectable = false
        tf.drawsBackground = false
        tf.isBezeled = false
        tf.lineBreakMode = .byWordWrapping
        tf.maximumNumberOfLines = 0
        ev.addSubview(tf)

        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        p.contentView = ev
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 2)

        panel = p
        effectView = ev
        textField = tf
        return (p, ev, tf)
    }

    private func buildAttributedText(for s: ServiceInfo) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let home = NSHomeDirectory()

        // 标题行: 名称 + 类型标签
        let titlePara = NSMutableParagraphStyle()
        titlePara.paragraphSpacing = 6
        out.append(NSAttributedString(string: s.name, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: titlePara,
        ]))
        let tag = s.isLaunchd ? "  开机自启" : (s.category == .app ? "  应用" : "  后台服务")
        out.append(NSAttributedString(string: tag, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: s.isLaunchd ? NSColor.systemOrange : NSColor.tertiaryLabelColor,
            .paragraphStyle: titlePara,
        ]))

        // 结构化键值行 (左列固定对齐, 一眼扫清)
        let kvPara = NSMutableParagraphStyle()
        kvPara.tabStops = [NSTextTab(textAlignment: .left, location: 42)]
        kvPara.headIndent = 42
        kvPara.lineSpacing = 3

        let keyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor,
            .paragraphStyle: kvPara,
        ]
        let valAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: kvPara,
        ]

        func appendRow(_ key: String, _ value: String, valueColor: NSColor? = nil) {
            out.append(NSAttributedString(string: "\n" + key + "\t", attributes: keyAttrs))
            var va = valAttrs
            if let c = valueColor { va[.foregroundColor] = c }
            out.append(NSAttributedString(string: value, attributes: va))
        }

        let memDetail = s.childCount > 0 ? "\(s.memText)（含 \(s.childCount) 个子进程）" : s.memText
        appendRow("内存", memDetail)

        let cpuVal = s.cpu >= 1.0 ? String(format: "%.0f%%", s.cpu) : "空闲 (<1%)"
        appendRow("CPU", cpuVal, valueColor: s.cpu >= 10.0 ? .systemOrange : (s.cpu >= 1.0 ? .labelColor : .secondaryLabelColor))

        if !s.upText.isEmpty {
            appendRow("运行", s.upText, valueColor: .secondaryLabelColor)
        }
        if !s.ports.isEmpty {
            appendRow("端口", s.ports)
        }

        let idVal = s.isLaunchd ? "\(s.label) (PID \(s.pid))" : "PID \(s.pid)"
        appendRow("标识", idVal, valueColor: .secondaryLabelColor)

        if !s.cmd.isEmpty {
            let shortCmd = s.cmd.replacingOccurrences(of: home + "/", with: "~/")
            let clipped = shortCmd.count > 130 ? String(shortCmd.prefix(130)) + "…" : shortCmd
            let cmdPara = NSMutableParagraphStyle()
            cmdPara.tabStops = [NSTextTab(textAlignment: .left, location: 42)]
            cmdPara.headIndent = 42
            cmdPara.lineSpacing = 2
            cmdPara.paragraphSpacingBefore = 2
            cmdPara.lineBreakMode = .byCharWrapping
            out.append(NSAttributedString(string: "\n命令\t", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.tertiaryLabelColor,
                .paragraphStyle: cmdPara,
            ]))
            out.append(NSAttributedString(string: clipped, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: cmdPara,
            ]))
        }

        return out
    }

    private func show(service: ServiceInfo, beside anchorView: NSView) {
        guard let win = anchorView.window, win.isVisible,
              let screen = win.screen ?? NSScreen.main else { return }
        let (p, ev, tf) = ensurePanel()

        let attr = buildAttributedText(for: service)
        let padX: CGFloat = 11, padY: CGFloat = 9
        let maxW: CGFloat = 330, minW: CGFloat = 210

        let natural = attr.boundingRect(
            with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).size
        let textW = min(maxW, max(minW, ceil(natural.width)))
        let wrapped = attr.boundingRect(
            with: NSSize(width: textW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).size
        let textH = ceil(wrapped.height) + 2

        let box = NSRect(x: 0, y: 0, width: textW + padX * 2, height: textH + padY * 2)
        ev.frame = box
        ev.layer?.borderColor = NSColor.separatorColor.cgColor
        tf.attributedStringValue = attr
        tf.frame = NSRect(x: padX, y: padY, width: textW, height: textH)

        let rowScreen = win.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
        let panelFrame = win.frame
        let screenFrame = screen.visibleFrame
        var x = panelFrame.minX - box.width - 8
        if x < screenFrame.minX + 8 { x = panelFrame.maxX + 8 }
        x = min(max(x, screenFrame.minX + 8), screenFrame.maxX - box.width - 8)
        var y = rowScreen.midY - box.height / 2
        y = min(max(y, screenFrame.minY + 8), screenFrame.maxY - box.height - 8)

        p.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: box.size), display: true)
        p.invalidateShadow()
        p.orderFrontRegardless()
        isVisible = true
    }
}

// ---------- 列表行视图 ----------
// 比例条布局: 柔和比例条底色 + 真实 App 图标 + 名称 + 右对齐内存 + 悬停红叉关闭

final class CloseButtonView: NSView {
    var onClick: (() -> Void)?
    private let icon = NSImageView()
    private var cursorPushed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭")?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            icon.trailingAnchor.constraint(equalTo: trailingAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    func resetHover() {
        icon.contentTintColor = .secondaryLabelColor
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { resetHover() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isHidden else { return }
        icon.contentTintColor = .systemRed
        if !cursorPushed {
            NSCursor.pointingHand.push()
            cursorPushed = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        resetHover()
    }

    override func mouseDown(with event: NSEvent) {
        guard !isHidden else { return }
        resetHover()
        DetailTip.shared.hide()
        onClick?()
    }
}

final class ProcessBarRowView: NSView {
    // 全局唯一当前悬停行, 保证同一时刻最多只有一行显示 ×, 彻底避免快速划过时残留 ×
    private static weak var activeHovered: ProcessBarRowView?

    static func clearActiveHover() {
        activeHovered?.setHovered(false)
        activeHovered = nil
    }

    private let service: ServiceInfo
    private let barRatio: CGFloat
    private let isHotCPU: Bool
    private let barView = NSView()
    private let memLabel = NSTextField(labelWithString: "")
    private let closeBtn = CloseButtonView(frame: .zero)
    private let barContainer = NSView()
    private var isHovered = false
    var onRename: (() -> Void)?
    var onResetName: (() -> Void)?
    var onCopyCmd: (() -> Void)?

    init(service: ServiceInfo, maxRssKB: Double, onClose: @escaping () -> Void) {
        self.service = service
        let raw = maxRssKB > 0 ? CGFloat(service.rssKB / maxRssKB) : 0.15
        self.barRatio = min(1.0, max(0.14, raw))
        self.isHotCPU = service.cpu >= 10.0
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        barContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(barContainer)

        barView.wantsLayer = true
        barView.layer?.cornerRadius = 5
        barView.translatesAutoresizingMaskIntoConstraints = false
        barContainer.addSubview(barView)
        updateBarColor()

        let nameLabel = NSTextField(labelWithString: service.name)
        nameLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(nameLabel)

        // APP tab 显示真实 .app 图标; 后台服务不放丑陋默认图标, 纯净对齐文字
        var nameLeadingConstraint: NSLayoutConstraint
        if let p = service.iconPath {
            let iconView = NSImageView()
            iconView.translatesAutoresizingMaskIntoConstraints = false
            iconView.imageScaling = .scaleProportionallyUpOrDown
            let img = NSWorkspace.shared.icon(forFile: p)
            img.size = NSSize(width: 18, height: 18)
            iconView.image = img
            addSubview(iconView)
            NSLayoutConstraint.activate([
                iconView.leadingAnchor.constraint(equalTo: barContainer.leadingAnchor, constant: 6),
                iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 18),
                iconView.heightAnchor.constraint(equalToConstant: 18),
            ])
            nameLeadingConstraint = nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8)
        } else {
            nameLeadingConstraint = nameLabel.leadingAnchor.constraint(equalTo: barContainer.leadingAnchor, constant: 10)
        }

        memLabel.stringValue = service.memText
        memLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        memLabel.textColor = isHotCPU ? .systemOrange : .secondaryLabelColor
        memLabel.alignment = .right
        memLabel.translatesAutoresizingMaskIntoConstraints = false
        memLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(memLabel)

        closeBtn.isHidden = true
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.onClick = onClose
        addSubview(closeBtn)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),

            barContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            barContainer.trailingAnchor.constraint(equalTo: memLabel.leadingAnchor, constant: -10),
            barContainer.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            barContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            barView.leadingAnchor.constraint(equalTo: barContainer.leadingAnchor),
            barView.topAnchor.constraint(equalTo: barContainer.topAnchor),
            barView.bottomAnchor.constraint(equalTo: barContainer.bottomAnchor),
            barView.widthAnchor.constraint(equalTo: barContainer.widthAnchor, multiplier: barRatio),

            nameLeadingConstraint,
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: memLabel.leadingAnchor, constant: -8),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            memLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            memLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            memLabel.widthAnchor.constraint(equalToConstant: 60),

            closeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            closeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 44),
            closeBtn.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    private func updateBarColor() {
        if isHotCPU {
            barView.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
        } else {
            barView.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.065).cgColor
        }
    }

    private func setHovered(_ on: Bool) {
        guard isHovered != on else { return }
        isHovered = on
        if on {
            memLabel.isHidden = true
            closeBtn.isHidden = false
            DetailTip.shared.schedule(service: service, beside: self)
        } else {
            closeBtn.resetHover()
            closeBtn.isHidden = true
            memLabel.isHidden = false
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBarColor()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            if Self.activeHovered === self { Self.activeHovered = nil }
            setHovered(false)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        if let prev = Self.activeHovered, prev !== self {
            prev.setHovered(false)
        }
        Self.activeHovered = self
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        if Self.activeHovered === self {
            Self.activeHovered = nil
            DetailTip.shared.hide()
        }
        setHovered(false)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        DetailTip.shared.hide()
        let m = NSMenu()
        let renameItem = NSMenuItem(title: "重命名…", action: #selector(handleMenuRename), keyEquivalent: "")
        renameItem.target = self
        m.addItem(renameItem)

        if service.matchedNicknameKey != nil {
            let resetItem = NSMenuItem(title: "恢复默认名称", action: #selector(handleMenuResetName), keyEquivalent: "")
            resetItem.target = self
            m.addItem(resetItem)
        }

        if !service.cmd.isEmpty {
            m.addItem(.separator())
            let copyItem = NSMenuItem(title: "复制完整命令", action: #selector(handleMenuCopyCmd), keyEquivalent: "")
            copyItem.target = self
            m.addItem(copyItem)
        }
        return m
    }

    @objc private func handleMenuRename() { onRename?() }
    @objc private func handleMenuResetName() { onResetName?() }
    @objc private func handleMenuCopyCmd() { onCopyCmd?() }
}

// ---------- 主弹出面板 (双 Tab: 后台服务 / APP) ----------

final class FlippedStackContainer: NSView {
    override var isFlipped: Bool { true }
}

final class HoverSafeScrollView: NSScrollView {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseExited(with event: NSEvent) {
        ProcessBarRowView.clearActiveHover()
        DetailTip.shared.hide()
    }
}

final class TabButton: NSView {
    let category: ServiceCategory
    var onSelect: ((ServiceCategory) -> Void)?
    private let label = NSTextField(labelWithString: "")
    private let underline = NSView()
    private var cursorPushed = false

    init(title: String, category: ServiceCategory) {
        self.category = category
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        underline.wantsLayer = true
        underline.layer?.backgroundColor = NSColor.systemOrange.cgColor
        underline.layer?.cornerRadius = 1
        underline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(underline)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -1),

            underline.leadingAnchor.constraint(equalTo: leadingAnchor),
            underline.trailingAnchor.constraint(equalTo: trailingAnchor),
            underline.bottomAnchor.constraint(equalTo: bottomAnchor),
            underline.heightAnchor.constraint(equalToConstant: 2),
        ])
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    func setActive(_ active: Bool) {
        label.textColor = active ? .labelColor : .secondaryLabelColor
        label.font = NSFont.systemFont(ofSize: 13.5, weight: active ? .semibold : .regular)
        underline.isHidden = !active
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        if !cursorPushed { NSCursor.pointingHand.push(); cursorPushed = true }
    }

    override func mouseExited(with event: NSEvent) {
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil && cursorPushed { NSCursor.pop(); cursorPushed = false }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?(category)
    }
}

final class FooterActionButton: NSView {
    var onClick: (() -> Void)?
    private let iconView = NSImageView()
    private var hovered = false
    private var pressed = false
    private var cursorPushed = false
    private let keyChar: String

    init(title: String, symbol: String, keyEquivalent: String) {
        self.keyChar = keyEquivalent
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 5
        toolTip = title

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        iconView.contentTintColor = .secondaryLabelColor
        iconView.wantsLayer = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 26),

            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    private func updateVisual() {
        let bgAlpha: CGFloat = pressed ? 0.12 : (hovered ? 0.06 : 0.0)
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(bgAlpha).cgColor
        let fg: NSColor = (hovered || pressed) ? .labelColor : .secondaryLabelColor
        iconView.contentTintColor = fg
    }

    // 旋转刷新图标一圈 (纯 CoreAnimation, 零 CPU 开销)
    func playSpinFeedback() {
        guard let iconLayer = iconView.layer else { return }
        let b = iconView.bounds
        iconLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        iconLayer.position = CGPoint(x: iconView.frame.midX, y: iconView.frame.midY)
        iconLayer.bounds = b
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = 0
        anim.toValue = -CGFloat.pi * 2
        anim.duration = 0.38
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        iconLayer.add(anim, forKey: "spin")
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == keyChar {
            onClick?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        updateVisual()
        if !cursorPushed { NSCursor.pointingHand.push(); cursorPushed = true }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        pressed = false
        updateVisual()
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        updateVisual()
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = pressed
        pressed = false
        updateVisual()
        let pt = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(pt) {
            onClick?()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            hovered = false
            pressed = false
            updateVisual()
            if cursorPushed { NSCursor.pop(); cursorPushed = false }
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

private final class VelaEmptyEmblemView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    override var intrinsicContentSize: NSSize { NSSize(width: 68, height: 48) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let cx = bounds.midX

        // 1. 极淡暖橙氛围光晕 (呼应顶栏指示线与内存徽标)
        let accent = NSColor.systemOrange.usingColorSpace(.sRGB) ?? .systemOrange
        let glowColors = [
            accent.withAlphaComponent(isDark ? 0.13 : 0.09).cgColor,
            accent.withAlphaComponent(isDark ? 0.04 : 0.025).cgColor,
            accent.withAlphaComponent(0.0).cgColor,
        ] as CFArray
        if let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 0.55, 1.0]) {
            ctx.drawRadialGradient(
                glow,
                startCenter: CGPoint(x: cx, y: 26),
                startRadius: 0,
                endCenter: CGPoint(x: cx, y: 26),
                endRadius: 27,
                options: []
            )
        }

        // 2. Vela 抽象极简双帆 (与 AppIcon / 菜单栏图标同源比例)
        let sailSize: CGFloat = 28
        let s = sailSize / 16.0
        let ox = cx - sailSize * 0.5
        let oy: CGFloat = 11.5

        let fg = (isDark ? NSColor.white : NSColor.black)

        // 副帆 (左)
        let jib = CGMutablePath()
        jib.move(to: CGPoint(x: ox + 7.1 * s, y: oy + 11.4 * s))
        jib.addCurve(
            to: CGPoint(x: ox + 2.4 * s, y: oy + 2.4 * s),
            control1: CGPoint(x: ox + 3.6 * s, y: oy + 7.0 * s),
            control2: CGPoint(x: ox + 2.4 * s, y: oy + 2.4 * s)
        )
        jib.addLine(to: CGPoint(x: ox + 7.1 * s, y: oy + 2.4 * s))
        jib.closeSubpath()

        ctx.saveGState()
        ctx.addPath(jib)
        ctx.clip()
        if let jibGrad = CGGradient(
            colorsSpace: cs,
            colors: [
                fg.withAlphaComponent(isDark ? 0.36 : 0.28).cgColor,
                fg.withAlphaComponent(isDark ? 0.16 : 0.13).cgColor,
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                jibGrad,
                start: CGPoint(x: ox + 7.1 * s, y: oy + 11.4 * s),
                end: CGPoint(x: ox + 2.4 * s, y: oy + 2.4 * s),
                options: []
            )
        }
        ctx.restoreGState()

        // 主帆 (右)
        let main = CGMutablePath()
        main.move(to: CGPoint(x: ox + 8.3 * s, y: oy + 14.0 * s))
        main.addCurve(
            to: CGPoint(x: ox + 14.4 * s, y: oy + 2.0 * s),
            control1: CGPoint(x: ox + 13.5 * s, y: oy + 9.2 * s),
            control2: CGPoint(x: ox + 14.4 * s, y: oy + 2.0 * s)
        )
        main.addCurve(
            to: CGPoint(x: ox + 8.3 * s, y: oy + 2.6 * s),
            control1: CGPoint(x: ox + 11.2 * s, y: oy + 2.8 * s),
            control2: CGPoint(x: ox + 8.3 * s, y: oy + 2.6 * s)
        )
        main.closeSubpath()

        ctx.saveGState()
        ctx.addPath(main)
        ctx.clip()
        if let mainGrad = CGGradient(
            colorsSpace: cs,
            colors: [
                fg.withAlphaComponent(isDark ? 0.78 : 0.62).cgColor,
                fg.withAlphaComponent(isDark ? 0.42 : 0.34).cgColor,
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                mainGrad,
                start: CGPoint(x: ox + 8.3 * s, y: oy + 14.0 * s),
                end: CGPoint(x: ox + 14.4 * s, y: oy + 2.0 * s),
                options: []
            )
        }
        ctx.restoreGState()

        // 3. 船帆座星芒点缀 (暖橙四角星 + 微弱伴星)
        let starX = ox + 3.4 * s
        let starY = oy + 13.4 * s
        let r: CGFloat = 3.2
        let t: CGFloat = r * 0.28
        let star = CGMutablePath()
        star.move(to: CGPoint(x: starX, y: starY + r))
        star.addQuadCurve(to: CGPoint(x: starX + r, y: starY), control: CGPoint(x: starX + t, y: starY + t))
        star.addQuadCurve(to: CGPoint(x: starX, y: starY - r), control: CGPoint(x: starX + t, y: starY - t))
        star.addQuadCurve(to: CGPoint(x: starX - r, y: starY), control: CGPoint(x: starX - t, y: starY - t))
        star.addQuadCurve(to: CGPoint(x: starX, y: starY + r), control: CGPoint(x: starX - t, y: starY + t))
        star.closeSubpath()
        ctx.setFillColor(accent.withAlphaComponent(isDark ? 0.90 : 0.85).cgColor)
        ctx.addPath(star)
        ctx.fillPath()

        let dotRect = CGRect(x: ox + 15.2 * s - 1.1, y: oy + 11.2 * s - 1.1, width: 2.2, height: 2.2)
        ctx.setFillColor(fg.withAlphaComponent(isDark ? 0.26 : 0.20).cgColor)
        ctx.fillEllipse(in: dotRect)

        // 4. 静谧水平波纹 (风平浪静、轻盈泊帆意象)
        ctx.setLineCap(.round)

        let wave1 = CGMutablePath()
        wave1.move(to: CGPoint(x: cx - 18, y: 10.5))
        wave1.addQuadCurve(to: CGPoint(x: cx + 18, y: 10.5), control: CGPoint(x: cx, y: 12.2))
        ctx.addPath(wave1)
        ctx.setLineWidth(1.25)
        ctx.setStrokeColor(fg.withAlphaComponent(isDark ? 0.22 : 0.17).cgColor)
        ctx.strokePath()

        let wave2 = CGMutablePath()
        wave2.move(to: CGPoint(x: cx - 10.5, y: 6.0))
        wave2.addQuadCurve(to: CGPoint(x: cx + 10.5, y: 6.0), control: CGPoint(x: cx, y: 7.0))
        ctx.addPath(wave2)
        ctx.setLineWidth(1.0)
        ctx.setStrokeColor(fg.withAlphaComponent(isDark ? 0.13 : 0.10).cgColor)
        ctx.strokePath()
    }
}

private final class EmptyStateView: NSView {
    private let emblem = VelaEmptyEmblemView()
    private let titleLabel = NSTextField(labelWithString: "暂无后台服务")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [emblem, titleLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    func update(for category: ServiceCategory) {
        titleLabel.stringValue = (category == .background) ? "暂无后台服务" : "暂无运行中的 APP"
    }
}

final class PopoverViewController: NSViewController {
    var onCloseService: ((ServiceInfo) -> Void)?
    var onRenameService: ((ServiceInfo) -> Void)?
    var onResetServiceName: ((ServiceInfo) -> Void)?
    var onCopyServiceCmd: ((ServiceInfo) -> Void)?
    var onSelectTab: ((ServiceCategory) -> Void)?
    var onOpenPreferences: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onQuit: (() -> Void)?

    private let bgTab = TabButton(title: "后台服务", category: .background)
    private let appTab = TabButton(title: "APP", category: .app)
    private let totalMemLabel = NSTextField(labelWithString: "0 MB")
    private let metaLabel = NSTextField(labelWithString: "")
    private let stackView = NSStackView()
    private let scrollView = HoverSafeScrollView()
    private let emptyView = EmptyStateView()
    private let refreshBtn = FooterActionButton(title: "刷新", symbol: "arrow.clockwise", keyEquivalent: "r")
    private let quitBtn = FooterActionButton(title: "退出", symbol: "power", keyEquivalent: "q")
    private let panelWidth: CGFloat = 336

    override func loadView() {
        let root = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: 220))
        root.material = .popover
        root.blendingMode = .behindWindow
        root.state = .active
        self.view = root

        // ---- 顶部 Tab 栏 ----
        let tabBar = NSView()
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tabBar)

        bgTab.onSelect = { [weak self] c in self?.onSelectTab?(c) }
        appTab.onSelect = { [weak self] c in self?.onSelectTab?(c) }
        tabBar.addSubview(bgTab)
        tabBar.addSubview(appTab)

        let settingsBtn = NSButton(title: "", target: self, action: #selector(handlePreferences))
        settingsBtn.setButtonType(.momentaryChange)
        settingsBtn.isBordered = false
        settingsBtn.focusRingType = .none
        settingsBtn.refusesFirstResponder = true
        (settingsBtn.cell as? NSButtonCell)?.highlightsBy = .contentsCellMask
        settingsBtn.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "偏好设置")?
            .withSymbolConfiguration(.init(pointSize: 13.5, weight: .regular))
        settingsBtn.contentTintColor = .secondaryLabelColor
        settingsBtn.toolTip = "偏好设置"
        settingsBtn.translatesAutoresizingMaskIntoConstraints = false
        tabBar.addSubview(settingsBtn)

        let tabDivider = NSBox()
        tabDivider.boxType = .separator
        tabDivider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tabDivider)

        // ---- 汇总行 ----
        let summaryBar = NSView()
        summaryBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(summaryBar)

        let badgeIcon = NSImageView()
        badgeIcon.image = NSImage(systemSymbolName: "memorychip", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
        badgeIcon.contentTintColor = .systemOrange
        badgeIcon.translatesAutoresizingMaskIntoConstraints = false
        summaryBar.addSubview(badgeIcon)

        totalMemLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        totalMemLabel.textColor = .labelColor
        totalMemLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryBar.addSubview(totalMemLabel)

        metaLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryBar.addSubview(metaLabel)

        let summaryDivider = NSBox()
        summaryDivider.boxType = .separator
        summaryDivider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(summaryDivider)

        // ---- 中间可滚动列表 (隐藏滚动条以保证右侧整列对齐, 仍支持触控板/滚轮流畅滚动) ----
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        let doc = FlippedStackContainer()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = doc

        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 4
        stackView.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stackView)

        emptyView.isHidden = true
        root.addSubview(emptyView)

        // ---- 底部工具栏 ----
        let bottomDivider = NSBox()
        bottomDivider.boxType = .separator
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bottomDivider)

        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footer)

        refreshBtn.onClick = { [weak self] in
            self?.refreshBtn.playSpinFeedback()
            self?.onRefresh?()
        }
        footer.addSubview(refreshBtn)

        quitBtn.onClick = { [weak self] in self?.onQuit?() }
        footer.addSubview(quitBtn)

        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: root.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: 40),

            bgTab.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor, constant: 16),
            bgTab.topAnchor.constraint(equalTo: tabBar.topAnchor),
            bgTab.bottomAnchor.constraint(equalTo: tabBar.bottomAnchor),

            appTab.leadingAnchor.constraint(equalTo: bgTab.trailingAnchor, constant: 24),
            appTab.topAnchor.constraint(equalTo: tabBar.topAnchor),
            appTab.bottomAnchor.constraint(equalTo: tabBar.bottomAnchor),

            settingsBtn.trailingAnchor.constraint(equalTo: tabBar.trailingAnchor, constant: -14),
            settingsBtn.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor),
            settingsBtn.widthAnchor.constraint(equalToConstant: 24),
            settingsBtn.heightAnchor.constraint(equalToConstant: 24),

            tabDivider.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            tabDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            summaryBar.topAnchor.constraint(equalTo: tabDivider.bottomAnchor),
            summaryBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            summaryBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            summaryBar.heightAnchor.constraint(equalToConstant: 48),

            badgeIcon.leadingAnchor.constraint(equalTo: summaryBar.leadingAnchor, constant: 16),
            badgeIcon.centerYAnchor.constraint(equalTo: summaryBar.centerYAnchor),
            badgeIcon.widthAnchor.constraint(equalToConstant: 20),
            badgeIcon.heightAnchor.constraint(equalToConstant: 20),

            totalMemLabel.leadingAnchor.constraint(equalTo: badgeIcon.trailingAnchor, constant: 8),
            totalMemLabel.centerYAnchor.constraint(equalTo: summaryBar.centerYAnchor),

            metaLabel.trailingAnchor.constraint(equalTo: summaryBar.trailingAnchor, constant: -16),
            metaLabel.centerYAnchor.constraint(equalTo: summaryBar.centerYAnchor),

            summaryDivider.topAnchor.constraint(equalTo: summaryBar.bottomAnchor),
            summaryDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            summaryDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: summaryDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor),

            doc.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),

            stackView.topAnchor.constraint(equalTo: doc.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: doc.bottomAnchor),

            emptyView.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor, constant: -2),

            bottomDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomDivider.bottomAnchor.constraint(equalTo: footer.topAnchor),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 36),

            refreshBtn.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 10),
            refreshBtn.centerYAnchor.constraint(equalTo: footer.centerYAnchor),

            quitBtn.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -10),
            quitBtn.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
        ])
    }

    func update(allItems: [ServiceInfo], activeTab: ServiceCategory) -> NSSize {
        ProcessBarRowView.clearActiveHover()
        DetailTip.shared.hide()
        bgTab.setActive(activeTab == .background)
        appTab.setActive(activeTab == .app)

        for v in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let shown = allItems.filter { $0.category == activeTab }
        let totalKB = shown.reduce(0.0) { $0 + $1.rssKB }
        totalMemLabel.stringValue = shown.isEmpty ? "0 MB" : Probe.humanMem(kb: totalKB)

        let totalCPU = shown.reduce(0.0) { $0 + $1.cpu }
        if shown.isEmpty {
            metaLabel.stringValue = ""
        } else if totalCPU >= 2.0 {
            metaLabel.stringValue = String(format: "%d 项 · CPU %.0f%%", shown.count, totalCPU)
        } else {
            metaLabel.stringValue = "\(shown.count) 项"
        }

        let maxRss = shown.map(\.rssKB).max() ?? 1
        emptyView.update(for: activeTab)
        emptyView.isHidden = !shown.isEmpty
        scrollView.isHidden = shown.isEmpty

        for s in shown {
            let row = ProcessBarRowView(service: s, maxRssKB: maxRss) { [weak self] in
                self?.onCloseService?(s)
            }
            row.onRename = { [weak self] in self?.onRenameService?(s) }
            row.onResetName = { [weak self] in self?.onResetServiceName?(s) }
            row.onCopyCmd = { [weak self] in self?.onCopyServiceCmd?(s) }
            stackView.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
        }

        // tabBar(40) + summaryBar(48) + footer(36) + dividers(3) + 列表(上限 360)
        let listH: CGFloat = shown.isEmpty
            ? 132
            : min(360, CGFloat(shown.count) * 32 + CGFloat(max(0, shown.count - 1)) * 4 + 16)
        return NSSize(width: panelWidth, height: 40 + 48 + 36 + 3 + listH)
    }

    func clearRows() {
        ProcessBarRowView.clearActiveHover()
        DetailTip.shared.hide()
        for v in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
    }

    @objc private func handlePreferences() { onOpenPreferences?() }
}

// ---------- 偏好设置窗口 (无割裂透明顶栏 + 保留原生红绿灯 + 毛玻璃卡片配置, 按需创建、关闭释放) ----------

private final class PrefsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

private final class PrefPreviewBar: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 0.5
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = isDark
            ? NSColor.white.withAlphaComponent(0.06).cgColor
            : NSColor.black.withAlphaComponent(0.04).cgColor
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.08).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
}

final class PrefOptionCard: NSView {
    var onToggle: (() -> Void)?
    private let checkIcon = NSImageView()
    private let titleLabel: NSTextField
    private var isSelected = false
    private var isHovered = false
    private var cursorPushed = false

    override var mouseDownCanMoveWindow: Bool { false }

    init(title: String, preview: NSView) {
        titleLabel = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 10

        checkIcon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(checkIcon)

        preview.translatesAutoresizingMaskIntoConstraints = false
        addSubview(preview)

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 96),

            checkIcon.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            checkIcon.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            checkIcon.widthAnchor.constraint(equalToConstant: 15),
            checkIcon.heightAnchor.constraint(equalToConstant: 15),

            preview.centerXAnchor.constraint(equalTo: centerXAnchor),
            preview.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -10),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
        setSelected(false)
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    func setSelected(_ on: Bool) {
        isSelected = on
        let sym = on ? "checkmark.circle.fill" : "circle"
        checkIcon.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium))
        checkIcon.contentTintColor = on ? .systemBlue : .tertiaryLabelColor
        titleLabel.textColor = on ? .labelColor : .secondaryLabelColor
        updateColors()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isSelected {
            layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(isDark ? 0.16 : 0.07).cgColor
            layer?.borderWidth = 1.2
            layer?.borderColor = NSColor.systemBlue.withAlphaComponent(isHovered ? 0.85 : 0.65).cgColor
        } else {
            let bgAlpha: CGFloat = isDark ? (isHovered ? 0.10 : 0.06) : (isHovered ? 0.065 : 0.038)
            layer?.backgroundColor = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(bgAlpha).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.09).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateColors()
        if !cursorPushed { NSCursor.pointingHand.push(); cursorPushed = true }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateColors()
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            isHovered = false
            if cursorPushed { NSCursor.pop(); cursorPushed = false }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        onToggle?()
    }
}

final class IconChoiceTile: NSView {
    let symbol: String
    var onSelect: ((String) -> Void)?
    private let iconView = NSImageView()
    private var isSelected = false
    private var isHovered = false
    private var cursorPushed = false

    override var mouseDownCanMoveWindow: Bool { false }

    init(symbol: String, tooltip: String) {
        self.symbol = symbol
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        toolTip = tooltip

        iconView.image = NetSpeedMonitor.resolveIcon(symbol: symbol, pointSize: 16, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 38),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setSelected(false)
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    func setSelected(_ on: Bool) {
        isSelected = on
        updateColors()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isSelected {
            layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(isDark ? 0.22 : 0.11).cgColor
            layer?.borderWidth = 1.2
            layer?.borderColor = NSColor.systemBlue.withAlphaComponent(0.75).cgColor
            iconView.contentTintColor = .systemBlue
        } else {
            let bgAlpha: CGFloat = isDark ? (isHovered ? 0.10 : 0.06) : (isHovered ? 0.065 : 0.038)
            layer?.backgroundColor = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(bgAlpha).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.11 : 0.08).cgColor
            iconView.contentTintColor = isHovered ? .labelColor : .secondaryLabelColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateColors()
        if !cursorPushed { NSCursor.pointingHand.push(); cursorPushed = true }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateColors()
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            isHovered = false
            if cursorPushed { NSCursor.pop(); cursorPushed = false }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?(symbol)
    }
}

final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    var onChange: ((_ showIcon: Bool, _ iconSymbol: String, _ showNetSpeed: Bool) -> Void)?
    var onClose: (() -> Void)?

    private var showIcon: Bool
    private var iconSymbol: String
    private var showNetSpeed: Bool
    private let previewBar = PrefPreviewBar()
    private let previewImageView = NSImageView()
    private let iconCardPreview = NSImageView()
    private var iconCard: PrefOptionCard!
    private var netCard: PrefOptionCard!
    private var iconTiles: [IconChoiceTile] = []
    private let launchAtLoginSwitch = NSSwitch()

    private static var loginPlistURL: URL {
        URL(fileURLWithPath: Probe.laDir + "/\(Probe.selfBundleID).plist")
    }

    init(showIcon: Bool, iconSymbol: String, showNetSpeed: Bool) {
        self.showIcon = showIcon
        self.iconSymbol = iconSymbol
        self.showNetSpeed = showNetSpeed
        let w = PrefsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 368),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "偏好设置"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        if #available(macOS 11.0, *) {
            let tb = NSToolbar(identifier: "VelaPrefsToolbar")
            tb.allowsUserCustomization = false
            w.toolbar = tb
            w.toolbarStyle = .unifiedCompact
            w.titlebarSeparatorStyle = .none
        }
        w.isOpaque = false
        w.backgroundColor = .clear
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.center()
        super.init(window: w)
        w.delegate = self
        buildUI(in: w)
        refreshUI()
    }

    required init?(coder: NSCoder) { fatalError("不支持") }

    private func buildUI(in w: NSWindow) {
        let root = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 420, height: 368))
        root.material = .popover
        root.blendingMode = .behindWindow
        root.state = .active
        root.wantsLayer = true
        w.contentView = root

        // ---- 透明一体顶栏 (保留左侧原生红绿灯，居中展示品牌图标与标题) ----
        let headerBar = NSView()
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerBar)

        let titleGroup = NSStackView()
        titleGroup.orientation = .horizontal
        titleGroup.alignment = .centerY
        titleGroup.spacing = 6
        titleGroup.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(titleGroup)

        let brandIcon = NSImageView()
        brandIcon.image = NetSpeedMonitor.resolveIcon(symbol: "vela-sail", pointSize: 13.5, weight: .medium)
        brandIcon.contentTintColor = .secondaryLabelColor
        brandIcon.translatesAutoresizingMaskIntoConstraints = false
        titleGroup.addArrangedSubview(brandIcon)

        let headerTitle = NSTextField(labelWithString: "偏好设置")
        headerTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        headerTitle.textColor = .labelColor
        headerTitle.translatesAutoresizingMaskIntoConstraints = false
        titleGroup.addArrangedSubview(headerTitle)

        let headerDivider = NSBox()
        headerDivider.boxType = .separator
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerDivider)

        // ---- 开机自启 ----
        let loginLabel = NSTextField(labelWithString: "开机自动启动")
        loginLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        loginLabel.textColor = .labelColor
        loginLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(loginLabel)

        launchAtLoginSwitch.controlSize = .small
        launchAtLoginSwitch.focusRingType = .none
        launchAtLoginSwitch.refusesFirstResponder = true
        launchAtLoginSwitch.state = isLaunchAtLoginEnabled() ? .on : .off
        launchAtLoginSwitch.target = self
        launchAtLoginSwitch.action = #selector(toggleLaunchAtLogin)
        launchAtLoginSwitch.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(launchAtLoginSwitch)

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sep)

        // ---- 菜单栏显示 ----
        let secLabel = NSTextField(labelWithString: "菜单栏显示")
        secLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        secLabel.textColor = .secondaryLabelColor
        secLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(secLabel)

        root.addSubview(previewBar)

        previewImageView.imageScaling = .scaleNone
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewBar.addSubview(previewImageView)

        let mockWifi = NSImageView()
        mockWifi.image = NSImage(systemSymbolName: "wifi", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        mockWifi.contentTintColor = .secondaryLabelColor
        mockWifi.translatesAutoresizingMaskIntoConstraints = false
        previewBar.addSubview(mockWifi)

        let mockTime = NSTextField(labelWithString: "14:30")
        mockTime.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        mockTime.textColor = .secondaryLabelColor
        mockTime.translatesAutoresizingMaskIntoConstraints = false
        previewBar.addSubview(mockTime)

        let mockSearch = NSImageView()
        mockSearch.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .medium))
        mockSearch.contentTintColor = .secondaryLabelColor
        mockSearch.translatesAutoresizingMaskIntoConstraints = false
        previewBar.addSubview(mockSearch)

        // 选项卡片 1: 应用图标
        iconCardPreview.contentTintColor = .labelColor
        iconCard = PrefOptionCard(title: "应用图标", preview: iconCardPreview)
        iconCard.onToggle = { [weak self] in self?.toggleIcon() }
        root.addSubview(iconCard)

        // 选项卡片 2: 实时网速
        let netPreview = NSImageView()
        netPreview.image = NetSpeedMonitor.makeMenuBarImage(showIcon: false, iconSymbol: iconSymbol,
                                                            showNetSpeed: true,
                                                            tx: 2.5 * 1024, rx: 7.7 * 1024)
        netPreview.contentTintColor = .labelColor
        netCard = PrefOptionCard(title: "实时网速", preview: netPreview)
        netCard.onToggle = { [weak self] in self?.toggleNetSpeed() }
        root.addSubview(netCard)

        // ---- 图标样式 ----
        let iconSecLabel = NSTextField(labelWithString: "图标样式")
        iconSecLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        iconSecLabel.textColor = .secondaryLabelColor
        iconSecLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(iconSecLabel)

        let iconStack = NSStackView()
        iconStack.orientation = .horizontal
        iconStack.distribution = .fillEqually
        iconStack.spacing = 10
        iconStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(iconStack)

        for choice in NetSpeedMonitor.iconChoices {
            let tile = IconChoiceTile(symbol: choice.symbol, tooltip: choice.name)
            tile.onSelect = { [weak self] sym in self?.selectIconSymbol(sym) }
            iconTiles.append(tile)
            iconStack.addArrangedSubview(tile)
        }

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: root.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 38),

            titleGroup.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor),
            titleGroup.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            headerDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            loginLabel.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 16),
            loginLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),

            launchAtLoginSwitch.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            launchAtLoginSwitch.centerYAnchor.constraint(equalTo: loginLabel.centerYAnchor),

            sep.topAnchor.constraint(equalTo: loginLabel.bottomAnchor, constant: 14),
            sep.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            sep.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            secLabel.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 14),
            secLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),

            previewBar.topAnchor.constraint(equalTo: secLabel.bottomAnchor, constant: 8),
            previewBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            previewBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            previewBar.heightAnchor.constraint(equalToConstant: 34),

            mockSearch.trailingAnchor.constraint(equalTo: previewBar.trailingAnchor, constant: -14),
            mockSearch.centerYAnchor.constraint(equalTo: previewBar.centerYAnchor),

            mockTime.trailingAnchor.constraint(equalTo: mockSearch.leadingAnchor, constant: -12),
            mockTime.centerYAnchor.constraint(equalTo: previewBar.centerYAnchor),

            mockWifi.trailingAnchor.constraint(equalTo: mockTime.leadingAnchor, constant: -12),
            mockWifi.centerYAnchor.constraint(equalTo: previewBar.centerYAnchor),

            previewImageView.trailingAnchor.constraint(equalTo: mockWifi.leadingAnchor, constant: -10),
            previewImageView.centerYAnchor.constraint(equalTo: previewBar.centerYAnchor),

            iconCard.topAnchor.constraint(equalTo: previewBar.bottomAnchor, constant: 12),
            iconCard.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),

            netCard.topAnchor.constraint(equalTo: previewBar.bottomAnchor, constant: 12),
            netCard.leadingAnchor.constraint(equalTo: iconCard.trailingAnchor, constant: 12),
            netCard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            netCard.widthAnchor.constraint(equalTo: iconCard.widthAnchor),

            iconSecLabel.topAnchor.constraint(equalTo: iconCard.bottomAnchor, constant: 18),
            iconSecLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),

            iconStack.topAnchor.constraint(equalTo: iconSecLabel.bottomAnchor, constant: 8),
            iconStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            iconStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
        ])
        w.initialFirstResponder = nil
    }

    private func toggleIcon() {
        if showIcon && !showNetSpeed { return }
        showIcon.toggle()
        refreshUI()
        onChange?(showIcon, iconSymbol, showNetSpeed)
    }

    private func toggleNetSpeed() {
        if showNetSpeed && !showIcon { return }
        showNetSpeed.toggle()
        refreshUI()
        onChange?(showIcon, iconSymbol, showNetSpeed)
    }

    private func selectIconSymbol(_ sym: String) {
        iconSymbol = sym
        if !showIcon { showIcon = true } // 选了新图标时顺手开启图标显示
        refreshUI()
        onChange?(showIcon, iconSymbol, showNetSpeed)
    }

    private func refreshUI() {
        previewBar.updateColors()
        iconCardPreview.image = NetSpeedMonitor.resolveIcon(symbol: iconSymbol, pointSize: 20, weight: .regular)
        iconCard.setSelected(showIcon)
        netCard.setSelected(showNetSpeed)
        for tile in iconTiles {
            tile.setSelected(tile.symbol == iconSymbol)
        }
        let img = NetSpeedMonitor.makeMenuBarImage(showIcon: showIcon, iconSymbol: iconSymbol,
                                                   showNetSpeed: showNetSpeed,
                                                   tx: 4.1 * 1024, rx: 7.7 * 1024)
        previewImageView.image = img
        previewImageView.contentTintColor = .labelColor
    }

    private func isLaunchAtLoginEnabled() -> Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return FileManager.default.fileExists(atPath: Self.loginPlistURL.path)
    }

    @objc private func toggleLaunchAtLogin() {
        let on = launchAtLoginSwitch.state == .on
        // 清理遗留的手动 LaunchAgent plist, 避免系统设置「允许在后台」出现黑终端图标
        try? FileManager.default.removeItem(atPath: Probe.laDir + "/com.zhaoxuping.svcbar.plist")
        try? FileManager.default.removeItem(at: Self.loginPlistURL)

        if #available(macOS 13.0, *) {
            do {
                if on {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // 若注册失败回滚开关状态, 保持与系统设置一致
                launchAtLoginSwitch.state = isLaunchAtLoginEnabled() ? .on : .off
            }
            return
        }

        if on {
            let execPath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
            let dict: [String: Any] = [
                "Label": Probe.selfBundleID,
                "ProgramArguments": [execPath],
                "AssociatedBundleIdentifiers": Probe.selfBundleID,
                "RunAtLoad": true,
            ]
            try? FileManager.default.createDirectory(atPath: Probe.laDir, withIntermediateDirectories: true)
            (dict as NSDictionary).write(to: Self.loginPlistURL, atomically: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

// ---------- 服务探测 ----------

enum Probe {
    static let uid = getuid()
    static let selfPid = getpid()
    static let selfBundleID = Bundle.main.bundleIdentifier ?? "com.zhaoxuping.vela"
    static var gui: String { "gui/\(uid)" }
    static let laDir = NSHomeDirectory() + "/Library/LaunchAgents"

    static var nicknameURL: URL {
        Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("程序名称.txt")
    }

    static func loadNicknames() -> [(key: String, name: String)] {
        guard let text = try? String(contentsOf: nicknameURL, encoding: .utf8) else { return [] }
        var list: [(String, String)] = []
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || t.hasPrefix("#") { continue }
            guard let r = t.range(of: "=") else { continue }
            let key = t[..<r.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
            let name = t[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty && !name.isEmpty { list.append((key, name)) }
        }
        return list.sorted { $0.0.count > $1.0.count }
    }

    static func nicknameMatch(from haystack: String, _ dict: [(key: String, name: String)]) -> (key: String, name: String)? {
        dict.first { haystack.contains($0.key) }
    }

    static func saveNickname(key rawKey: String, name rawName: String) {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !name.isEmpty else { return }

        let targetLower = key.lowercased()
        let existing = (try? String(contentsOf: nicknameURL, encoding: .utf8)) ?? ""
        var lines = existing.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }

        var replaced = false
        for i in lines.indices {
            let trimmed = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let r = trimmed.range(of: "=") else { continue }
            let k = trimmed[..<r.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
            if k == targetLower {
                lines[i] = "\(key) = \(name)"
                replaced = true
                break
            }
        }
        if !replaced {
            lines.append("\(key) = \(name)")
        }
        let out = lines.joined(separator: "\n") + "\n"
        try? out.write(to: nicknameURL, atomically: true, encoding: .utf8)
    }

    static func removeNickname(key rawKey: String) {
        let targetLower = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !targetLower.isEmpty,
              let existing = try? String(contentsOf: nicknameURL, encoding: .utf8) else { return }
        var lines = existing.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        lines.removeAll { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { return false }
            guard let r = trimmed.range(of: "=") else { return false }
            let k = trimmed[..<r.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
            return k == targetLower
        }
        let out = lines.joined(separator: "\n") + "\n"
        try? out.write(to: nicknameURL, atomically: true, encoding: .utf8)
    }

    static func suggestedNicknameKey(for service: ServiceInfo) -> String {
        if let existing = service.matchedNicknameKey, !existing.isEmpty {
            return existing
        }
        if service.isLaunchd && !service.label.isEmpty {
            return service.label
        }
        if let bp = service.iconPath, !bp.isEmpty {
            return (bp as NSString).lastPathComponent
        }
        let argv = processArgs(service.pid) ?? service.cmd.split(separator: " ").map(String.init)
        // 优先取用户路径里的「项目目录/脚本名」(如 "需求小王子/scripts/start-bridge.mjs"), 精准且稳定
        for tok in argv.dropFirst() where !tok.hasPrefix("-") {
            if isUserPath(tok) {
                let comps = (tok as NSString).pathComponents.filter { $0 != "/" }
                if comps.count >= 2 {
                    let take = min(comps.count, 3)
                    return comps.suffix(take).joined(separator: "/")
                }
                return (tok as NSString).lastPathComponent
            }
        }
        // 否则取去掉完整路径前缀后的前两个有效 token
        let nonFlags = argv.dropFirst().filter { !$0.hasPrefix("-") }
        if let first = argv.first {
            let prog = (first as NSString).lastPathComponent
            if let second = nonFlags.first {
                return "\(prog) \((second as NSString).lastPathComponent)"
            }
            return prog
        }
        return service.cmd
    }

    static let servicePrefixes = [
        "node", "python", "pnpm", "npm", "yarn", "vite", "next", "uvicorn", "gunicorn",
        "flask", "jupyter", "deno", "bun", "ruby", "php", "java", "dotnet", "workerd",
        "cloudflared", "ollama", "redis", "postgres", "mongod", "mysqld", "nginx", "caddy",
        "syncthing", "frpc", "frps", "ngrok", "mitmproxy", "esbuild", "tsc", "cargo", "go",
    ]

    static let shellNames: Set<String> = [
        "zsh", "-zsh", "bash", "-bash", "sh", "-sh", "fish", "-fish",
        "tcsh", "csh", "dash", "ksh", "login", "tmux", "screen",
    ]

    static let devRunners: Set<String> = [
        "pnpm", "npm", "yarn", "npx", "nodemon", "tsx", "ts-node",
        "uv", "poetry", "cargo", "go", "concurrently", "foreman",
    ]

    // 系统进程与系统自带 App 路径前缀
    static let systemPathPrefixes = [
        "/System/",
        "/usr/libexec/",
        "/usr/sbin/",
        "/sbin/",
        "/Library/Apple/",
        "/Library/Developer/",
        "/Library/Input Methods/",
        "/Library/SystemExtensions/",
        "/Library/Audio/",
        "/Library/Application Support/Apple/",
        NSHomeDirectory() + "/Library/Input Methods/",
    ]

    static let systemUsrBinAllow: Set<String> = [
        "python", "python3", "ruby", "php", "java", "perl",
    ]

    static func isSystemProcess(execPath: String, baseName: String) -> Bool {
        if execPath.isEmpty { return true }
        for p in systemPathPrefixes where execPath.hasPrefix(p) { return true }
        if execPath.hasPrefix("/usr/bin/") || execPath.hasPrefix("/bin/") {
            if !systemUsrBinAllow.contains(where: { baseName.hasPrefix($0) }) { return true }
        }
        if execPath.contains(".appex/") || execPath.contains(".xpc/") { return true }
        if execPath.contains("/Input Methods/") || execPath.contains("/CoreServices/") { return true }
        return false
    }

    static func run(_ cmd: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cmd)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func processArgs(_ pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }
        let argc: Int32 = buf.withUnsafeBytes { $0.load(as: Int32.self) }
        guard argc > 0 else { return nil }

        var idx = MemoryLayout<Int32>.size
        while idx < size && buf[idx] != 0 { idx += 1 }
        while idx < size && buf[idx] == 0 { idx += 1 }

        var args: [String] = []
        args.reserveCapacity(Int(min(argc, 32)))
        for _ in 0..<argc {
            guard idx < size else { break }
            let start = idx
            while idx < size && buf[idx] != 0 { idx += 1 }
            if let s = String(bytes: buf[start..<idx], encoding: .utf8) {
                args.append(s)
            }
            idx += 1
        }
        return args.isEmpty ? nil : args
    }

    // 遍历进程树; 若 stopAtShell=true, 遇到交互 shell 就停止向下吞并 (让终端里手动跑的服务独立进入「后台服务」)
    static func descendants(of root: pid_t, childrenByParent: [pid_t: [pid_t]],
                            shellPids: Set<pid_t> = [], stopAtShell: Bool = false, depth: Int = 6) -> [pid_t] {
        var all: [pid_t] = []
        var visited: Set<pid_t> = [root]
        var frontier = [root]
        for _ in 0..<depth {
            var next: [pid_t] = []
            for p in frontier {
                for k in (childrenByParent[p] ?? []) where !visited.contains(k) {
                    visited.insert(k)
                    if stopAtShell && shellPids.contains(k) {
                        continue
                    }
                    next.append(k)
                }
            }
            if next.isEmpty { break }
            all.append(contentsOf: next)
            frontier = next
        }
        return all
    }

    static func childPids(_ pid: pid_t, depth: Int = 6) -> [pid_t] {
        let out = run("/bin/ps", ["-axo", "pid=,ppid="])
        var kids: [pid_t: [pid_t]] = [:]
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, let p = pid_t(parts[0]), let pp = pid_t(parts[1]) else { continue }
            kids[pp, default: []].append(p)
        }
        return descendants(of: pid, childrenByParent: kids, depth: depth)
    }

    static func loadLaunchAgentLabels() -> [String: String] {
        var labelToPlist: [String: String] = [:]
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: laDir) else { return [:] }
        for f in files where f.hasSuffix(".plist") {
            let path = laDir + "/" + f
            let fallback = String(f.dropLast(6))
            let label = (NSDictionary(contentsOfFile: path)?["Label"] as? String) ?? fallback
            if label != selfBundleID {
                labelToPlist[label] = path
            }
        }
        return labelToPlist
    }

    // 提取最外层 .app 路径: "/Applications/Foo.app/Contents/..." → "/Applications/Foo.app"
    // 排除位于运行时框架内部 (如 Python.framework/.../Python.app) 的解释器壳, 避免把后台脚本误判为桌面 APP
    static func appBundlePath(of path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<r.lowerBound]) + ".app"
        if bundle.contains(".framework/") { return nil }
        return bundle
    }

    static func appBundleName(of path: String) -> String? {
        guard let bp = appBundlePath(of: path) else { return nil }
        let name = ((bp as NSString).lastPathComponent as NSString).deletingPathExtension
        return name.isEmpty ? nil : name
    }

    static func processCwd(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let ret = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size)
        guard ret == size else { return nil }
        let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                String(cString: $0)
            }
        }
        return path.isEmpty ? nil : path
    }

    private static let nonUserPathPrefixes = [
        "/System/", "/usr/", "/bin/", "/sbin/", "/opt/", "/Library/", "/private/var/", "/dev/", "/etc/",
    ]

    static func isUserPath(_ token: String) -> Bool {
        guard token.contains("/"), !token.contains("://") else { return false }
        for p in nonUserPathPrefixes where token.hasPrefix(p) { return false }
        return token.hasPrefix("/") || token.hasPrefix("./") || token.hasPrefix("../")
    }

    private static let projectMarkers = [
        "package.json", ".git", "pyproject.toml", "Cargo.toml", "go.mod",
        "Makefile", "requirements.txt", "Gemfile", "pom.xml", "Package.swift", "README.md",
    ]

    private static let genericSubdirs: Set<String> = [
        "scripts", "script", "bin", "src", "lib", "dist", "build", "out",
        "app", "server", "client", "web", "backend", "frontend", "api",
        "cmd", "pkg", "node_modules", ".venv", "venv", "__pycache__", "public", "tools",
    ]

    private static let genericContainers: Set<String> = [
        "desktop", "documents", "downloads", "programs", "projects", "code",
        "workspace", "workspaces", "dev", "work", "repos", "github", "gitlab",
        "users", "tmp", "var", "private", "个人工具项目",
    ]

    private static let genericScriptNames: Set<String> = [
        "index", "main", "app", "server", "cli", "run", "start", "entry", "init", "dev",
    ]

    private static let scriptExts: Set<String> = [
        "mjs", "cjs", "js", "ts", "tsx", "jsx", "py", "sh", "zsh", "bash", "rb", "pl",
    ]

    static func inferProjectName(from rawPath: String) -> String? {
        guard rawPath.hasPrefix("/") else { return nil }
        for p in nonUserPathPrefixes where rawPath.hasPrefix(p) { return nil }

        let fm = FileManager.default
        let home = NSHomeDirectory()
        var isDir: ObjCBool = false
        var startDir = rawPath
        if fm.fileExists(atPath: rawPath, isDirectory: &isDir) {
            if !isDir.boolValue {
                startDir = (rawPath as NSString).deletingLastPathComponent
            }
        } else {
            // 路径可能是带扩展名的脚本文件
            if !(rawPath as NSString).pathExtension.isEmpty {
                startDir = (rawPath as NSString).deletingLastPathComponent
            }
        }

        // 第一轮: 向上查找含项目标志文件 (package.json / .git 等) 的根目录
        var cur = startDir
        for _ in 0..<6 {
            if cur.isEmpty || cur == "/" || cur == home { break }
            let base = (cur as NSString).lastPathComponent
            let lower = base.lowercased()
            if !base.isEmpty && !base.hasPrefix(".") && !genericContainers.contains(lower) {
                if projectMarkers.contains(where: { fm.fileExists(atPath: cur + "/" + $0) }) {
                    return base
                }
            }
            let parent = (cur as NSString).deletingLastPathComponent
            if parent == cur { break }
            cur = parent
        }

        // 第二轮: 兜底, 跳过常见代码子目录名 (scripts / src / bin 等), 取最近的有意义目录
        cur = startDir
        for _ in 0..<4 {
            if cur.isEmpty || cur == "/" || cur == home { break }
            let base = (cur as NSString).lastPathComponent
            let lower = base.lowercased()
            if !base.isEmpty && !base.hasPrefix(".")
                && !genericSubdirs.contains(lower) && !genericContainers.contains(lower) {
                return base
            }
            let parent = (cur as NSString).deletingLastPathComponent
            if parent == cur { break }
            cur = parent
        }
        return nil
    }

    static func displayName(pid: pid_t, argv: [String], fallback: String) -> String {
        let toks = argv.isEmpty ? fallback.split(separator: " ").map(String.init) : argv
        guard let first = toks.first else { return fallback }
        if let appName = appBundleName(of: first) { return appName }
        let prog = (first as NSString).lastPathComponent
        var rest: [String] = []
        var takeNext = false
        for t in toks.dropFirst() {
            if takeNext { rest.append(t); takeNext = false; continue }
            if t == "-m" { takeNext = true; continue }
            if t.hasPrefix("-") { continue }
            rest.append(t)
        }

        // 尝试从脚本路径参数或进程工作目录自动推断项目名
        var projectName: String? = nil
        var primaryScript: String? = nil
        for t in rest {
            if isUserPath(t) {
                if primaryScript == nil {
                    primaryScript = (t as NSString).lastPathComponent
                }
                if projectName == nil {
                    projectName = inferProjectName(from: t)
                }
            }
        }
        if projectName == nil, let cwd = processCwd(pid) {
            projectName = inferProjectName(from: cwd)
        }

        if let proj = projectName {
            let rawSub = primaryScript ?? rest.first.map { ($0 as NSString).lastPathComponent }
            var subName: String? = nil
            if let s = rawSub {
                let ns = s as NSString
                let ext = ns.pathExtension.lowercased()
                let cleaned = scriptExts.contains(ext) ? ns.deletingPathExtension : s
                let cl = cleaned.lowercased()
                if !cleaned.isEmpty && !genericScriptNames.contains(cl) && cl != proj.lowercased() {
                    subName = cleaned
                }
            }
            var full = subName.map { "\(proj) · \($0)" } ?? proj
            if full.count > 38 { full = String(full.prefix(38)) + "…" }
            return full
        }

        let tail = rest.prefix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: " ")
        var full = tail.isEmpty ? prog : prog + " " + tail
        if full.count > 42 { full = String(full.prefix(42)) + "…" }
        return full
    }

    static func prettyLabel(_ label: String) -> String {
        let last = label.split(separator: ".").last.map(String.init) ?? label
        return last.isEmpty ? label : last
    }

    static func humanTime(_ et: String) -> String {
        var days = 0
        var rest = et
        if let r = et.range(of: "-") {
            days = Int(et[..<r.lowerBound]) ?? 0
            rest = String(et[r.upperBound...])
        }
        let c = rest.split(separator: ":").map(String.init)
        var h = 0, m = 0, sec = 0
        if c.count == 3 { h = Int(c[0]) ?? 0; m = Int(c[1]) ?? 0 }
        else if c.count == 2 { m = Int(c[0]) ?? 0; sec = Int(c[1]) ?? 0 }
        var out: [String] = []
        if days > 0 { out.append("\(days)天") }
        if h > 0 { out.append("\(h)小时") }
        if out.isEmpty && m > 0 { out.append("\(m)分钟") }
        if out.isEmpty { out.append("\(max(sec, 1))秒") }
        return out.joined()
    }

    static func humanMem(kb: Double) -> String {
        kb >= 1024 * 1024 ? String(format: "%.2f GB", kb / 1024 / 1024)
                          : "\(Int((kb / 1024).rounded())) MB"
    }

    private struct PsRow {
        var uid: uid_t
        var ppid: pid_t
        var cpu: Double
        var rss: Double
        var etime: String
        var comm: String
    }

    static func scan() -> [ServiceInfo] {
        let dict = loadNicknames()
        let laLabelToPlist = loadLaunchAgentLabels()

        // 1) 从 NSWorkspace 收集所有已注册应用 (用于识别 APP 分类、中文名、图标、以及排除自身与系统 App)
        var selfPids = Set<pid_t>([selfPid])
        var systemAppPids = Set<pid_t>()
        var appNameByPid: [pid_t: String] = [:]
        var appBundleByPid: [pid_t: String] = [:]
        var runningAppPids = Set<pid_t>()
        for app in NSWorkspace.shared.runningApplications {
            let p = app.processIdentifier
            guard p > 0 else { continue }
            let bp = app.bundleURL?.path ?? ""
            if app.bundleIdentifier == selfBundleID {
                selfPids.insert(p)
                continue
            }
            if bp.hasPrefix("/System/") || bp.contains("/CoreServices/") || bp.contains("/Input Methods/") {
                systemAppPids.insert(p)
                continue
            }
            if let n = app.localizedName, !n.isEmpty { appNameByPid[p] = n }
            if !bp.isEmpty { appBundleByPid[p] = bp }
            runningAppPids.insert(p)
        }

        var launchctlOut = ""
        var lsofOut = ""
        var psOut = ""

        let group = DispatchGroup()
        let q = DispatchQueue.global(qos: .userInitiated)
        group.enter()
        q.async { launchctlOut = run("/bin/launchctl", ["list"]); group.leave() }
        group.enter()
        q.async { lsofOut = run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]); group.leave() }
        group.enter()
        q.async { psOut = run("/bin/ps", ["-axo", "uid=,pid=,ppid=,%cpu=,rss=,etime=,comm="]); group.leave() }
        group.wait()

        // 2) 解析 launchctl list
        var laLabelByPid: [pid_t: String] = [:]
        for line in launchctlOut.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 3,
                  let p = pid_t(cols[0].trimmingCharacters(in: .whitespaces)),
                  p > 0, !selfPids.contains(p) else { continue }
            let label = cols[2]
            if laLabelToPlist[label] != nil { laLabelByPid[p] = label }
        }

        // 3) 解析 lsof -F pcn
        var portsBy: [pid_t: Set<String>] = [:]
        var curPid: pid_t = 0
        for line in lsofOut.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let val = String(line.dropFirst())
            switch tag {
            case "p":
                curPid = pid_t(val) ?? 0
            case "n":
                if curPid > 0 && val != "*:*", let i = val.lastIndex(of: ":") {
                    let port = String(val[val.index(after: i)...])
                    if !port.isEmpty { portsBy[curPid, default: []].insert(port) }
                }
            default:
                break
            }
        }

        // 4) 解析 ps
        var psBy: [pid_t: PsRow] = [:]
        var childrenByParent: [pid_t: [pid_t]] = [:]
        for line in psOut.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 7,
                  let pUid = uid_t(parts[0]),
                  let pid = pid_t(parts[1]),
                  let ppid = pid_t(parts[2]) else { continue }
            let row = PsRow(
                uid: pUid,
                ppid: ppid,
                cpu: Double(parts[3]) ?? 0,
                rss: Double(parts[4]) ?? 0,
                etime: String(parts[5]),
                comm: parts.dropFirst(6).joined(separator: " ")
            )
            psBy[pid] = row
            childrenByParent[ppid, default: []].append(pid)
        }

        var shellPids = Set<pid_t>()
        for (pid, row) in psBy {
            let base = ((row.comm as NSString).lastPathComponent).lowercased()
            if shellNames.contains(base) { shellPids.insert(pid) }
        }

        // 排除自身与系统 App 的内部子进程 (遇 shell 停止)
        var excludedPids = selfPids.union(systemAppPids)
        for sp in selfPids.union(systemAppPids) {
            excludedPids.formUnion(descendants(of: sp, childrenByParent: childrenByParent,
                                               shellPids: shellPids, stopAtShell: true))
        }

        // 5) 收集所有非系统的用户进程作为候选
        var candidatePids: [pid_t] = []
        for (pid, row) in psBy {
            guard row.uid == uid, !excludedPids.contains(pid), !shellPids.contains(pid) else { continue }
            let base = ((row.comm as NSString).lastPathComponent).lowercased()
            if isSystemProcess(execPath: row.comm, baseName: base) { continue }
            candidatePids.append(pid)
        }
        let candidateSet = Set(candidatePids)

        // 找出顶层根进程:
        //   - 若祖先链经过 shell, 则视为新的独立根 (终端/IDE 里的后台服务不会并入 IDE APP)
        //   - 若父进程也在 candidateSet 里 (且不经过 shell), 则并入父进程树
        var rootPids: [pid_t] = []
        for pid in candidatePids {
            var cur = psBy[pid]?.ppid ?? 0
            var hasCandidateAncestor = false
            var hops = 0
            while cur > 1 && hops < 12 {
                if shellPids.contains(cur) { break }
                if candidateSet.contains(cur) { hasCandidateAncestor = true; break }
                cur = psBy[cur]?.ppid ?? 0
                hops += 1
            }
            if !hasCandidateAncestor {
                rootPids.append(pid)
            }
        }

        func formatPorts(_ set: Set<String>) -> String {
            set.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.joined(separator: ",")
        }

        // 对共享同一 .app bundle 路径的独立进程(如 Electron crashpad_handler / UURemoteService)做归并, 避免同一 App 出现两行
        var mergedAppRoots: [String: (primaryPid: pid_t, pids: [pid_t])] = [:]
        var nonAppRoots: [pid_t] = []
        for pid in rootPids.sorted() {
            let rowComm = psBy[pid]?.comm ?? ""
            let bp = appBundleByPid[pid] ?? appBundlePath(of: rowComm)
            if let bp {
                if var existing = mergedAppRoots[bp] {
                    existing.pids.append(pid)
                    // 优先用 NSRunningApplication 或内存更大的作为主 PID
                    let curIsApp = runningAppPids.contains(existing.primaryPid)
                    let newIsApp = runningAppPids.contains(pid)
                    if (!curIsApp && newIsApp) || (curIsApp == newIsApp && (psBy[pid]?.rss ?? 0) > (psBy[existing.primaryPid]?.rss ?? 0)) {
                        existing.primaryPid = pid
                    }
                    mergedAppRoots[bp] = existing
                } else {
                    mergedAppRoots[bp] = (pid, [pid])
                }
            } else {
                nonAppRoots.append(pid)
            }
        }

        var groupedRoots: [(primaryPid: pid_t, memberPids: [pid_t], bundlePath: String?)] = []
        for (bp, g) in mergedAppRoots {
            groupedRoots.append((g.primaryPid, g.pids, bp))
        }
        for pid in nonAppRoots {
            groupedRoots.append((pid, [pid], nil))
        }

        var result: [ServiceInfo] = []

        for group in groupedRoots {
            let pid = group.primaryPid
            let rowComm = psBy[pid]?.comm ?? ""
            let argv = processArgs(pid) ?? []
            let execPath = argv.first ?? rowComm
            let cmd = argv.isEmpty ? rowComm : argv.joined(separator: " ")

            // 判断分类: 凡是 .app 形态 (含启动后隐藏图标的菜单栏 App / LoginItem App) 归入 APP tab; 其余归入 后台服务 tab
            let bundlePath = group.bundlePath ?? appBundlePath(of: execPath)
            let isApp = (bundlePath != nil) || runningAppPids.contains(pid)
            let category: ServiceCategory = isApp ? .app : .background

            // APP 树遇到 shell 停止 (防止把终端里手动跑的服务吞进 IDE/终端的进程树); 后台服务吞并整棵子树
            var treeSet = Set<pid_t>()
            for mp in group.memberPids {
                treeSet.insert(mp)
                treeSet.formUnion(descendants(of: mp, childrenByParent: childrenByParent,
                                              shellPids: shellPids, stopAtShell: isApp))
            }
            let tree = Array(treeSet)
            let cpu = tree.reduce(0.0) { $0 + (psBy[$1]?.cpu ?? 0) }
            let rss = tree.reduce(0.0) { $0 + (psBy[$1]?.rss ?? 0) }
            var portSet = Set<String>()
            for p in tree {
                if let ps = portsBy[p] { portSet.formUnion(ps) }
            }
            let ports = formatPorts(portSet)

            let label = group.memberPids.compactMap { laLabelByPid[$0] }.first ?? ""
            let isLaunchd = !label.isEmpty

            // 降噪门槛: LaunchAgent / APP / 监听端口 / 常见开发服务 / CPU >= 1% / 内存 >= 15 MB
            let base = ((rowComm as NSString).lastPathComponent).lowercased()
            let isKnownService = servicePrefixes.contains { base.hasPrefix($0) } || devRunners.contains(base)
            if !isApp && !isLaunchd && ports.isEmpty && !isKnownService && cpu < 1.0 && rss < 15 * 1024 {
                continue
            }
            // 对无 Dock 图标的微小空壳 helper .app (< 8 MB 且 0 CPU 且无端口) 做轻度降噪
            if isApp && !isLaunchd && ports.isEmpty && cpu < 1.0 && rss < 8 * 1024 {
                continue
            }

            let haystack = (label.isEmpty ? cmd : label + " " + cmd).lowercased()
            let nickMatch = nicknameMatch(from: haystack, dict)
            let name = nickMatch?.name
                ?? appNameByPid[pid]
                ?? (bundlePath.flatMap { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension })
                ?? (isLaunchd ? prettyLabel(label) : displayName(pid: pid, argv: argv, fallback: cmd))

            let memText = rss > 0 ? humanMem(kb: rss) : "0 MB"
            let upText = psBy[pid].map { humanTime($0.etime) } ?? ""
            var info: [String] = []
            if !upText.isEmpty { info.append("运行 " + upText) }
            if cpu >= 1 { info.append(String(format: "CPU %.0f%%", cpu)) }
            if rss > 0 { info.append(memText) }
            if !ports.isEmpty { info.append("端口 " + ports) }
            let summaryLine = info.joined(separator: " · ")

            let kindText: String
            if isLaunchd {
                kindText = "开机自启 · 关掉后本次不重启, 下次开机恢复"
            } else if isApp {
                kindText = "应用 · 关闭后退出该应用及子进程"
            } else {
                kindText = "后台服务 · 关掉后连同子进程一起结束"
            }
            let footer = (isLaunchd ? label : "PID \(pid)") + " · " + kindText

            let tipCmd = cmd.isEmpty ? "" : (cmd.count > 120 ? String(cmd.prefix(120)) + "…" : cmd)
            var tipParts = [summaryLine]
            if !tipCmd.isEmpty { tipParts.append(tipCmd) }
            tipParts.append(footer)
            let tooltip = tipParts.filter { !$0.isEmpty }.joined(separator: "\n")

            result.append(ServiceInfo(
                name: name, pid: pid, childCount: max(0, tree.count - 1),
                category: category, isLaunchd: isLaunchd, label: label,
                cmd: cmd, iconPath: bundlePath, ports: ports, memText: memText,
                upText: upText, summaryLine: summaryLine, detailFooter: footer,
                tooltip: tooltip, cpu: cpu, rssKB: rss,
                matchedNicknameKey: nickMatch?.key
            ))
        }

        // 按内存降序排列 (与比例条长度视觉严格一致, 最吃内存的一目了然)
        return result.sorted { a, b in
            if a.rssKB != b.rssKB { return a.rssKB > b.rssKB }
            if a.cpu != b.cpu { return a.cpu > b.cpu }
            return a.name < b.name
        }
    }

    static func stopLa(_ label: String) {
        _ = run("/bin/launchctl", ["bootout", "\(gui)/\(label)"])
        _ = run("/bin/launchctl", ["unload", laDir + "/" + label + ".plist"])
    }

    static func terminateAppOrKillTree(_ pid: pid_t) {
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) {
                if !app.isTerminated { app.forceTerminate() }
            }
            return
        }
        killTree(pid)
    }

    static func killTree(_ pid: pid_t) {
        DispatchQueue.global(qos: .userInitiated).async {
            let pids = [pid] + childPids(pid)
            for p in pids { kill(p, SIGTERM) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
                for p in pids where kill(p, 0) == 0 { kill(p, SIGKILL) }
            }
        }
    }
}

// ---------- 图标 ----------

func makeStatusIcon() -> NSImage? {
    NSImage(systemSymbolName: "hexagon", accessibilityDescription: "Vela")?
        .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
}

// ---------- 菜单栏 UI (NSPopover) ----------

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let showIconPrefKey = "showMenuBarIcon"
    private static let iconSymbolPrefKey = "menuBarIconSymbol"
    private static let showNetSpeedPrefKey = "showMenuBarNetSpeed"

    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    let contentVC = PopoverViewController()
    let netMonitor = NetSpeedMonitor()
    var prefsWC: PreferencesWindowController?
    var items: [ServiceInfo] = []
    var activeTab: ServiceCategory = .background
    var lastScan = Date.distantPast
    var lastTx: Double = 0
    var lastRx: Double = 0

    var showIcon: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.showIconPrefKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.showIconPrefKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.showIconPrefKey) }
    }

    var iconSymbol: String {
        get { UserDefaults.standard.string(forKey: Self.iconSymbolPrefKey) ?? "vela-sail" }
        set { UserDefaults.standard.set(newValue, forKey: Self.iconSymbolPrefKey) }
    }

    var showNetSpeed: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.showNetSpeedPrefKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.showNetSpeedPrefKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.showNetSpeedPrefKey) }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if let btn = statusItem.button {
            btn.action = #selector(togglePopover(_:))
            btn.target = self
        }

        netMonitor.onUpdate = { [weak self] tx, rx in
            guard let self, self.showNetSpeed else { return }
            self.lastTx = tx
            self.lastRx = rx
            self.renderMenuBar()
        }
        applyMenuBarStyle()

        popover.contentViewController = contentVC
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        contentVC.onCloseService = { [weak self] s in self?.performClose(s) }
        contentVC.onRenameService = { [weak self] s in self?.performRename(s) }
        contentVC.onResetServiceName = { [weak self] s in self?.performResetName(s) }
        contentVC.onCopyServiceCmd = { [weak self] s in self?.performCopyCmd(s) }
        contentVC.onSelectTab = { [weak self] tab in self?.switchTab(tab) }
        contentVC.onOpenPreferences = { [weak self] in self?.openPreferences() }
        contentVC.onRefresh = { [weak self] in self?.refreshAndRender(force: true) }
        contentVC.onQuit = { NSApp.terminate(nil) }
    }

    private func renderMenuBar() {
        let img = NetSpeedMonitor.makeMenuBarImage(
            showIcon: showIcon, iconSymbol: iconSymbol,
            showNetSpeed: showNetSpeed, tx: lastTx, rx: lastRx
        )
        statusItem.length = img.size.width
        statusItem.button?.image = img
    }

    private func applyMenuBarStyle() {
        if !showIcon && !showNetSpeed { showIcon = true }
        if showNetSpeed {
            netMonitor.start()
        } else {
            netMonitor.stop()
        }
        renderMenuBar()
    }

    private func openPreferences() {
        popover.performClose(nil)
        if let wc = prefsWC {
            NSApp.activate(ignoringOtherApps: true)
            wc.showWindow(nil)
            wc.window?.makeKeyAndOrderFront(nil)
            return
        }
        let wc = PreferencesWindowController(showIcon: showIcon, iconSymbol: iconSymbol, showNetSpeed: showNetSpeed)
        wc.onChange = { [weak self] icon, sym, net in
            guard let self else { return }
            self.showIcon = icon
            self.iconSymbol = sym
            self.showNetSpeed = net
            self.applyMenuBarStyle()
        }
        wc.onClose = { [weak self] in
            self?.prefsWC = nil
        }
        prefsWC = wc
        NSApp.activate(ignoringOtherApps: true)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
    }

    @objc func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        guard let btn = statusItem.button else { return }
        refreshAndRender(force: false)
        popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        DetailTip.shared.hide()
        contentVC.clearRows() // 关掉面板即释放行视图, 保持低内存占用
    }

    func switchTab(_ tab: ServiceCategory) {
        guard activeTab != tab else { return }
        activeTab = tab
        popover.contentSize = contentVC.update(allItems: items, activeTab: activeTab)
    }

    func refreshAndRender(force: Bool) {
        if force || Date().timeIntervalSince(lastScan) > 1.0 {
            items = Probe.scan()
            lastScan = Date()
        }
        popover.contentSize = contentVC.update(allItems: items, activeTab: activeTab)
    }

    func performClose(_ s: ServiceInfo) {
        lastScan = .distantPast
        items.removeAll { $0.pid == s.pid && $0.label == s.label }
        popover.contentSize = contentVC.update(allItems: items, activeTab: activeTab)
        if s.isLaunchd {
            DispatchQueue.global(qos: .userInitiated).async { Probe.stopLa(s.label) }
        } else if s.category == .app {
            Probe.terminateAppOrKillTree(s.pid)
        } else {
            Probe.killTree(s.pid)
        }
    }

    func performRename(_ s: ServiceInfo) {
        popover.performClose(nil)
        let alert = NSAlert()
        alert.messageText = "重命名"
        alert.informativeText = "保存到「程序名称.txt」"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = s.name
        input.placeholderString = "输入显示名称"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        NSApp.activate(ignoringOtherApps: true)
        let resp = alert.runModal()
        guard resp == .alertFirstButtonReturn else { return }

        let newName = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else { return }

        let key = Probe.suggestedNicknameKey(for: s)
        Probe.saveNickname(key: key, name: newName)

        if let btn = statusItem.button {
            refreshAndRender(force: true)
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func performResetName(_ s: ServiceInfo) {
        guard let key = s.matchedNicknameKey else { return }
        Probe.removeNickname(key: key)
        refreshAndRender(force: true)
    }

    func performCopyCmd(_ s: ServiceInfo) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s.cmd, forType: .string)
    }
}

// ---------- 入口 ----------

if CommandLine.arguments.contains("--debug-scan") {
    let list = Probe.scan()
    for (title, cat) in [("后台服务", ServiceCategory.background), ("APP", ServiceCategory.app)] {
        let sub = list.filter { $0.category == cat }
        let totalKB = sub.reduce(0.0) { $0 + $1.rssKB }
        print("=== \(title) (\(sub.count) 项 · \(Probe.humanMem(kb: totalKB))) ===")
        if sub.isEmpty { print("  (无)") }
        for s in sub {
            print("● \(s.name)  [\(s.memText)]  ✕")
            print("   \(s.tooltip.replacingOccurrences(of: "\n", with: " | "))")
        }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
