// ============================================================
// 紧凑仪表盘专用视图（G293 · 2026-12-23 用户令 · DESIGN §3.40）
// ------------------------------------------------------------
// 用户五条裁定里的 ③④⑤：圆形表盘 + 竖条余量表（汽车/飞机仪表风）、
// 横向池条带、缩写/图标优先。全部自绘（NSBezierPath），数据由
// MainWindowController 的 update* 喂入，与详细页同口径，不新造读数。
// ============================================================

import Cocoa

// ============================================================
// MARK: - 圆形表盘（270°，底部开口）
// ============================================================

/// 汽车/飞机仪表风圆表盘：轨道弧 + 值弧（levelColor 同源色）+ 刻度短线 + 指针。
/// 无读数（如 GPU 本次读不到）⇒ 只画轨道与 `—`，无指针/无值弧，不编数。
final class DashDialView: NSView {
    private let captionLetter: String
    private let capLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "—")
    private var valueY: NSLayoutConstraint!
    /// G364（2026-12-27 用户令）：表盘圆心（= 读数 label 实际中线，layout 里量）
    private var dialCenter: NSPoint = .zero
    private var pct: Double? = nil
    private var color: NSColor = DS.inkTertiary
    private var detail: String = ""

    init(caption: String) {
        captionLetter = caption
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        // G357（2026-12-27 用户令）：尺寸由外部约束按卡片宽等比给（不再写死 96×100）；内部一律按 bounds.width/96 缩放

        // G366（2026-12-27 用户令）：名称（CPU / GPU）放到表盘下端缺口处（不压弧、也不再放顶部小字母）
        capLabel.stringValue = caption
        capLabel.font = DS.text(8.5, .medium)
        capLabel.textColor = DS.inkTertiary
        capLabel.alignment = .center
        capLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capLabel)
        NSLayoutConstraint.activate([
            capLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            capLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])

        // 圆心大读数（等宽数字）
        valueLabel.font = DS.mono(18, .semibold)
        valueLabel.textColor = DS.ink
        valueLabel.alignment = .center
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(valueLabel)
        // G366：顶部不再有小字母 ⇒ 读数/圆盘回到视图中线
        valueY = valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0)
        NSLayoutConstraint.activate([valueLabel.centerXAnchor.constraint(equalTo: centerXAnchor), valueY])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 以 96×100 为基准的缩放比（高度随宽由外部约束保持比例）
    private var scale: CGFloat { max(0.15, bounds.width / 96) }

    override func layout() {
        super.layout()
        let s = scale
        let vf = DS.mono(max(9, 18 * s), .semibold)
        // G374（2026-12-28 用户令）：读数改 attributed（数字首位大其余 60%、单位 % 60%）—— 字号变了重建
        if abs(builtFontSize - vf.pointSize) > 0.2 { rebuildValue() }
        valueY.constant = 0
        let cf = DS.text(max(6.5, 8.5 * s), .medium)
        if abs((capLabel.font?.pointSize ?? 0) - cf.pointSize) > 0.2 { capLabel.font = cf }
        // G364（2026-12-27 用户令）：圆心锚定读数 label 的实际中线 —— 数字永远落在表盘正中央（不受约束正负号影响）
        dialCenter = NSPoint(x: bounds.midX, y: valueLabel.frame.midY)
    }

    func update(pct: Double?, color: NSColor, detail: String) {
        self.pct = pct
        self.color = color
        self.detail = detail
        rebuildValue()
        toolTip = detail.isEmpty ? captionLetter : "\(captionLetter) · \(detail)"
        needsDisplay = true
    }

    /// G374（2026-12-28 用户令）：圆盘读数＝「数字 3 位 + 单位 % 60%」（13% → 13.0%）；无值原样「—」
    private var builtFontSize: CGFloat = 0
    private func rebuildValue() {
        let fs = max(9, 18 * scale)
        builtFontSize = fs
        if let p = pct {
            let v = Readout.value3(p)
            valueLabel.attributedStringValue = Readout.attributed(
                [.number(v.num), .text(v.suffix + "%")],
                size: fs, weight: .semibold, color: DS.ink, align: .center)
        } else {
            valueLabel.font = DS.mono(fs, .semibold)
            valueLabel.stringValue = "—"
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let s = scale
        // G364（2026-12-27 用户令）：圆心 = 读数 label 实际中线（layout 已量）；未布局时回落基准位
        let c = dialCenter == .zero ? NSPoint(x: bounds.midX, y: bounds.midY) : dialCenter
        let radius: CGFloat = 34 * s
        let lineW: CGFloat = 7 * s
        // 270° 轨道：225° → −45°（顺时针，经过顶部），底部留 90° 开口
        let track = NSBezierPath()
        track.appendArc(withCenter: c, radius: radius, startAngle: 225, endAngle: -45, clockwise: true)
        track.lineWidth = lineW
        track.lineCapStyle = .butt
        DS.trackBG.setStroke()
        track.stroke()

        // 刻度短线（5 档，轨道内侧）
        DS.inkTertiary.setStroke()
        for f in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let a = (225 - 270 * f) * .pi / 180
            let p1 = NSPoint(x: c.x + 24 * s * cos(a), y: c.y + 24 * s * sin(a))
            let p2 = NSPoint(x: c.x + 29 * s * cos(a), y: c.y + 29 * s * sin(a))
            let tick = NSBezierPath()
            tick.move(to: p1); tick.line(to: p2)
            tick.lineWidth = max(0.6, 1 * s)
            tick.stroke()
        }

        guard let p = pct else { return }   // 无读数：无值弧、无指针
        let f = CGFloat(min(100, max(0, p)) / 100)
        let endAngle = 225 - 270 * f

        // 值弧
        let valueArc = NSBezierPath()
        valueArc.appendArc(withCenter: c, radius: radius, startAngle: 225, endAngle: endAngle, clockwise: true)
        valueArc.lineWidth = lineW
        valueArc.lineCapStyle = .round
        color.setStroke()
        valueArc.stroke()

        // G367（2026-12-27 用户令）：去掉指针（短黑线 + 端点圆点）——值弧本身就展示当前值
        _ = endAngle
    }
}

// ============================================================
// MARK: - 竖条余量表（自底向上 = 可用比例）
// ============================================================

