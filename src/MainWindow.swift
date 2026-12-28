// ============================================================
// 主窗口（v1.9+）：卡片式双页 —— 资源管理器 / AI中枢 + 顶部常驻「模型运行时」
// ============================================================
//
// 顶部常驻（App 级，不随页签切换，2026-12-23 用户令 · DESIGN §3.39）：模型运行时。
//
// 资源管理器 = 原「首页」（监控）：
//   系统总览（C/G/M 三格）→ 内存去向 → 三榜进程
//   （原「本机 AI 模型」卡已移除：内容由顶部常驻的模型运行时覆盖）
//
// AI中枢 = 原「AI 管理」（操作）：
//   ① 模型管理器：扫盘出来的全部权重，按引擎分组，三色标出「当前可用内存还拉得起吗」，
//      可从这里拉起 / 卸载（没有启动配方的会明说，不假装能点）
//   ② 工作组：几个模型绑成一个名字一起拉起 / 一起停，合计内存同样三色判定
//   （原「模型运行时」卡已提到顶部常驻区）
//
// 布局全部走 NSStackView + Auto Layout（不再手工摆 frame）：卡片页天然是一列，
// 滚动视图负责长内容；验收靠进程内 cacheDisplay（本机无屏幕录制权限）。

import Cocoa

// ============================================================
// MARK: - 小行视图
// ============================================================

/// 首页：进程榜的一行
final class ProcLineView: NSView {
    private let nameLabel = dkLabel("—", font: DS.row, color: DS.ink)
    private let valueLabel = dkLabel("", font: DS.rowMono, color: DS.ink, align: .right)

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = dkHStack([nameLabel, dkSpacer(), valueLabel], spacing: 8)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(name: String, value: String, color: NSColor?) {
        nameLabel.stringValue = name
        valueLabel.stringValue = value
        valueLabel.textColor = color ?? DS.ink
    }
}

// ============================================================
// MARK: - 运行时（每个在内存里的模型一行，可展开细节）
// ============================================================

final class RuntimeRowView: NSView {
    let entryID: String
    private let disclosure = NSButton(title: "▸", target: nil, action: nil)
    private let nameLabel = dkLabel("", font: DS.text(13, .semibold), color: DS.ink)
    private let engineLabel = dkLabel("", font: DS.caption, color: DS.inkTertiary)
    private let pill = Pill("—")
    private let memLabel = dkLabel("", font: DS.rowMono, color: DS.ink, align: .right)
    /// 「模型运行时」里的直接卸载按钮：内存里在跑的模型不必再回下面的模型管理器去找。
    private let stopButton = NSButton(title: "卸载", target: nil, action: nil)
    /// 指标行：窄窗口时允许折成两行，别把「输入/输出 token」截成省略号（用户 2026-11-03 报）
    private let metricLine = dkLabel("", font: DS.captionMono, color: DS.inkSecondary, wrap: true)
    private let detailStack: NSStackView
    private let detailLabels: [NSTextField]
    private var expanded = false
    /// 窄窗两行排版（2026-12-27 用户令）：行宽 < narrowBreak 时模型名独占第 1 行，引擎/状态/内存/卸载落第 2 行。
    static let narrowBreak: CGFloat = 580
    private let rowA = NSStackView()
    private let rowB = NSStackView()
    private let spacerWide = dkSpacer()
    private let spacerNarrow = dkSpacer()
    private var narrowApplied = false
    private var engineName = ""
    var onToggle: (() -> Void)?
    var onStop: (() -> Void)?

    init(id: String) {
        entryID = id
        detailLabels = (0..<3).map { _ in dkLabel("", font: DS.captionMono, color: DS.inkTertiary) }
        detailStack = dkVStack(detailLabels, spacing: 3)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        disclosure.isBordered = false
        disclosure.font = DS.text(11, .semibold)
        disclosure.contentTintColor = DS.inkSecondary
        disclosure.target = self
        disclosure.action = #selector(toggle)
        disclosure.setButtonType(.momentaryPushIn)
        disclosure.translatesAutoresizingMaskIntoConstraints = false

        stopButton.bezelStyle = .rounded
        stopButton.controlSize = .small
        stopButton.font = DS.text(11)
        stopButton.target = self
        stopButton.action = #selector(stopTapped)
        stopButton.translatesAutoresizingMaskIntoConstraints = false
        stopButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
        stopButton.contentTintColor = DS.ink(DS.red)

        memLabel.widthAnchor.constraint(equalToConstant: 78).isActive = true
        metricLine.maximumNumberOfLines = 2
        nameLabel.setContentCompressionResistancePriority(.init(300), for: .horizontal)

        rowA.orientation = .horizontal
        rowA.alignment = .centerY
        rowA.spacing = 8
        rowA.translatesAutoresizingMaskIntoConstraints = false
        rowB.orientation = .horizontal
        rowB.alignment = .centerY
        rowB.spacing = 8
        rowB.translatesAutoresizingMaskIntoConstraints = false
        arrangeRows(narrow: false)
        let top = dkVStack([rowA, rowB], spacing: 4)
        let root = dkVStack([top, metricLine, detailStack], spacing: 4)
        addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            top.widthAnchor.constraint(equalTo: root.widthAnchor),
            rowA.widthAnchor.constraint(equalTo: top.widthAnchor),
            rowB.widthAnchor.constraint(equalTo: top.widthAnchor),
            metricLine.widthAnchor.constraint(equalTo: root.widthAnchor),
            detailStack.widthAnchor.constraint(equalTo: root.widthAnchor),
        ])
        detailStack.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggle() {
        expanded.toggle()
        detailStack.isHidden = !expanded
        disclosure.title = expanded ? "▾" : "▸"
        onToggle?()
    }

    @objc private func stopTapped() { onStop?() }

    func setExpanded(_ on: Bool) {
        expanded = on
        detailStack.isHidden = !on
        disclosure.title = on ? "▾" : "▸"
    }

    /// 宽版单行 / 窄版两行（2026-12-27 用户令）：窄时模型名独占第 1 行，引擎·状态·内存·卸载在第 2 行。
    private func arrangeRows(narrow: Bool) {
        func fill(_ row: NSStackView, _ views: [NSView]) {
            for v in row.arrangedSubviews {
                row.removeArrangedSubview(v)
                v.removeFromSuperview()
            }
            for v in views { row.addArrangedSubview(v) }
        }
        engineLabel.stringValue = engineName.isEmpty ? "" : (narrow ? engineName : "· " + engineName)
        if narrow {
            // 2026-12-27 用户令补：窄窗第一行放不下时模型名折成 ≤2 行（完整显示，⛔ 不尾截成「…」）
            nameLabel.usesSingleLineMode = false
            nameLabel.maximumNumberOfLines = 2
            nameLabel.lineBreakMode = .byTruncatingTail
            nameLabel.cell?.wraps = true
            nameLabel.cell?.truncatesLastVisibleLine = true
            fill(rowA, [disclosure, nameLabel, spacerWide])
            fill(rowB, [engineLabel, pill, spacerNarrow, memLabel, stopButton])
            rowB.isHidden = false
            nameLabel.setContentCompressionResistancePriority(.init(300), for: .horizontal)
        } else {
            nameLabel.usesSingleLineMode = true
            nameLabel.maximumNumberOfLines = 1
            nameLabel.lineBreakMode = .byTruncatingTail
            nameLabel.cell?.wraps = false
            nameLabel.cell?.truncatesLastVisibleLine = false
            nameLabel.preferredMaxLayoutWidth = 0
            nameLabel.invalidateIntrinsicContentSize()
            fill(rowA, [disclosure, nameLabel, engineLabel, spacerWide, pill, memLabel, stopButton])
            fill(rowB, [])
            rowB.isHidden = true
            nameLabel.setContentCompressionResistancePriority(.init(300), for: .horizontal)
        }
        narrowApplied = narrow
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let want = newSize.width > 0 && newSize.width < Self.narrowBreak
        if want != narrowApplied { arrangeRows(narrow: want) }
    }

    override func layout() {
        super.layout()
        guard narrowApplied else { return }
        let dw = disclosure.frame.width > 2 ? disclosure.frame.width : 18
        let w = max(80, bounds.width - dw - 24)
        if abs(nameLabel.preferredMaxLayoutWidth - w) > 0.5 {
            nameLabel.preferredMaxLayoutWidth = w
            nameLabel.invalidateIntrinsicContentSize()
        }
    }

    func update(name: String, engine: String, state: ModelState, memGB: Double,
                metric: RuntimeMetric?, action: ModelActionRunner.State?,
                canStop: Bool = true, busy: Bool = false, blockedReason: String? = nil) {
        nameLabel.stringValue = name
        engineName = engine
        engineLabel.stringValue = engine.isEmpty ? "" : (narrowApplied ? engine : "· " + engine)
        pill.update(state.text, color: state.color)
        memLabel.stringValue = memGB > 0.01 ? String(format: "%.2f GB", memGB) : "—"
        memLabel.toolTip = "物理占用（不可回收）：匿名 dirty + wired + Metal/GPU，与活动监视器同口径"

        // 卸载按钮：内存里在跑就能点（与模型管理器的 canStop 同一判据），停止过程中显示进度并禁用
        let stopping = isStopping(action)
        stopButton.isEnabled = canStop && !busy
        stopButton.title = stopping ? "停止中…" : "卸载"
        stopButton.toolTip = canStop
            ? "卸载 / 停止「\(name)」——与模型管理器里的卸载等价"
            : (blockedReason ?? "这个运行中的模型没有可用的停止方式")

        var bits: [String] = []
        if let m = metric {
            if let up = m.uptime { bits.append("运行 " + prettyUptime(up)) }
            if let md = m.media {
                // 生图 / 视频：轮次 · 每轮耗时 · 当前这轮的已用时间
                bits.append(contentsOf: mediaSummaryLine(md))
            } else {
                // 2026-12-18 用户令（DESIGN §3.35 补段）：预填 / 解码显示**瞬时**速度，
                // 请求数 / 输入 / 输出显示**自本次加载累计**（用户报「一直偏小，好像不是累计数字」）。
                // 口径提示不上这一行（2026-11-29 用户令），挂 tooltip 与展开区。
                let pf = m.displayPrefillTokS
                let dc = m.displayDecodeTokS
                bits.append("prefill " + (pf.map { String(format: "%.0f tok/s", $0) } ?? "—"))
                bits.append("decode " + (dc.map { String(format: "%.1f tok/s", $0) } ?? "—"))
                if let c = m.concurrencyText { bits.append(c) }   // 并发 >1 路才显示（DESIGN §3.38）
                if m.requests > 0 { bits.append("\(m.requests) 次请求") }
                if m.tokensIn > 0 || m.tokensOut > 0 {
                    bits.append("输入 \(compactCount(m.tokensIn)) / 输出 \(compactCount(m.tokensOut))")
                }
            }
        } else {
            bits.append("指标来源未配置（只显示运行时间）")
        }
        if let a = action, a.phase.isBusy || !a.detail.isEmpty || isFailed(a.phase) {
            bits.append(actionText(a))
        }
        metricLine.stringValue = bits.joined(separator: " · ")
        if let m = metric, m.media == nil {
            metricLine.toolTip = runtimeMetricTooltip(m)
        } else {
            metricLine.toolTip = nil
        }

        // 展开区：来源 / 端口与 pid / 备注
        var d: [String] = []
        if let m = metric, let md = m.media {
            // 生图 / 视频：当前这轮 · 每轮耗时与上一条规格 · 数据来源（三项由 mediaDetailLines 给）
            d.append(contentsOf: mediaDetailLines(md))
        } else if let m = metric {
            d.append("平均 TTFT：" + (m.ttftAvgS.map { String(format: "%.2f s", $0) } ?? "—")
                     + "　｜　数据来源：" + (m.source.isEmpty ? "未配置" : m.source))
            if let last = m.lastRequestAt {
                d.append("最近一次请求：" + timeString(last) + (m.note.isEmpty ? "" : "　｜　" + m.note))
            } else if !m.note.isEmpty {
                d.append("备注：" + m.note)
            } else {
                d.append("本次加载后还没有请求")
            }
            if let n = m.liveConcurrency, n > 1 {
                d.append("当前并发：\(n) 路（引擎自报在途请求数；只有 1 路时不显示）")
            }
            d.append("口径：速度取瞬时（prefill 最近一次有新增输入的请求；decode 最近 3 秒实际生成，空闲显示最近一次）；请求 / 输入 / 输出为自本次加载累计")
        } else {
            d.append("未配置日志 / /metrics 指标来源 —— 在 registry.json 的 recipes 里填 log + metrics 即可")
            d.append("生图 / 视频服务填 media（comfyui 或 mlxserve），就会改显示轮次与每轮耗时")
        }
        for (i, l) in detailLabels.enumerated() {
            l.stringValue = i < d.count ? d[i] : ""
            l.isHidden = i >= d.count
        }
    }

    private func isFailed(_ p: ModelActionRunner.Phase) -> Bool {
        if case .failed = p { return true }
        return false
    }

    private func isStopping(_ a: ModelActionRunner.State?) -> Bool {
        guard let a = a else { return false }
        if case .stopping = a.phase { return true }
        return false
    }

    private func actionText(_ a: ModelActionRunner.State) -> String {
        switch a.phase {
        case .launching(let t): return "拉起中 " + prettyUptime(Date().timeIntervalSince(t))
        case .stopping(let t):  return "停止中 " + prettyUptime(Date().timeIntervalSince(t))
        case .failed(let m):    return "失败：" + m
        case .idle:             return a.detail
        }
    }
}

/// 运行时指标行的 tooltip：口径不放行上，挂这里（2026-11-29 用户令：运行时部分不显示
/// 「近 5 分钟」「映射多少 GB」这类口径提示）。
private func runtimeMetricTooltip(_ m: RuntimeMetric) -> String {
    var lines = ["prefill / decode 显示瞬时速度：prefill = 最近一次有新增输入的请求（prompt_read ÷ prompt_ms）；"
                 + "decode = 最近窗口实际生成的 token/秒，多路并发时是所有并发生成的速度之和（不是某一路），空闲时显示最近一次解码速度。"]
    if let n = m.liveConcurrency, n > 1 {
        lines.append("当前并发：\(n) 路（引擎自报的在途请求数，含 prefill / decode；只有 1 路时不显示）。")
    }
    if !m.prefillLabel.isEmpty { lines.append("prefill 这条读数的来源：\(m.prefillLabel)。") }
    lines.append("prefill 只统计真正读了新输入的请求：前缀缓存命中占绝大多数的请求，prompt 阶段几乎全是"
                 + "缓存开销，算进去会出现十几 tok/s 的假数（分子只数新增 token，分母却含全部开销）。")
    var windows: [String] = []
    if let p = m.windowPrefillTokS { windows.append(String(format: "prefill %.0f tok/s", p)) }
    if let d = m.windowDecodeTokS { windows.append(String(format: "decode %.1f tok/s", d)) }
    if !windows.isEmpty {
        lines.append("近 5 分钟均值（窗口内无请求时取最近 3 次）：" + windows.joined(separator: " · "))
    }
    var totals: [String] = []
    if let p = m.prefillTokS { totals.append(String(format: "prefill %.0f tok/s", p)) }
    if let d = m.decodeTokS { totals.append(String(format: "decode %.1f tok/s", d)) }
    if !totals.isEmpty { lines.append("自本次加载累计速度：" + totals.joined(separator: " · ")) }
    lines.append("请求数 / 输入 / 输出：自本次加载起的累计量。")
    return lines.joined(separator: "\n")
}

private func compactCount(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
    if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000) }
    return "\(n)"
}

private func timeString(_ d: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f.string(from: d)
}

// ============================================================
// MARK: - 模型管理器的一行
// ============================================================

final class CatalogRowView: NSView {
    let entryID: String
    private let dot = NSView()
    private let titleLabel = dkLabel("", font: DS.text(12.5, .medium), color: DS.ink)
    private let subLabel = dkLabel("", font: DS.caption, color: DS.inkSecondary)
    /// 策略摘要单独一行（最多 1 行截断）；统计 / 目录行放 subLabel（最多 2 行换行，G279）
    private let policyLabel = dkLabel("", font: DS.caption, color: DS.inkSecondary)
    private let sizeLabel = dkLabel("", font: DS.captionMono, color: DS.inkSecondary, align: .right)
    private let estLabel = dkLabel("", font: DS.captionMono, color: DS.inkSecondary, align: .right)
    private let pill = Pill("—")
    private let launchButton = NSButton(title: "拉起", target: nil, action: nil)
    private let stopButton = NSButton(title: "卸载", target: nil, action: nil)
    private let stateLabel = dkLabel("", font: DS.caption, color: DS.inkTertiary)
    /// 分类小标签：网格不再按分类分段，分类信息落进方块里
    private let categoryLabel = dkLabel("", font: DS.captionMono, color: DS.inkTertiary)
    /// 类型徽标：SF Symbol + 分类配色，一眼区分 推理 / 生图 / 视频 / 语音 / 嵌入 / 服务
    private let categoryBadge: NSImageView = {
        let v = NSImageView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.imageScaling = .scaleProportionallyDown
        v.setContentHuggingPriority(.required, for: .horizontal)
        v.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            v.widthAnchor.constraint(equalToConstant: 15),
            v.heightAnchor.constraint(equalToConstant: 15),
        ])
        return v
    }()
    /// 大水印：同一枚图标放大到半透明铺在卡片底上（2026-11-04 用户要求），
    /// 远处一眼就能认出这是推理 / 生图 / 视频 / 语音。
    private let watermark: NSImageView = {
        let v = NSImageView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.imageScaling = .scaleProportionallyUpOrDown
        v.isEditable = false
        return v
    }()
    private let policyButton = NSButton(title: "策略", target: nil, action: nil)
    var onLaunch: (() -> Void)?
    var onStop: (() -> Void)?
    var onEditPolicy: (() -> Void)?

    init(id: String) {
        entryID = id
        super.init(frame: .zero)
        // 卡片外观：宽度由网格决定（不再占满整行），内部全部竖直排
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1
        layer?.borderColor = DS.cardBorder.cgColor
        layer?.backgroundColor = DS.cardBG.cgColor

        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true

        titleLabel.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        // 长模型名换行显示（最多两行）——不靠把方块加宽（2026-11-02 用户裁定）
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = false
        titleLabel.cell?.wraps = true
        // wraps + truncatesLastVisibleLine 才会有「第二行末尾省略号」；
        // 只设 wraps 会在词中间硬切（实测长模型名会在连字符处被切掉后半段）。
        titleLabel.cell?.truncatesLastVisibleLine = true
        policyLabel.setContentCompressionResistancePriority(.init(300), for: .horizontal)
        policyLabel.maximumNumberOfLines = 1
        policyLabel.lineBreakMode = .byTruncatingTail
        subLabel.setContentCompressionResistancePriority(.init(300), for: .horizontal)
        // 统计行可换行（最多 2 行）：窄卡片（236–269 pt）也能把「累计运行 / 访问 / 输入 / 输出」看全
        subLabel.maximumNumberOfLines = 2
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.usesSingleLineMode = false
        subLabel.cell?.wraps = true
        subLabel.cell?.truncatesLastVisibleLine = true
        stateLabel.maximumNumberOfLines = 1
        stateLabel.lineBreakMode = .byTruncatingTail

        for b in [launchButton, stopButton, policyButton] {
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = DS.text(11)
            b.translatesAutoresizingMaskIntoConstraints = false
            if b !== policyButton {
                b.widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
            }
        }
        policyButton.target = self
        policyButton.action = #selector(policyTapped)
        policyButton.toolTip = "编辑调度策略（写回 registry.json）"
        launchButton.target = self
        launchButton.action = #selector(launchTapped)
        stopButton.target = self
        stopButton.action = #selector(stopTapped)

        sizeLabel.alignment = .left
        estLabel.alignment = .left

        let titleRow = dkHStack([categoryBadge, dot, titleLabel, dkSpacer(), pill], spacing: 6)
        let metaRow = dkHStack([categoryLabel, sizeLabel, estLabel, dkSpacer()], spacing: 8)
        let buttonRow = dkHStack([policyButton, dkSpacer(), launchButton, stopButton], spacing: 6)
        let content = dkVStack([titleRow, policyLabel, subLabel, metaRow, stateLabel], spacing: 4)
        policyLabel.isHidden = true
        stateLabel.isHidden = true
        addSubview(watermark)        // 先加 = 在最底层，内容压在水印上
        watermark.wantsLayer = true
        NSLayoutConstraint.activate([
            watermark.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            watermark.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 2),
            watermark.widthAnchor.constraint(equalToConstant: 108),
            watermark.heightAnchor.constraint(equalToConstant: 108),
        ])
        addSubview(content)
        addSubview(buttonRow)
        content.translatesAutoresizingMaskIntoConstraints = false
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            // 按钮钉在方块底部：方块高度随模型大小变，按钮不能跟着文字浮在半空
            buttonRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            buttonRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            buttonRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            content.bottomAnchor.constraint(lessThanOrEqualTo: buttonRow.topAnchor, constant: -6),
            titleRow.widthAnchor.constraint(equalTo: content.widthAnchor),
            metaRow.widthAnchor.constraint(equalTo: content.widthAnchor),
            buttonRow.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func policyTapped() { onEditPolicy?() }
    @objc private func launchTapped() { onLaunch?() }
    @objc private func stopTapped() { onStop?() }

    /// 方块表面色 = 状态色（DESIGN.md §2.3 语义色，2026-11-02 用户裁定）
    ///   运行中/待机 蓝 · 拉起中/停止中 琥珀（更浓） · 可拉起 绿 · 勉强够 黄 · 内存不足 红 · 不可单独起 灰
    private func surfaceTint(entry: CatalogEntry, fit: FitLevel, busy: Bool) -> NSColor {
        if busy { return DS.amber }
        switch entry.state {
        case .running, .idle: return DS.blue
        case .loading:        return DS.amber
        case .failed:         return DS.red
        default:              break
        }
        // 内存不足先判：那是「状态」，不能被「未配置启动方式」的灰盖掉
        if fit == .insufficient { return DS.red }
        if !entry.canLaunch { return DS.inkTertiary }
        return fit.color
    }

    func update(entry: CatalogEntry, fit: FitLevel, action: ModelActionRunner.State?,
                policy: HubPolicyEntry? = nil, metric: RuntimeMetric? = nil,
                compact: Bool = false, lifetime: LifetimeStats? = nil) {
        titleLabel.stringValue = entry.title
        // 副标题固定结构：
        //   第一行 = 策略摘要（没有策略时退化为目录）
        //   第二行 = 目录末段（路径全量、含哪些部件都进 tooltip）
        var dirLine = entry.subtitle
        if let sep = dirLine.range(of: " · ") {
            let head = String(dirLine[..<sep.lowerBound])
            let path = String(dirLine[sep.upperBound...])
            let tail = (path as NSString).lastPathComponent
            if !tail.isEmpty { dirLine = head + " · " + tail }
        }
        var tip = entry.subtitle
        if !entry.parts.isEmpty && entry.category != .part {
            tip += "\n含 " + entry.parts.joined(separator: "、")
        }
        // 累计统计行（DESIGN §3.37 · 2026-12-23 用户令）：文本模型的卡片显示
        // 累计运行时间 · 累计访问次数 · 累计输入 / 输出量（跨加载 / 跨重启持久化）。
        // 媒体模型仍按 §3.4 的媒体行显示，不显示 token 项。
        var lifeLine: String?
        var lifeTip: String?
        if let s = lifetime, metric?.media == nil {
            var bits: [String] = []
            if s.runningSeconds >= 1 { bits.append("累计运行 " + shortUptime(s.runningSeconds)) }
            if s.requests > 0 { bits.append("访问 \(s.requests) 次") }
            if s.tokensIn > 0 || s.tokensOut > 0 {
                bits.append("输入 \(compactCount(s.tokensIn))/输出 \(compactCount(s.tokensOut))")
            }
            if !bits.isEmpty {
                lifeLine = bits.joined(separator: " · ")
                lifeTip = "累计统计（跨加载 / 跨重启）：运行 \(shortUptime(s.runningSeconds)) · 访问 \(s.requests) 次 · 输入 \(s.tokensIn) / 输出 \(s.tokensOut) token"
            }
        }
        // 「池内」的卡显示运行指标，「池外」的卡显示目录 —— 同一张卡的两个形态，
        // 不额外增加行数（卡片高度固定，多一行会挤掉按钮）。
        let isLoaded = [ModelState.running, .idle, .loading].contains(entry.state)
        var metricLine: String?
        if isLoaded, let mt = metric {
            var bits: [String] = []
            if let up = mt.uptime { bits.append("已跑 " + prettyUptime(up)) }
            if let md = mt.media {
                // 生图 / 视频：卡片上只留「几张 / 每张多久 / 当前这一张多久」
                bits.append(contentsOf: mediaCompactLine(md))
            } else {
                if let d = mt.displayDecodeTokS { bits.append(String(format: "decode %.0f tok/s", d)) }
                if mt.requests > 0 { bits.append("\(mt.requests) 请求") }
            }
            if !bits.isEmpty { metricLine = bits.joined(separator: " · ") }
        }
        let secondLine = lifeLine ?? metricLine ?? dirLine
        // 策略摘要单独一行（截断），统计 / 目录行另用一个可换行的 label（G279）：
        // 窄卡片上累计统计换行显示完整，不再在「输入…」处被截断。
        if let policyLine = HubPolicies.summary(for: entry) {
            policyLabel.stringValue = policyLine
            tip = (HubPolicies.fullSummary(for: entry) ?? "") + "\n" + tip
        } else {
            policyLabel.stringValue = ""
        }
        subLabel.stringValue = secondLine
        if let lifeTip = lifeTip { tip += "\n" + lifeTip }
        if (metricLine != nil || lifeLine != nil), let mt = metric {
            var detail: [String] = []
            if let md = mt.media {
                detail.append(contentsOf: mediaDetailLines(md).prefix(2))
            } else {
                if let p = mt.displayPrefillTokS {
                    detail.append(String(format: "prefill %.0f tok/s", p))
                }
                if let d = mt.displayDecodeTokS { detail.append(String(format: "decode %.0f tok/s", d)) }
                if let c = mt.prefillTokS { detail.append(String(format: "自加载累计 %.0f tok/s", c)) }
                if let t2 = mt.ttftAvgS { detail.append(String(format: "TTFT %.2fs", t2)) }
                if mt.tokensOut > 0 {
                    detail.append("输出 \(mt.tokensOut >= 1000 ? "\(mt.tokensOut / 1000)k" : "\(mt.tokensOut)")")
                }
            }
            if !detail.isEmpty { tip += "\n" + detail.joined(separator: " · ") }
            tip += "\n（目录：\(entry.subtitle)）"
        }
        subLabel.toolTip = tip
        policyLabel.toolTip = tip
        // 紧凑方块（小模型）：藏副标题，让方块真的只占一小块
        policyLabel.isHidden = compact || policyLabel.stringValue.isEmpty
        subLabel.isHidden = compact
        sizeLabel.stringValue = entry.diskGB > 0.01 ? String(format: "盘 %.1f GB", entry.diskGB) : "盘 —"
        estLabel.stringValue = entry.estMemGB > 0.01 ? String(format: "≈%.1f GB", entry.estMemGB) : "—"
        estLabel.toolTip = entry.estBasis
        categoryLabel.stringValue = entry.category.icon + " " + entry.category.title
        // 类型视觉：形状 + 配色都由数据决定（registry.json 的 categoryVisuals 可覆盖）
        let symName = ModelVisuals.symbol(entry.category)
        let accent = ModelVisuals.color(entry.category)
        let sym = NSImage(systemSymbolName: symName, accessibilityDescription: entry.category.title)
        sym?.isTemplate = true
        categoryBadge.image = sym
        categoryBadge.contentTintColor = accent
        categoryBadge.toolTip = entry.category.title
        // 半透明大水印：同一枚图标放大铺在右上，图标色 = 类型色
        let big = NSImage(systemSymbolName: symName, accessibilityDescription: entry.category.title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: compact ? 64 : 96, weight: .regular))
        big?.isTemplate = true
        watermark.image = big
        watermark.contentTintColor = accent
        watermark.alphaValue = compact ? 0.10 : 0.13
        let running = [ModelState.running, .idle, .loading].contains(entry.state)
        if running {
            pill.update(entry.state.text, color: entry.state.color)
            dot.layer?.backgroundColor = entry.state.color.cgColor
        } else {
            pill.update(fit.text(canLaunch: entry.canLaunch), color: fit.color)
            dot.layer?.backgroundColor = fit.color.cgColor
        }

        // 方块表面按状态着色（2026-11-02 用户裁定：颜色 = 状态，一眼可辨）
        // 用不透明混色而不是半透明底：卡片底色是近白，9% alpha 的色块在浅底上等于没上色（踩过）。
        let busyNow = action?.phase.isBusy ?? false
        let tint = surfaceTint(entry: entry, fit: fit, busy: busyNow)
        let wash = DS.cardBG.blended(withFraction: busyNow ? 0.22 : 0.14, of: tint) ?? DS.cardBG
        layer?.backgroundColor = wash.cgColor
        layer?.borderColor = tint.withAlphaComponent(busyNow ? 0.75 : 0.45).cgColor
        layer?.borderWidth = busyNow ? 1.5 : 1

        policyButton.isHidden = (policy == nil)
        let busy = action?.phase.isBusy ?? false
        launchButton.isEnabled = entry.canLaunch && !busy
        stopButton.isEnabled = entry.canStop && !busy
        launchButton.toolTip = entry.canLaunch ? "按配方拉起（\(entry.recipe?.start?.display ?? "内置适配器")）"
                                               : (entry.blockedReason ?? "不可拉起")
        stopButton.toolTip = entry.canStop ? "卸载 / 停止" : (entry.blockedReason ?? "不可卸载")

        var note = ""
        if let a = action {
            switch a.phase {
            case .launching(let t): note = "拉起中 " + prettyUptime(Date().timeIntervalSince(t)) + "…" + (a.detail.isEmpty ? "" : "（\(a.detail)）")
            case .stopping(let t):  note = "停止中 " + prettyUptime(Date().timeIntervalSince(t)) + "…"
            case .failed(let m):    note = "✗ " + m + (a.detail.isEmpty ? "" : "　" + a.detail.replacingOccurrences(of: "\n", with: " "))
            case .idle:             note = a.detail
            }
        } else if !entry.canLaunch && entry.state != .running && entry.state != .idle {
            note = entry.blockedReason ?? ""
        }
        // 策略只在副标题第一行显示一次（这里不再重复，否则同一张卡出现两条策略）
        stateLabel.stringValue = note
        stateLabel.isHidden = compact || note.isEmpty
        stateLabel.textColor = {
            if case .failed = action?.phase { return DS.ink(DS.red) }
            return DS.inkTertiary
        }()
    }
}

