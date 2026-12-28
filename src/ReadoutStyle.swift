// ============================================================
// G374（2026-12-28 用户令）：读数主次关系范式（「文字 + 数字 + 单位」统一）
// ============================================================
// 口径（用户原话）：
//   · 文字和单位都缩小、底部对齐，高度为数字的 60%；
//   · 数字的首位为标准尺寸，其他位高度为首位的 60%；
//   · 所有数字永远只显示 3 位数（整数+小数一共三位）；整数超过 3 位 ⇒ 1 位整数+1 位小数+K/M/B；
//   · 整数计数（次 / 路 / 时长）不补小数位（2026-12-28 用户选：47 不写成 47.0）。
// 用法：
//   · 测量值：let v = Readout.value3(2140) ⇒ ("2.1","K") → Readout.attributed([.text("prefill "), .number(v.num), .text(v.suffix)])
//   · 现成混排串（「运行 2 小时 15 分」「并发 3 路」）：Readout.auto(s, size:, weight:, color:)
//   · 底部对齐＝同一基线（数字坐在基线上，文字/单位底边也在基线 ⇒ 自然对齐）
import AppKit

enum Readout {
    /// 小字号比例（文字 / 单位 / 数字非首位）
    static let smallRatio: CGFloat = 0.60

    // ---- 数字格式化（3 位显示）----

    /// 测量值 → (数字串, 量级后缀)。
    /// < 1000：1 位整数→2 位小数（3→3.00）、2 位→1 位（28→28.0）、3 位→无小数（118.3→118）；
    /// ≥ 1000：K/M/B，1 位整数+1 位小数（2140→2.1K）；换算后 2 位整数仍 1 位小数（12345→12.3K）、3 位整数无小数（123456→123K）。
    static func value3(_ v: Double) -> (num: String, suffix: String) {
        let a = max(0, v.isFinite ? v : 0)
        var div: Double = 1
        var suf = ""
        if a >= 1e9 { div = 1e9; suf = "B" }
        else if a >= 1e6 { div = 1e6; suf = "M" }
        else if a >= 1e3 { div = 1e3; suf = "K" }
        let m = a / div
        let nd: Int
        if suf.isEmpty {
            nd = m >= 100 ? 0 : (m >= 10 ? 1 : 2)
        } else {
            nd = m >= 100 ? 0 : 1
        }
        var s = String(format: "%.*f", nd, m)
        // 四舍五入进位跨档（999.6 → 1000）⇒ 用新值重选量级
        if let x = Double(s), x >= 1000, suf != "B" {
            return value3(x * div)
        }
        // 进位后位数超限（99.96 → 100.0；9.996 → 10.00）⇒ 按新量级重排
        if s.filter({ $0.isNumber }).count > 3, let x = Double(s) {
            let n2 = x >= 100 ? 0 : (x >= 10 ? 1 : 2)
            s = String(format: "%.*f", n2, x)
        }
        return (s, suf)
    }

    /// 计数（次 / 路 / 时长…）→ 保持整数；超过 3 位才 K/M/B（1 位整数+1 位小数）
    static func count(_ n: Int) -> (num: String, suffix: String) {
        if n >= 1_000_000_000 { return (String(format: "%.1f", Double(n) / 1e9), "B") }
        if n >= 1_000_000 { return (String(format: "%.1f", Double(n) / 1e6), "M") }
        if n >= 1000 { return (String(format: "%.1f", Double(n) / 1e3), "K") }
        return ("\(n)", "")
    }

    // ---- 组装（NSAttributedString）----

    enum Seg {
        case text(String)      // 文字 / 单位：60% 高、底部对齐
        case number(String)    // 数字：首位 100%，其余位（含小数点）60%，同一基线＝底部对齐
    }

    static func text(_ s: String) -> Seg { .text(s) }
    static func num(_ s: String) -> Seg { .number(s) }

    /// 按范式拼 attributed（size＝数字首位的标准字号；smallColor 缺省同 color）
    static func attributed(_ segs: [Seg], size: CGFloat, weight: NSFont.Weight = .semibold,
                           color: NSColor, smallColor: NSColor? = nil,
                           align: NSTextAlignment = .left) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.alignment = align
        let smallSize = size * smallRatio
        let textColor = smallColor ?? color
        for seg in segs {
            switch seg {
            case .text(let s):
                guard !s.isEmpty else { continue }
                out.append(NSAttributedString(string: s, attributes: [
                    .font: DS.text(smallSize, weight),
                    .foregroundColor: textColor,
                    .paragraphStyle: para,
                ]))
            case .number(let s):
                for (i, ch) in s.enumerated() {
                    let fs: CGFloat = i == 0 ? size : smallSize
                    out.append(NSAttributedString(string: String(ch), attributes: [
                        .font: DS.mono(fs, weight),
                        .foregroundColor: color,
                        .paragraphStyle: para,
                    ]))
                }
            }
        }
        return out
    }

    /// 通用：把「文字+数字+单位」混排串自动转成范式（数字段→首位大其余 60%；其他→60%）
    static func auto(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular,
                     color: NSColor, smallColor: NSColor? = nil,
                     align: NSTextAlignment = .left) -> NSAttributedString {
        var segs: [Seg] = []
        var buf = ""
        var inNum = false
        for ch in s {
            let isNumChar = ch.isNumber || (ch == "." && inNum)
            if isNumChar {
                if !inNum {
                    if !buf.isEmpty { segs.append(.text(buf)); buf = "" }
                    inNum = true
                }
                buf.append(ch)
            } else {
                if inNum { segs.append(.number(buf)); buf = ""; inNum = false }
                buf.append(ch)
            }
        }
        if !buf.isEmpty { segs.append(inNum ? .number(buf) : .text(buf)) }
        return attributed(segs, size: size, weight: weight, color: color, smallColor: smallColor, align: align)
    }
}