/// 燃油表风竖条：轨道 + 自底向上填充（可用/总），≥30% 绿 / 15–30% 琥珀 / <15% 红。
final class DashFuelGaugeView: NSView {
    private let readout = NSTextField(labelWithString: "—")
    private var availGB: Double? = nil
    private var totalGB: Double = 0

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        widthAnchor.constraint(equalToConstant: 46).isActive = true
        heightAnchor.constraint(equalToConstant: 112).isActive = true

        let cap = NSTextField(labelWithString: "余")
        cap.font = DS.section
        cap.textColor = DS.inkTertiary
        cap.alignment = .center
        cap.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cap)
        NSLayoutConstraint.activate([
            cap.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            cap.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])

        readout.font = DS.captionMono
        readout.textColor = DS.inkSecondary
        readout.alignment = .center
        readout.translatesAutoresizingMaskIntoConstraints = false
        addSubview(readout)
        NSLayoutConstraint.activate([
            readout.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            readout.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(availGB: Double, totalGB: Double) {
        self.availGB = availGB
        self.totalGB = totalGB
        readout.stringValue = String(format: "%.1fG", availGB)
        toolTip = String(format: "可用 %.1f GB / 总 %.0f GB", availGB, totalGB)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let trackW: CGFloat = 14
        let trackH: CGFloat = 70
        let x = (bounds.width - trackW) / 2
        let y = bounds.height - 22 - trackH          // 顶部缩写下方、底部读数上方
        let track = NSRect(x: x, y: y, width: trackW, height: trackH)
        DS.trackBG.setFill()
        NSBezierPath(roundedRect: track, xRadius: trackW / 2, yRadius: trackW / 2).fill()

        // 右侧刻度短线 5 档
        DS.inkTertiary.setStroke()
        for f in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let ty = y + trackH * CGFloat(f)
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: x + trackW + 3, y: ty))
            tick.line(to: NSPoint(x: x + trackW + 8, y: ty))
            tick.lineWidth = 1
            tick.stroke()
        }

        guard let avail = availGB, totalGB > 0 else { return }
        let frac = CGFloat(min(1, max(0, avail / totalGB)))
        guard frac > 0.004 else { return }
        let availPct = Double(frac) * 100
        let fill: NSColor = availPct >= 30 ? DS.green : (availPct >= 15 ? DS.amber : DS.red)
        let fh = trackH * frac
        fill.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: trackW, height: fh),
                      xRadius: trackW / 2, yRadius: trackW / 2).fill()
    }
}

// ============================================================
// MARK: - 横向池条带（蓄水池的仪表盘形态）
// ============================================================

/// 收起态池条带（G353：左→右 = 展开态蓄水池「自下而上」的镜像；段序与 tip 由 `PoolColors.bandSegments` 产出）。
/// G354：每段色块上画类型/模型图标（不写字），悬停 ≥1.5 s 弹文字小窗。
/// G355（2026-12-27 用户令）：① 小窗一旦弹出，指针留在同一段（key 相同）就不收——段宽/位置随数据变化、段内移动都不消失，刷新时文字/位置跟着更新；
/// ② 25/50/75 刻度线移到条带外下方留白槽（不再压在色块上）。
final class DashPoolBandView: NSView {
    struct Segment {
        var value: Double
        var color: NSColor
        var icon: String? = nil     // SF Symbol 名；块够宽（≥18 pt）才画
        var tip: String? = nil      // 悬停 1.5 s 的文字小窗内容
        var key: String = ""        // 稳定身份（跨刷新对齐：同 key 视为同一段）
    }
    var segments: [Segment] = [] { didSet { needsDisplay = true; refreshTipAfterDataChange() } }
    var denominator: Double = 1 { didSet { needsDisplay = true } }

    /// 条带下方留给刻度线的槽高（G355：刻度在蓄水池外）
    static let tickGutter: CGFloat = 6
    static let barHeight: CGFloat = 28

    // ---- 悬停 1.5 s 才弹的文字小窗（不用系统 tooltip：时间可自己定）----
    static let hoverDelay: TimeInterval = 1.5
    private var hoverKey: String? = nil
    private var hoverTimer: Timer? = nil
    private var tipPanel: NSPanel? = nil
    private var tipLabel: NSTextField? = nil
    private var tracking: NSTrackingArea? = nil

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        heightAnchor.constraint(equalToConstant: Self.barHeight + Self.tickGutter).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        hoverTimer?.invalidate()
        tipPanel?.orderOut(nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    // ---- 几何（draw 与 hover 命中同一份）：条带本体在上，刻度槽在下 ----

    private var barRect: NSRect {
        NSRect(x: bounds.minX, y: bounds.minY + Self.tickGutter,
               width: bounds.width, height: max(0, bounds.height - Self.tickGutter))
    }

    private func segRects() -> [(rect: NSRect, seg: Segment)] {
        guard denominator > 0 else { return [] }
        var out: [(NSRect, Segment)] = []
        let r = barRect
        var x = r.minX
        for s in segments where s.value > 0 {
            let w = r.width * CGFloat(min(1, s.value / denominator))
            guard w > 0.5 else { continue }
            out.append((NSRect(x: x, y: r.minY, width: w, height: r.height), s))
            x += w
        }
        return out
    }

    // ---- 图标墨色：浅底（空闲灰 / 映射半透明）用深墨，深底用白 ----

    private func ink(for color: NSColor) -> NSColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        let bg = DS.trackBG.usingColorSpace(.sRGB) ?? DS.trackBG
        let a = c.alphaComponent
        let r = c.redComponent * a + bg.redComponent * (1 - a)
        let g = c.greenComponent * a + bg.greenComponent * (1 - a)
        let b = c.blueComponent * a + bg.blueComponent * (1 - a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return lum > 0.62 ? NSColor(calibratedWhite: 0.18, alpha: 0.92) : NSColor(calibratedWhite: 1, alpha: 0.92)
    }

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let out = NSImage(size: image.size)
        out.lockFocus()
        image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
        color.set()
        NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
        out.unlockFocus()
        return out
    }