// ============================================================
// MARK: - 中枢策略缓存（界面展示用）
// ============================================================

enum HubPolicies {
    private(set) static var registry = HubRegistry.load()
    private static var registryWatch: Timer?
    private static var lastRegistryMtime: Date?

    static func refresh() { registry = HubRegistry.load() }

    /// registry.json 热加载：5 s 一拍比 mtime，变了就自动刷新策略缓存。
    /// 治「改了注册表必须重启 GUI 进程才生效」的老坑——serve 侧本来就每请求 load，
    /// GUI 的静态缓存是唯一 stale 点。幂等（重复调用无操作）。
    static func startRegistryWatch() {
        guard registryWatch == nil else { return }
        lastRegistryMtime = registryMtime()
        let t = Timer(timeInterval: 5.0, repeats: true) { _ in
            let m = registryMtime()
            if let m, m != lastRegistryMtime {
                lastRegistryMtime = m
                refresh()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        registryWatch = t
    }

    private static func registryMtime() -> Date? {
        let a = try? FileManager.default.attributesOfItem(atPath: SupportDir.registry)
        return a?[.modificationDate] as? Date
    }

    static func policy(for entry: CatalogEntry) -> HubPolicyEntry? {
        registry.entry(for: entry.id, recipe: entry.recipe?.id)
    }

    /// 「策略：驻留 · 掉线不重拉 · 互斥 X · 不对外」这样的单行摘要
    static func summary(for entry: CatalogEntry) -> String? {
        guard let pol = policy(for: entry) else { return nil }
        // 只列「偏离默认」的项：默认是 不自启 / 掉线不重拉 / 对外。
        // 全列出来会在窄卡片里被省略号吃掉（每一行都是 5-6 个词）。
        var badges: [String] = [pol.resident ? "驻留" : "不驻留"]
        if pol.autoStart { badges.append("自启") }
        if pol.restartOnCrash { badges.append("崩溃重拉") }
        if !pol.mutexWith.isEmpty { badges.append("互斥 " + pol.mutexWith.joined(separator: "/")) }
        if !pol.exposed { badges.append("不对外") }
        if let g = pol.group { badges.append("组 " + g) }
        return badges.joined(separator: " · ")
    }

    /// 完整策略（给 tooltip 用，不省略任何一项）
    static func fullSummary(for entry: CatalogEntry) -> String? {
        guard let pol = policy(for: entry) else { return nil }
        var parts: [String] = [pol.resident ? "驻留内存" : "不驻留"]
        parts.append(pol.autoStart ? "开机自启" : "不自启")
        parts.append(pol.restartOnCrash ? "崩溃自动重拉" : "掉线不重拉")
        if !pol.mutexWith.isEmpty { parts.append("互斥 " + pol.mutexWith.joined(separator: "/")) }
        parts.append(pol.exposed ? "对外可见" : "不对外")
        if let g = pol.group { parts.append("组 " + g) }
        return "策略：" + parts.joined(separator: " · ")
    }
}

// ============================================================
// MARK: - 工作组的一行
// ============================================================

final class WorkgroupRowView: NSView {
    let groupID: String
    private let nameLabel = dkLabel("", font: DS.text(12.5, .semibold), color: DS.ink)
    private let memberLabel = dkLabel("", font: DS.caption, color: DS.inkTertiary)
    private let estLabel = dkLabel("", font: DS.captionMono, color: DS.inkSecondary, align: .right)
    private let pill = Pill("—")
    private let launchButton = NSButton(title: "启动全部", target: nil, action: nil)
    private let stopButton = NSButton(title: "停止全部", target: nil, action: nil)
    private let deleteButton = NSButton(title: "删除", target: nil, action: nil)
    var onLaunch: (() -> Void)?
    var onStop: (() -> Void)?
    var onDelete: (() -> Void)?

    init(id: String) {
        groupID = id
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for b in [launchButton, stopButton, deleteButton] {
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = DS.text(11)
            b.translatesAutoresizingMaskIntoConstraints = false
        }
        launchButton.widthAnchor.constraint(equalToConstant: 70).isActive = true
        stopButton.widthAnchor.constraint(equalToConstant: 70).isActive = true
        deleteButton.widthAnchor.constraint(equalToConstant: 46).isActive = true
        deleteButton.contentTintColor = DS.red
        launchButton.target = self; launchButton.action = #selector(launchTapped)
        stopButton.target = self; stopButton.action = #selector(stopTapped)
        deleteButton.target = self; deleteButton.action = #selector(deleteTapped)

        estLabel.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let text = dkVStack([nameLabel, memberLabel], spacing: 1)
        let row = dkHStack([text, dkSpacer(), estLabel, pill, launchButton, stopButton, deleteButton], spacing: 8)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func launchTapped() { onLaunch?() }
    @objc private func stopTapped() { onStop?() }
    @objc private func deleteTapped() { onDelete?() }

    func update(group: Workgroup, members: [CatalogEntry], fit: FitLevel, action: ModelActionRunner.State?) {
        nameLabel.stringValue = group.name
        let names = members.map { $0.title }
        memberLabel.stringValue = names.isEmpty ? "（成员已不在清单里）" : names.joined(separator: " + ")
        let total = members.reduce(0) { $0 + $1.estMemGB }
        // 已经在内存里的成员不该再算进「还要多少内存」——
        // 否则「27B 已在跑 + 再拉一个生图」会被判成放不下（实测被用户抓到）。
        let resident = members.filter { [.running, .idle, .loading].contains($0.state) }
        let needed = total - resident.reduce(0) { $0 + $1.estMemGB }
        if resident.isEmpty {
            estLabel.stringValue = total > 0.01 ? String(format: "≈%.1f GB", total) : "—"
        } else {
            estLabel.stringValue = String(format: "≈%.1f（需再 %.1f）", total, max(0, needed))
        }
        pill.update(fit.text(canLaunch: members.contains { $0.canLaunch }), color: fit.color)
        let busy = action?.phase.isBusy ?? false
        launchButton.isEnabled = !busy && !members.isEmpty
        stopButton.isEnabled = !busy && !members.isEmpty
        if let a = action {
            switch a.phase {
            case .launching(let t): memberLabel.stringValue = "启动中 " + prettyUptime(Date().timeIntervalSince(t)) + "… " + (a.detail)
            case .stopping:         memberLabel.stringValue = "停止中… " + (a.detail)
            case .failed(let m):    memberLabel.stringValue = "✗ " + m + " " + (a.detail)
            case .idle:             if !a.detail.isEmpty { memberLabel.stringValue = a.detail }
            }
        }
    }
}

// ============================================================
// MARK: - 新建工作组（sheet）
// ============================================================

final class WorkgroupSheet: NSObject {
    private var window: NSWindow?
    private var nameField: NSTextField!
    private var checks: [(id: String, box: NSButton)] = []
    private var completion: ((Workgroup?) -> Void)?

    func present(in parent: NSWindow, entries: [CatalogEntry], existing: [Workgroup], done: @escaping (Workgroup?) -> Void) {
        completion = done
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "新建工作组"
        w.appearance = NSAppearance(named: .aqua)
        let content = NSView(frame: w.contentLayoutRect)
        w.contentView = content

        let name = NSTextField(string: "")
        name.placeholderString = "工作组名字（例如：27B + 生图）"
        name.font = DS.text(13)
        name.translatesAutoresizingMaskIntoConstraints = false
        nameField = name

        let hint = dkLabel("勾选要一起拉起的模型。合计内存按各自的估算相加；红色表示当前内存放不下这几个同时驻留。",
                           font: DS.caption, color: DS.inkTertiary, wrap: true)
        hint.preferredMaxLayoutWidth = 460

        let listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6
        listStack.translatesAutoresizingMaskIntoConstraints = false

        for e in entries where e.category != .part {
            let box = NSButton(checkboxWithTitle: e.title + "　≈" + String(format: "%.1f GB", e.estMemGB),
                               target: nil, action: nil)
            box.font = DS.text(12)
            box.translatesAutoresizingMaskIntoConstraints = false
            box.state = .off
            listStack.addArrangedSubview(box)
            checks.append((e.id, box))
        }

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .bezelBorder
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(listStack)
        scroll.documentView = doc
        NSLayoutConstraint.activate([
            listStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 8),
            listStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 10),
            listStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -10),
            listStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        let save = NSButton(title: "保存", target: self, action: #selector(saveTapped))
        save.keyEquivalent = "\r"
        for b in [cancel, save] {
            b.bezelStyle = .rounded
            b.translatesAutoresizingMaskIntoConstraints = false
        }
        let buttons = dkHStack([dkSpacer(), cancel, save], spacing: 10)

        for v in [name, hint, scroll, buttons] { content.addSubview(v) }
        NSLayoutConstraint.activate([
            name.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            name.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            name.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            hint.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 8),
            hint.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            hint.trailingAnchor.constraint(equalTo: name.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: name.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -12),
            buttons.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            buttons.trailingAnchor.constraint(equalTo: name.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        _ = existing
        window = w
        parent.beginSheet(w) { _ in }
    }

    @objc private func saveTapped() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        let members = checks.filter { $0.box.state == .on }.map { $0.id }
        guard !name.isEmpty, !members.isEmpty else {
            NSSound.beep()
            return
        }
        finish(Workgroup(id: UUID().uuidString, name: name, members: members))
    }

    @objc private func cancelTapped() { finish(nil) }

    private func finish(_ g: Workgroup?) {
        if let w = window { w.sheetParent?.endSheet(w); w.orderOut(nil) }
        window = nil
        completion?(g)
        completion = nil
    }
}

// ============================================================
// MARK: - 主窗口控制器
// ============================================================

final class MainWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var segment: NSSegmentedControl!
    private var homePage: PageView!
    private var managerPage: PageView!
    /// G333（2026-12-24 用户令）：对外接入二级页——由顶栏「对外接入」按钮进入，不再挂在 AI中枢卡片流里
    private var accessPage: PageView!
    private var accessEntryButton: NSButton!
    private var accessHeaderRow: NSView!
    /// 二级页是否打开（默认 false）；页签切换 / 收起仪表盘 / 返回按钮都会关掉它
    private var accessOpen = false
    private var headerStatus: NSTextField!

    // ---- 数据 ----
    var sampleProvider: (() -> Sample)?
    private let procSampler = ProcessSampler()
    // G373：进程榜采样（ps / libproc）在后台串行队列跑，同一时刻只跑一拍
    private let procSampleQueue = DispatchQueue(label: "dk.processSampler", qos: .utility)
    private var procSampleInFlight = false
    private let watcher = EngineWatcher()
    private let metricsStore = MetricsStore()
    private let inventory = ModelInventory()
    private let actions = ModelActionRunner()
    private var config = LauncherConfig.load()
    /// 中枢策略（registry.json）：界面展示用，每轮重读保持与中枢一致
    private var hubRegistry = HubRegistry.load()
    private var observed = ObservedMemory()
    private var groups: [Workgroup] = WorkgroupStore.load()

    private var snapshot = ModelSnapshot()
    private var engineBusy = false
    private var engineAt = Date.distantPast
    private var metricsByKey: [String: RuntimeMetric] = [:]

    private var entries: [CatalogEntry] = []
    private var diskUnits: [DiskUnit] = []
    private var scanRoots: [String] = []
    private var catalogBusy = false
    private var catalogAt = Date.distantPast
    private var catalogSeconds: Double = 0
    private var catalogFingerprint = ""

    private var budget = MemoryBudget()
    private var latestSample = Sample()
    private var hubSeq = 0
    private let policySheet = PolicyEditSheet()
    /// 窗口已关闭但进程仍在（后台驻留）
    private var windowIsClosed = false
    private var lastRefreshAt = Date.distantPast
    private var timer: Timer?
    private var expandedRuntime = Set<String>()
    /// 自检截图时冻结后台探测/扫盘：注入的演示数据不会被真实数据在两秒内覆盖
    private var selfCheckFrozen = false

    // ---- 资源管理器页视图 ----
    private let cpuTile = StatTile(caption: "CPU 占用")
    private let gpuTile = StatTile(caption: "GPU 占用")
    private let memTile = StatTile(caption: "内存占用")
    private var memBarLabel: NSTextField!
    private var memBar = StackedBar()
    private var memLegend: NSTextField!
    private var memFootnote: NSTextField!
    private var procLines: [[ProcLineView]] = [[], [], []]

    // ---- 顶部常驻区（App 级，不随页签切换）：模型运行时（2026-12-23 用户令 · DESIGN §3.39）----
    // G303（2026-12-23 用户令②③）：标题居中；副标题「内存里正在跑的模型」删除。
    private let runtimeCard = CardView(title: "模型运行时", centerTitle: true)
    private var runtimeRows: [String: RuntimeRowView] = [:]
    private var runtimeEmpty: NSTextField!

    // ---- 紧凑仪表盘模式（2026-12-23 用户令 · G293 重做 · DESIGN §3.40）----
    /// 默认 false = 详细卡片；true = 页面区收缩为各页自己的仪表盘（持久化 dk.compactDash）
    private var compactDash = UserDefaults.standard.bool(forKey: "dk.compactDash")
    /// 顶部常驻区（header → 运行时卡）与箭头按钮的引用：拟合高度要读它们的 frame 高度
    private var headerRowView: NSView!
    private var dashArrowButton: NSButton!
    // G355（2026-12-27 用户令）：收起态 ▾ 放到仪表盘卡片正下方（窗口底边居中）；两套约束互斥切换
    private var cArrowTopRuntime: NSLayoutConstraint!
    private var cArrowBottomRoot: NSLayoutConstraint!
    private var cPagesTopArrow: NSLayoutConstraint!
    private var cPagesTopRuntime: NSLayoutConstraint!
    private var pageBottomsRoot: [NSLayoutConstraint] = []
    private var pageBottomsArrow: [NSLayoutConstraint] = []
    /// root 视图引用：离屏截图把 contentView 从窗口摘下来直接设帧时，拟合还要靠它
    private var rootView: NSView!
    private var homeDashPage: PageView!
    private var dashCard: CardView!   // G369：收起态「去白底板」要调 setFlush
    private var managerDashPage: PageView!
    // 资源管理器仪表盘：三个圆表盘 + 竖条余量表 + 单行进程摘要（G293 用户令③⑤）
    // G366（2026-12-27 用户令）：小盘名称改 CPU / GPU（写在下端缺口）
    private let dashDialC = DashDialView(caption: "CPU")
    private let dashDialG = DashDialView(caption: "GPU")
    private let dashDialM = DashDialView(caption: "MEM")
    private let dashFuelGauge = DashFuelGaugeView()
    private var dashProcSummaryLabel: NSTextField!
    // G303（2026-12-23 用户令①）：响应式仪表行——整行铺满 + 名称三档（窄隐藏/中2行/宽1行）
    private let dashNameC = dkLabel("", font: DS.text(13, .medium), color: DS.ink)
    private let dashNameG = dkLabel("", font: DS.text(13, .medium), color: DS.ink)
    private let dashNameM = dkLabel("", font: DS.text(13, .medium), color: DS.ink)
    private var dashGaugeRow: NSStackView!
    /// 当前响应式档位缓存（0=窄 <560 / 1=中 560..<780 / 2=宽 ≥780，按卡片内容宽）；-1=未定
    private var dashTier = -1
    // AI中枢仪表盘：横向池条带 + 缩写读数行（G293 用户令④⑤）
    private let dashPoolBand = DashPoolBandView()
    // G356（2026-12-27 用户令）：两页仪表盘合一——中央内存圆弧仪表 + 打开对外接入前记住的页面
    private let dashMemArch = DashMemArchView()
    // G357（2026-12-27 用户令）：表盘随卡片宽等比缩放——三条尺寸约束由 updateDashResponsive 改常量
    private var cDialCW: NSLayoutConstraint!
    private var cDialGW: NSLayoutConstraint!
    private var cArchW: NSLayoutConstraint!
    private var dashRespW: CGFloat = -1
    // G359（2026-12-27 用户令）：收起态＝单一方形仪表盘——模型运行时并入四角
    // （TL 模型名+状态 / TR 显存+卸载 / BL 运行时长+请求 / BR prefill+decode），不再单挂“模型运行时”卡
    private var dashSideL: NSView!
    private var dashSideR: NSView!
    // G367（2026-12-27 用户令）：左上＝驻留模型列表（变色圆点 + 简写名逐行；选中行更大更深）
    private var dashModelList: NSStackView!
    private var dashSelectedModelID: String?
    private var dashMemGBLabel: NSTextField!
    private var dashStopButton: NSButton!
    private var dashUptimeLabel: NSTextField!
    private var dashReqLabel: NSTextField!
    private var dashPrefillLabel: NSTextField!
    private var dashDecodeLabel: NSTextField!
    private var dashConcLabel: NSTextField!   // G367：LLM 多并发时右下显示「并发 N 路」
    private var cDashBodyH: NSLayoutConstraint!
    private var cDialCY: NSLayoutConstraint!
    private var cDialGY: NSLayoutConstraint!
    private var cPagesTopHeader: NSLayoutConstraint!
    // G362（2026-12-27 用户令）：收起态无窗口标题栏 —— 抬头两套位（CGM 隐藏、Dockolate 在红绿灯右侧）、▾ 挪到顶部中央
    private var cHeaderTopDetail: NSLayoutConstraint!
    private var cHeaderLeadDetail: NSLayoutConstraint!
    private var cHeaderTopCompact: NSLayoutConstraint!
    private var cHeaderLeadCompact: NSLayoutConstraint!
    private var cArrowTopRoot: NSLayoutConstraint!
    private var dashRuntimeID: String?
    private var accessBackButton: NSButton!
    private var accessReturnSegment = 1
    private var dashPoolRowLeft: NSTextField!
    private var dashPoolRowRight: NSTextField!
    private var dashRunLabel: NSTextField!
    private var dashGroupLabel: NSTextField!
    /// 进入仪表盘前的详细态内容高度（退出时恢复 · G293 用户令②）
    private var detailContentHeight: CGFloat = 0
    /// G360（2026-12-27 用户令）：进收起态前的详细态内容宽度（退出时一并还原）
    private var detailContentWidth: CGFloat = 0
    /// 离屏截图显式给了 --shot-height ⇒ 尊重它，不做自适应拟合
    var shotHeightExplicit = false

    // ---- AI中枢页视图 ----
    private let catalogCard = CardView(title: "模型管理器", subtitle: "")
    private let poolCard = CardView(title: "内存蓄水池", subtitle: "池内＝已驻留与空闲（绿）· 浮出池口＝红 · 右侧小箱＝未载入内存的权重")
    private let poolBar = MemoryReservoirView()
    private var catalogRows: [String: CatalogRowView] = [:]
    /// 每个方块的高度（= 大小编码），刷新时据此决定是否进紧凑态
    private var catalogTileHeights: [String: CGFloat] = [:]
    private var catalogEmpty: NSTextField!
    private var catalogFoot: NSTextField!
    private let catalogList = NSStackView()
    private var catalogHeader: NSTextField!
    // 排序（用户裁定 2026-11-04；术语 2026-11-10 由「托盘」改回「引擎」）：引擎＝调用次数 / 名称；模型＝调用次数 / 名称 / 大小
    private enum EngineSort: Int { case usage, name }
    private enum ModelSort: Int { case usage, name, size }
    // 键名沿用旧称 dk.sortTrays：改名会丢掉用户已存的排序选择
    private var engineSort = EngineSort(rawValue: UserDefaults.standard.integer(forKey: "dk.sortTrays")) ?? .usage
    private var modelSort = ModelSort(rawValue: UserDefaults.standard.integer(forKey: "dk.sortModels")) ?? .usage
    private var engineSortPopup: NSPopUpButton!
    private var modelSortPopup: NSPopUpButton!
    /// 跨加载 / 跨重启的模型累计统计（DESIGN §3.37）：累计运行时间 / 访问次数 / 输入输出量
    private let lifetimeStore = LifetimeStatsStore()
    /// 演示数据用的累计统计（仅 `--shot-manager --demo-models` 注入，不落盘）
    private var demoLifetime: [String: LifetimeStats] = [:]
    /// `--shot-manager` 等离屏验收进程：不写回 UserDefaults（避免和 GUI 抢写累计统计）
    var persistLifetime = true
    /// G363：主窗口是否可见（AppDelegate 启动兜底判据；别拿其它 NSWindow 的可见性代替）
    var isMainWindowVisible: Bool { window?.isVisible ?? false }
    private let workgroupCard = CardView(title: "工作组", subtitle: "一起拉起 / 一起停")
    private var workgroupRows: [String: WorkgroupRowView] = [:]
    private var workgroupEmpty: NSTextField!
    private let sheet = WorkgroupSheet()

    // ---- 对外接入（G333 · 2026-12-24 用户令：顶部按钮 + 二级页；AI中枢页序回到 蓄水池 → 管理器 → 工作组）----
    private let accessCard = CardView(title: "对外接入", subtitle: "OpenAI 兼容接口")
    private var accessHostPopup: NSPopUpButton!
    private var accessStatus: NSTextField!
    private var accessRestart: NSButton!
    private var accessBaseRows = NSStackView()
    private var accessBaseFingerprint = ""
    private var accessKeysList = NSStackView()
    private var accessKeysEmpty: NSTextField!
    private var accessKeyNote: NSTextField!
    private var accessKeysFingerprint = ""
    /// `--demo-models` 注入的演示 Key（假前缀，⛔ 不写真实 provider-keys.json）
    private var demoKeys: [KeyEntry] = []
    private let accessKeySheet = AccessKeySheet()

    // ---- 模型目录（G335 · 2026-12-24 用户令：对外接入二级页一屏取齐配置信息）----
    private var accessModelsList = NSStackView()
    private var accessModelsEmpty: NSTextField!
    private var accessModelNote: NSTextField!
    private var accessModelsFingerprint = ""
    /// `--demo-models` 注入的演示模型目录（假 id / 显示名 / 容量，⛔ 真实模型名与真实容量不出现）
    private var demoCatalog = ProviderCatalog(source: "demo")

    // ============================================================
    // MARK: 生命周期
    // ============================================================

    func show() {
        if window == nil { build() }
        guard let w = window else { return }
        // G360（2026-12-27 用户令）：收起态启动 → 默认小方形、贴屏幕右上角（仪表＝一角小组件）
        if compactDash { placeCompactAtCorner() }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        start()
    }

    // MARK: - 中枢准入（判定交给 HubEnsure，GUI 不自行判断互斥）
    //
    // 2026-11-06 用户令：改成**进程内**调用。原实现每次判定都 fork 一份自身可执行文件
    // （`Bundle.main.executablePath --ensure=… --json`）——一次界面动作就多一个进程、
    // 多一次 1.2 s 采样差分，还是 Dock「最近使用」里多出格子的历史来源。
    // 现在同进程算，采样放后台队列（不能卡主线程），结果回主线程弹窗。

    private func hubVerdict(id: String, forceSwitch: Bool,
                            completion: @escaping (HubEnsure.Outcome) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = HubEnsure.decide(target: id, ask: false, forceSwitch: forceSwitch)
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func hubAdmit(entry: CatalogEntry, completion: @escaping (Bool) -> Void) {
        guard let pol = HubPolicies.policy(for: entry) else { completion(true); return }  // 没策略：沿用旧行为
        hubVerdict(id: pol.id, forceSwitch: false) { [weak self] verdict in
            guard let self = self else { return }
            if verdict.code == 0 { completion(true); return }

            let a = NSAlert()
            a.messageText = "中枢拒绝拉起「\(entry.title)」"
            a.informativeText = verdict.message.isEmpty
                ? "已有互斥的模型驻留内存。"
                : verdict.message + "\n\n切换会先停掉正在跑的模型，正在进行的任务会中断。"
            a.addButton(withTitle: "取消")
            a.addButton(withTitle: "切换过去")
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertSecondButtonReturn else { completion(false); return }

            // 用户明确选择切换，才真的切（forceSwitch）——同样进程内跑：
            // 停旧的 + 等内存 + 起新的要十几秒，放后台队列，别卡界面
            self.hubVerdict(id: pol.id, forceSwitch: true) { switched in
                if switched.code == 0 {
                    completion(true)
                } else {
                    let f = NSAlert()
                    f.messageText = "切换失败"
                    f.informativeText = switched.message.isEmpty ? "中枢未能完成切换。" : switched.message
                    f.addButton(withTitle: "好")
                    f.runModal()
                    completion(false)
                }
            }
        }
    }

    /// 离屏截图强制宽度（setShotWidth 记下来）：显示期布局会把窗口压到内容最小宽，渲染时按它强制
    var shotWidthForce: CGFloat = 0

    /// 仅自检用：按指定宽度渲染，验收卡片流的换列行为。
    /// G293：仪表盘态不写死 900 高——设宽后按当前仪表盘页拟合窗口高度（用户令②）。
    func setShotWidth(_ width: CGFloat) {
        shotWidthForce = width
        window?.setContentSize(NSSize(width: width, height: 900))
        window?.layoutIfNeeded()
        if compactDash { fitWindowToDashboard() }
    }

    func show(page: Int) {
        show()
        segment.selectedSegment = page
        switchPage(page)
    }

    private func start() {
        guard timer == nil else { return }
        _ = procSampler.topGPU()               // 建基准
        actions.onChange = { [weak self] in
            guard let self = self else { return }
            self.engineAt = .distantPast       // 动作结束后尽快重新探测
            self.refresh()
        }
        // 3 秒足够：界面上的数字不需要 2 秒级更新，而每次刷新要探测引擎 + 重排卡片
        let t = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refresh()
    }

    func windowWillClose(_ notification: Notification) {
        // 关窗口不等于退出（用户 2026-10-29 要求：默认后台驻留，只有右键「退出」才结束）。
        // 刷新循环继续跑：中枢状态要继续写、引擎状态要继续采，否则关掉界面就等于把中枢也关了。
        // 开销是 2 秒一次的本机探测，可以忽略。
        windowIsClosed = true
    }

    /// G303：窗口宽度变化时刷新仪表盘名称档位（只改 hidden/文本/行距，不重建卡）。
    /// G370（2026-12-27 用户令）：修「窗口只能拉大不能拉小」。AppKit 受 Auto Layout 内容最小宽影响，会把拖动中的
    /// frameSize 钳成**当前宽**（只能放大）；这里按鼠标到左右缘的距离反推目标宽并返回（左缘拖：右缘−鼠标x；右缘拖：鼠标x−左缘），
    /// 同时预先把环盘宽度常量换成目标宽的度量，拖完 windowDidResize → updateDashResponsive / fitWindowToDashboard 收尾。
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard compactDash && !accessOpen else { return frameSize }
        let f = sender.frame
        let mouse = NSEvent.mouseLocation
        var w = frameSize.width
        let dLeft = abs(mouse.x - f.minX)
        let dRight = abs(mouse.x - f.maxX)
        if dLeft < 48 && dLeft <= dRight {
            w = f.maxX - mouse.x
        } else if dRight < 48 {
            w = mouse.x - f.minX
        }
        w = max(420, w.rounded())
        let wc = max(0, w - 2 * DS.pageInsetCompact)
        if wc >= 200 {
            let m = dashInstrumentMetrics(cardWidth: wc)
            cDialCW.constant = m.dialW
            cDialGW.constant = m.dialW
            cArchW.constant = m.archW
            cDashBodyH.constant = m.bodyH
        }
        return NSSize(width: w, height: frameSize.height)
    }

    func windowDidResize(_ notification: Notification) {
        updateDashResponsive()
        // G353：仪表盘态宽度变化会改变拟合高（圆盘名称档位/换行）⇒ 重新贴高并保持高度锁
        if compactDash && !shotHeightExplicit { fitWindowToDashboard() }
    }

    // ============================================================
    // MARK: 搭界面
    // ============================================================

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 720),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Dockolate"
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        w.delegate = self
        // 卡片流已能自适应换列，下限放到 420（再窄就是「一行一个」）
        w.minSize = NSSize(width: 420, height: 520)
        w.center()

        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = DS.pageBG.cgColor
        w.contentView = root
        rootView = root

        // ---- 顶部：标题 + 状态 + 对外接入入口 + 页面切换 ----
        // G333（2026-12-24 用户令）：对外接入移出 AI中枢卡片流 ⇒ 顶部常显入口按钮（页签左侧），点开二级页。
        // 最小宽 420：压缩 headerStatus（CR 1）、标题/入口/页签不可压（required），不改页签宽度、不隐藏入口。
        let title = dkLabel("Dockolate", font: DS.text(15, .semibold), color: DS.ink)
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.setContentHuggingPriority(.required, for: .horizontal)
        headerStatus = dkLabel("", font: DS.caption, color: DS.inkTertiary)
        headerStatus.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        headerStatus.lineBreakMode = .byTruncatingTail
        accessEntryButton = NSButton(title: "对外接入", target: self, action: #selector(accessEntryTapped))
        accessEntryButton.bezelStyle = .rounded
        accessEntryButton.controlSize = .small
        accessEntryButton.font = DS.text(11)
        accessEntryButton.toolTip = "本地服务供应：Base URL · API Key"
        accessEntryButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        accessEntryButton.setContentHuggingPriority(.required, for: .horizontal)
        segment = NSSegmentedControl(labels: ["资源管理器", "AI中枢"], trackingMode: .selectOne,
                                     target: self, action: #selector(segmentChanged))
        segment.selectedSegment = 0
        segment.segmentStyle = .rounded
        segment.translatesAutoresizingMaskIntoConstraints = false
        segment.setWidth(104, forSegment: 0)
        segment.setWidth(104, forSegment: 1)

        // G293 用户令①：仪表盘切换按钮从顶栏移到运行时卡正下方（▴/▾ 箭头，见 build() 约束区）
        headerRowView = dkHStack([title, headerStatus, dkSpacer(minWidth: 4), accessEntryButton, segment], spacing: 8)
        root.addSubview(headerRowView)

        homePage = PageView()
        managerPage = PageView()
        managerPage.isHidden = true
        accessPage = PageView()
        accessPage.isHidden = true
        root.addSubview(homePage)
        root.addSubview(managerPage)
        root.addSubview(accessPage)

        homeDashPage = PageView()
        managerDashPage = PageView()
        homeDashPage.isHidden = true
        managerDashPage.isHidden = true
        root.addSubview(homeDashPage)
        root.addSubview(managerDashPage)

        // 顶部常驻区：模型运行时（2026-12-23 用户令 · DESIGN §3.39）——挂在页签下方、页面滚动区上方，
        // 不随页签切换；页面滚动内容从它下面开始（经箭头按钮：运行时卡底 +4 → 箭头高 20 → +4）。
        root.addSubview(runtimeCard)

        // G293 用户令①：展开/收起箭头按钮——运行时卡正下方居中，两态常显（详细态 ▴ / 仪表盘态 ▾）。
        dashArrowButton = NSButton(title: compactDash ? "▾" : "▴",
                                   target: self, action: #selector(toggleDash(_:)))
        dashArrowButton.bezelStyle = .rounded
        dashArrowButton.controlSize = .small
        dashArrowButton.font = DS.text(12, .semibold)
        dashArrowButton.translatesAutoresizingMaskIntoConstraints = false   // G293：吃 centerX/top/宽高约束（默认 true 会拿陈旧帧摆位）
        root.addSubview(dashArrowButton)

        NSLayoutConstraint.activate([
            // G363：headerRow 的 top/leading 移出数组 —— 改为两套可切换约束（cHeaderTopDetail/LeadDetail ↔ Compact），不再与收起态 78 冲突
            headerRowView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -DS.pageInset),
            runtimeCard.topAnchor.constraint(equalTo: headerRowView.bottomAnchor, constant: 12),
            runtimeCard.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: DS.pageInset),
            runtimeCard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -DS.pageInset),
            dashArrowButton.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            dashArrowButton.widthAnchor.constraint(equalToConstant: 34),
            dashArrowButton.heightAnchor.constraint(equalToConstant: 20),
            homePage.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            homePage.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            managerPage.topAnchor.constraint(equalTo: homePage.topAnchor),
            managerPage.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            managerPage.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            accessPage.topAnchor.constraint(equalTo: homePage.topAnchor),
            accessPage.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            accessPage.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            homeDashPage.topAnchor.constraint(equalTo: homePage.topAnchor),
            homeDashPage.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            homeDashPage.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            managerDashPage.topAnchor.constraint(equalTo: homePage.topAnchor),
            managerDashPage.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            managerDashPage.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        // G362（2026-12-27 用户令）：抬头两套位（展开：顶 14 / 左 20；收起无标题栏：顶 8 / 左 78＝红绿灯右侧）
        cHeaderTopDetail = headerRowView.topAnchor.constraint(equalTo: root.topAnchor, constant: 14)
        cHeaderLeadDetail = headerRowView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: DS.pageInset)
        cHeaderTopCompact = headerRowView.topAnchor.constraint(equalTo: root.topAnchor, constant: 8)
        cHeaderLeadCompact = headerRowView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 78)
        NSLayoutConstraint.activate([cHeaderTopDetail, cHeaderLeadDetail])
        // G355：两套按钮/页面约束（详细态：▴ 在运行时卡下方、页面在 ▴ 下方；收起态：页面紧跟运行时卡、▾ 在仪表盘卡下方贴窗口底）
        cArrowTopRuntime = dashArrowButton.topAnchor.constraint(equalTo: runtimeCard.bottomAnchor, constant: 4)
        cArrowBottomRoot = dashArrowButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8)
        cArrowTopRoot = dashArrowButton.topAnchor.constraint(equalTo: root.topAnchor, constant: 8)   // G362：收起态 ▾ 到顶部中央
        cPagesTopArrow = homePage.topAnchor.constraint(equalTo: dashArrowButton.bottomAnchor, constant: 4)
        cPagesTopRuntime = homePage.topAnchor.constraint(equalTo: runtimeCard.bottomAnchor, constant: 4)
        cPagesTopHeader = homePage.topAnchor.constraint(equalTo: headerRowView.bottomAnchor, constant: 2)   // G369（2026-12-27 用户令）：仪表贴近顶部按钮（原 12）
        for p in [homePage, managerPage, accessPage, homeDashPage, managerDashPage].compactMap({ $0 }) {
            pageBottomsRoot.append(p.bottomAnchor.constraint(equalTo: root.bottomAnchor))
            pageBottomsArrow.append(p.bottomAnchor.constraint(equalTo: dashArrowButton.topAnchor, constant: -4))
        }
        NSLayoutConstraint.activate([cArrowTopRuntime, cPagesTopArrow] + pageBottomsRoot)

        buildHome()
        buildManager()
        buildDashboards()
        window = w   // G362：先挂窗口再 applyDashVisibility（去掉标题栏的 chrome 切换要 window）
        applyDashVisibility()
    }