    override func draw(_ dirtyRect: NSRect) {
        let bar = barRect
        let radius: CGFloat = 6
        DS.trackBG.setFill()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
        guard denominator > 0 else { return }
        let rects = segRects()

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).addClip()
        for (rect, s) in rects {
            s.color.setFill()
            NSBezierPath(rect: rect).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // G355（2026-12-27 用户令）：刻度线在蓄水池外——条带下方留白槽里，不压色块
        NSColor(calibratedWhite: 0.62, alpha: 1).setStroke()
        for f in [0.25, 0.5, 0.75] {
            let tx = bar.minX + bar.width * CGFloat(f)
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: tx, y: bounds.minY + Self.tickGutter - 5))
            tick.line(to: NSPoint(x: tx, y: bounds.minY + Self.tickGutter - 1))
            tick.lineWidth = 1
            tick.stroke()
        }

        // G354：色块上的类型 / 模型图标（条带内不写字）
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).addClip()
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        for (rect, s) in rects where rect.width >= 18 {
            guard let name = s.icon,
                  let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { continue }
            let img = Self.tinted(base.withSymbolConfiguration(cfg) ?? base, ink(for: s.color))
            let sz = img.size
            let dr = NSRect(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2,
                            width: sz.width, height: sz.height)
            img.draw(in: dr, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    // ---- 悬停追踪（G355：按段的稳定 key 认「同段」）----

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let key = segRects().first { $0.rect.contains(p) }?.seg.key
        if key == hoverKey { return }   // 同段内移动：不重置计时、不收起
        hoverKey = key
        hoverTimer?.invalidate()
        hoverTimer = nil
        hideTipNow()
        guard let k = key, !k.isEmpty else { hoverKey = nil; return }
        _ = k
        hoverTimer = Timer.scheduledTimer(withTimeInterval: Self.hoverDelay, repeats: false) { [weak self] _ in
            self?.showTip()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoverKey = nil
        hoverTimer?.invalidate()
        hoverTimer = nil
        hideTipNow()
    }

    private func hideTipNow() {
        tipPanel?.orderOut(nil)
    }

    private func showTip() {
        guard let key = hoverKey, let seg = segRects().first(where: { $0.seg.key == key }) else { return }
        presentTip(seg.seg, rect: seg.rect)
    }

    /// G355：数据刷新后——悬停中的段若还在（key 相同）：文字/位置跟着新数据更新，**不收起**；不在 → 收起。
    private func refreshTipAfterDataChange() {
        guard let key = hoverKey else { return }
        guard let seg = segRects().first(where: { $0.seg.key == key }) else {
            hoverKey = nil
            hoverTimer?.invalidate()
            hoverTimer = nil
            hideTipNow()
            return
        }
        if tipPanel?.isVisible == true { presentTip(seg.seg, rect: seg.rect) }
    }

    private func presentTip(_ seg: Segment, rect: NSRect) {
        guard let win = window, let msg = seg.tip, !msg.isEmpty else { return }
        let panel: NSPanel
        let label: NSTextField
        if let p = tipPanel, let l = tipLabel {
            panel = p
            label = l
        } else {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .popUpMenu
            p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = true
            let box = NSView()
            box.wantsLayer = true
            box.layer?.cornerRadius = 6
            box.layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.98).cgColor
            box.layer?.borderWidth = 1
            box.layer?.borderColor = NSColor(calibratedWhite: 0.80, alpha: 1).cgColor
            let l = dkLabel("", font: DS.text(11), color: DS.ink)
            box.addSubview(l)
            NSLayoutConstraint.activate([
                l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
                l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
                l.topAnchor.constraint(equalTo: box.topAnchor, constant: 5),
                l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -5),
            ])
            p.contentView = box
            tipPanel = p
            tipLabel = l
            panel = p
            label = l
        }
        label.stringValue = msg
        let fit = label.intrinsicContentSize
        let w = ceil(fit.width) + 16
        let h = ceil(fit.height) + 10
        let winRect = convert(rect, to: nil)
        let scr = win.convertToScreen(winRect)
        var x = scr.midX - w / 2
        let y = scr.minY - h - 8
        if let vis = win.screen?.visibleFrame {
            x = max(vis.minX + 4, min(x, vis.maxX - w - 4))
        }
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: w, height: h), display: true)
        panel.orderFront(nil)
    }
}

// ============================================================
// MARK: - 内存圆弧仪表（G356 · 2026-12-27 用户令：两页仪表盘合一；G357 随宽等比缩放）
// ============================================================

/// 中央内存圆弧仪表：270° 底部开口圆环。弧段 = 内存类型分段（同 `PoolColors.bandSegments` 的值/色/图标），
/// 中央空白写内存数值（驻 / 余），弧口下方「扁水滴」= swap/溢出指示（数字 = 溢出 GB；tooltip 另给系统 swap）。
/// 悬停 ≥1.5 s 出文字小窗（同 G354/G355 口径：按段 key 认同段，数据刷新不收起）。
/// G357（2026-12-27 用户令）：不再固定 140×150——外部给宽（高度按 150/140 比例约束），内部一切按 k = bounds.width/140 缩放。
// ============================================================
// G372（2026-12-28 用户令）：收起态内存弧内缘的「运行状态点」（小卫星）
// ============================================================
// 停靠位＝正下方（270°，烧瓶口正上方）；运行/加载中顺时针绕圈（速度→转速，对数刻度）；
// 故障红；待确认紫；无模型挂载时不显示。拖尾＝最近约 0.18 s 扫过的弧，转速越快越长；
// 光晕随转速增强。转速/拖尾/光晕全是纯函数，自检 `--self-test-manager` 有断言。

/// 状态点类型（颜色/动效由调用方给的 spec 决定）
enum DashDotKind: String {
    case idle, running, loading, failed, uncertain
}

/// 速度口径（决定转速的参照量）
enum DashDotSpeedKind: String {
    case chat      // decode tok/s（多路合计）
    case prefill   // prefill tok/s
    case media     // 步/秒
}

/// 速度 → 圈/秒：对数刻度（一圈 6 s → 1 s 封顶）；测不到速度 ⇒ 3 秒/圈（「在跑但没数」）
func dashDotRevs(kind: DashDotSpeedKind, speed: Double?) -> Double {
    let ref: Double
    switch kind {
    case .chat:    ref = 10
    case .prefill: ref = 400
    case .media:   ref = 0.2
    }
    guard let v = speed, v > 0 else { return 1.0 / 3.0 }
    let frac = min(1.0, max(0.0, log10(1.0 + v / ref) / 1.6))
    return 1.0 / (6.0 - 5.0 * frac)
}

/// 拖尾角度（弧度）＝ 最近 0.18 s 扫过的角度，封顶 1.2 rad
func dashDotTailAngle(revs: Double) -> Double {
    return min(1.2, max(0.0, 2 * Double.pi * max(0, revs) * 0.18))
}

/// 光晕强度 0…1（速度越快越亮；最慢一档为 0）
func dashDotGlow(revs: Double) -> Double {
    return min(1.0, max(0.0, (revs - 1.0 / 6.0) / (1.0 - 1.0 / 6.0)))
}

/// 回位缓动（smoothstep，G373）：p∈[0,1] → 0…1，单调；夹在 0..1（长帧/越界也不回弹）
func dashDotReturnEase(_ p: Double) -> Double {
    let x = min(1.0, max(0.0, p))
    return x * x * (3 - 2 * x)
}

/// 状态点的显示规格
struct DashDotSpec {
    var kind: DashDotKind
    var color: NSColor
    var revsPerSec: Double = 0
}

final class DashMemArchView: NSView {
    // G379（2026-12-28 用户令）：基准高 150→162 —— 给选中段 popout 高亮留顶部余量。
    // 推导（单位 k）：popout 外缘 = 环心半径 50 + 外鼓 3.5 + 加宽线宽一半 (16+7)/2 = 65k；
    // 旧基准 150k、圆心偏移 +14k ⇒ 顶部富余 = 75 − 14 − 65 = −4k（静态缓存图＝bounds ⇒ 被切平）。
    static let baseSize = CGSize(width: 140, height: 162)
    /// G379：圆心相对视图中心的 Y 偏移。取 8 ⇒ 圆心距视图底边 81+8 = 89k ＝ 旧 75+14 ⇒
    /// **圆心绝对位置不动**（与两侧小盘不漂），新增的 12k 全部给顶部；顶部富余 = 81 − 8 − 65 = 8k ≥ 1k。
    /// drawStaticLayer / drawDotLayer / dropRect / tipInfo / hitKey 五处共用，⛔ 别各自写死 14k/8k。
    static let centerYOffsetBase: CGFloat = 8
    /// G379：popout 高亮外缘（自检断言用：baseSize.height/2 − centerYOffsetBase ≥ 此值 + 1）
    static let popoutOuterBase: CGFloat = 65
    static let hoverDelay: TimeInterval = 1.5

    private var segs: [PoolColors.BandSeg] = []
    private var denominator: Double = 1
    private var residentGB: Double = 0
    private var availableGB: Double = 0
    private var overGB: Double = 0
    private var swapGB: Double = 0
    /// G367（2026-12-27 用户令）：被选中模型的色段 key（bandSegments 的模型段 key = "model:" + 名）；nil＝无高亮
    private var highlightKey: String? = nil
    /// G369（2026-12-27 用户令）：选中段高亮风格 —— popout＝只向外鼓出+提亮；outer＝环外发光弧；点内存色条任意处轮换
    enum HighlightStyle: String { case popout, outer }
    var highlightStyle: HighlightStyle = .popout { didSet { if oldValue != highlightStyle { needsDisplay = true } } }
    var onCycleStyle: (() -> Void)?

    // ---- G372（2026-12-28 用户令）：运行状态点（内缘内侧的「小卫星」）----
    /// 轨道半径 / 圆点半径（基准 140 宽下的点值；环内缘半径 = 50 − 16/2 = 42）
    static let dotOrbitBase: CGFloat = 37.5
    static let dotRadiusBase: CGFloat = 2.7
    private var dotSpec: DashDotSpec? = nil
    private var dotTheta: CGFloat = -.pi / 2      // 当前角度（数学系；−90°＝正下方停靠位＝烧瓶口上方）
    private var dotRevs: Double = 0               // 平滑后的当前转速
    private var dotTargetRevs: Double = 0
    private var dotSpinning = false
    private var dotReturning = false
    private var dotTimer: Timer? = nil
    private var dotLastTick: TimeInterval = 0
    /// 离屏截图 mock（状态由 MainWindow 的 DOCKOLATE_DOT_MOCK 定；这里只读角度）
    static var dotMockActive: Bool { ProcessInfo.processInfo.environment["DOCKOLATE_DOT_MOCK"] != nil }
    private static var dotMockAngleDeg: Double {
        return Double(ProcessInfo.processInfo.environment["DOCKOLATE_DOT_ANGLE"] ?? "") ?? 0
    }

    // ---- G373（2026-12-28）：静态层缓存 + 回位时间基缓动 ----
    private var staticCache: NSImage? = nil
    private var staticKey: String = ""
    private var dotReturnFrom: CGFloat = 0        // 回位起始偏角（相对停靠位，已 wrap 到最近一路）
    private var dotReturnStart: TimeInterval = 0
    private let dotReturnDur: TimeInterval = 0.45

    private var hoverKey: String? = nil
    private var hoverTimer: Timer? = nil
    private var tipPanel: NSPanel? = nil
    private var tipLabel: NSTextField? = nil
    private var tracking: NSTrackingArea? = nil

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        hoverTimer?.invalidate()
        dotTimer?.invalidate()
        tipPanel?.orderOut(nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    func update(segments: [PoolColors.BandSeg], denominator: Double, residentGB: Double,
                availableGB: Double, overGB: Double, swapGB: Double, totalGB: Double,
                highlightKey: String? = nil) {
        self.segs = segments
        self.denominator = max(1, denominator)
        self.residentGB = residentGB
        self.availableGB = availableGB
        self.overGB = overGB
        self.swapGB = swapGB
        self.highlightKey = highlightKey
        needsDisplay = true
        refreshTipAfterDataChange()
    }

    // ---- G372：运行状态点（小卫星）----

    /// 更新状态点（nil＝不显示）。运行/加载中启动 30fps 定时器（只转圈/回位时跑，停下即关）
    func updateDot(_ spec: DashDotSpec?) {
        dotSpec = spec
        var spin = false
        if let s = spec {
            switch s.kind {
            case .running: spin = true; dotTargetRevs = s.revsPerSec > 0 ? s.revsPerSec : 1.0 / 3.0
            case .loading: spin = true; dotTargetRevs = 0.25
            default:       spin = false; dotTargetRevs = 0
            }
        } else {
            dotTargetRevs = 0
        }
        dotSpinning = spin
        if spec == nil || spin {
            dotReturning = false
        } else if !dotReturning {
            // G373：刚停转 —— 角度归一化到停靠位附近，记下起始偏角与起始时刻；
            // 回位由 dotTick 按「固定 0.45 s + smoothstep」以绝对时间插值。
            // ⛔ 不要逐帧 dt 衰减：主线程偶尔一帧变长（>0.1 s）就把系数算成 0、圆点瞬移到瓶口（G372 实测踩过）。
            let home = -CGFloat.pi / 2
            var diff = (dotTheta - home).truncatingRemainder(dividingBy: 2 * .pi)
            if diff > .pi { diff -= 2 * .pi }
            if diff < -CGFloat.pi { diff += 2 * .pi }
            if abs(diff) > 0.02 {
                dotTheta = home + diff
                dotReturnFrom = diff
                dotReturnStart = ProcessInfo.processInfo.systemUptime
                dotReturning = true
            } else {
                dotTheta = home
                dotReturning = false
            }
        }
        needsDisplay = true
        ensureDotTimer()
    }

    private func ensureDotTimer() {
        let need = (dotSpec != nil) && (dotSpinning || dotReturning) && !Self.dotMockActive
        if need {
            if dotTimer == nil {
                dotLastTick = ProcessInfo.processInfo.systemUptime
                let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.dotTick() }
                RunLoop.main.add(t, forMode: .common)
                dotTimer = t
            }
        } else {
            dotTimer?.invalidate()
            dotTimer = nil
        }
    }