    private func buildHome() {
        // 1) 系统总览
        let overview = CardView(title: "系统总览", subtitle: "Dock 图标同源")
        let tiles = dkHStack([cpuTile, gpuTile, memTile], spacing: 10, align: .top)
        tiles.distribution = .fillEqually
        overview.addRow(tiles)
        memFootnote = dkLabel("", font: DS.caption, color: DS.inkTertiary)
        overview.addRow(memFootnote)
        homePage.addCard(overview)

        // 2) 内存去向
        let memCard = CardView(title: "内存去向", subtitle: "活动监视器口径")
        memBarLabel = dkLabel("", font: DS.summary, color: DS.ink)
        memCard.addRow(memBarLabel)
        memCard.addRow(memBar)
        memLegend = dkLabel("", font: DS.captionMono, color: DS.inkSecondary)
        memCard.addRow(memLegend)
        homePage.addCard(memCard)

        // 3) 进程三榜（原「本机 AI 模型」卡已移除：内容由顶部常驻模型运行时覆盖 · 2026-12-23 用户令）
        let procCard = CardView(title: "进程排行", subtitle: "CPU / GPU / 内存")
        let headers = ["CPU 占用最高", "GPU 占用最高（单卡占比）", "内存占用最高"]
        var cols: [NSView] = []
        for c in 0..<3 {
            var views: [NSView] = [dkLabel(headers[c], font: DS.section, color: DS.inkTertiary)]
            var lines: [ProcLineView] = []
            for _ in 0..<3 {
                let l = ProcLineView()
                lines.append(l)
                views.append(l)
            }
            procLines[c] = lines
            let col = dkVStack(views, spacing: 4)
            cols.append(col)
        }
        let row = dkHStack(cols, spacing: 22, align: .top)
        row.distribution = .fillEqually
        procCard.addRow(row)
        homePage.addCard(procCard)
    }