    private func dotTick() {
        guard window != nil, !isHiddenOrHasHiddenAncestor, dotSpec != nil else {
            dotTimer?.invalidate()
            dotTimer = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        // G373：用真实经过时间（上限 1 s 防睡眠/挂起）；⛔ 不再截到 0.12 s——卡顿后相位会落后
        let dt = max(0.001, min(1.0, now - dotLastTick))
        dotLastTick = now
        dotRevs += (dotTargetRevs - dotRevs) * min(1.0, dt * 5.0)
        if dotSpinning {
            dotTheta -= CGFloat(2 * Double.pi * dotRevs * dt)      // 顺时针＝角度减小（数学系 y 向上）
            if abs(dotTheta) > 8 * .pi { dotTheta = dotTheta.truncatingRemainder(dividingBy: 2 * .pi) }
        } else if dotReturning {
            // G373：时间基 smoothstep（0.45 s）—— 长帧不回弹、不瞬移
            let p = min(1.0, max(0.0, (now - dotReturnStart) / dotReturnDur))
            let e = dashDotReturnEase(p)
            dotTheta = -CGFloat.pi / 2 + dotReturnFrom * CGFloat(1 - e)
            if p >= 1.0 { dotTheta = -CGFloat.pi / 2; dotReturning = false }
        }
        if !dotSpinning && !dotReturning {
            dotRevs = 0
            dotTimer?.invalidate()
            dotTimer = nil
        }
        needsDisplay = true
    }

    // ---- 几何（全部按 k = 宽/140 缩放）----

    private var k: CGFloat { max(0.15, bounds.width / Self.baseSize.width) }

    private func angle(at f: Double) -> CGFloat { CGFloat(225.0 - 270.0 * max(0, min(1, f))) }

    private func ink(for color: NSColor) -> NSColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        let bg = DS.trackBG.usingColorSpace(.sRGB) ?? DS.trackBG
        let a = c.alphaComponent
        let r = c.redComponent * a + bg.redComponent * (1 - a)
        let g = c.greenComponent * a + bg.greenComponent * (1 - a)
        let b = c.blueComponent * a + bg.blueComponent * (1 - a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return lum > 0.62 ? NSColor(calibratedWhite: 0.18, alpha: 0.92) : NSColor(calibratedWhite: 1, alpha: 0.92)
    }

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let out = NSImage(size: image.size)
        out.lockFocus()
        image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
        color.set()
        NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
        out.unlockFocus()
        return out
    }