    private func buildManager() {
        // 顶部常驻运行时卡的空态（卡片本体在 build() 里挂到 root；2026-12-23 用户令 · DESIGN §3.39）
        runtimeEmpty = dkLabel("内存里没有正在运行的本地模型。到「AI中枢」的模型管理器拉起一个。",
                               font: DS.caption, color: DS.inkTertiary, wrap: true)
        runtimeCard.addRow(runtimeEmpty)
        // AI中枢页序：内存蓄水池 → 模型管理器 → 工作组（2026-11-02 用户令：蓄水池放最上面）
        managerPage.addCard(poolCard)

        // 1) 模型管理器
        catalogHeader = dkLabel("", font: DS.captionMono, color: DS.inkSecondary, wrap: true)
        catalogCard.addRow(catalogHeader)
        // 排序选择器：选择记进 UserDefaults，下次开机保持
        engineSortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        engineSortPopup.addItems(withTitles: ["引擎：调用次数", "引擎：名称"])
        engineSortPopup.selectItem(at: min(engineSort.rawValue, engineSortPopup.numberOfItems - 1))
        engineSortPopup.target = self
        engineSortPopup.action = #selector(sortChanged)
        engineSortPopup.controlSize = .small
        modelSortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        modelSortPopup.addItems(withTitles: ["模型：调用次数", "模型：名称", "模型：大小"])
        modelSortPopup.selectItem(at: min(modelSort.rawValue, modelSortPopup.numberOfItems - 1))
        modelSortPopup.target = self
        modelSortPopup.action = #selector(sortChanged)
        modelSortPopup.controlSize = .small
        catalogCard.addRow(dkHStack([engineSortPopup, modelSortPopup, dkSpacer()], spacing: 8))
        catalogEmpty = dkLabel("正在扫盘…", font: DS.caption, color: DS.inkTertiary, wrap: true)
        catalogCard.addRow(catalogEmpty)
        catalogList.orientation = .vertical
        catalogList.alignment = .leading
        catalogList.spacing = 2
        catalogList.translatesAutoresizingMaskIntoConstraints = false
        catalogCard.addRow(catalogList)
        catalogFoot = dkLabel("", font: DS.caption, color: DS.inkTertiary, wrap: true)
        catalogCard.addRow(catalogFoot)
        let rescan = NSButton(title: "重新扫描", target: self, action: #selector(rescanTapped))
        rescan.bezelStyle = .rounded
        rescan.controlSize = .small
        rescan.font = DS.text(11)
        catalogCard.headerRow.insertArrangedSubview(rescan, at: 2)
        poolCard.addRow(poolBar)
        // 蓄水池已经在这一页最上面（见本方法开头的 addCard 顺序），这里只补内容
        managerPage.addCard(catalogCard)

        // 2) 对外接入（G333 · 2026-12-24 用户令：移出 AI中枢卡片流 ⇒ 顶部「对外接入」按钮 + 独立二级页；
        //    本页卡片流到此只剩 内存蓄水池 → 模型管理器 → 工作组）
        buildAccessCard()
        accessPage.addCard(accessHeaderRow)
        accessPage.addCard(accessCard)

        // 3) 工作组
        let add = NSButton(title: "＋ 新建", target: self, action: #selector(addGroupTapped))
        add.bezelStyle = .rounded
        add.controlSize = .small
        add.font = DS.text(11)
        workgroupCard.headerRow.insertArrangedSubview(add, at: 2)
        workgroupEmpty = dkLabel("还没有工作组。把「要同时驻留的几个模型」取个名字存下来，就能一键拉起。",
                                 font: DS.caption, color: DS.inkTertiary, wrap: true)
        workgroupCard.addRow(workgroupEmpty)
        managerPage.addCard(workgroupCard)
    }

    // ============================================================
    // MARK: 对外接入卡（G287 · P1-B · DESIGN §3.41）
    // ============================================================

    private func buildAccessCard() {
        // ---- 二级页页头：返回「‹ AI中枢」+ 标题「本地服务供应」（G333）----
        let back = NSButton(title: "‹ AI中枢", target: self, action: #selector(accessBackTapped))
        back.bezelStyle = .rounded
        back.controlSize = .small
        back.font = DS.text(11)
        back.toolTip = "返回 AI中枢"
        accessBackButton = back   // G356：标题随「进入前页面」更新
        let pageTitle = dkLabel("本地服务供应", font: DS.text(15, .semibold), color: DS.ink)
        accessHeaderRow = dkHStack([back, pageTitle, dkSpacer()], spacing: 10)

        // ---- 服务区 ----
        accessHostPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        accessHostPopup.addItems(withTitles: ["仅本机（127.0.0.1）", "局域网（0.0.0.0）"])
        accessHostPopup.controlSize = .small
        accessHostPopup.target = self
        accessHostPopup.action = #selector(accessHostChanged)
        accessCard.addRow(dkHStack([dkLabel("绑定方式", font: DS.text(11), color: DS.inkSecondary),
                                    accessHostPopup, dkSpacer()], spacing: 8))

        // Base URL 行（updateAccessCard 按指纹重建：回环恒显 + 每个内网 IPv4 一行）
        accessCard.addRow(dkLabel("Base URL", font: DS.text(11), color: DS.inkSecondary))
        accessBaseRows.orientation = .vertical
        accessBaseRows.alignment = .leading
        accessBaseRows.spacing = 3
        accessCard.addRow(accessBaseRows)

        // 生效状态行 + 重启中枢按钮（常显；按条件禁用，理由进 tooltip）
        accessStatus = dkLabel("", font: DS.caption, color: DS.inkTertiary, wrap: true)
        accessRestart = NSButton(title: "重启中枢服务", target: self, action: #selector(accessRestartTapped))
        accessRestart.bezelStyle = .rounded
        accessRestart.controlSize = .small
        accessRestart.font = DS.text(11)
        accessCard.addRow(dkHStack([accessStatus, dkSpacer(), accessRestart], spacing: 8))

        // API 协议（G335：DSH「自定义提供方」同名标签；tooltip 说明是 OpenAI Chat Completions）
        let protoTag = dkLabel("API 协议", font: DS.text(11), color: DS.inkSecondary)
        protoTag.toolTip = "OpenAI Chat Completions 协议"
        let protoValue = dkLabel("openai-completions", font: DS.monospace(11), color: DS.ink)
        protoValue.isSelectable = true
        protoValue.toolTip = "OpenAI Chat Completions 协议"
        let protoCopy = NSButton(title: "复制", target: self, action: #selector(accessCopyProtocolTapped(_:)))
        protoCopy.bezelStyle = .rounded
        protoCopy.controlSize = .small
        protoCopy.font = DS.text(11)
        protoCopy.toolTip = "复制协议 openai-completions（OpenAI Chat Completions）"
        accessCard.addRow(dkHStack([protoTag, protoValue, dkSpacer(), protoCopy], spacing: 8))

        accessCard.addRow(dkLabel("客户端：协议 openai-completions · Base URL 带 /v1 · 模型「获取可用模型」或按下表手填",
                                  font: DS.caption, color: DS.inkSecondary, wrap: true))

        // ---- Key 区 ----
        let newKey = NSButton(title: "＋ 新建 Key", target: self, action: #selector(accessNewKeyTapped))
        newKey.bezelStyle = .rounded
        newKey.controlSize = .small
        newKey.font = DS.text(11)
        accessCard.headerRow.insertArrangedSubview(newKey, at: 2)
        accessCard.addRow(dkLabel("Key", font: DS.section, color: DS.inkTertiary))
        accessKeysEmpty = dkLabel("还没有 Key。新建一个，局域网设备就能直接连上本机的模型。",
                                  font: DS.caption, color: DS.inkTertiary, wrap: true)
        accessCard.addRow(accessKeysEmpty)
        accessKeysList.orientation = .vertical
        accessKeysList.alignment = .leading
        accessKeysList.spacing = 4
        accessCard.addRow(accessKeysList)
        accessKeyNote = dkLabel("", font: DS.caption, color: DS.inkTertiary)
        accessKeyNote.isHidden = true
        accessCard.addRow(accessKeyNote)

        // ---- 模型目录（G335：与 GET /v1/models 默认 scope=selectable 同集合同顺序，显示名同一 displayLabel）----
        accessCard.addRow(dkLabel("模型目录", font: DS.section, color: DS.inkTertiary))
        accessModelsEmpty = dkLabel("还没有对外模型（registry 中没有 exposed 的 main 模型）",
                                    font: DS.caption, color: DS.inkTertiary, wrap: true)
        accessCard.addRow(accessModelsEmpty)
        accessModelsList.orientation = .vertical
        accessModelsList.alignment = .leading
        accessModelsList.spacing = 10
        accessCard.addRow(accessModelsList)
        accessModelNote = dkLabel("", font: DS.caption, color: DS.inkTertiary)
        accessModelNote.isHidden = true
        accessCard.addRow(accessModelNote)
    }

    /// 每轮 refresh() 调：状态行 / Base URL / Key 行都按指纹增量重建，避免 3 秒一次全量刷。
    private func updateAccessCard() {
        let catalog = ProviderCatalog.load()
        let configHost = catalog.config.host
        let port = catalog.config.port > 0 ? catalog.config.port : 8010

        // 绑定方式下拉与当前配置同步（selectItem 不触发 action）
        let wantIdx = configHost == "0.0.0.0" ? 1 : 0
        if accessHostPopup.indexOfSelectedItem != wantIdx {
            accessHostPopup.selectItem(at: wantIdx)
        }

        // Base URL 行：回环恒显；内网 IPv4 逐行（绑回环时灰显 + tooltip）
        let lanActive = configHost == "0.0.0.0"
        let ips = lanIPv4s()
        let baseFP = "\(port)|\(lanActive)|\(ips.joined(separator: ","))"
        if baseFP != accessBaseFingerprint {
            accessBaseFingerprint = baseFP
            for v in accessBaseRows.arrangedSubviews {
                accessBaseRows.removeArrangedSubview(v)
                v.removeFromSuperview()
            }
            accessBaseRows.addArrangedSubview(baseURLRow("http://127.0.0.1:\(port)/v1", dim: false))
            for ip in ips {
                accessBaseRows.addArrangedSubview(baseURLRow("http://\(ip):\(port)/v1", dim: !lanActive))
            }
        }

        // 生效状态行：registry 配置值 vs provider.json 的 bound_host/bound_port（<60s 新鲜才作数）
        var kind = "unknown"     // active | mismatch | unknown
        var statusText = "中枢状态未知（provider.json 未更新）"
        let (boundHostOpt, boundPort, fresh) = readProviderBinding()
        if fresh, let bh = boundHostOpt, !bh.isEmpty {
            if bh == configHost && boundPort == port {
                kind = "active"
                statusText = "已生效 · \(bh):\(boundPort)"
            } else {
                kind = "mismatch"
                statusText = "配置为 \(configHost):\(port)，当前仍绑 \(bh):\(boundPort) —— 重启中枢后生效"
            }
        }
        accessStatus.stringValue = statusText

        // 重启按钮：只在「配置与生效不一致」时启用；再过在途闸门
        if selfCheckFrozen {
            accessRestart.isEnabled = false
            accessRestart.toolTip = "中枢状态未知（演示模式）"
        } else if kind != "mismatch" {
            accessRestart.isEnabled = false
            accessRestart.toolTip = kind == "active"
                ? "配置与当前生效绑定一致，无需重启"
                : "中枢状态未知，无法对比配置与生效绑定"
        } else if let obj = LocalHTTP.json(port: port, path: "/v1/hub/status", timeoutMs: 600) as? [String: Any] {
            if obj["error"] != nil {
                accessRestart.isEnabled = false
                accessRestart.toolTip = "无法读在途请求（需 loopback_no_auth=true）"
            } else {
                let inflight = ((obj["models"] as? [[String: Any]]) ?? [])
                    .reduce(0) { $0 + (($1["inflight"] as? NSNumber)?.intValue ?? 0) }
                if inflight > 0 {
                    accessRestart.isEnabled = false
                    accessRestart.toolTip = "还有 \(inflight) 个在途请求，完成后才能重启"
                } else {
                    accessRestart.isEnabled = true
                    accessRestart.toolTip = "重启中枢服务使新绑定生效（不动在跑模型）"
                }
            }
        } else {
            // hub 不可达 ⇒ 可点（救活路径）
            accessRestart.isEnabled = true
            accessRestart.toolTip = "中枢不可达；点击重启服务尝试救活"
        }

        // Key 行：只显未吊销；指纹（id+prefix+name+scope+models+allowSwap+revokedAt+lastUsedAt+plaintext）没变不重建
        let keys = (selfCheckFrozen ? demoKeys : ProviderKeys.load().keys)
            .filter { $0.revokedAt == nil }
        let keyFP = keys.map { k in
            [k.id, k.prefix, k.name, k.scope.rawValue, k.models.joined(separator: ","),
             k.allowSwap ? "1" : "0", k.revokedAt ?? "-", k.lastUsedAt ?? "-",
             k.plaintext ?? "-"].joined(separator: "|")
        }.joined(separator: ";")
        if keyFP != accessKeysFingerprint {
            accessKeysFingerprint = keyFP
            rebuildAccessKeyRows(keys)
        }

        // 模型目录行：真源 = ProviderCatalog.selectable（与 GET /v1/models 默认 scope=selectable 同集合同顺序）；
        // `--demo-models` 演示态用注入的假 catalog。指纹含 id/显示名/容量，变了才重建。
        let models = (selfCheckFrozen ? demoCatalog : catalog).selectable
        let modelsFP = (selfCheckFrozen ? "demo|" : "real|") + models.map { m in
            [m.id, m.displayLabel, m.contextWindow.map(String.init) ?? "-",
             m.maxTokens.map(String.init) ?? "-"].joined(separator: "\u{1F}")
        }.joined(separator: ";")
        if modelsFP != accessModelsFingerprint {
            accessModelsFingerprint = modelsFP
            rebuildAccessModelRows(models)
        }
    }

    /// 模型目录：一块一个模型（显示名 + 复制 ID / ID 等宽可选中可折行 / 双读数），块间留白不用分隔线。
    private func rebuildAccessModelRows(_ models: [ProviderModel]) {
        for v in accessModelsList.arrangedSubviews {
            accessModelsList.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        accessModelsEmpty.isHidden = !models.isEmpty
        accessModelsList.isHidden = models.isEmpty
        for m in models {
            // 行1：显示名（可折行）+ 右侧「复制 ID」
            let nameLabel = dkLabel(m.displayLabel, font: DS.text(12), color: DS.ink, wrap: true)
            nameLabel.maximumNumberOfLines = 0
            nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let copy = NSButton(title: "复制 ID", target: self, action: #selector(accessCopyModelIDTapped(_:)))
            copy.bezelStyle = .rounded
            copy.controlSize = .small
            copy.font = DS.text(11)
            copy.identifier = NSUserInterfaceItemIdentifier("modelcopy:" + m.id)
            copy.toolTip = "复制模型 ID"
            copy.setContentHuggingPriority(.required, for: .horizontal)
            copy.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row1 = dkHStack([nameLabel, dkSpacer(minWidth: 6), copy], spacing: 8, align: .top)

            // 行2：ID 标签 + 等宽 id（可选中、窄宽折行，⛔ 不缩成省略号/不裁切）
            let idTag = dkLabel("ID", font: DS.text(11), color: DS.inkSecondary)
            idTag.setContentHuggingPriority(.required, for: .horizontal)
            idTag.setContentCompressionResistancePriority(.required, for: .horizontal)
            let idLabel = dkLabel(m.id, font: DS.monospace(11), color: DS.inkSecondary, wrap: true)
            idLabel.isSelectable = true
            idLabel.maximumNumberOfLines = 0
            idLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let row2 = dkHStack([idTag, idLabel], spacing: 6, align: .top)

            // 行3：双读数（人读量级 + DSH 要填的原始整数；缺失 —）
            let cap = dkLabel(capacityReading(context: m.contextWindow, maxTokens: m.maxTokens),
                              font: DS.text(11), color: DS.inkSecondary, wrap: true)
            cap.maximumNumberOfLines = 0

            let entry = dkVStack([row1, row2, cap], spacing: 3, align: .leading)
            accessModelsList.addArrangedSubview(entry)
            entry.widthAnchor.constraint(equalTo: accessModelsList.widthAnchor).isActive = true
            row1.widthAnchor.constraint(equalTo: entry.widthAnchor).isActive = true
            row2.widthAnchor.constraint(equalTo: entry.widthAnchor).isActive = true
            cap.widthAnchor.constraint(equalTo: entry.widthAnchor).isActive = true
        }
    }

    /// provider.json 的生效绑定值：返回 (bound_host, bound_port, generated_at 是否 <60s 新鲜)
    private func readProviderBinding() -> (String?, Int, Bool) {
        let p = SupportDir.path("provider.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (nil, 0, false)
        }
        var fresh = false
        if let gen = root["generated_at"] as? String,
           let when = ISO8601DateFormatter().date(from: gen) {
            fresh = Date().timeIntervalSince(when) < 60
        }
        let prov = root["provider"] as? [String: Any]
        let boundHost = prov?["bound_host"] as? String
        let boundPort = (prov?["bound_port"] as? NSNumber)?.intValue ?? 0
        return (boundHost, boundPort, fresh)
    }

    private func baseURLRow(_ url: String, dim: Bool) -> NSView {
        let l = dkLabel(url, font: DS.captionMono, color: dim ? DS.inkTertiary : DS.inkSecondary)
        l.toolTip = url
        l.alphaValue = dim ? 0.45 : 1.0
        let copy = NSButton(title: "复制", target: self, action: #selector(copyURLTapped(_:)))
        copy.bezelStyle = .rounded
        copy.controlSize = .small
        copy.font = DS.text(11)
        copy.identifier = NSUserInterfaceItemIdentifier(url)
        copy.alphaValue = dim ? 0.45 : 1.0
        if dim { copy.toolTip = "绑定局域网后生效" }
        return dkHStack([l, dkSpacer(), copy], spacing: 8)
    }

    /// G333（2026-12-24 用户令）：每条未吊销 Key 常显完整明文——
    /// 行1 名字·权限 + [复制][吊销]；行2 `Key  <plaintext>`（等宽、35 字符不截断、可选中）；行3 模型范围/切换/最近使用。
    /// `plaintext == nil`（旧版已用过的 Key，明文从未落盘）⇒ 行2 显示说明 + 「重签明文」按钮（二次确认 → reissuePlaintext）。
    private func rebuildAccessKeyRows(_ keys: [KeyEntry]) {
        for v in accessKeysList.arrangedSubviews {
            accessKeysList.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        accessKeysEmpty.isHidden = !keys.isEmpty
        accessKeysList.isHidden = keys.isEmpty
        for k in keys {
            let scopeText = k.scope == .admin ? "管理员" : "仅推理"

            // 行 1：名字 · 权限 + 右侧 复制 / 吊销
            let l1 = dkLabel("\(k.name) · \(scopeText)", font: DS.text(11), color: DS.ink)
            l1.toolTip = "\(k.name) · \(scopeText)"
            let copy = NSButton(title: "复制", target: self, action: #selector(accessCopyTapped(_:)))
            copy.bezelStyle = .rounded
            copy.controlSize = .small
            copy.font = DS.text(11)
            copy.identifier = NSUserInterfaceItemIdentifier(k.id)
            if k.plaintext == nil {
                copy.isEnabled = false
                copy.toolTip = "旧版 Key 无明文可复制，先重签明文"
            } else {
                copy.toolTip = "复制「\(k.name)」的完整 Key"
            }
            let revoke = NSButton(title: "吊销", target: self, action: #selector(accessRevokeTapped(_:)))
            revoke.bezelStyle = .rounded
            revoke.controlSize = .small
            revoke.font = DS.text(11)
            revoke.identifier = NSUserInterfaceItemIdentifier(k.id)
            let row1 = dkHStack([l1, dkSpacer(), copy, revoke], spacing: 8)

            // 行 2：完整明文（等宽、可选中、不截断）；无明文 ⇒ 说明 + 重签明文
            let row2: NSStackView
            if let pt = k.plaintext {
                let keyLabel = dkLabel("Key  \(pt)", font: DS.monospace(11), color: DS.ink)
                keyLabel.isSelectable = true
                keyLabel.usesSingleLineMode = true
                keyLabel.lineBreakMode = .byClipping
                keyLabel.maximumNumberOfLines = 1
                keyLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
                keyLabel.setContentHuggingPriority(.required, for: .horizontal)
                row2 = dkHStack([keyLabel, dkSpacer()], spacing: 8)
            } else {
                let warn = dkLabel("明文未保存（旧版仅存哈希）", font: DS.text(11), color: DS.inkSecondary)
                let reissue = NSButton(title: "重签明文", target: self, action: #selector(accessReissueTapped(_:)))
                reissue.bezelStyle = .rounded
                reissue.controlSize = .small
                reissue.font = DS.text(11)
                reissue.identifier = NSUserInterfaceItemIdentifier(k.id)
                reissue.toolTip = "生成新 Key（旧 Key 立即失效），明文写入存储并常显"
                row2 = dkHStack([warn, dkSpacer(), reissue], spacing: 8)
            }

            // 行 3：模型范围 / 允许切换 / 最近使用
            let modelsText = k.models.contains("*") ? "全部" : "白名单 \(k.models.count) 个"
            let l3 = dkLabel("模型：\(modelsText) · 允许切换：\(k.allowSwap ? "是" : "否") · 最近使用 \(relativeTime(k.lastUsedAt))",
                             font: DS.caption, color: DS.inkTertiary)
            l3.toolTip = "模型：\(modelsText) · 允许切换：\(k.allowSwap ? "是" : "否") · 最近使用 \(relativeTime(k.lastUsedAt))"

            let entry = dkVStack([row1, row2, l3], spacing: 3, align: .leading)
            accessKeysList.addArrangedSubview(entry)
            entry.widthAnchor.constraint(equalTo: accessKeysList.widthAnchor).isActive = true
            row1.widthAnchor.constraint(equalTo: entry.widthAnchor).isActive = true
            row2.widthAnchor.constraint(equalTo: entry.widthAnchor).isActive = true
            l3.widthAnchor.constraint(equalTo: entry.widthAnchor).isActive = true
        }
    }

    /// 内网 IPv4（getifaddrs AF_INET；滤回环与链路本地）
    private func lanIPv4s() -> [String] {
        var ips: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return ips }
        var ptr = first
        while true {
            if let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: ptr.pointee.ifa_name)
                if name != "lo0" {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(MemoryLayout<sockaddr_in>.size),
                                   &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuf)
                        if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") && !ips.contains(ip) {
                            ips.append(ip)
                        }
                    }
                }
            }
            guard let next = ptr.pointee.ifa_next else { break }
            ptr = next
        }
        freeifaddrs(first)
        return ips
    }

    private func relativeTime(_ iso: String?) -> String {
        guard let s = iso, !s.isEmpty, let d = ISO8601DateFormatter().date(from: s) else { return "—" }
        let dt = Int(Date().timeIntervalSince(d))
        if dt < 60 { return "刚刚" }
        if dt < 3600 { return "\(dt / 60) 分钟前" }
        if dt < 86400 { return "\(dt / 3600) 小时前" }
        return "\(dt / 86400) 天前"
    }

    // ---- 动作 ----

    @objc private func accessHostChanged() {
        let host = accessHostPopup.indexOfSelectedItem == 1 ? "0.0.0.0" : "127.0.0.1"
        let (rc, out) = captureAdminAPI("{\"op\":\"provider.set\",\"provider\":{\"host\":\"\(host)\"}}")
        if rc != 0 {
            let msg = adminMessage(out) ?? (out.isEmpty ? "写回 registry 失败（rc=\(rc)）" : out)
            let a = NSAlert()
            a.messageText = "绑定方式写回失败"
            a.informativeText = msg
            a.addButton(withTitle: "好")
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
            updateAccessCard()   // 下拉回弹到当前配置值
        } else {
            // 不自动重启 hub：状态行立刻显示「配置为 …，当前仍绑 … —— 重启中枢后生效」
            updateAccessCard()
        }
    }

    @objc private func accessRestartTapped() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["kickstart", "-k", "gui/\(getuid())/ai.local.dockolate-provider"]
        do {
            try task.run()
            task.waitUntilExit()
            if task.terminationStatus != 0 {
                let a = NSAlert()
                a.messageText = "重启中枢失败"
                a.informativeText = "launchctl kickstart 退出码 \(task.terminationStatus)。手动执行：launchctl kickstart -k gui/$(id -u)/ai.local.dockolate-provider"
                a.addButton(withTitle: "好")
                NSApp.activate(ignoringOtherApps: true)
                a.runModal()
            }
        } catch {
            let a = NSAlert()
            a.messageText = "重启中枢失败"
            a.informativeText = error.localizedDescription
            a.addButton(withTitle: "好")
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
        // 等 ~3 s 让 provider.json 落新值，再刷新状态行
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.updateAccessCard() }
    }

    @objc private func accessNewKeyTapped() {
        guard let w = window else { return }
        let port = ProviderCatalog.load().config.port
        accessKeySheet.present(in: w, port: port) { [weak self] token in
            // G333（2026-12-24 用户令）：不再弹「只显示一次」窗——明文写入存储，创建后直接常显在卡片列表里
            guard let self = self, token != nil else { return }
            self.accessKeyNote.stringValue = "已创建，Key 已显示在下方列表中。"
            self.accessKeyNote.isHidden = false
            self.accessKeysFingerprint = ""
            self.updateAccessCard()
        }
    }

    /// G333：复制某条 Key 的完整明文（按钮 identifier = key id；明文现读存储，不缓存）
    @objc private func accessCopyTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let pt = ProviderKeys.load().keys.first(where: { $0.id == id })?.plaintext else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(pt, forType: .string)
        if let name = ProviderKeys.load().keys.first(where: { $0.id == id })?.name {
            accessKeyNote.stringValue = "已复制「\(name)」的 Key。"
            accessKeyNote.isHidden = false
        }
    }

    /// G335：复制协议字符串（DSH「自定义提供方」API 协议同名选项）
    @objc private func accessCopyProtocolTapped(_ sender: NSButton) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("openai-completions", forType: .string)
        accessKeyNote.stringValue = "已复制协议「openai-completions」。"
        accessKeyNote.isHidden = false
    }

    /// G335：复制模型 ID（按钮 identifier = `modelcopy:<id>`，与 Key 行的复制/吊销分开）
    @objc private func accessCopyModelIDTapped(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              raw.hasPrefix("modelcopy:") else { return }
        let id = String(raw.dropFirst("modelcopy:".count))
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(id, forType: .string)
        accessModelNote.stringValue = "已复制模型 ID「\(id)」"
        accessModelNote.isHidden = false
    }

    /// G333：旧版已用过的 Key 没有明文可恢复 ⇒ 显式重签（二次确认；旧 Key 立即失效）
    @objc private func accessReissueTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let name = ProviderKeys.load().keys.first { $0.id == id }?.name ?? id
        let a = NSAlert()
        a.messageText = "重签明文"
        a.informativeText = "旧版 Key 的明文没有保存，只能发一个新 Key 顶上同一个条目；「\(name)」的旧 Key 会立即失效，已连上的客户端要换成新 Key。确定重签？"
        a.addButton(withTitle: "取消")
        a.addButton(withTitle: "重签明文")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        if ProviderKeys.reissuePlaintext(id: id) != nil {
            accessKeyNote.stringValue = "已重签，旧 Key 失效，新 Key 已显示在下方。"
        } else {
            accessKeyNote.stringValue = "重签失败：这个 Key 已不在清单里。"
        }
        accessKeyNote.isHidden = false
        accessKeysFingerprint = ""
        updateAccessCard()
    }

    @objc private func accessRevokeTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let name = ProviderKeys.load().keys.first { $0.id == id }?.name ?? id
        let a = NSAlert()
        a.messageText = "吊销 Key"
        a.informativeText = "吊销后这个 Key 立即失效，已连上的客户端下次请求就会收到 401。确定吊销「\(name)」？"
        a.addButton(withTitle: "取消")
        a.addButton(withTitle: "吊销")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        switch ProviderKeys.revoke(idOrPrefix: id) {
        case .revoked(let e):        accessKeyNote.stringValue = "已吊销「\(e.name)」。"
        case .alreadyRevoked(let e): accessKeyNote.stringValue = "「\(e.name)」已是吊销态。"
        case .notFound:              accessKeyNote.stringValue = "这个 Key 已不在清单里。"
        case .ambiguous:             accessKeyNote.stringValue = "按前缀吊销有歧义，请用 CLI 按 id 操作。"
        }
        accessKeyNote.isHidden = false
        accessKeysFingerprint = ""   // 强制重建
        updateAccessCard()
    }

    @objc private func copyURLTapped(_ sender: NSButton) {
        guard let url = sender.identifier?.rawValue else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url, forType: .string)
    }

    // ============================================================
    // MARK: 对外接入二级页（G333 · 2026-12-24 用户令）
    // ============================================================

    /// 顶栏「对外接入」按钮：打开二级页；已打开时再点返回。仪表盘态先退回详细态。
    @objc private func accessEntryTapped() {
        if accessOpen { closeAccessPage(); return }
        accessReturnSegment = segment.selectedSegment   // G356：记住从哪页进来（返回时回去）
        if compactDash {
            compactDash = false
            UserDefaults.standard.set(false, forKey: "dk.compactDash")
            if detailContentHeight > 0 { restoreDetailHeight() }
            ensureDetailContentHeightAtLeast(620)
        }
        if segment.selectedSegment != 1 {
            segment.selectedSegment = 1
            switchPage(1)   // accessOpen 由 switchPage 归 false；下面再置 true
            if Date().timeIntervalSince(catalogAt) > 30 { triggerCatalog(force: true) }
        }
        accessOpen = true
        applyDashVisibility()
        updateAccessCard()
    }

    @objc private func accessBackTapped() { closeAccessPage() }

    private func closeAccessPage() {
        guard accessOpen else { return }
        accessOpen = false
        // G356（2026-12-27 用户令）：返回到进入前的页面（资源管理器 / AI中枢），不再一律回 AI中枢
        if segment.selectedSegment != accessReturnSegment {
            segment.selectedSegment = accessReturnSegment
            switchPage(accessReturnSegment)   // 内含 applyDashVisibility + refresh
            return
        }
        applyDashVisibility()
    }

    /// 二级页按详细态窗口高度算：内容高不足 620 时把窗口拉回 620（只动底边，标题栏位置不变）
    private func ensureDetailContentHeightAtLeast(_ h: CGFloat) {
        guard let w = window, let v = w.contentView else { return }
        let cur = v.bounds.height
        guard cur < h else { return }
        var f = w.frame
        let top = f.origin.y + f.height
        let newH = f.height - cur + h
        f.size.height = newH
        f.origin.y = top - newH
        w.setFrame(f, display: true)
        v.layoutSubtreeIfNeeded()
    }

    /// 进程内调 AdminAPI 并截获 stdout JSON（失败时 alert 弹原文 message）
    private func captureAdminAPI(_ payload: String) -> (Int32, String) {
        let pipe = Pipe()
        fflush(stdout)
        let saved = dup(STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        let rc = AdminAPI.run(arguments: ["--api", payload])
        fflush(stdout)
        dup2(saved, STDOUT_FILENO)
        close(saved)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (rc, String(decoding: data, as: UTF8.self))
    }

    private func adminMessage(_ out: String) -> String? {
        guard let d = out.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return obj["message"] as? String
    }

    /// 紧凑仪表盘（G293 重做 · 2026-12-23 用户令①–⑤ · DESIGN §3.40）：两页各一张仪表盘卡。
    /// 只留缩写 + 数字 + 表盘/条带，长说明全进 tooltip；数据在各自 update* 里同步更新。
    /// G369（2026-12-27 用户令）：选中段高亮风格 —— 默认 popout；点内存色条任意处轮换 popout ↔ outer，持久化 dk.hlStyle
    private func installDashHighlightCycle() {
        let raw = UserDefaults.standard.string(forKey: "dk.hlStyle") ?? ""
        dashMemArch.highlightStyle = DashMemArchView.HighlightStyle(rawValue: raw) ?? .popout
        dashMemArch.onCycleStyle = { [weak self] in
            guard let self = self else { return }
            let next: DashMemArchView.HighlightStyle = self.dashMemArch.highlightStyle == .popout ? .outer : .popout
            self.dashMemArch.highlightStyle = next
            UserDefaults.standard.set(next.rawValue, forKey: "dk.hlStyle")
        }
    }

    private func buildDashboards() {
        // G359（2026-12-27 用户令）：收起态＝单一方形仪表盘（资源管理器 / AI中枢 共用）：
        //   左列 [模型名+状态 ↑ / C 圆盘 / 运行时长+请求 ↓] · 中列 内存圆弧仪表（中央驻/余 + 瓶肚溢出）
        //   · 右列 [显存+卸载 ↑ / G 圆盘 / prefill+decode ↓]；三列随卡片宽等比缩放；窗口内容区正方（高＝宽）。
        dashCard = CardView(title: "仪表盘", centerTitle: true)
        let dash = dashCard!
        dash.headerRow.isHidden = true   // G361（2026-12-27 用户令）：收起态不显示「仪表盘」三字标题（只剩仪表本体）

        // G367（2026-12-27 用户令）：驻留模型列表（逐行：变色圆点 + 简写名；选中行更大更深；无运行模型时灰字）
        dashModelList = NSStackView()
        dashModelList.orientation = .vertical
        dashModelList.alignment = .centerX
        dashModelList.spacing = 3
        dashModelList.translatesAutoresizingMaskIntoConstraints = false
        dashModelList.setContentHuggingPriority(.defaultLow, for: .horizontal)
        dashMemGBLabel = dkLabel("—", font: DS.mono(12, .semibold), color: DS.ink, align: .right)
        dashStopButton = NSButton(title: "卸载", target: self, action: #selector(dashStopTapped))
        dashStopButton.bezelStyle = .rounded
        dashStopButton.controlSize = .small
        dashStopButton.font = DS.text(10)
        dashStopButton.contentTintColor = DS.ink(DS.red)
        dashUptimeLabel = dkLabel("—", font: DS.mono(9.5, .regular), color: DS.inkSecondary)
        dashReqLabel = dkLabel("", font: DS.mono(9.5, .regular), color: DS.inkSecondary)
        dashPrefillLabel = dkLabel("", font: DS.mono(9.5, .regular), color: DS.inkSecondary, align: .right)
        dashDecodeLabel = dkLabel("", font: DS.mono(9.5, .regular), color: DS.inkSecondary, align: .right)
        dashConcLabel = dkLabel("", font: DS.mono(9.5, .regular), color: DS.inkSecondary, align: .right)

        let tl = dashModelList!
        let tr = dkVStack([dashMemGBLabel, dashStopButton], spacing: 4)
        tr.alignment = .trailing
        let bl = dkVStack([dashUptimeLabel, dashReqLabel], spacing: 3)
        bl.alignment = .leading
        let br = dkVStack([dashPrefillLabel, dashDecodeLabel, dashConcLabel], spacing: 3)
        br.alignment = .trailing
        // 侧列＝普通容器：角块贴上下沿，圆盘严格 centerY（与中央弧心齐平）
        dashSideL = NSView()
        dashSideL.translatesAutoresizingMaskIntoConstraints = false
        dashSideL.addSubview(tl); dashSideL.addSubview(dashDialC); dashSideL.addSubview(bl)
        dashSideR = NSView()
        dashSideR.translatesAutoresizingMaskIntoConstraints = false
        dashSideR.addSubview(tr); dashSideR.addSubview(dashDialG); dashSideR.addSubview(br)

        dashGaugeRow = dkHStack([dashSideL, dashMemArch, dashSideR], spacing: 20, align: .centerY)
        dashGaugeRow.distribution = .equalSpacing
        cDialCY = dashDialC.centerYAnchor.constraint(equalTo: dashSideL.centerYAnchor)
        cDialGY = dashDialG.centerYAnchor.constraint(equalTo: dashSideR.centerYAnchor)
        cDialCW = dashDialC.widthAnchor.constraint(equalToConstant: 78)
        cDialGW = dashDialG.widthAnchor.constraint(equalToConstant: 78)
        cArchW = dashMemArch.widthAnchor.constraint(equalToConstant: 178)
        // G370（2026-12-27 用户令）：三条宽度是「按当前窗宽算出的」常量 —— 降为 250 软约束（不再参与窗口最小宽推导）；
        // 拖拽时由 windowWillResize 先按目标宽重算，windowDidResize 再补齐。
        cDialCW.priority = NSLayoutConstraint.Priority(250)
        cDialGW.priority = NSLayoutConstraint.Priority(250)
        cArchW.priority = NSLayoutConstraint.Priority(250)
        cDashBodyH = dashGaugeRow.heightAnchor.constraint(equalToConstant: 241)
        NSLayoutConstraint.activate([
            cDialCW, cDialGW, cArchW, cDashBodyH,
            dashDialC.heightAnchor.constraint(equalTo: dashDialC.widthAnchor, multiplier: 100.0 / 96.0),
            dashDialG.heightAnchor.constraint(equalTo: dashDialG.widthAnchor, multiplier: 100.0 / 96.0),
            dashMemArch.heightAnchor.constraint(equalTo: dashMemArch.widthAnchor,
                multiplier: DashMemArchView.baseSize.height / DashMemArchView.baseSize.width),   // G379：比值与 baseSize 同源
            dashSideL.widthAnchor.constraint(equalTo: dashDialC.widthAnchor),
            dashSideR.widthAnchor.constraint(equalTo: dashDialG.widthAnchor),
            dashSideL.heightAnchor.constraint(equalTo: dashGaugeRow.heightAnchor),
            dashSideR.heightAnchor.constraint(equalTo: dashGaugeRow.heightAnchor),
            // 左列：块居中、贴上下沿；盘严格 centerY（＝中央弧心）
            tl.centerXAnchor.constraint(equalTo: dashSideL.centerXAnchor),
            dashModelList.widthAnchor.constraint(lessThanOrEqualTo: dashSideL.widthAnchor, constant: 16),
            bl.centerXAnchor.constraint(equalTo: dashSideL.centerXAnchor),
            // G364（2026-12-27 用户令）：角块离小盘固定 10pt（整组随小盘垂直居中）—— 上下空隙对称收紧
            tl.bottomAnchor.constraint(equalTo: dashDialC.topAnchor, constant: -10),
            bl.topAnchor.constraint(equalTo: dashDialC.bottomAnchor, constant: 10),
            dashDialC.centerXAnchor.constraint(equalTo: dashSideL.centerXAnchor),
            cDialCY,
            bl.topAnchor.constraint(greaterThanOrEqualTo: dashDialC.bottomAnchor, constant: 2),
            tl.bottomAnchor.constraint(lessThanOrEqualTo: dashDialC.topAnchor, constant: -2),
            // 右列
            tr.centerXAnchor.constraint(equalTo: dashSideR.centerXAnchor),
            br.centerXAnchor.constraint(equalTo: dashSideR.centerXAnchor),
            tr.bottomAnchor.constraint(equalTo: dashDialG.topAnchor, constant: -10),
            br.topAnchor.constraint(equalTo: dashDialG.bottomAnchor, constant: 10),
            dashDialG.centerXAnchor.constraint(equalTo: dashSideR.centerXAnchor),
            cDialGY,
            br.topAnchor.constraint(greaterThanOrEqualTo: dashDialG.bottomAnchor, constant: 2),
            tr.bottomAnchor.constraint(lessThanOrEqualTo: dashDialG.topAnchor, constant: -2),
        ])
        dash.addRow(dashGaugeRow)
        // 统计 labels 留空壳（updatePoolBar / 工作组刷新仍写它们，避免 nil）
        dashRunLabel = dkLabel("", font: DS.captionMono, color: DS.inkSecondary)
        dashGroupLabel = dkLabel("", font: DS.captionMono, color: DS.inkSecondary)
        homeDashPage.addCard(dash)
        // 旧进程摘要 label 仍被 updateProcesses 写入：留一个不挂进卡里的实例，避免 nil
        dashProcSummaryLabel = dkLabel("", font: DS.captionMono, color: DS.inkSecondary)
        installDashHighlightCycle()
        updateDashResponsive(force: true)
    }

    // ============================================================
    // MARK: 仪表盘响应式（G303 · 2026-12-23 用户令①）
    // ============================================================

    /// 卡片内容宽 = 窗口内容宽 − 2×pageInset − 2×cardInset（仪表盘卡与页面同宽）。
    /// 离屏截图时 contentView 已从窗口摘下 ⇒ 用 widthOverride（captureW）代替。
    private func dashContentWidth(override: CGFloat? = nil) -> CGFloat {
        let winW = override ?? (window?.contentView?.bounds.width ?? rootView?.bounds.width ?? 0)
        // G369（2026-12-27 用户令）：收起态无白底板/窄页边（左右仅 pageInsetCompact，无 cardInset）
        if compactDash && !accessOpen { return max(0, winW - 2 * DS.pageInsetCompact) }
        return max(0, winW - 2 * DS.pageInset - 2 * DS.cardInset)
    }

    /// 资源管理器仪表行三档（断点按卡片内容宽，DESIGN §3.40）：
    /// <560 窄：名称全隐藏，仅三圆盘 + 余量表靠 .equalSpacing 平均铺满整行（无左侧空白）；
    /// 560..<780 中：每盘右侧 2 行名称（CPU\n占用）；≥780 宽：单行名称（CPU 占用）。
    /// 档位变了才动 isHidden/ stringValue/spacing——不重建卡、不重设约束。
    private func updateDashResponsive(override: CGFloat? = nil, force: Bool = false) {
        guard dashGaugeRow != nil else { return }
        let w = dashContentWidth(override: override)
        guard w >= 200 else { return }
        if !force, abs(w - dashRespW) < 0.5 { return }
        dashRespW = w
        dashTier = w < 560 ? 0 : (w < 780 ? 1 : 2)
        // G359（2026-12-27 用户令）：整套仪表以 348（420 窗的卡片内容宽）为基准等比缩放；
        // 体高 = w − 107 使「窗口内容区 = 正方形」（顶栏/页边/卡头/箭头合计固定 179 pt）。
        let m = dashInstrumentMetrics(cardWidth: w)
        dashGaugeRow.spacing = m.spacing
        cDialCW.constant = m.dialW
        cDialGW.constant = m.dialW
        cArchW.constant = m.archW
        cDashBodyH.constant = m.bodyH
        // G364（2026-12-27 用户令）：小盘改回垂直居中（与弧盘整体中心齐平）—— 去掉 +14k 后上下空隙从 32/9 变 21/21，紧且对称
        cDialCY.constant = 0
        cDialGY.constant = 0
        // 四角运行时文字同比例缩放（stop 按钮字号封顶 13 保持控件观感）；模型列表行字号在 updateDashRuntime 里按同一 scale 重建
        dashMemGBLabel?.font = DS.mono(12 * m.scale, .semibold)
        dashStopButton?.font = DS.text(min(13, max(10, 10 * m.scale)))
        dashUptimeLabel?.font = DS.mono(9.5 * m.scale, .regular)
        dashReqLabel?.font = DS.mono(9.5 * m.scale, .regular)
        dashPrefillLabel?.font = DS.mono(9.5 * m.scale, .regular)
        dashDecodeLabel?.font = DS.mono(9.5 * m.scale, .regular)
        dashConcLabel?.font = DS.mono(9.5 * m.scale, .regular)
        updateDashRuntime()
    }

    // ============================================================
    // MARK: 页面切换
    // ============================================================

    @objc private func segmentChanged() { switchPage(segment.selectedSegment) }

    @objc private func toggleDash(_ sender: NSButton) {
        // G333：收起/展开仪表盘时关闭对外接入二级页（再按原逻辑切）
        accessOpen = false
        compactDash.toggle()
        UserDefaults.standard.set(compactDash, forKey: "dk.compactDash")
        if compactDash {
            // G293 用户令②：进仪表盘前存下详细态内容高度，退出时恢复
            detailContentHeight = window?.contentView?.bounds.height ?? 0
            detailContentWidth = window?.contentView?.bounds.width ?? 0   // G360：宽度一并记
        }
        applyDashVisibility()
        if compactDash {
            // G362（2026-12-27 用户令）：从展开缩回 → 原地缩小（保持窗口左上位置），不再跳到屏幕角落
            resizeCompactInPlace()
            updateDashResponsive()
            fitWindowToDashboard()
        } else if detailContentHeight > 0 {
            restoreDetailHeight()
        }
    }

    /// 详细页 / 仪表盘页 / 对外接入二级页互斥显示：由 accessOpen + compactDash + 当前页签唯一决定（DESIGN §3.40 / §3.41）。
    private func applyDashVisibility() {
        let i = segment.selectedSegment
        // G361（2026-12-27 用户令）：收起态隐藏顶部「资源管理器 / AI中枢」切换（仪表＝单一小卡；展开回来再切）
        segment.isHidden = compactDash
        // G369（2026-12-27 用户令）：收起态仪表卡去白底板/零内边距，仪表页窄页边（直接坐在窗口上）
        dashCard?.setFlush(compactDash)
        homeDashPage?.setDashboardCompact(compactDash)
        // G362（2026-12-27 用户令）：收起态无窗口标题栏（红绿灯浮在内容左上）、抬头不显示 C/G/M 状态行；展开恢复标准标题栏
        applyCompactChrome()
        headerStatus.isHidden = compactDash
        if compactDash {
            NSLayoutConstraint.deactivate([cHeaderTopDetail, cHeaderLeadDetail])
            NSLayoutConstraint.activate([cHeaderTopCompact, cHeaderLeadCompact])
        } else {
            NSLayoutConstraint.deactivate([cHeaderTopCompact, cHeaderLeadCompact])
            NSLayoutConstraint.activate([cHeaderTopDetail, cHeaderLeadDetail])
        }
        // G293 用户令①：箭头按钮两态常显——详细态 ▴（点击收起）/ 仪表盘态 ▾（点击展开）
        dashArrowButton.title = compactDash ? "▾" : "▴"
        let tip = compactDash ? "展开详细卡片" : "收起下方区域为仪表盘"
        dashArrowButton.toolTip = tip
        dashArrowButton.setAccessibilityLabel(tip)
        // G356：对外接入页的返回按钮写明返回到哪页（进入前记住的页）
        let retName = accessReturnSegment == 0 ? "资源管理器" : "AI中枢"
        accessBackButton?.title = "‹ " + retName
        accessBackButton?.toolTip = "返回" + retName
        // G333：二级页打开 ⇒ 只显 accessPage；其余页面全隐；高度按详细态 520（仪表盘 300 不变）
        if accessOpen {
            accessPage.isHidden = false
            homeDashPage.isHidden = true
            managerDashPage.isHidden = true
            homePage.isHidden = true
            managerPage.isHidden = true
            runtimeCard.isHidden = false   // G359：对外接入页按详细态（运行时卡仍在）
            applyArrowPlacement(dash: false)   // G355：对外接入页按详细态布局（▴ 在运行时卡下方）
            lockWindowHeight(nil)   // G353：对外接入页按详细态（高度可调，下限 520）
            updateDashResponsive()
            return
        }
        accessPage.isHidden = true
        // G356（2026-12-27 用户令）：两页仪表盘合一 —— 收起态不分页：资源管理器 / AI中枢 都显示同一张 homeDashPage
        homeDashPage.isHidden = !compactDash
        managerDashPage.isHidden = true
        homePage.isHidden = compactDash || i != 0
        managerPage.isHidden = compactDash || i != 1
        // G359（2026-12-27 用户令）：收起态把「模型运行时」并进仪表盘（四角）——不再单挂顶部卡
        runtimeCard.isHidden = compactDash
        // G355（2026-12-27 用户令）：收起态 ▾ 移到仪表盘卡下方（窗口底边居中）；详细态 ▴ 回运行时卡下方
        applyArrowPlacement(dash: compactDash)
        // G357：尺寸常量随宽变了，拟合高度再算一次（收起态窗口高度贴内容）
        updateDashResponsive()
        // G353（2026-12-27 用户令）：仪表盘态高度拟合锁定（用户只能拖宽）；详细态解锁、下限 520
        if compactDash {
            fitWindowToDashboard()
        } else {
            lockWindowHeight(nil)
        }
    }

    /// G293 用户令②：仪表盘态窗口内容高度 = 页顶偏移 + 当前仪表盘页拟合高 + 小底边距（≤12 pt）。
    /// 只动底边：改 frame 时保持 maxY（标题栏位置）不变。
    private func fittedDashboardHeight() -> CGFloat? {
        guard let root = (window?.contentView ?? rootView) else { return nil }
        // G369（2026-12-27 用户令）：收起态无白底板、页边窄、仪表贴近顶部按钮 —— 顶 8 + 抬头 + 2 + 弧高 + 底 6
        if compactDash && !accessOpen {
            let wc = max(0, root.bounds.width - 2 * DS.pageInsetCompact)
            let m = dashInstrumentMetrics(cardWidth: wc)
            let headerH = headerRowView.frame.height > 0 ? headerRowView.frame.height : 20
            return 8 + headerH + 2 + m.bodyH + DS.pageInsetCompactBottom
        }
        guard window != nil else { return nil }
        let pv: PageView = homeDashPage!   // G356：收起态只有一张共用仪表盘
        guard !pv.isHidden else { return nil }
        root.layoutSubtreeIfNeeded()
        // 顶部链高度和（与 rootH 无关，避免「root 变高 → topGap 变大 → 窗口再长高」的 runaway）：
        // root.top+14 → header → +12 → 运行时卡 → +4 → 箭头(20) → +4 → 页面顶。
        // ⚠ 运行时卡高度用 fittingSize（内容本征高）：它的 frame.height 会随 rootH 浮动
        // （实测 = rootH − 78，卡片底边贴着 root 底边），用 frame 会把 topGap 带进 runaway。
        let runtimeH = runtimeCard.fittingSize.height > 0 ? runtimeCard.fittingSize.height : runtimeCard.frame.height
        // G355：收起态 ▾ 已移到仪表盘卡下方（窗口底边）——topGap 到页面顶为止，不再含箭头
        let topGap = 14 + headerRowView.frame.height + 12 + runtimeH + 4
        let content = pv.fittedDocHeight() - DS.pageInset + 8 // 底部留 8 pt（≤12 达标）
        if ProcessInfo.processInfo.environment["DOCKOLATE_DEBUG_LAYOUT"] == "1" {
            print("fittedH: topGap=\(topGap) docH=\(pv.fittedDocHeight()) content=\(content) rootBounds=\(root.bounds) headerH=\(headerRowView.frame.height) runtimeH=\(runtimeH) fitting=\(runtimeCard.fittingSize.height)")
        }
        return topGap + content + 4 + 20 + 8   // G355：页底 → +4 → ▾(20) → 底边距 8
    }

    /// G353（2026-12-27 用户令）：仪表盘（收起）态窗口高度由元素拟合固定——`minSize=maxSize=(*, h)`，用户只能拖宽；
    /// 传 `nil` 解锁（详细态 / 对外接入页：恢复 520 下限、高度可拖）。
    private func lockWindowHeight(_ frameH: CGFloat?) {
        guard let w = window else { return }
        if let h = frameH {
            w.minSize = NSSize(width: 420, height: h)
            w.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: h)
        } else {
            w.minSize = NSSize(width: 420, height: 520)
            w.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
        if ProcessInfo.processInfo.environment["DOCKOLATE_DEBUG_LAYOUT"] == "1" {
            print("lockWindowHeight: \(frameH.map { String(format: "%.1f", $0) } ?? "unlocked") min=\(w.minSize) max=\(w.maxSize)")
        }
    }

    /// G355（2026-12-27 用户令）：收起态（仪表盘）▾ 在仪表盘卡片正下方、窗口底边居中（点它向下展开）；
    /// 展开态（详细）▴ 仍贴运行时卡下方、页面在 ▴ 下方。
    private func applyArrowPlacement(dash: Bool) {
        guard cArrowTopRuntime != nil, cArrowBottomRoot != nil else { return }
        if dash {
            // G362（2026-12-27 用户令）：收起态 ▾ 从底部挪到顶部中央；页面从抬头下铺到窗口底（底部不再留 ▾ 条）
            NSLayoutConstraint.deactivate([cArrowTopRuntime, cArrowBottomRoot, cPagesTopArrow, cPagesTopRuntime] + pageBottomsArrow)
            NSLayoutConstraint.activate([cPagesTopHeader, cArrowTopRoot] + pageBottomsRoot)
        } else {
            NSLayoutConstraint.deactivate([cPagesTopHeader, cArrowTopRoot] + pageBottomsRoot)
            NSLayoutConstraint.activate([cArrowTopRuntime, cPagesTopArrow] + pageBottomsArrow)
        }
    }

    /// G365（2026-12-27）：窗口放置 / 夹边一律用主屏（origin 0,0 那块）的可见区 —— 多屏 / 虚拟屏环境下
    /// `w.screen`（窗口当前所在屏）可能落在副屏，收起态小窗会被摆到副屏屏外（实测 CGWindow bounds 在 -1334,-2114）。
    private func mainDisplayVisibleFrame() -> NSRect? {
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) { return primary.visibleFrame }
        return (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    }

    /// G362（2026-12-27 用户令）：收起态＝无标题栏小仪表 —— fullSizeContentView（红绿灯直接浮在内容左上），
    /// 抬头自绘「Dockolate」在红绿灯右侧；展开恢复标准标题栏。
    private func applyCompactChrome() {
        guard let w = window else { return }
        if compactDash {
            w.styleMask.insert(.fullSizeContentView)
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
        } else {
            w.styleMask.remove(.fullSizeContentView)
            w.titleVisibility = .visible
            w.titlebarAppearsTransparent = false
            w.isMovableByWindowBackground = false
        }
    }

    /// G362（2026-12-27 用户令）：展开 → 收起：原地缩到默认方形（保持左上角不动），不跳到屏幕角落。
    private func resizeCompactInPlace() {
        guard let w = window, let v = w.contentView else { return }
        let side = max(420, dashCompactDefaultSide)
        w.minSize = NSSize(width: 420, height: 200)
        w.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        var f = w.frame
        let top = f.origin.y + f.height
        f.size.width = side
        w.setFrame(f, display: true)
        v.layoutSubtreeIfNeeded()
        updateDashResponsive(force: true)
        v.layoutSubtreeIfNeeded()
        // G364：高度按内容拟合（不再方形）；保持左上角位置
        let target = fittedDashboardHeight() ?? f.size.height
        let frameH = max(200, target + max(0, f.size.height - v.bounds.height)).rounded()
        var nf = w.frame
        nf.size = NSSize(width: side, height: frameH)
        nf.origin.y = top - frameH
        if let vis = mainDisplayVisibleFrame() {
            nf.origin.x = min(max(vis.minX, nf.origin.x), max(vis.minX, vis.maxX - nf.size.width))
            nf.origin.y = min(max(vis.minY, nf.origin.y), max(vis.minY, vis.maxY - nf.size.height))
        }
        w.setFrame(nf, display: true)
        v.layoutSubtreeIfNeeded()
        lockWindowHeight(frameH)
    }

    /// G360（2026-12-27 用户令）：收起态启动 → 默认小方形（内容区侧边 440）、贴屏幕可见区右上角（留 16）。
    private func placeCompactAtCorner() {
        guard let w = window, let v = w.contentView else { return }
        let side = max(420, dashCompactDefaultSide)
        w.minSize = NSSize(width: 420, height: 200)     // 先解锁高度上下限，否则 setFrame 被上一轮锁钳住
        w.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        var f = w.frame
        f.size.width = side
        w.setFrame(f, display: true)
        v.layoutSubtreeIfNeeded()
        updateDashResponsive(force: true)
        v.layoutSubtreeIfNeeded()
        // G364：宽 440、高按内容拟合（紧凑横条），贴屏幕右上角
        let target = fittedDashboardHeight() ?? f.size.height
        let frameH = max(200, target + max(0, f.size.height - v.bounds.height)).rounded()
        var nf = w.frame
        nf.size = NSSize(width: side, height: frameH)
        if let vis = mainDisplayVisibleFrame() {
            nf.origin = NSPoint(x: vis.maxX - side - 16, y: vis.maxY - frameH - 16)
        }
        w.setFrame(nf, display: true)
        v.layoutSubtreeIfNeeded()
        lockWindowHeight(frameH)
    }

    private func fitWindowToDashboard() {
        guard let w = window, let v = w.contentView, compactDash,
              let target = fittedDashboardHeight() else { return }
        // G360（2026-12-27 用户令）：修「只能变大不能缩小」——只放开 maxSize 不够：minSize.height 还是上一轮的 h，
        // 往小拖时 setFrame 被它钳住。改 frame 之前 min/max 全放开，改完再由 lockWindowHeight 按新值重新锁。
        w.minSize = NSSize(width: 420, height: 200)
        w.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        var f = w.frame
        let top = f.origin.y + f.height
        // G370（2026-12-27 用户令）：下限 300→200（440 窗拟合高 ≈267，300 会底部多出空白）；取整（锁高 min=max 带小数时 macOS 取整会超 maxSize）
        var newH = max(200, target + (f.height - v.bounds.height)).rounded()   // frame 高 = 内容高 + 标题栏
        // 屏幕可见区上限：超出时 macOS 会钳制，这里主动钳到同一高度，避免每轮 refresh 与系统打架
        if let vis = mainDisplayVisibleFrame()?.height { newH = min(newH, vis) }
        if abs(f.size.height - newH) > 0.5 {
            f.size.height = newH
            f.origin.y = top - newH
            w.setFrame(f, display: true)
            v.layoutSubtreeIfNeeded()
        }
        lockWindowHeight(newH)
    }

    /// 退出仪表盘：恢复进入前的详细态内容高度（同样保持标题栏不动）。
    private func restoreDetailHeight() {
        guard let w = window, let v = w.contentView else { return }
        lockWindowHeight(nil)   // G353：先解锁高度（仪表盘态的 min=max 锁会钳住 setFrame）
        var f = w.frame
        let top = f.origin.y + f.height
        let newH = max(520, detailContentHeight + (f.height - v.bounds.height))
        f.size.height = newH
        if detailContentWidth >= 420 { f.size.width = detailContentWidth }   // G360：宽度也还原进收起态前的值
        f.origin.y = top - newH
        if let vis = mainDisplayVisibleFrame() {
            f.origin.x = min(max(vis.minX, f.origin.x), max(vis.minX, vis.maxX - f.size.width))
            f.origin.y = max(vis.minY, min(f.origin.y, vis.maxY - f.size.height))
        }
        w.setFrame(f, display: true)
        v.layoutSubtreeIfNeeded()
    }

    private func switchPage(_ i: Int) {
        accessOpen = false   // G333：页签切换自动关闭对外接入二级页
        applyDashVisibility()
        if i == 1 && Date().timeIntervalSince(catalogAt) > 30 { triggerCatalog(force: true) }
        refresh()
    }

    @objc private func rescanTapped() { triggerCatalog(force: true) }

    /// 排序切换：记住选择，强制重建列表
    @objc private func sortChanged() {
        engineSort = EngineSort(rawValue: engineSortPopup.indexOfSelectedItem) ?? .usage
        modelSort = ModelSort(rawValue: modelSortPopup.indexOfSelectedItem) ?? .usage
        UserDefaults.standard.set(engineSort.rawValue, forKey: "dk.sortTrays")
        UserDefaults.standard.set(modelSort.rawValue, forKey: "dk.sortModels")
        catalogFingerprint = ""
        rebuildCatalogRows()
    }

    // ============================================================
    // MARK: 采样
    // ============================================================

    private func refresh() {
        guard window != nil else { return }
        // 窗口关掉/最小化后仍然要跑（中枢状态、引擎采样），但没必要 3 秒一次：
        // 降到约 8 秒一跳，前台体验不变、后台 CPU 省一个数量级。
        let idle = !(window?.isVisible ?? false)
        if idle, Date().timeIntervalSince(lastRefreshAt) < 8 { return }
        lastRefreshAt = Date()
        actions.pruneOldStates()

        let s = sampleProvider?() ?? Sample()
        latestSample = s
        if !selfCheckFrozen {
            let residentSum = entries
                .filter { [ModelState.running, .idle, .loading].contains($0.state) }
                .reduce(0.0) { $0 + $1.memGB }
            budget = MemoryBudget(totalGB: s.memTotalGB, usedGB: s.memUsedGB,
                                  reserveGB: config.reserveGB,
                                  wiredGB: s.memWiredGB,
                                  compressedGB: s.memCompressedGB,
                                  modelResidentGB: residentSum)
        }

        // 中枢状态：常驻 daemon（同一个 app 包里的 --hub 进程）正常时由它写；
        // 这里只在状态过期（daemon 没跑/刚挂）时兜底补写，避免两个写者互相覆盖。
        if !selfCheckFrozen && hubStateIsStale() {
            hubSeq += 1
            HubDaemon.writeStateFromGUI(entries: entries, runtime: snapshot,
                                        reserveGB: config.reserveGB, seq: hubSeq)
        }

        updateHome(s)
        updateManagerHeader(s)
        triggerEngineProbeIfNeeded()
        triggerCatalog()
        hubRegistry = HubRegistry.load()
        updateRuntimeRows(s)
        updateDashRuntime()
        // 蓄水池与清单无关：扫盘没完成时也要按预算先画出来（否则顶部面板空白）
        updatePoolBar()
        updateCatalogRows()
        updateWorkgroupRows()
        updateAccessCard()

        headerStatus.stringValue = String(format: "C %.0f%%　G %@　M %.0f%%　｜　可用 %.1f GB（已留 %@ GB 余量）",
                                          s.cpu, s.gpu.map { String(format: "%.0f%%", $0) } ?? "—",
                                          s.memPct, budget.availableGB,
                                          String(format: "%.0f", config.reserveGB))
        updateProcesses()

        // G293 用户令②：仪表盘态下底边随内容自适应——运行时行增删/展开、页签切换都会改变上方区域高度，
        // 拟合差 >1.5 pt 才动一次窗口（离屏显式 --shot-height 时跳过，尊重用户给的高度）。
        if compactDash && !shotHeightExplicit, let w = window, let v = w.contentView,
           let target = fittedDashboardHeight(), abs(target - v.bounds.height) > 1.5 {
            fitWindowToDashboard()
        }
        // G303：仪表盘态每轮采样顺手核一次名称档位（窗口宽变化时档位可能已变）
        if compactDash { updateDashResponsive() }
    }

    private func updateHome(_ s: Sample) {
        cpuTile.update(value: String(format: "%.0f%%", s.cpu),
                       detail: String(format: "全核增量比 · 1s"), pct: s.cpu, color: levelColor(s.cpu))
        let gpuValue = s.gpu.map { String(format: "%.0f%%", $0) } ?? "—"
        gpuTile.update(value: gpuValue,
                       detail: s.gpu == nil ? "本次读不到" : "GPU 客户端时间增量", pct: s.gpu ?? 0,
                       color: s.gpu == nil ? DS.inkTertiary : levelColor(s.gpu!))
        memTile.update(value: String(format: "%.0f%%", s.memPct),
                       detail: String(format: "%.1f / %.0f GB", s.memUsedGB, s.memTotalGB),
                       pct: s.memPct, color: levelColor(s.memPct))
        memFootnote.stringValue = String(format: "Z 压缩+换页 %.0f%%　·　已换页 %.1f GB　·　文件缓存 %.1f GB（可回收）",
                                         s.memPressurePct, s.swapUsedGB, s.memCachedGB)

        memBarLabel.stringValue = String(format: "%.1f / %.0f GB 已用　（%.0f%%）",
                                         s.memUsedGB, s.memTotalGB, s.memPct)
        // 条子必须按「物理内存」加满：已用（应用+联动+压缩）与其余（可回收缓存 + 空闲）互斥，
        // 不能把 vm_stat 的 external 缓存和已用直接并列相加（那会超过物理内存，条子比例就假了）。
        let rest = max(0, s.memTotalGB - s.memUsedGB)
        if s.memDeduped {
            // 应用内存与联动有重叠（GPU 显存既算匿名页也算 wired）：合成一段，别把重叠算两遍
            memBar.segments = [
                .init(value: max(s.memAppGB, s.memWiredGB), color: DS.blue, label: "应用+显存"),
                .init(value: s.memCompressedGB, color: DS.amber, label: "压缩"),
                .init(value: rest, color: NSColor(calibratedWhite: 0.84, alpha: 1), label: "其余"),
            ]
        } else {
            memBar.segments = [
                .init(value: s.memAppGB, color: DS.blue, label: "应用"),
                .init(value: s.memWiredGB, color: DS.purple, label: "内核联动"),
                .init(value: s.memCompressedGB, color: DS.amber, label: "压缩"),
                .init(value: rest, color: NSColor(calibratedWhite: 0.84, alpha: 1), label: "其余"),
            ]
        }
        if s.memDeduped {
            memLegend.stringValue = String(format: "应用 %.1f / 联动 %.1f 有重叠（显存）→ 取 %.1f　+ 压缩 %.1f = 已用 %.1f GB　｜　其余 %.1f（缓存 %.1f · 空闲 %.1f）",
                                           s.memAppGB, s.memWiredGB, max(s.memAppGB, s.memWiredGB),
                                           s.memCompressedGB, s.memUsedGB, rest, s.memCachedGB, s.memFreeGB)
        } else {
            memLegend.stringValue = String(format: "应用 %.1f　+ 内核联动 %.1f　+ 压缩 %.1f　= 已用 %.1f GB　｜　其余 %.1f（文件缓存 %.1f · 空闲 %.1f）",
                                           s.memAppGB, s.memWiredGB, s.memCompressedGB, s.memUsedGB,
                                           rest, s.memCachedGB, s.memFreeGB)
        }

        // 紧凑仪表盘（资源管理器 · G293）：与上面详细页同口径（DESIGN §3.40）——圆表盘喂数
        dashDialC.update(pct: s.cpu, color: levelColor(s.cpu), detail: "全核增量比 · 1s")
        dashDialG.update(pct: s.gpu, color: s.gpu.map(levelColor) ?? DS.inkTertiary,
                          detail: s.gpu == nil ? "本次读不到" : "GPU 客户端时间增量")
        dashDialM.update(pct: s.memPct, color: levelColor(s.memPct),
                          detail: String(format: "%.1f / %.0f GB", s.memUsedGB, s.memTotalGB))
    }

    private func updateManagerHeader(_ s: Sample) {
        catalogCard.setSubtitle(String(format: "可用 %.1f GB / 共 %.0f GB", budget.availableGB, budget.totalGB))
    }

    /// G293：仪表盘进程单行摘要——`C ▸ 名称 值 · G ▸ 名称 值 · M ▸ 名称 值`
    /// （名称 ≤10 字符尾截断；完整内容进 tooltip；无数据 `—`，不编数）
    private func setDashProcSummary(_ tops: [(name: String, value: String)]) {
        let letters = ["C", "G", "M"]
        var shortParts: [String] = []
        var fullParts: [String] = []
        for (i, t) in tops.enumerated() {
            let name = t.name.count > 10 ? String(t.name.prefix(10)) + "…" : t.name
            shortParts.append("\(letters[i]) ▸ \(name) \(Self.dashShortValue(t.value))")
            fullParts.append("\(letters[i]) ▸ \(name) \(t.value)")
        }
        dashProcSummaryLabel.stringValue = shortParts.joined(separator: " · ")
        dashProcSummaryLabel.toolTip = fullParts.joined(separator: " · ")
    }

    /// G301：仪表盘摘要单位缩写——`%.2f GB` 内存项 → `%.1fG`（例 `32.48 GB` → `32.5G`）；
    /// `%` 项与 `—` 原样通过。tooltip 侧不经此函数，保留完整原文。
    private static func dashShortValue(_ value: String) -> String {
        guard value.hasSuffix(" GB"), let gb = Double(value.dropLast(3)) else { return value }
        return String(format: "%.1fG", gb)
    }

    private func updateProcesses() {
        var tops: [(name: String, value: String)] = [("—", "—"), ("—", "—"), ("—", "—")]
        if selfCheckFrozen {
            let demo: [[(String, String)]] = [
                [("WindowServer", "46.9%"), ("python3", "34.8%"), ("Some-Editor", "33.7%")],
                [("WindowServer", "20.4%"), ("Some-Renderer", "8.6%"), ("Some-Agent", "3.3%")],
                [("Some-Chat-Model", "24.27 GB"), ("Some-Image-Server", "1.99 GB"), ("Some-Agent", "1.12 GB")],
            ]
            for (section, rows) in demo.enumerated() {
                for i in 0..<3 {
                    guard i < procLines[section].count else { continue }
                    if i < rows.count {
                        let color: NSColor? = section == 2 ? nil : levelColor(min(100, Double(rows[i].1.dropLast()) ?? 0))
                        procLines[section][i].update(name: rows[i].0, value: rows[i].1, color: color)
                        if i == 0 { tops[section] = (rows[i].0, rows[i].1) }
                    } else {
                        procLines[section][i].update(name: "—", value: "", color: nil)
                    }
                }
            }
            setDashProcSummary(tops)
            return
        }
        // G373（2026-12-28 用户令）：进程采样（起 `ps` + 遍历 pid 的 libproc）挪到后台串行队列。
        // 原来它在主线程同步跑，每 3 s 的 refresh 要卡 100~200 ms —— 收起态圆点动画「每隔几秒一顿」的根因。
        guard !procSampleInFlight else { return }
        procSampleInFlight = true
        let sampler = procSampler
        procSampleQueue.async { [weak self] in
            let cpu = sampler.topCPU()
            let gpu = sampler.topGPU()
            let mem = sampler.topMemory()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.applyProcessStats(cpu: cpu, gpu: gpu, mem: mem)
                self.procSampleInFlight = false
            }
        }
    }

    /// 后台采回来的进程榜写进界面（G373）
    private func applyProcessStats(cpu: [ProcStat], gpu: [ProcStat], mem: [ProcStat]) {
        var tops: [(name: String, value: String)] = [("—", "—"), ("—", "—"), ("—", "—")]
        for (section, stats) in [(0, cpu), (1, gpu), (2, mem)] {
            for i in 0..<3 {
                guard i < procLines[section].count else { continue }
                if i < stats.count {
                    let st = stats[i]
                    let text: String
                    switch section {
                    case 0, 1: text = String(format: "%.1f%%", st.value)
                    default:   text = String(format: "%.2f GB", st.value / 1_073_741_824)
                    }
                    let color: NSColor? = section == 2 ? nil : levelColor(min(100, st.value))
                    procLines[section][i].update(name: st.name, value: text, color: color)
                    procLines[section][i].toolTip = "pid \(st.pid)"
                    if i == 0 { tops[section] = (st.name, text) }
                } else {
                    procLines[section][i].update(name: "—", value: "", color: nil)
                }
            }
        }
        setDashProcSummary(tops)
    }

    // ============================================================
    // MARK: 引擎探测 / 指标（后台）
    // ============================================================

    private func triggerEngineProbeIfNeeded() {
        guard !selfCheckFrozen else { return }
        guard !engineBusy, Date().timeIntervalSince(engineAt) >= 4 else { return }
        engineBusy = true
        engineAt = Date()
        let recipes = config.recipes
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let snap = self.watcher.refresh()
            var metrics: [String: RuntimeMetric] = [:]
            for row in snap.rows {
                let recipe = recipes.first { $0.matches(name: row.name, path: nil, engine: row.engine, port: row.port) }
                if let m = self.metricsStore.metric(for: row, recipe: recipe) {
                    metrics["\(row.port ?? 0)|\(row.name)"] = m
                }
            }
            DispatchQueue.main.async {
                self.snapshot = snap
                self.metricsByKey = metrics
                self.engineBusy = false
                self.rebuildEntries()
                self.refresh()
            }
        }
    }

    // ============================================================
    // MARK: 扫盘（后台，60 秒 / 手动）
    // ============================================================

    private func triggerCatalog(force: Bool = false) {
        guard !selfCheckFrozen else { return }
        guard !catalogBusy else { return }
        guard force || Date().timeIntervalSince(catalogAt) >= 60 else { return }
        catalogBusy = true
        let started = Date()
        let cfg = config
        let runtime = snapshot
        var roots = ModelInventory.Config().extraDirs
        roots.append(contentsOf: cfg.extraScanRoots)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var invCfg = ModelInventory.Config()
            invCfg.extraDirs = roots
            let inv = ModelInventory()
            inv.engineDirs = runtime.modelDirs
            let units = inv.scan(config: invCfg)
            let rootsAll = (ModelInventory.Config().includeDefaults ? ModelInventory.defaultRoots().map { $0.path } : [])
                + roots + runtime.modelDirs
            let elapsed = Date().timeIntervalSince(started)
            DispatchQueue.main.async {
                self.diskUnits = units
                self.scanRoots = rootsAll
                self.catalogAt = Date()
                self.catalogSeconds = elapsed
                self.catalogBusy = false
                self.rebuildEntries()          // 用**当前**运行时快照对账（不是扫盘开始那一刻的）
                self.refresh()
            }
        }
    }

    /// 用「缓存的磁盘单元 + 最新运行时快照 + 配方」重新对账。纯内存计算，可以在每次探测后跑。
    private func rebuildEntries() {
        guard !diskUnits.isEmpty else { return }
        entries = ModelCatalog.build(units: diskUnits, runtime: snapshot, config: config,
                                     observed: observed, roots: scanRoots,
                                     registry: hubRegistry)   // G379：服务配方类别继承用当前登记表
        rebuildCatalogRows()
    }

    // ============================================================
    // MARK: 运行时行
    // ============================================================

    private func updateRuntimeRows(_ s: Sample) {
        let running = entries.filter { [.running, .idle, .loading, .failed].contains($0.state) }
        var seen = Set<String>()
        var ordered: [RuntimeRowView] = []
        for e in running {
            let key = e.id
            seen.insert(key)
            let row: RuntimeRowView
            if let r = runtimeRows[key] {
                row = r
            } else {
                row = RuntimeRowView(id: key)
                row.onToggle = { [weak self] in self?.refresh() }
                // 运行时行直接卸载：与模型管理器同一动作（actions.stop），不用回下面去找这张卡
                row.onStop = { [weak self] in
                    guard let self = self else { return }
                    self.actions.stop(e)
                    self.refresh()
                }
                row.setExpanded(expandedRuntime.contains(key))
                runtimeRows[key] = row
                runtimeCard.addRow(row)
            }
            let metric = metricsByKey["\(e.port ?? 0)|\(e.runtimeName.isEmpty ? e.title : e.runtimeName)"]
            // 与内存池同口径：进程树 footprint（不可回收）；mapped 另算，是文件缓存里的权重
            let tree = e.pid.flatMap { MemoryAccounting.tree(rootPid: $0) }
            let residentGB = tree?.footprintGiB ?? e.memGB
            let act = actions.state(for: e.id)
            row.update(name: runtimeRowTitle(entry: e, registry: hubRegistry), engine: e.engineName,
                       state: e.state, memGB: residentGB, metric: metric, action: act,
                       canStop: e.canStop, busy: (act?.phase.isBusy ?? false),
                       blockedReason: e.blockedReason)
            row.isHidden = false
            ordered.append(row)
        }
        for (k, r) in runtimeRows where !seen.contains(k) {
            r.removeFromSuperview()
            runtimeRows[k] = nil
        }
        runtimeEmpty.isHidden = !running.isEmpty
        // 顺序：running 在前（entries 已排好），按需重排
        for (i, r) in ordered.enumerated() {
            if runtimeCard.body.arrangedSubviews.contains(r) {
                runtimeCard.body.removeArrangedSubview(r)
                runtimeCard.body.insertArrangedSubview(r, at: 1 + i)   // 0 是说明行
            }
        }
    }