    /// G368（2026-12-27 用户令）：同色系更亮的发光色（HSB 提亮 + 去灰），用于选中段边框
    private static func brightTint(_ color: NSColor) -> NSColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(calibratedHue: h, saturation: max(0.30, min(1, s * 0.95)),
                       brightness: min(1, max(0.80, b * 1.30 + 0.15)), alpha: 1)
    }

    private static func drawCentered(_ text: String, at p: NSPoint, font: NSFont, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let sz = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: NSPoint(x: p.x - sz.width / 2, y: p.y - sz.height / 2), withAttributes: attrs)
    }

    /// G374：attributed 版居中绘制（读数范式：数字首位大其余 60%、文字/单位 60%）
    private static func drawCentered(_ a: NSAttributedString, at p: NSPoint) {
        let sz = a.size()
        a.draw(at: NSPoint(x: p.x - sz.width / 2, y: p.y - sz.height / 2))
    }

    /// G375（2026-12-28 用户令）：溢出/swap 指示图形 —— 烧瓶图标退役，改「圆角扁梯形」（上底短、下底长、四角圆角）。
    /// 外接框：宽 46k、高 19k（≈2.4:1 ⇒「扁」），水平居中；悬停/点击热区沿用同一矩形（dropRect）。
    /// G376（2026-12-28 用户令）：梯形上缘＝环内缘底点＝停靠圆点下缘 −「圆点到色条距离」。
    /// G377（2026-12-28 用户令）：在 G376 的环内缘底点基础上**再下移两个圆点直径**（用户令）。
    /// 推导（基准 140 宽）：环内缘半径 = 50 − 16/2 = 42；停靠圆点下缘 = c.y − (37.5 + 2.7)k = c.y − 40.2k；
    /// 圆点到色条距离 = 42 − 40.2 = 1.8 ⇒ G376 上缘 y = c.y − 42k。圆点直径 = 2 × dotRadiusBase = 5.4k，
    /// 两个圆点直径 = 4 × dotRadiusBase = 10.8k ⇒ G377 上缘 y = c.y − innerRingR·k − 4·dotRadiusBase·k
    /// （＝ c.y − 52.8k），矩形 y = 上缘 − 19k。改圆点半径/轨道/直径时此式自动跟随，⛔ 别写死常量。
    private func dropRect(_ k: CGFloat) -> NSRect {
        let w = 46 * k
        let h = 19 * k
        let innerRingR: CGFloat = 50 - 16 / 2          // 环内缘半径
        let cY = bounds.midY + Self.centerYOffsetBase * k   // 圆心（G379：与 draw 同源常量）
        let dotDiameter = 2 * Self.dotRadiusBase * k    // 状态圆点直径
        let topY = cY - innerRingR * k - 2 * dotDiameter   // G376 环内缘底点再下移两个圆点直径（G377）
        return NSRect(x: bounds.midX - w / 2, y: topY - h, width: w, height: h)
    }

    /// 圆角梯形路径：上底每边比下底收进 8k、四角用二次贝塞尔收圆（目标 macOS 13，⛔ 不用 macOS 14 的 NSBezierPath(cgPath:)）
    static func trapezoidPath(in r: NSRect, k: CGFloat) -> NSBezierPath {
        let inset = 8 * k
        let t = 4.6 * k
        let bl = NSPoint(x: r.minX, y: r.minY)
        let br = NSPoint(x: r.maxX, y: r.minY)
        let tr = NSPoint(x: r.maxX - inset, y: r.maxY)
        let tl = NSPoint(x: r.minX + inset, y: r.maxY)
        func along(_ a: NSPoint, _ b: NSPoint, _ d: CGFloat) -> NSPoint {
            let dx = b.x - a.x, dy = b.y - a.y
            let len = max(0.0001, sqrt(dx * dx + dy * dy))
            return NSPoint(x: a.x + dx / len * d, y: a.y + dy / len * d)
        }
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.midX, y: r.minY))
        p.line(to: along(br, bl, t))
        p.curve(to: along(br, tr, t), controlPoint1: br, controlPoint2: br)
        p.line(to: along(tr, br, t))
        p.curve(to: along(tr, tl, t), controlPoint1: tr, controlPoint2: tr)
        p.line(to: along(tl, tr, t))
        p.curve(to: along(tl, bl, t), controlPoint1: tl, controlPoint2: tl)
        p.line(to: along(bl, tl, t))
        p.curve(to: along(bl, br, t), controlPoint1: bl, controlPoint2: bl)
        p.close()
        return p
    }

    override func draw(_ dirtyRect: NSRect) {
        // G373（2026-12-28 用户令）：静态层缓存 —— 弧段 / 图标 / 中央数值 / 烧瓶只在数据、尺寸、外观或高亮变化时
        // 重画一次（原来每帧全量重画、图标 tint 还走 lockFocus，30 fps 每帧几十 ms）；每帧只 blit 缓存图 + 画状态点。
        let key = staticLayerKey()
        if staticCache == nil || staticKey != key || staticCache?.size != bounds.size {
            let img = NSImage(size: bounds.size)
            let prevAppearance = NSAppearance.current
            NSAppearance.current = self.effectiveAppearance      // 离屏上下文不继承视图外观 ⇒ 深浅色对不上（动态色）
            img.lockFocus()
            drawStaticLayer()
            img.unlockFocus()
            NSAppearance.current = prevAppearance
            staticCache = img
            staticKey = key
        }
        staticCache?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1,
                          respectFlipped: true, hints: nil)
        drawDotLayer()
    }

    /// 静态层缓存键（尺寸 / 外观 / 各段 值·色·图标 / 分母 / 三个读数 / 高亮）
    private func staticLayerKey() -> String {
        var parts: [String] = []
        parts.append("\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))")
        parts.append(effectiveAppearance.name.rawValue)
        for s in segs where s.value > 0 {
            let cc = (s.color.usingColorSpace(.sRGB) ?? s.color)
            parts.append(String(format: "%@|%.2f|%.2f,%.2f,%.2f,%.2f|%@", s.key, s.value,
                                cc.redComponent, cc.greenComponent, cc.blueComponent, cc.alphaComponent, s.icon ?? ""))
        }
        parts.append(String(format: "D%.1f|R%.1f|A%.1f|O%.1f", denominator, residentGB, availableGB, overGB))
        parts.append("H\(highlightKey ?? "-")|\(highlightStyle.rawValue)")
        return parts.joined(separator: ";")
    }

    /// 静态内容（弧段、图标、高亮、中央数值、烧瓶）→ 画进静态缓存层
    private func drawStaticLayer() {
        let k = self.k
        let c = NSPoint(x: bounds.midX, y: bounds.midY + Self.centerYOffsetBase * k)   // G379：圆心常量同源
        let radius: CGFloat = 50 * k
        let lineW: CGFloat = 16 * k

        let track = NSBezierPath()
        track.appendArc(withCenter: c, radius: radius, startAngle: 225, endAngle: -45, clockwise: true)
        track.lineWidth = lineW
        track.lineCapStyle = .butt
        DS.trackBG.setStroke()
        track.stroke()

        // G368（2026-12-27 用户令）：选中段＝同色系更亮发光边框，画在环上层（图标之后再描）；这里只定位选中段
        var hl: (f0: Double, f1: Double, color: NSColor)? = nil
        if let hk = highlightKey {
            var hc = 0.0
            for s in segs where s.value > 0 {
                let f0 = hc / denominator
                let f1 = (hc + s.value) / denominator
                hc += s.value
                if s.key == hk, f1 > f0 + 0.0005 { hl = (f0, f1, s.color); break }
            }
        }

        // 分段弧
        var cum = 0.0
        for s in segs where s.value > 0 {
            let f0 = cum / denominator
            let f1 = (cum + s.value) / denominator
            cum += s.value
            guard f1 > f0 + 0.0005 else { continue }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: c, radius: radius, startAngle: angle(at: f0), endAngle: angle(at: f1), clockwise: true)
            arc.lineWidth = lineW
            arc.lineCapStyle = .butt
            s.color.setStroke()
            arc.stroke()
        }

        // G369（2026-12-27 用户令）：popout 高亮 —— 选中段只向外加宽（内缘不动）＋同色提亮一档；画在图标之前（图标位置不变、不被盖）
        if let hl = hl, highlightStyle == .popout {
            let po = NSBezierPath()
            po.appendArc(withCenter: c, radius: radius + 3.5 * k, startAngle: angle(at: hl.f0), endAngle: angle(at: hl.f1), clockwise: true)
            po.lineWidth = lineW + 7 * k
            po.lineCapStyle = .butt
            Self.brightTint(hl.color).setStroke()
            po.stroke()
        }

        // 弧段图标（弧长够才画）
        // G362（2026-12-27 用户令）：图标缩小一档，四周离色段边缘留出呼吸距离（更高级）
        let cfg = NSImage.SymbolConfiguration(pointSize: max(7, 10 * k), weight: .semibold)
        var cum2 = 0.0
        for s in segs where s.value > 0 {
            let f0 = cum2 / denominator
            let f1 = (cum2 + s.value) / denominator
            cum2 += s.value
            let span = CGFloat(270.0 * (f1 - f0))
            let arcLen = span * .pi / 180 * radius
            guard arcLen >= 14 * k, let name = s.icon,
                  let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { continue }
            let mid = angle(at: (f0 + f1) / 2) * .pi / 180
            // G361（2026-12-27 用户令）：弧段图标统一白色（不再分黑/白，也不垫投影——细线图标会被投影压黑）；
            // 浅段（空闲/映射）底色同步压深一档，白图标在灰段上照样读得清。
            let img = Self.tinted(base.withSymbolConfiguration(cfg) ?? base, NSColor(calibratedWhite: 1, alpha: 0.95))
            let sz = img.size
            let pt = NSPoint(x: c.x + radius * cos(mid), y: c.y + radius * sin(mid))
            img.draw(in: NSRect(x: pt.x - sz.width / 2, y: pt.y - sz.height / 2, width: sz.width, height: sz.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }

        // G369（2026-12-27 用户令）：高亮双风格 —— outer＝环外发光弧（同色更亮，绝不压图标）；popout 已在图标前画（见上）
        if let hl = hl, highlightStyle == .outer {
            let b = Self.brightTint(hl.color)
            let a0 = angle(at: hl.f0)
            let a1 = angle(at: hl.f1)
            NSGraphicsContext.saveGraphicsState()
            let glow = NSShadow()
            glow.shadowBlurRadius = 5 * k
            glow.shadowOffset = .zero
            glow.shadowColor = b.withAlphaComponent(0.9)
            glow.set()
            let oa = NSBezierPath()
            oa.appendArc(withCenter: c, radius: radius + lineW / 2 + 5 * k, startAngle: a0, endAngle: a1, clockwise: true)
            oa.lineWidth = 3.4 * k
            oa.lineCapStyle = .round
            b.setStroke()
            oa.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }

        // 中央数值（G374 范式：文字/单位 60% 底部对齐 + 数字首位标准尺寸、其余位 60% + 3 位显示）
        let rv = Readout.value3(residentGB)
        Self.drawCentered(Readout.attributed([.text("驻 "), .number(rv.num), .text(rv.suffix + "G")],
                                             size: 13 * k, weight: .semibold, color: DS.ink),
                          at: NSPoint(x: c.x, y: c.y + 5 * k))
        let av = Readout.value3(availableGB)
        Self.drawCentered(Readout.attributed([.text("余 "), .number(av.num), .text(av.suffix + "G")],
                                             size: 9.5 * k, weight: .medium, color: DS.inkSecondary),
                          at: NSPoint(x: c.x, y: c.y - 11 * k))

        // G375（2026-12-28 用户令）：溢出指示图形 = 圆角扁梯形线稿（烧瓶图标退役）；按状态着色（正常灰 / 溢出红 + 浅填充），数字写在梯形中心
        let fr = dropRect(k)
        let tint: NSColor = overGB > 0.05 ? DS.red : NSColor(calibratedWhite: 0.58, alpha: 0.95)
        let tp = Self.trapezoidPath(in: fr, k: k)
        if overGB > 0.05 {
            tint.withAlphaComponent(0.12).setFill()
            tp.fill()
        }
        tp.lineWidth = 1.6 * k
        tp.lineJoinStyle = .round
        tint.setStroke()
        tp.stroke()
        let ov = Readout.value3(overGB)
        Self.drawCentered(Readout.attributed([.number(ov.num), .text(ov.suffix + "G")],
                                             size: 8.5 * k, weight: .semibold,
                                             color: overGB > 0.05 ? DS.red : NSColor(calibratedWhite: 0.38, alpha: 1)),
                          at: NSPoint(x: fr.midX, y: fr.midY))
    }

    /// 动态层：运行状态点（小卫星）。每帧只重画这一层（静态层已 blit 在底下）
    /// 停靠＝正下方（烧瓶口上方）；运行/加载中顺时针绕圈（拖尾＋随速度增强的光晕）；故障红停；无挂载不画。
    private func drawDotLayer() {
        let k = self.k
        let c = NSPoint(x: bounds.midX, y: bounds.midY + Self.centerYOffsetBase * k)   // G379：圆心常量同源
        // G372（2026-12-28 用户令）：运行状态点 —— 内缘内侧的「小卫星」
        // 停靠＝正下方（烧瓶口上方）；运行/加载中顺时针绕圈（拖尾＋随速度增强的光晕）；故障红停；无挂载不画。
        if let ds = dotSpec {
            let theta: CGFloat = Self.dotMockActive
                ? (-CGFloat.pi / 2 - CGFloat(Self.dotMockAngleDeg) * .pi / 180)
                : dotTheta
            let orbitR = Self.dotOrbitBase * k
            let dotR = Self.dotRadiusBase * k
            let spinning = (ds.kind == .running || ds.kind == .loading)
            let baseColor = ds.kind == .running ? Self.brightTint(ds.color) : ds.color
            // 拖尾：圆点身后（角度增大的一侧＝运动反方向）一串渐小渐淡的圆
            let tail = spinning ? CGFloat(dashDotTailAngle(revs: ds.revsPerSec)) : 0
            if tail > 0.02 {
                let n = 14
                for i in 1...n {
                    let f = CGFloat(i) / CGFloat(n)
                    let ang = theta + tail * f
                    let rr = dotR * (1 - 0.82 * f)
                    let alpha = 0.40 * CGFloat(pow(Double(1 - f), 1.5)) * min(1, 0.45 + tail)
                    let pt = NSPoint(x: c.x + orbitR * cos(ang), y: c.y + orbitR * sin(ang))
                    baseColor.withAlphaComponent(alpha).setFill()
                    NSBezierPath(ovalIn: NSRect(x: pt.x - rr, y: pt.y - rr, width: rr * 2, height: rr * 2)).fill()
                }
            }
            // 圆点本体 + 光晕（随转速增强）
            let pc = NSPoint(x: c.x + orbitR * cos(theta), y: c.y + orbitR * sin(theta))
            let glow = spinning ? CGFloat(dashDotGlow(revs: ds.revsPerSec)) : 0
            NSGraphicsContext.saveGraphicsState()
            if spinning {
                let sh = NSShadow()
                sh.shadowBlurRadius = (1.5 + 5.5 * glow) * k
                sh.shadowOffset = .zero
                sh.shadowColor = baseColor.withAlphaComponent(0.55 + 0.35 * glow)
                sh.set()
            }
            baseColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: pc.x - dotR, y: pc.y - dotR, width: dotR * 2, height: dotR * 2)).fill()
            NSGraphicsContext.restoreGraphicsState()
        }

    }

    override func mouseDown(with event: NSEvent) {
        // G369（2026-12-27 用户令）：点内存色条任意区域 → 轮换选中段高亮风格（popout ↔ outer）
        onCycleStyle?()
    }

    // ---- 悬停命中（弧段按角度→占比；水滴＝overflow）----

    private func overflowTip() -> String {
        String(format: "溢出 %.1f GB（超出物理内存）· 系统 swap 已用 %.1f GB", overGB, swapGB)
    }

    private func tipInfo(for key: String) -> (tip: String, anchor: NSRect)? {
        let k = self.k
        if key == "overflow" { return (overflowTip(), dropRect(k)) }
        let c = NSPoint(x: bounds.midX, y: bounds.midY + Self.centerYOffsetBase * k)   // G379：圆心常量同源
        let radius: CGFloat = 50 * k
        var cum = 0.0
        for s in segs where s.value > 0 {
            let f0 = cum / denominator
            cum += s.value
            let f1 = cum / denominator
            if s.key == key {
                let mid = angle(at: (f0 + f1) / 2) * .pi / 180
                let pt = NSPoint(x: c.x + radius * cos(mid), y: c.y + radius * sin(mid))
                return (s.tip, NSRect(x: pt.x - 1, y: pt.y - 10 * k, width: 2, height: 20 * k))
            }
        }
        return nil
    }

    private func hitKey(_ p: NSPoint) -> String? {
        let k = self.k
        if dropRect(k).insetBy(dx: -2, dy: -5 * k).contains(p) { return "overflow" }
        let c = NSPoint(x: bounds.midX, y: bounds.midY + Self.centerYOffsetBase * k)   // G379：圆心常量同源
        let radius: CGFloat = 50 * k
        let lineW: CGFloat = 16 * k
        let dx = p.x - c.x, dy = p.y - c.y
        let r = hypot(dx, dy)
        guard r >= radius - lineW / 2 - 2 * k, r <= radius + lineW / 2 + 2 * k else { return nil }
        let deg = atan2(Double(dy), Double(dx)) * 180 / .pi
        guard deg >= -45 && deg <= 225 else { return nil }
        let f = (225 - deg) / 270
        var cum = 0.0
        for s in segs where s.value > 0 {
            let f0 = cum / denominator
            cum += s.value
            let f1 = cum / denominator
            if f >= f0 && f <= f1 { return s.key }
        }
        return nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let key = hitKey(p)
        if key == hoverKey { return }
        hoverKey = key
        hoverTimer?.invalidate()
        hoverTimer = nil
        hideTipNow()
        guard let kk = key, !kk.isEmpty else { hoverKey = nil; return }
        _ = kk
        hoverTimer = Timer.scheduledTimer(withTimeInterval: Self.hoverDelay, repeats: false) { [weak self] _ in
            self?.showTip()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoverKey = nil
        hoverTimer?.invalidate()
        hoverTimer = nil
        hideTipNow()
    }

    private func hideTipNow() { tipPanel?.orderOut(nil) }

    private func showTip() {
        guard let key = hoverKey, let info = tipInfo(for: key) else { return }
        presentTip(text: info.tip, anchor: info.anchor)
    }

    private func refreshTipAfterDataChange() {
        guard let key = hoverKey else { return }
        guard let info = tipInfo(for: key) else {
            hoverKey = nil
            hoverTimer?.invalidate()
            hoverTimer = nil
            hideTipNow()
            return
        }
        if tipPanel?.isVisible == true { presentTip(text: info.tip, anchor: info.anchor) }
    }

    private func presentTip(text: String, anchor: NSRect) {
        guard let win = window, !text.isEmpty else { return }
        let panel: NSPanel
        let label: NSTextField
        if let p = tipPanel, let l = tipLabel {
            panel = p
            label = l
        } else {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .popUpMenu
            p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = true
            let box = NSView()
            box.wantsLayer = true
            box.layer?.cornerRadius = 6
            box.layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.98).cgColor
            box.layer?.borderWidth = 1
            box.layer?.borderColor = NSColor(calibratedWhite: 0.80, alpha: 1).cgColor
            let l = dkLabel("", font: DS.text(11), color: DS.ink)
            box.addSubview(l)
            NSLayoutConstraint.activate([
                l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
                l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
                l.topAnchor.constraint(equalTo: box.topAnchor, constant: 5),
                l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -5),
            ])
            p.contentView = box
            tipPanel = p
            tipLabel = l
            panel = p
            label = l
        }
        label.stringValue = text
        let fit = label.intrinsicContentSize
        let w = ceil(fit.width) + 16
        let h = ceil(fit.height) + 10
        let winRect = convert(anchor, to: nil)
        let scr = win.convertToScreen(winRect)
        var x = scr.midX - w / 2
        let y = scr.minY - h - 8
        if let vis = win.screen?.visibleFrame {
            x = max(vis.minX + 4, min(x, vis.maxX - w - 4))
        }
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: w, height: h), display: true)
        panel.orderFront(nil)
    }
}

// ============================================================
// MARK: - 驻留模型列表行（G367 · 2026-12-27 用户令）
// ============================================================

/// 收起态左上角「驻留模型」列表的一行：变色圆点 + 简写名（逐行，不折行；过长省略，全名进 tooltip）。
/// 选中行字更大更深、圆点也更大；点击一行 ⇒ `onPick`（切换选中模型）。
final class DashModelPickRow: NSView {
    var onPick: (() -> Void)?
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")

    init(name: String, dotColor: NSColor, selected: Bool, font: NSFont, maxWidth: CGFloat, tooltip: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        toolTip = tooltip

        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.wantsLayer = true
        dot.layer?.backgroundColor = dotColor.cgColor
        dot.layer?.cornerRadius = selected ? 3.5 : 2.75
        addSubview(dot)

        label.stringValue = name
        label.font = font
        label.textColor = selected ? DS.ink : DS.inkSecondary
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = false
        label.cell?.truncatesLastVisibleLine = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        let d: CGFloat = selected ? 7 : 5.5
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor),
            dot.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: d),
            dot.heightAnchor.constraint(equalToConstant: d),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: selected ? 4 : 3),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { onPick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // 非活动窗口第一下也选中
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