    // ============================================================
    // MARK: 目录行
    // ============================================================

    private func rebuildCatalogRows() {
        // 部件（LoRA / 视觉投影 / VAE / 文本编码器…）默认不进列表：
        // 它们不是能启动的模型，混在卡片里只会淹没真正的条目（2026-11-04 用户裁定）。
        // 需要围观时：defaults write com.autugit.dockolate dk.showParts -bool YES
        let showParts = UserDefaults.standard.bool(forKey: "dk.showParts")
        let visible = showParts ? entries : entries.filter { !$0.hidden && $0.category != .part }
        // 指纹含状态、可见集与排序：任一变化都要重建
        // 引擎组并排的列数也进指纹——窗口一改宽度，下一次刷新就重排
        // 用「窗内可用宽度」而不是 catalogList 的实测宽度：首次 build 时实测值可能还是 0，
        // 会退化成一列（2026-11-04 实测窗口 796 宽时按 470 阈值只排出 1 列，用户看到"没有并排"）。
        let windowWidth = window?.contentView?.bounds.width ?? 900
        let listWidth = max(catalogList.bounds.width, windowWidth - 80)
        // 每个引擎组至少 330 pt 才看得清卡片
        let columns = max(1, min(3, Int((listWidth + 10) / 340)))
        let fingerprint = (showParts ? "P|" : "-|") + "\(engineSort.rawValue)|\(modelSort.rawValue)|\(columns)|"
            + visible.map { $0.id + ":" + $0.state.text }.joined(separator: "|")
        guard fingerprint != catalogFingerprint else { return }
        catalogFingerprint = fingerprint

        for v in catalogList.arrangedSubviews { catalogList.removeArrangedSubview(v); v.removeFromSuperview() }
        catalogRows.removeAll()
        catalogTileHeights.removeAll()

        // 排序：在跑的置顶 → 分类顺序 → 名称。
        // ⛔ 不按大小降序：那样首屏全是最高的方块，一列只放得下两块（用户反馈的原状）。
        // 混排之后，矮块会把列填满，同样的可视高度能看到更多方块。
        // 模型的排序（用户选项：调用次数 / 名称 / 大小）
        func usageOf(_ e: CatalogEntry) -> Int {
            if let n = lifetimeStore.stats(for: e.id)?.requests, n > 0 { return n }
            let key = "\(e.port ?? 0)|\(e.runtimeName.isEmpty ? e.title : e.runtimeName)"
            return metricsByKey[key]?.requests ?? 0
        }
        let ordered: [CatalogEntry]
        switch modelSort {
        case .name:
            ordered = visible.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .size:
            ordered = visible.sorted {
                let a = tileSize($0), b = tileSize($1)
                if a != b { return a > b }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case .usage:
            ordered = visible.sorted {
                let a = usageOf($0), b = usageOf($1)
                if a != b { return a > b }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
        let maxSize = max(1, ordered.map { tileSize($0) }.max() ?? 1)

        // ---- 引擎分组：把卡片按「能启动它的引擎」归类 ----
        // 分组键＝引擎（2026-11-04 用户裁定；界面文案 2026-11-10 统一叫「引擎」，不再用「托盘」）。归属只认事实，不猜：
        //   ① 配方声明的 engine  ② 运行时引擎自报  ③ 都没有 ⇒ 「未绑定引擎」组。
        func engineGroupName(_ e: CatalogEntry) -> String {
            if let eng = e.recipe?.engine, !eng.isEmpty { return eng }
            // 数据里指定的归属（modelOverrides.assignedEngine）优先于运行时自报：
            // 生图模型由 ComfyUI 引擎服务，本身没有自己的配方。
            if let eng = e.classifyEngine, !eng.isEmpty { return eng }
            if !e.engineName.isEmpty { return e.engineName }
            return "未绑定引擎"
        }
        var engineGroups: [String: [CatalogEntry]] = [:]
        var engineOrder: [String] = []
        for e in ordered {
            let t = engineGroupName(e)
            if engineGroups[t] == nil { engineGroups[t] = []; engineOrder.append(t) }
            engineGroups[t]?.append(e)
        }
        engineOrder.sort { a, b in
            if a == "未绑定引擎" { return false }
            if b == "未绑定引擎" { return true }
            switch engineSort {
            case .name:
                return a.localizedStandardCompare(b) == .orderedAscending
            case .usage:
                // 引擎组没有「大小」，用「成员调用次数之和」当热度
                let au = (engineGroups[a] ?? []).reduce(0) { $0 + usageOf($1) }
                let bu = (engineGroups[b] ?? []).reduce(0) { $0 + usageOf($1) }
                if au != bu { return au > bu }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
        }

        var engineCells: [NSView] = []
        for engineGroup in engineOrder {
            let group = engineGroups[engineGroup] ?? []
            let resident = group.filter { [ModelState.running, .idle, .loading].contains($0.state) }
                .reduce(0.0) { $0 + $1.memGB }
            var head = "▸ " + engineGroup + " · \(group.count) 个"
            if resident > 0.05 { head += String(format: " · 常驻 %.1f GB", resident) }
            if engineGroup == "未绑定引擎" { head += "（没有配方，也就没有可启动它的引擎）" }
            let engineHeader = dkLabel(head, font: DS.text(12.5, .semibold), color: DS.inkTertiary)

            let grid = FlowGridView()
            grid.minItemWidth = 236
            var cards: [NSView] = []
            var heights: [CGFloat] = []
            for e in group {
            let row = CatalogRowView(id: e.id)
            row.onLaunch = { [weak self] in
                guard let self = self else { return }
                // 互斥判定交给中枢（registry.json 的 mutexWith），GUI 不再自己猜「有别的模型在跑」。
                self.hubAdmit(entry: e) { ok in
                    guard ok else { return }
                    self.actions.launch(e)
                    self.refresh()
                }
            }
            row.onStop = { [weak self] in
                guard let self = self else { return }
                self.actions.stop(e)
                self.refresh()
            }
            row.onEditPolicy = { [weak self] in
                guard let self = self, let w = self.window,
                      let pol = HubPolicies.policy(for: e) else { return }
                let known = HubPolicies.registry.entries.keys
                    .filter { $0 != pol.id }.sorted()
                self.policySheet.present(in: w, policy: pol, knownModels: known) { updated in
                    guard updated != nil else { return }
                    HubPolicies.refresh()
                    self.hubRegistry = HubRegistry.load()
                    self.refresh()
                }
            }
            catalogRows[e.id] = row
            cards.append(row)
            let h = tileHeight(size: tileSize(e), maxSize: maxSize)
            catalogTileHeights[e.id] = h
            heights.append(h)
        }                                        // ← 一个引擎组内的卡片
        grid.setItems(cards, heights: heights)
        let cell = dkVStack([engineHeader, grid], spacing: 5)
        cell.translatesAutoresizingMaskIntoConstraints = false
        engineCells.append(cell)
        }                                        // ← 一个引擎组结束

        // ---- 引擎组并排（2026-11-04 用户要求）：一行放不满就并排 2～3 个引擎组 ----
        var k = 0
        while k < engineCells.count {
            let slice = Array(engineCells[k ..< min(k + columns, engineCells.count)])
            if slice.count == 1 {
                catalogList.addArrangedSubview(slice[0])
                slice[0].widthAnchor.constraint(equalTo: catalogList.widthAnchor).isActive = true
            } else {
                var padded = slice
                while padded.count < columns { padded.append(dkSpacer()) }   // 补齐，末行不被拉满
                let rowStack = NSStackView(views: padded)
                rowStack.orientation = .horizontal
                rowStack.spacing = 10
                rowStack.distribution = .fillEqually
                rowStack.alignment = .top
                rowStack.translatesAutoresizingMaskIntoConstraints = false
                catalogList.addArrangedSubview(rowStack)
                rowStack.widthAnchor.constraint(equalTo: catalogList.widthAnchor).isActive = true
            }
            k += columns
        }
        catalogEmpty.isHidden = !visible.isEmpty
        // 排布自检：只有带 DOCKOLATE_DEBUG_LAYOUT=1 启动时才写，供自动化验收读
        if ProcessInfo.processInfo.environment["DOCKOLATE_DEBUG_LAYOUT"] == "1" {
            let summary = "columns=\(columns) listWidth=\(Int(listWidth)) engineGroups=[\(engineOrder.joined(separator: ", "))]\n"
            try? summary.write(toFile: "/tmp/dockolate-layout.txt", atomically: true, encoding: .utf8)
        }
        let folded = entries.count - visible.count
        catalogEmpty.stringValue = visible.isEmpty
            ? "没扫到任何模型。检查扫描目录，或在 registry.json 的 recipes 里加配方。"
            : ""
        if folded > 0, catalogHeader.stringValue.contains("折叠") == false {
            catalogHeader.stringValue += "　·　已折叠 \(folded) 个部件"
        }
    }

    /// 方块大小口径 = 估算内存（权重 + 开销）；拿不到就退回盘占
    private func tileSize(_ e: CatalogEntry) -> Double {
        e.estMemGB > 0.01 ? e.estMemGB : e.diskGB
    }

    /// 高度比例（DESIGN.md §3.3，2026-11-02 用户裁定）：
    ///   h = Hmin + (Hmax − Hmin)·sqrt(size / sizeMax)
    /// 凹函数——大小差得越多，高度差反而收窄，小方块不会被压到看不清；
    /// 同一条曲线也用在内存池的段长上，两处编码口径一致。
    /// 低于 compactBelow 的方块进「紧凑态」：只留名称 / 盘占 / 按钮，藏掉副标题，
    /// 这样小模型真的只有一小块，一列能塞下好几个。
    private func tileHeight(size: Double, maxSize: Double) -> CGFloat {
        guard maxSize > 0, size > 0 else { return 112 }
        let t = CGFloat((size / maxSize).squareRoot())
        return (112 + (216 - 112) * max(0, min(1, t))).rounded()
    }

    /// 紧凑阈值（pt）：低于它的方块藏副标题
    private func isCompactTile(_ height: CGFloat) -> Bool { height < 150 }

    /// 状态文件是否过期（>10 秒没更新 ⇒ 后台不在，需要 GUI 兜底写）
    private func hubStateIsStale() -> Bool {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: HubDaemon.statePath)),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let ts = obj["generated_at"] as? String,
              let date = ISO8601DateFormatter().date(from: ts) else { return true }
        return Date().timeIntervalSince(date) > 10
    }

    /// 中枢后台是否在刷新（读 hub-state.json 的 generated_at，不复用采样结果）
    private var hubStatusText: String {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: HubDaemon.statePath)),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let ts = obj["generated_at"] as? String,
              let date = ISO8601DateFormatter().date(from: ts) else {
            return "中枢：未运行"
        }
        let age = Date().timeIntervalSince(date)
        let writer = (obj["writer"] as? String) == "gui" ? "界面兜底" : "后台"
        if age > 30 { return String(format: "中枢：状态已停 %.0f 秒", age) }
        return String(format: "中枢：运行中（%@，%.0f 秒前刷新，%d 条策略）",
                      writer, age, hubRegistry.count)
    }

    /// 池条数据：模型驻留取**进程树 footprint**（不可回收：匿名 dirty + wired + Metal），
    /// 映射（RSS − footprint，文件缓存里的权重）单独给池子，不并进「已用」。
    private func updatePoolBar() {
        let running = entries.filter { [.running, .idle, .loading].contains($0.state) && $0.port != nil }
        var slots: [MemoryReservoirView.ModelSlot] = []
        for e in running {
            // 2026-11-10 改口径：旧版用进程树 RSS，对 MLX 引擎会少算一半（footprint 约为 RSS 的两倍），
            // 于是「系统内核」那一段被残差撑大。RSS 里多出来的是 mmap 的文件页（可回收），
            // 单独作为 mapped 传下去，画在空闲区里。
            let tree = e.pid.flatMap { MemoryAccounting.tree(rootPid: $0) }
            let resident = tree?.footprintGiB ?? e.memGB
            let mapped = tree?.mappedGiB ?? 0
            // 2026-12-27 用户令：不同模型类型用不同颜色（类型视觉色压暗 22% 保白字可读）；loading / failed 警告色优先。
            let color: NSColor
            switch e.state {
            case .loading:        color = DS.amber
            case .failed:         color = DS.red
            default:              color = PoolColors.model(e.category)
            }
            slots.append(.init(name: e.title, residentGiB: resident, mappedGiB: mapped,
                               weightGiB: max(e.diskGB, resident + mapped), color: color,
                               icon: ModelVisuals.symbol(e.category)))
        }
        poolBar.update(totalGiB: budget.totalGB,
                       usedGiB: budget.usedGB,
                       reserveGiB: config.reserveGB,
                       wiredGiB: latestSample.memWiredGB,
                       compressedGiB: latestSample.memCompressedGB,
                       swapGiB: MemoryPoolBar.swapUsedGiB(),
                       slots: slots)
        poolCard.setSubtitle(String(format: "物理 %.0f GB · 已用 %.1f · 预留 %.0f · %d 个漂在池里",
                                    budget.totalGB, budget.usedGB, config.reserveGB, slots.count))

        // 紧凑仪表盘（AI中枢 · G293）：横向池条带 + 缩写读数（与上面同一组 slots / budget，DESIGN §3.40）
        let residentSum = slots.reduce(0) { $0 + $1.residentGiB }
        // G353（2026-12-27 用户令）：条带色段顺序 = 展开态竖版蓄水池「自下而上」的镜像，方向改为左→右：
        // 预留 → 压缩 → 系统内核 → 应用与其他 → 模型 → 映射（可回收）→ 空闲 → 溢出。
        let bandRes = PoolColors.bandSegments(totalGB: budget.totalGB, usedGB: budget.usedGB,
                                              reserveGB: config.reserveGB,
                                              wiredGB: latestSample.memWiredGB,
                                              compressedGB: latestSample.memCompressedGB,
                                              models: slots.map { (name: $0.name, resident: $0.residentGiB,
                                                                   mapped: $0.mappedGiB, color: $0.color, icon: $0.icon) })
        let over = bandRes.overflowGB
        // G356（2026-12-27 用户令）：两页仪表盘合一 —— 内存圆弧仪表吃同一份 bandRes（分段值/色/图标/tip）
        dashMemArch.update(segments: bandRes.segments,
                           denominator: bandRes.denominator,
                           residentGB: residentSum,
                           availableGB: budget.availableGB,
                           overGB: over,
                           swapGB: MemoryPoolBar.swapUsedGiB(),
                           totalGB: budget.totalGB,
                           highlightKey: dashSelectedModelKey())
        // 末行摘要：▶ 在跑 · 共 权重总数 · 起 可拉起；组 N（工作组数，名字进 tooltip）
        let runningCount = entries.filter { [.running, .idle, .loading].contains($0.state) }.count
        let launchable = entries.filter { !$0.hidden && $0.category != .part && $0.canLaunch }.count
        dashRunLabel.stringValue = String(format: "▶ %d · 共 %d · 起 %d", runningCount, entries.count, launchable)
        dashGroupLabel.stringValue = "组 \(workgroupRows.count)"
        dashGroupLabel.toolTip = workgroupRows.isEmpty ? "没有工作组" : "\(workgroupRows.count) 个工作组"
    }

    /// G367（2026-12-27 用户令）：收起态仪表盘＝驻留模型列表 + 选中模型四角 + 对应内存色段高亮
    /// · 左上：逐行「变色圆点 + 简写名」；被选中的更大/更深，未选中的更小；点一行切换选中。
    /// · 右上（显存 + 卸载）/ 左下（运行时长 + 请求数）/ 右下（prefill + decode；LLM 且并发 >1 加「并发 N 路」）
    ///   永远只显示当前选中的模型。
    /// · 无驻留模型 ⇒ 灰字「无运行模型」+ 其余三块占位。
    private func updateDashRuntime() {
        guard dashModelList != nil else { return }
        let wDash = dashContentWidth()
        let gm = dashInstrumentMetrics(cardWidth: wDash >= 200 ? wDash : 348)
        let residents = entries.filter { [.running, .idle, .loading, .failed].contains($0.state) && $0.port != nil }
        // 选中：沿用上次（若仍在驻留集里）；否则优先 running，再否则第一个
        var sel: CatalogEntry? = nil
        // G379 截图 mock：DOCKOLATE_DASH_PICK=<条目 id / 标题或运行名子串> 指定选中哪个驻留模型
        // （离屏验收收起态右下角的生图/视频读数用；env 不在时行为与旧版完全一致）
        if let pick = ProcessInfo.processInfo.environment["DOCKOLATE_DASH_PICK"], !pick.isEmpty {
            sel = residents.first(where: { $0.id == pick || $0.title.contains(pick) || $0.runtimeName.contains(pick) })
        }
        if sel == nil, let sid = dashSelectedModelID { sel = residents.first(where: { $0.id == sid }) }
        if sel == nil { sel = residents.first(where: { $0.state == .running }) ?? residents.first }
        dashSelectedModelID = sel?.id

        // ---- 左上：重建模型列表行 ----
        for v in dashModelList.arrangedSubviews { dashModelList.removeArrangedSubview(v); v.removeFromSuperview() }
        if residents.isEmpty {
            let l = dkLabel("无运行模型", font: DS.text(9.5 * gm.scale, .medium), color: DS.inkSecondary)
            l.toolTip = "内存里没有正在运行的本地模型"
            dashModelList.addArrangedSubview(l)
        } else {
            let listed = Array(residents.prefix(3))
            for e in listed {
                let color: NSColor
                switch e.state {
                case .loading: color = DS.amber
                case .failed:  color = DS.red
                default:       color = PoolColors.model(e.category)
                }
                let selected = (e.id == sel?.id)
                let title = runtimeRowTitle(entry: e, registry: hubRegistry)
                let short = dashShortModelName(title)
                let row = DashModelPickRow(name: short, dotColor: color, selected: selected,
                                           font: DS.text((selected ? 11 : 8.5) * gm.scale, selected ? .semibold : .medium),
                                           maxWidth: gm.dialW + 16, tooltip: title)
                row.onPick = { [weak self] in
                    guard let self = self else { return }
                    self.dashSelectedModelID = e.id
                    self.updateDashRuntime()
                    self.updatePoolBar()
                }
                dashModelList.addArrangedSubview(row)
            }
            if residents.count > listed.count {
                let more = dkLabel("＋\(residents.count - listed.count)", font: DS.text(8 * gm.scale, .medium), color: DS.inkTertiary)
                more.toolTip = residents.dropFirst(3).map { $0.title }.joined(separator: " · ")
                dashModelList.addArrangedSubview(more)
            }
        }

        guard let e = sel else {
            dashRuntimeID = nil
            dashMemGBLabel.stringValue = "—"
            dashMemGBLabel.toolTip = nil
            dashStopButton.isHidden = true
            dashUptimeLabel.stringValue = "—"
            dashReqLabel.stringValue = ""
            dashPrefillLabel.stringValue = "prefill —"
            dashDecodeLabel.stringValue = "decode —"
            dashConcLabel.stringValue = ""
            dashConcLabel.toolTip = nil
            dashUptimeLabel.toolTip = nil
            dashReqLabel.toolTip = nil
            dashPrefillLabel.toolTip = nil
            dashDecodeLabel.toolTip = nil
            dashMemArch.updateDot(nil)          // G372：无驻留模型 ⇒ 状态点消失
            return
        }

        // ---- 其余三角：只显示当前选中模型 ----
        dashRuntimeID = e.id
        let title = runtimeRowTitle(entry: e, registry: hubRegistry)
        let tree = e.pid.flatMap { MemoryAccounting.tree(rootPid: $0) }
        let resident = tree?.footprintGiB ?? e.memGB
        if resident > 0.01 {
            // G374：3 位显示（12.00 GB → 12.0 GB）；数字首位标准尺寸、其余位与单位 60% 底部对齐
            let rv = Readout.value3(resident)
            dashMemGBLabel.attributedStringValue = Readout.attributed(
                [.number(rv.num), .text(rv.suffix + " GB")],
                size: 12 * gm.scale, weight: .semibold, color: DS.ink, align: .right)
        } else {
            dashMemGBLabel.stringValue = "—"
        }
        dashMemGBLabel.textColor = DS.ink
        dashMemGBLabel.toolTip = "物理占用（不可回收）：匿名 dirty + wired + Metal/GPU，与活动监视器同口径"
        let act = actions.state(for: e.id)
        var stopping = false
        if case .stopping? = act?.phase { stopping = true }
        let busy = act?.phase.isBusy ?? false
        dashStopButton.isHidden = false
        dashStopButton.isEnabled = e.canStop && !busy
        dashStopButton.title = stopping ? "停止中…" : "卸载"
        dashStopButton.toolTip = e.canStop
            ? "卸载 / 停止「\(title)」——与模型管理器里的卸载等价"
            : (e.blockedReason ?? "这个运行中的模型没有可用的停止方式")
        let metric = metricsByKey["\(e.port ?? 0)|\(e.runtimeName.isEmpty ? e.title : e.runtimeName)"]
        if let up = metric?.uptime {
            // G374：文字 60%＋数字首位大其余 60%（计数保持整数）
            dashUptimeLabel.attributedStringValue = Readout.auto("运行 " + prettyUptime(up),
                size: 9.5 * gm.scale, weight: .regular, color: DS.inkSecondary)
        } else {
            dashUptimeLabel.stringValue = "运行 —"
        }
        if let m = metric, m.requests > 0 {
            let rc = Readout.count(m.requests)
            dashReqLabel.attributedStringValue = Readout.attributed(
                [.number(rc.num), .text(rc.suffix + " 次请求")],
                size: 9.5 * gm.scale, weight: .regular, color: DS.inkSecondary)
        } else {
            dashReqLabel.stringValue = ""
        }
        if let m = metric {
            if let md = m.media {
                // G379（2026-12-28 用户令）：生图 / 视频 ⇒ 右下角改媒体读数（替代 prefill/decode；
                // 并发位显示当前这轮进度）。与 mediaSummaryLine / mediaDetailLines 同源：
                // 不新造数、单位取 md.kind.unit（张/段），⛔ 不写死「张」字面量。三行都按 G374 范式渲染。
                let u = md.kind.unit
                let n = md.products ?? md.rounds
                if n > 0 {
                    let nc = Readout.count(n)
                    dashPrefillLabel.attributedStringValue = Readout.attributed(
                        [.text("已出 "), .number(nc.num), .text(nc.suffix + u)],
                        size: 9.5 * gm.scale, weight: .regular, color: DS.inkSecondary, align: .right)
                } else {
                    dashPrefillLabel.stringValue = "已出 —"
                }
                if let a = md.avgS {
                    dashDecodeLabel.attributedStringValue = Readout.auto("均 " + mediaRoundSeconds(a),
                        size: 9.5 * gm.scale, weight: .regular, color: DS.inkSecondary, align: .right)
                } else {
                    dashDecodeLabel.stringValue = "平均 —"
                }
                let mTip = (mediaSummaryLine(md) + mediaDetailLines(md)).joined(separator: "\n")
                dashPrefillLabel.toolTip = mTip
                dashDecodeLabel.toolTip = mTip
                dashUptimeLabel.toolTip = mTip
                dashReqLabel.toolTip = mTip
                if let el = md.currentElapsedS {
                    let kth = md.currentIndex ?? md.rounds + 1
                    var prog = "第 \(kth) \(u) " + mediaSeconds(el)
                    if let d = md.currentStep, let t = md.currentStepTotal, t > 0 { prog += " · \(d)/\(t) 步" }
                    dashConcLabel.attributedStringValue = Readout.auto(prog,
                        size: 9.5 * gm.scale, weight: .regular, color: DS.inkSecondary, align: .right)
                    dashConcLabel.toolTip = mTip
                } else {
                    dashConcLabel.stringValue = ""
                    dashConcLabel.toolTip = nil
                }
            } else {
            // 窄列放不下单位 —— 行内只数字（单位在 tooltip 与展开态）；G374：数字按 3 位显示（2140 → 2.1K、118.3 → 118）
            if let p = m.displayPrefillTokS {
                let pv = Readout.value3(p)
                dashPrefillLabel.attributedStringValue = Readout.attributed(
                    [.text("prefill "), .number(pv.num), .text(pv.suffix)],
                    size: 9.5 * gm.scale, weight: .regular, color: DS.inkSecondary, align: .right)
            } else {
                dashPrefillLabel.stringValue = "prefill —"
            }
            if let d = m.displayDecodeTokS {
                let dv = Readout.value3(d)
                dashDecodeLabel.attributedStringValue = Readout.attributed(
                    [.text("decode "), .number(dv.num), .text(dv.suffix)],
                    size: 9.5 * gm.scale, weight: .regular, color: DS.inkSecondary, align: .right)
            } else {
                dashDecodeLabel.stringValue = "decode —"
            }
            let tip = runtimeMetricTooltip(m)
            dashPrefillLabel.toolTip = tip
            dashDecodeLabel.toolTip = tip
            dashUptimeLabel.toolTip = tip
            dashReqLabel.toolTip = tip
            // G367（2026-12-27 用户令）：LLM（对话/推理）且多路并发（>1）时右下显示并发数；其余情况不显示
            if e.category == .chat, let c = m.concurrencyText {
                dashConcLabel.attributedStringValue = Readout.auto(c,
                    size: 9.5 * gm.scale, weight: .regular, color: DS.inkSecondary, align: .right)
                dashConcLabel.toolTip = tip
            } else {
                dashConcLabel.stringValue = ""
                dashConcLabel.toolTip = nil
            }
            }   // G379：非媒体（文本模型）分支结束
        } else {
            dashPrefillLabel.stringValue = "prefill —"
            dashDecodeLabel.stringValue = "decode —"
            dashPrefillLabel.toolTip = nil
            dashDecodeLabel.toolTip = nil
            dashUptimeLabel.toolTip = nil
            dashReqLabel.toolTip = nil
            dashConcLabel.stringValue = ""
            dashConcLabel.toolTip = nil
        }
        dashMemArch.updateDot(dashDotSpec(for: e, metric: metric))   // G372：选中模型 → 内缘状态点
    }

    /// G372（2026-12-28 用户令）：收起态仪表盘的运行状态点口径
    /// · 状态取选中模型的 e.state；无驻留模型 ⇒ nil（圆点消失）
    /// · 颜色：挂载待机/运行＝模型类别色（与左上列表圆点、内存色段同源）；加载中＝琥珀；故障＝红；待确认＝紫
    /// · 运行转速：对话用 decode（无则 prefill）对数刻度 6s→1s/圈；生图/视频＝步/秒；测不到＝3s/圈
    /// · 离屏验收 mock：DOCKOLATE_DOT_MOCK=idle|running|loading|failed|uncertain|none（+ DOCKOLATE_DOT_SPEED=0..1 控制拖尾/光晕）
    private func dashDotSpec(for e: CatalogEntry, metric: RuntimeMetric?) -> DashDotSpec? {
        if let mock = ProcessInfo.processInfo.environment["DOCKOLATE_DOT_MOCK"] {
            if mock == "none" { return nil }
            let kind = DashDotKind(rawValue: mock) ?? .idle
            let frac = max(0.0, min(1.0, Double(ProcessInfo.processInfo.environment["DOCKOLATE_DOT_SPEED"] ?? "") ?? 0.5))
            let revs = 1.0 / (6.0 - 5.0 * frac)
            let color: NSColor
            switch kind {
            case .loading:   color = DS.amber
            case .failed:    color = DS.red
            case .uncertain: color = ModelState.uncertain.color
            default:         color = PoolColors.model(e.category)
            }
            return DashDotSpec(kind: kind, color: color,
                               revsPerSec: (kind == .running || kind == .loading) ? revs : 0)
        }
        switch e.state {
        case .idle:
            return DashDotSpec(kind: .idle, color: PoolColors.model(e.category))
        case .loading:
            return DashDotSpec(kind: .loading, color: DS.amber, revsPerSec: 0.25)
        case .failed:
            return DashDotSpec(kind: .failed, color: DS.red)
        case .uncertain:
            return DashDotSpec(kind: .uncertain, color: ModelState.uncertain.color)
        case .running:
            var revs = 1.0 / 3.0
            if let m = metric {
                if let md = m.media {
                    if md.isBusy, let cs = md.currentStep, let el = md.currentElapsedS, el > 0.05 {
                        revs = dashDotRevs(kind: .media, speed: Double(cs) / el)
                    } else if let a = md.avgS, a > 0.05 {
                        revs = dashDotRevs(kind: .media, speed: 1.0 / a)
                    }
                } else if let d = m.displayDecodeTokS, d > 0 {
                    revs = dashDotRevs(kind: .chat, speed: d)
                } else if let p = m.displayPrefillTokS, p > 0 {
                    revs = dashDotRevs(kind: .prefill, speed: p)
                }
            }
            return DashDotSpec(kind: .running, color: PoolColors.model(e.category), revsPerSec: revs)
        default:
            return nil
        }
    }

    /// G367：列表用模型简写名 —— 去「（配置…）」后缀，再取前 2 段连字符词（Some-Model-35B-A3B-Uncensored-… ⇒ Some-Model-35B-A3B）
    private func dashShortModelName(_ title: String) -> String {
        let base = title.split(whereSeparator: { $0 == "（" || $0 == "(" }).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? title
        let parts = base.split(separator: "-")
        if parts.count > 2 { return parts.prefix(2).joined(separator: "-") }
        return base
    }

    /// G367：选中模型在内存弧段里的 key（`PoolColors.bandSegments` 的模型段 key = "model:" + e.title；无选中 ⇒ nil）
    /// G368（2026-12-27 用户令）：只有 1 个模型驻留时不需要选中高亮 ⇒ 返回 nil
    private func dashSelectedModelKey() -> String? {
        let residents = entries.filter { [.running, .idle, .loading, .failed].contains($0.state) && $0.port != nil }
        guard residents.count > 1,
              let sid = dashSelectedModelID,
              let e = entries.first(where: { $0.id == sid }) else { return nil }
        return "model:" + e.title
    }

    @objc private func dashStopTapped() {
        guard let id = dashRuntimeID, let e = entries.first(where: { $0.id == id }) else { return }
        actions.stop(e)
        refresh()
    }

    private func updateCatalogRows() {
        guard !catalogRows.isEmpty || !entries.isEmpty else { return }
        hubRegistry = HubRegistry.load()
        HubPolicies.refresh()
        for e in entries {
            guard let row = catalogRows[e.id] else { continue }
            let fit: FitLevel = [.running, .idle, .loading].contains(e.state)
                ? .running
                : (e.category == .part || e.estMemGB <= 0
                    ? .unavailable
                    : MemoryBudget.fit(estGB: e.estMemGB, budget: budget))
            let key = "\(e.port ?? 0)|\(e.runtimeName.isEmpty ? e.title : e.runtimeName)"
            // 累计统计（DESIGN §3.37）：用引擎本次加载的累计读数**增量**推进，跨加载 / 跨重启持久化。
            // 引擎计数重启归零 / 回绕由 LifetimeStats.advanced 识别（不会出现负增量）。
            if !selfCheckFrozen, let m = metricsByKey[key] {
                lifetimeStore.record(id: e.id, uptime: m.uptime, requests: m.requests,
                                     tokensIn: m.tokensIn, tokensOut: m.tokensOut)
            }
            let life = selfCheckFrozen ? demoLifetime[e.id] : lifetimeStore.stats(for: e.id)
            row.update(entry: e, fit: fit, action: actions.state(for: e.id),
                       policy: hubRegistry.entry(for: e.id, recipe: e.recipe?.id),
                       metric: metricsByKey[key],
                       compact: isCompactTile(catalogTileHeights[e.id] ?? 216),
                       lifetime: life)
        }
        if !selfCheckFrozen && persistLifetime { lifetimeStore.persist() }
        let launchable = entries.filter { $0.canLaunch }.count
        let unconfigured = entries.filter { !$0.canLaunch && $0.state == .unregistered }.count
        // （G293：原 dashModelTile 的在跑/权重计数已移到 updatePoolBar 的 ▶/共/起 缩写行）
        catalogHeader.stringValue = String(
            format: "可用 %.1f GB（总 %.0f − 已用 %.0f − 余量 %.0f）　·　%d 个权重，%d 个可拉起%@　·　扫描 %.1fs　·　%@",
            budget.availableGB, budget.totalGB, budget.usedGB, config.reserveGB,
            entries.count, launchable,
            unconfigured > 0 ? "，\(unconfigured) 个未配置启动方式" : "", catalogSeconds,
            hubStatusText)

        var foot: [String] = []
        if !config.recipes.isEmpty { foot.append("配方 \(config.recipes.count) 条") }
        if !config.warnings.isEmpty { foot.append(config.warnings.joined(separator: "；")) }
        foot.append("三色判据：≤ 可用×85% 绿（宽裕）｜ ≤ 可用 黄（勉强）｜ > 可用 红（放不下）；估算 = 权重 + 开销，跑过一次后改用实测峰值")
        catalogFoot.stringValue = foot.joined(separator: "\n")
    }

    // ============================================================
    // MARK: 工作组
    // ============================================================

    private func updateWorkgroupRows() {
        var seen = Set<String>()
        for (i, g) in groups.enumerated() {
            seen.insert(g.id)
            let row: WorkgroupRowView
            if let r = workgroupRows[g.id] {
                row = r
            } else {
                row = WorkgroupRowView(id: g.id)
                row.onLaunch = { [weak self] in
                    guard let self = self else { return }
                    let memberIDs = Set(g.members)
                    if let busy = self.entries.first(where: {
                        !memberIDs.contains($0.id) && [.running, .idle, .loading].contains($0.state)
                    }) {
                        let a = NSAlert()
                        a.messageText = "已有模型驻留内存"
                        a.informativeText = "「\(busy.title)」正占着内存。\n"
                            + "启动这个工作组可能会把其它模型卸载掉。要继续吗？"
                        a.addButton(withTitle: "取消")
                        a.addButton(withTitle: "继续启动")
                        NSApp.activate(ignoringOtherApps: true)
                        if a.runModal() != .alertFirstButtonReturn { return }
                    }
                    self.actions.launchGroup(g, entries: self.entries)
                    self.refresh()
                }
                row.onStop = { [weak self] in
                    guard let self = self else { return }
                    self.actions.stopGroup(g, entries: self.entries)
                    self.refresh()
                }
                row.onDelete = { [weak self] in
                    guard let self = self else { return }
                    self.groups.removeAll { $0.id == g.id }
                    WorkgroupStore.save(self.groups)
                    self.refresh()
                }
                workgroupRows[g.id] = row
                workgroupCard.addRow(row)
            }
            let members = g.members.compactMap { id in entries.first { $0.id == id } }
            let total = members.reduce(0) { $0 + $1.estMemGB }
            let resident = members.filter { [.running, .idle, .loading].contains($0.state) }
            let need = total - resident.reduce(0) { $0 + $1.estMemGB }
            let fit = members.isEmpty ? FitLevel.unavailable : MemoryBudget.fit(estGB: need, budget: budget)
            row.update(group: g, members: members, fit: fit, action: actions.state(for: "group:" + g.id))
            // 顺序稳定
            if workgroupCard.body.arrangedSubviews.contains(row) {
                workgroupCard.body.removeArrangedSubview(row)
                workgroupCard.body.insertArrangedSubview(row, at: i)
            }
        }
        for (k, r) in workgroupRows where !seen.contains(k) {
            r.removeFromSuperview()
            workgroupRows[k] = nil
        }
        workgroupEmpty.isHidden = !groups.isEmpty
        // 紧凑仪表盘（AI中枢）：工作组摘要——卡面 §3.40：只留「组 N」，名字进 tooltip
        // （stringValue 由 updatePoolBar 设「组 N」；这里只补带名字的 tooltip）
        if groups.isEmpty {
            dashGroupLabel.toolTip = "没有工作组"
        } else {
            let names = groups.prefix(4).map { "\($0.name)（\($0.members.count)）" }.joined(separator: " · ")
            dashGroupLabel.toolTip = "\(groups.count) 个工作组：" + names + (groups.count > 4 ? " …" : "")
        }
    }

    @objc private func addGroupTapped() {
        guard let w = window else { return }
        sheet.present(in: w, entries: entries, existing: groups) { [weak self] g in
            guard let self = self, let g = g else { return }
            self.groups.append(g)
            WorkgroupStore.save(self.groups)
            self.refresh()
        }
    }

    // ============================================================
    // MARK: 自检（无屏幕录制权限时的验收面）
    // ============================================================

    /// 注入演示数据：覆盖四种状态色 + 各种可行性 + 一个工作组
    func selfCheckInjectDemo() {
        if window == nil { build(); start() }
        selfCheckFrozen = true

        config = LauncherConfig.load()
        var snap = ModelSnapshot()
        snap.enginesFound = 1
        snap.rows = [
            ModelRow(name: "Some-Chat-Model-27B", memGB: 12.0, state: .running,
                     note: "pid 4242 · MyEngine · 端口 12345", port: 12345, engine: "MyEngine"),
            ModelRow(name: "Some-Image-Model", memGB: 6.0, state: .running,
                     note: "pid 4343 · ImageEngine · 端口 12346", port: 12346, engine: "ImageEngine"),
            ModelRow(name: "Some-Video-Model", memGB: 10.0, state: .running,
                     note: "pid 4444 · VideoEngine · 端口 12347", port: 12347, engine: "VideoEngine"),
        ]
        snapshot = snap
        let imageMedia = MediaMetric(kind: .image, rounds: 6,
                                     durations: [44.6, 43.7, 45.2, 44.1, 43.9, 44.8],
                                     currentElapsedS: 12.4, currentIndex: 7,
                                     lastAt: Date().addingTimeInterval(-18),
                                     source: "ComfyUI /queue + /history（自本次启动）")
        let videoMedia = MediaMetric(kind: .video, rounds: 3,
                                     durations: [78.4, 81.2, 74.9],
                                     currentElapsedS: 41.3, currentIndex: 4,
                                     currentStep: 12, currentStepTotal: 20,
                                     lastFrames: 124, lastSize: "576×384",
                                     lastAt: Date().addingTimeInterval(-64),
                                     source: "mlx-serve 日志（自本次启动）")
        metricsByKey = [
            "12345|Some-Chat-Model-27B": RuntimeMetric(uptime: 8123, prefillTokS: 1684, decodeTokS: 53.2,
                                                      windowPrefillTokS: 2016, windowDecodeTokS: 71.4,
                                                      liveDecodeTokS: 118.3, liveConcurrency: 3,
                                                      recentPrefillTokS: 2140, recentDecodeTokS: 132.6,
                                                      windowLabel: "近 5 分钟", windowRequests: 9,
                                                      requests: 42, tokensIn: 184_320, tokensOut: 92_114,
                                                      ttftAvgS: 0.42, source: "引擎 /metrics（近 5 分钟 · prefill 用 prompt_read）",
                                                      lastRequestAt: Date().addingTimeInterval(-42)),
            "12346|Some-Image-Model": RuntimeMetric(uptime: 2630, source: imageMedia.source, media: imageMedia),
            "12347|Some-Video-Model": RuntimeMetric(uptime: 3725, source: videoMedia.source, media: videoMedia),
        ]
        // 演示累计统计（§3.37 验收用；只注入 demoLifetime，不写 UserDefaults）
        demoLifetime = [
            "demo1": LifetimeStats(runningSeconds: 82_180, requests: 1_284, tokensIn: 184_320, tokensOut: 92_114),
            "demo2": LifetimeStats(runningSeconds: 31_200, requests: 42, tokensIn: 1_204_000, tokensOut: 88_300),
        ]
        entries = [
            CatalogEntry(id: "demo1", title: "Some-Chat-Model-27B · 4bit", subtitle: "用户模型目录 · ~/models/Sample",
                         category: .chat, diskGB: 28.0, estMemGB: 26.4, estBasis: "实测峰值 26.4 GB",
                         state: .running, memGB: 12.0, port: 12345, pid: 4242, runtimeName: "Some-Chat-Model-27B",
                         canStop: true),
            CatalogEntry(id: "demo2", title: "Some-Flash-Model-125B · IQ3_S", subtitle: "自定义目录 · /models/Sample-125B",
                         category: .chat, diskGB: 78.1, estMemGB: 82.0, estBasis: "权重 78.1 GB + 开销估算 11.7 GB",
                         canLaunch: true),
            // 三色里的「黄」：估算刚好压在可用内存以内、但没富余（验收配色时必须有这一档）
            CatalogEntry(id: "demo7", title: "Some-Tight-Model · 4bit", subtitle: "自定义目录 · /models/Sample-Tight",
                         category: .chat, diskGB: 19.0, estMemGB: 21.0, estBasis: "权重 19.0 GB + 开销估算 2.0 GB",
                         canLaunch: true),
            CatalogEntry(id: "demo3", title: "Some-Image-Model · 8bit", subtitle: "自定义目录 · /models/Sample-Image",
                         category: .image, diskGB: 20.0, estMemGB: 18.0, estBasis: "权重 16.1 GB + 开销估算 1.9 GB",
                         state: .running, memGB: 6.0, port: 12346, pid: 4343, runtimeName: "Some-Image-Model",
                         canStop: true),
            CatalogEntry(id: "demo4", title: "Some-Video-Model · 4bit", subtitle: "自定义目录 · /models/Sample-Video",
                         category: .video, diskGB: 30.0, estMemGB: 22.0, estBasis: "权重 18.0 GB + 开销估算 4.0 GB",
                         state: .running, memGB: 10.0, port: 12347, pid: 4444, runtimeName: "Some-Video-Model",
                         canStop: true),
            CatalogEntry(id: "demo5", title: "Some-Embedding", subtitle: "用户模型目录 · ~/mlx-models/Sample-Embed",
                         category: .embedding, diskGB: 1.1, estMemGB: 1.2, estBasis: "权重 1.1 GB + 开销估算 0.1 GB",
                         canLaunch: true),
            CatalogEntry(id: "demo6", title: "Some-Image-Model · VAE", subtitle: "自定义目录 · /models/Sample-Image/vae",
                         category: .part, diskGB: 1.26, estMemGB: 1.26, estBasis: "权重 1.3 GB",
                         canLaunch: false, blockedReason: "部件随主模型一起加载，不能单独拉起",
                         parts: ["Some-Image-Model（VAE）"]),
        ]
        groups = [Workgroup(id: "wg-demo", name: "27B + 生图", members: ["demo1", "demo3"])]
        // 演示 Key（G287/G333 验收面）：1 条仅推理白名单 1 个模型 + 1 条管理员；假前缀 + 假明文（明确 DEMO，⛔ 不是真实 token、不写真实 provider-keys.json）
        let demoISO = ISO8601DateFormatter()
        let demoPT1 = "dk_DEMO_Aa1Bb2Cc3Dd4Ee5Ff6Gg7Hh8Ii9"
        let demoPT2 = "dk_DEMO_Zz9Yy8Xx7Ww6Vv5Uu4Tt3Ss2Rr1"
        demoKeys = [
            KeyEntry(id: "k_demo_a1", name: "演示 · 艾秘书（推理白名单）", prefix: String(demoPT1.prefix(10)),
                     hash: String(repeating: "0", count: 64),
                     createdAt: demoISO.string(from: Date().addingTimeInterval(-86_400)),
                     lastUsedAt: demoISO.string(from: Date().addingTimeInterval(-180)),
                     revokedAt: nil, scope: .inference,
                     models: ["Some-Chat-Model-27B"], allowSwap: false, plaintext: demoPT1),
            KeyEntry(id: "k_demo_b2", name: "演示 · 运维（管理员）", prefix: String(demoPT2.prefix(10)),
                     hash: String(repeating: "1", count: 64),
                     createdAt: demoISO.string(from: Date().addingTimeInterval(-7_200)),
                     lastUsedAt: nil, revokedAt: nil, scope: .admin,
                     models: ["*"], allowSwap: true, plaintext: demoPT2),
        ]
        // 演示模型目录（G335 验收面）：假 id / 显示名 / 容量，⛔ 不出现真实模型名与真实容量
        demoCatalog = ProviderCatalog(source: "demo")
        demoCatalog.models = [
            ProviderModel(id: "acme-chat-35b",
                          displayName: "Acme Chat 35B · 4bit",
                          lane: .main, contextWindow: 262144, maxTokens: 32768),
            ProviderModel(id: "acme-chat-35b-oq8e-oMLX-Splash",
                          displayName: "Acme Chat 35B · oQ8e 8bit · oMLX+Splash · 512K",
                          lane: .main, contextWindow: 524288, maxTokens: 131072),
            // 只有 title（无 display_name）⇒ displayLabel 取 title
            ProviderModel(id: "acme-vision-7b",
                          title: "Acme Vision 7B",
                          lane: .main, contextWindow: 1048576, maxTokens: 65536),
            ProviderModel(id: "acme-mini-3b",
                          displayName: "Acme Mini 3B",
                          lane: .main, contextWindow: 131072, maxTokens: 16384),
        ]
        budget = MemoryBudget(totalGB: 64, usedGB: 35.8, reserveGB: 6)
        // 演示时把「生图 / 视频」两行展开：这两行的展开区是新口径（当前这轮 · 每轮耗时 · 来源）
        expandedRuntime.insert("demo3")
        expandedRuntime.insert("demo4")
        rebuildCatalogRows()
        updateRuntimeRows(Sample())
        updateCatalogRows()
        updateWorkgroupRows()
        updateAccessCard()
        catalogHeader.stringValue = "可用 22.2 GB（总 64 − 已用 35.8 − 余量 6）　·　6 个权重，3 个可拉起　·　扫描 2.8s"
        catalogFoot.stringValue = "三色判据：≤ 可用×85% 绿（宽裕）｜ ≤ 可用 黄（勉强）｜ > 可用 红（放不下）；估算 = 权重 + 开销，跑过一次后改用实测峰值"
    }

    /// 单独渲染蓄水池（设计迭代用：池子在模型管理器下面，整页截图常常截不到）
    /// 蓄水池演示数据（截图 / 验收用，与真机数字无关）：
    /// `--demo-pool` 正常态（有空闲、有空闲块内名字）；`--demo-pool=overflow` 已用超出物理内存（验红色溢出）。
    func selfCheckPoolDemo(overflow: Bool) {
        if overflow {
            poolBar.update(totalGiB: 64, usedGiB: 70, reserveGiB: 6,
                           wiredGiB: 43, compressedGiB: 6, swapGiB: 2.4,
                           slots: [
                            .init(name: "Some-Chat-Model-27B", residentGiB: 24, mappedGiB: 0, weightGiB: 28, color: DS.blue),
                            .init(name: "Some-Image-Model", residentGiB: 16, mappedGiB: 0, weightGiB: 20, color: DS.amber),
                            // 演示 mmap 型引擎：8 GB 权重躺在文件缓存里（可回收），不并进驻留
                            .init(name: "Some-Video-Model", residentGiB: 15, mappedGiB: 8, weightGiB: 38, color: DS.blue),
                           ])
        } else {
            poolBar.update(totalGiB: 64, usedGiB: 50, reserveGiB: 6,
                           wiredGiB: 43, compressedGiB: 6, swapGiB: 0.4,
                           slots: [
                            .init(name: "Some-Chat-Model-27B", residentGiB: 18, mappedGiB: 0, weightGiB: 28, color: DS.blue),
                            .init(name: "Some-Image-Model", residentGiB: 10, mappedGiB: 0, weightGiB: 20, color: DS.amber),
                            .init(name: "Some-Video-Model", residentGiB: 8, mappedGiB: 5, weightGiB: 30, color: DS.blue),
                           ])
        }
    }

    /// 蓄水池几何导出（验收用；与 draw 共用同一份布局计算）
    func selfCheckDumpPool() {
        for line in poolBar.debugDump() { print(line) }
    }

    func selfCheckRenderPool(to path: String, width: CGFloat = 680) -> Bool {
        let v = poolBar
        v.frame = NSRect(x: 0, y: 0, width: width, height: 100)   // 先给宽度：固有高度随宽度换版式
        v.frame = NSRect(x: 0, y: 0, width: width, height: v.intrinsicContentSize.height)
        v.needsLayout = true
        v.layoutSubtreeIfNeeded()
        v.needsDisplay = true
        v.displayIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            DS.pageBG.setFill()
            NSBezierPath(rect: v.bounds).fill()
            NSGraphicsContext.restoreGraphicsState()
            v.cacheDisplay(in: v.bounds, to: rep)
        } else {
            NSGraphicsContext.restoreGraphicsState()
            v.cacheDisplay(in: v.bounds, to: rep)
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: URL(fileURLWithPath: path)); return true } catch { return false }
    }

    /// 方块几何导出（验收用）：id / y / 高度 / x / 宽度。数值来自真实 frame，不靠看图估。
    func selfCheckDumpTiles() {
        let rows = catalogRows.values.sorted { $0.frame.minY < $1.frame.minY }
        print("tiles=\(rows.count)")
        for r in rows {
            let f = r.frame
            print(String(format: "%@  y=%7.1f  h=%6.1f  x=%7.1f  w=%6.1f",
                         r.entryID, f.minY, f.height, f.minX, f.width))
        }
    }

    /// 对外接入卡单独离屏渲染（--shot-access）：整页截图会被屏幕高度钳制。
    /// 卡摘出页面流后挂到**已显示**的主窗口上渲染（独立离屏窗不 orderFront 时按钮 bezel 不生成，实测只剩标签）。
    func selfCheckRenderAccess(to path: String, width: CGFloat = 680) -> Bool {
        guard let w = window, let cv = w.contentView else { return false }
        let v = accessCard
        cv.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: cv.topAnchor, constant: DS.pageInset),
            v.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: DS.pageInset),
            v.widthAnchor.constraint(equalToConstant: width),
        ])
        cv.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        cv.layoutSubtreeIfNeeded()
        let h = v.frame.height
        guard h > 50 else { return false }
        v.needsDisplay = true
        v.displayIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            DS.pageBG.setFill()
            NSBezierPath(rect: v.bounds).fill()
            NSGraphicsContext.restoreGraphicsState()
            v.cacheDisplay(in: v.bounds, to: rep)
        } else {
            NSGraphicsContext.restoreGraphicsState()
            v.cacheDisplay(in: v.bounds, to: rep)
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: URL(fileURLWithPath: path)); return true } catch { return false }
    }

    /// AI中枢页卡片顺序（文字证据：页面流被屏幕高度钳制时用来验页序）
    func selfCheckPageOrder() -> [String] { managerPage.cardOrderTitles() }

    /// 对外接入二级页卡片顺序（页头行不算卡，所以只列 accessCard 标题）
    func selfCheckAccessPageOrder() -> [String] { accessPage.cardOrderTitles() }

    /// 把对外接入卡从页面流摘下来，好按任意宽度单独离屏渲染（G333：卡在 accessPage 里）
    func selfCheckDetachAccess() { accessPage.detachCard(accessCard) }

    /// 验收用：打开对外接入二级页（与点击顶部「对外接入」同一条路径）
    func selfCheckOpenAccessPage() { accessEntryTapped() }

    func selfCheckRenderPNG(to path: String, page: Int, tallHeight: CGFloat? = nil,
                            openAccess: Bool = false) -> Bool {
        guard let w = window, let v = w.contentView else { return false }
        if let h = tallHeight {
            var f = w.frame
            let top = f.origin.y + f.height
            f.size.height = h
            f.origin.y = top - h
            w.setFrame(f, display: true)
        }
        segment.selectedSegment = page
        switchPage(page)
        if openAccess {
            selfCheckOpenAccessPage()
            v.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            v.layoutSubtreeIfNeeded()
        }
        v.layoutSubtreeIfNeeded()
        // 等一轮 runloop，让 stack view 把隐藏行收起来
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        v.layoutSubtreeIfNeeded()
        // G293：把 contentView 从窗口摘下来直接设帧——绕过两道钳制：
        //  ① 显示期布局会把窗口宽压到内容最小宽（实测 800→510）；
        //  ② 窗口 frame 高被 macOS 钳到屏幕 visibleFrame（1400 pt 长图截不全）。
        // 顺序关键：先把窗口内容尺寸设到 captureW（宽 900 在屏内不钳），再摘下来设帧，
        // 否则 detached root 的帧仍会被窗口 content rect 同步回 510。
        let captureW = shotWidthForce > 200 ? shotWidthForce : max(420, v.bounds.width)
        w.setContentSize(NSSize(width: captureW, height: max(300, v.bounds.height)))
        w.contentView = nil
        // detached root 的 TAMIC 帧约束拦不住 layout 把宽压回内容最小宽（实测 900→510）——
        // 加显式宽高约束（required）锁死渲染尺寸，拟合高度变化时更新 height 约束。
        let vW = v.widthAnchor.constraint(equalToConstant: captureW)
        let vH = v.heightAnchor.constraint(equalToConstant: max(300, v.bounds.height))
        vW.isActive = true
        vH.isActive = true
        v.frame = NSRect(x: 0, y: 0, width: captureW, height: max(300, v.bounds.height))
        v.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        v.layoutSubtreeIfNeeded()
        // 高度：显式 --shot-height 优先；否则仪表盘态按内容拟合（captureW 宽度下量）
        let captureH: CGFloat
        if let h = tallHeight {
            captureH = h                                   // 显式给了高度 ⇒ 尊重它
        } else if compactDash && !shotHeightExplicit {
            captureH = fittedDashboardHeight() ?? v.bounds.height
        } else {
            captureH = v.bounds.height
        }
        vH.constant = max(300, captureH)
        v.frame = NSRect(x: 0, y: 0, width: captureW, height: max(300, captureH))
        v.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        v.layoutSubtreeIfNeeded()
        // 布局后顶部链帧才新鲜——再拟合一次（仪表盘态且未显式给高度时）
        if compactDash && tallHeight == nil && !shotHeightExplicit,
           let t = fittedDashboardHeight(), abs(t - v.bounds.height) > 1.5 {
            vH.constant = max(300, t)
            v.frame = NSRect(x: 0, y: 0, width: captureW, height: max(300, t))
            v.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            v.layoutSubtreeIfNeeded()
        }
        // G303：仪表行名称档位按截图宽度定（contentView 已摘离窗口，读不到窗口宽 ⇒ 用 captureW）
        updateDashResponsive(override: captureW, force: true)
        v.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        v.layoutSubtreeIfNeeded()
        if ProcessInfo.processInfo.environment["DOCKOLATE_DEBUG_LAYOUT"] == "1" {
            print("capture: bounds=\(v.bounds) runtimeCard=\(runtimeCard.frame) arrow=\(dashArrowButton.frame) homePage=\(homePage.frame) accessPage=\(accessPage.frame) headerRow=\(headerRowView.frame) accessEntry=\(accessEntryButton.frame) accessOpen=\(accessOpen)")
        }
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            DS.pageBG.setFill()
            NSBezierPath(rect: v.bounds).fill()
            NSGraphicsContext.restoreGraphicsState()
            v.cacheDisplay(in: v.bounds, to: rep)
        } else {
            NSGraphicsContext.restoreGraphicsState()
            v.cacheDisplay(in: v.bounds, to: rep)
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: URL(fileURLWithPath: path)); return true } catch { return false }
    }
}

// ============================================================
// MARK: - 分类的视觉语言（形状 + 配色，一眼可辨）
// ------------------------------------------------------------
// 用户裁定（2026-11-04）：不同类型的模型必须一眼能分野，不能只靠一行小字。
// 两个通道同时给：SF Symbol 的形状不同（文字气泡 / 相片 / 胶片 / 声波 / 网格 / 齿轮），
// 配色也不同（蓝 / 紫 / 橙 / 青 / 靛 / 灰）。
// ============================================================

extension ModelCategory {
    var symbol: String {
        switch self {
        case .chat:      return "text.bubble"
        case .image:     return "photo"
        case .video:     return "film"
        case .audio:     return "waveform"
        case .embedding: return "square.grid.3x3"
        case .service:   return "gearshape"
        case .part:      return "puzzlepiece"
        case .other:     return "questionmark.circle"
        }
    }

    var accent: NSColor {
        switch self {
        case .chat:      return .systemBlue
        case .image:     return .systemPurple
        case .video:     return .systemOrange
        case .audio:     return .systemTeal
        case .embedding: return .systemIndigo
        case .service:   return .systemGray
        case .part:      return .tertiaryLabelColor
        case .other:     return .systemGray
        }
    }
}

// ============================================================
// MARK: - 类型视觉的取值入口（数据优先，代码里的只是兜底）
// ------------------------------------------------------------
// registry.json 写 `categoryVisuals` 就能改图标与配色，不用重编译；
// 5 秒缓存一次，避免每张卡片每次刷新都读盘。
// ============================================================

enum ModelVisuals {
    private static var cache: (data: ClassifyData, at: Date)?

    static func data() -> ClassifyData {
        if let c = cache, Date().timeIntervalSince(c.at) < 5 { return c.data }
        let d = ClassifyData.loadFromRegistry()
        cache = (d, Date())
        return d
    }

    static func symbol(_ c: ModelCategory) -> String {
        data().visualSymbol(c) ?? c.symbol
    }

    static func color(_ c: ModelCategory) -> NSColor {
        guard let name = data().visualColorName(c)?.lowercased() else { return c.accent }
        return namedColors[name] ?? c.accent
    }

    /// 允许的颜色名（SF Symbol 之外的都回落内置配色，写错不会变成透明）
    private static let namedColors: [String: NSColor] = [
        "blue": .systemBlue, "red": .systemRed, "orange": .systemOrange, "yellow": .systemYellow,
        "green": .systemGreen, "mint": .systemMint, "teal": .systemTeal, "cyan": .systemCyan,
        "purple": .systemPurple, "pink": .systemPink, "indigo": .systemIndigo, "brown": .systemBrown,
        "gray": .systemGray, "grey": .systemGray,
        "label": .labelColor, "secondary": .secondaryLabelColor,
    ]
}

// ============================================================
// MARK: - G359 收起态方形仪表盘几何（纯函数）
// ============================================================

/// 收起态仪表盘几何（2026-12-27 用户令 · 基准 348 = 420 窗的卡片内容宽）：
/// 缩放 s = w/348；行距 sp = round(7·s)（≥6）；两侧盘各 ≈23.5%（dialW），中央弧盘 ＝ 余宽；
/// 体高 bodyH = w − 107 —— 与固定 179 pt 的窗框预算相加恰好使「窗口内容区 = 正方形」（高＝宽）。
func dashInstrumentMetrics(cardWidth w: CGFloat) -> (scale: CGFloat, spacing: CGFloat, dialW: CGFloat, archW: CGFloat, bodyH: CGFloat) {
    let s = max(0.8, w / 348.0)
    let sp = max(6, (7 * s).rounded())
    let dialW = max(52, ((w - 2 * sp) * 0.235).rounded(.down))
    let archW = max(80, w - 2 * dialW - 2 * sp)
    // G364（2026-12-27 用户令）：再紧凑 —— 体高 = 中央弧盘自身高（行高贴弧盘，不再留上下空地；
    // 窗口高度由内容拟合，不再强制拉成正方形）。G379：比值改与 DashMemArchView.baseSize 同源
    // （162/140，顶部留 popout 余量后弧盘变高，体高与窗口拟合高自动跟上）。
    let bodyH = archW * DashMemArchView.baseSize.height / DashMemArchView.baseSize.width
    return (s, sp, dialW, archW, bodyH)
}

/// G360（2026-12-27 用户令）：收起态默认边长（窗口内容区方形边长，默认 440；仪表＝屏幕一角的小组件）
let dashCompactDefaultSide: CGFloat = 440
