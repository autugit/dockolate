// ============================================================
// 运行时指标层：内存里这个模型「这一趟」跑了多久、喂进去多快、吐出来多快
// ============================================================
//
// 三条来源，按可靠性排序：
//   ① Prometheus `/metrics`（llama.cpp / vLLM / SGLang / TGI 都有）—— 累计计数器，
//      平均值 = 总数 ÷ 累计秒数，最准；
//   ② 引擎自己的日志（Splash / Strata 这类把每轮 tok/s 打出来的）——
//      按「本次加载」的起始标记切分，只统计这一趟；
//   ③ 都拿不到就只显示进程运行时间，并在界面写明「未配置指标来源」，不编数字。
//
// 关于 prefill：Splash 的日志只给 input / cached / TTFT，平均 prefill 速度按
//   (input − cached − deduplicated) ÷ TTFT 算；命中前缀缓存的请求不参与平均
//   （那部分根本没重新算，算进去会把速度吹上天）。

import Cocoa

// ============================================================
// MARK: - 进程启动时间（运行时间 = now − 启动时间）
// ============================================================

func processStartDate(_ pid: pid_t) -> Date? {
    var info = proc_bsdinfo()
    let r = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.stride))
    guard r > 0 else { return nil }
    let sec = TimeInterval(info.pbi_start_tvsec)
    let usec = TimeInterval(info.pbi_start_tvusec) / 1_000_000
    guard sec > 0 else { return nil }
    return Date(timeIntervalSince1970: sec + usec)
}

func prettyUptime(_ seconds: TimeInterval) -> String {
    let s = Int(max(0, seconds))
    if s < 60 { return "\(s) 秒" }
    let m = s / 60, h = m / 60, d = h / 24
    if d > 0 { return "\(d) 天 \(h % 24) 小时" }
    if h > 0 { return "\(h) 小时 \(m % 60) 分" }
    return "\(m) 分 \(s % 60) 秒"
}

/// 卡片用的紧凑时长（累计运行时间用）：`3时12分` / `5天4时` / `42分` / `12秒`
func shortUptime(_ seconds: TimeInterval) -> String {
    let s = Int(max(0, seconds))
    if s < 60 { return "\(s)秒" }
    let m = s / 60, h = m / 60, d = h / 24
    if d > 0 { return "\(d)天\(h % 24)时" }
    if h > 0 { return "\(h)时\(m % 60)分" }
    return "\(m)分"
}

// ============================================================
// MARK: - 指标模型
// ============================================================

struct RuntimeMetric {
    var uptime: TimeInterval? = nil
    var prefillTokS: Double? = nil
    var decodeTokS: Double? = nil
    /// 窗口口径（DESIGN.md §3.35，2026-11-28 用户裁定）：近 5 分钟；窗口内没有请求就回落到最近 3 次。
    /// 累计值（上面的 prefillTokS / decodeTokS）改成只作 tooltip / 详情的对照，不再当主值。
    var windowPrefillTokS: Double? = nil
    var windowDecodeTokS: Double? = nil
    /// 瞬时解码速度（DESIGN.md §3.35 · 2026-12-07 补段）：最近 3 秒实际生成的 token/秒，
    /// 来自引擎 /metrics 的 `live.decode_tok_s`（包装层逐 token 计数）。
    /// nil 或 0 = 最近 3 秒没有生成（空闲时界面回落到最近一次请求的 decode 速度）。
    var liveDecodeTokS: Double? = nil
    /// 瞬时 prefill 速度（2026-12-27 用户令：prefill 也按全体合计口径）：JSON /metrics 的
    /// `live.prefill_tok_s` —— 引擎给的是**全体并发合计**（多路时就是各路之和）；0/缺失 ⇒ nil。
    /// （4bit Splash 直连不走这里：由 ④ 的 SplashPrefillSampler 写 windowPrefillTokS，同为全体合计。）
    var livePrefillTokS: Double? = nil
    /// 当前并发数（引擎自报在途请求数，prefill+decode）：DESIGN §3.38 · 2026-12-23 用户令。
    /// 只有 >1 才显示（`concurrencyText`）；nil / 0 / 1 ⇒ 不显示。来源：Strata `live.running`、
    /// Splash `/status.active_requests` 条数。
    var liveConcurrency: Int? = nil
    /// 最近一次请求的 prefill 速度（DESIGN §3.35 · 2026-12-18 用户令）：运行时行的「瞬时」主值。
    /// 取逐次记录里最近一条有新增输入（过 PrefillSample 门槛）的 prompt_read ÷ prompt_ms。
    /// 日志 / Prometheus 这类没有逐次记录的引擎保持 nil（界面回落它们的唯一读数）。
    var recentPrefillTokS: Double? = nil
    /// 最近一次请求的 decode 速度（output_tokens ÷ decode_ms）：瞬时（live）为 0 或引擎不提供时用它
    /// ——「停下来还能看刚才的表现」。同样只对逐次记录（JSON /metrics）引擎有值。
    var recentDecodeTokS: Double? = nil
    var windowLabel: String = ""          // "近 5 分钟" / "最近 3 次"；空串 = 窗口与回落都没有可用记录
    /// prefill 这一项自己的来源（它比另外几项多一道样本门槛，见 `PrefillSample`）：
    /// "近 5 分钟" / "最近 N 次有新增输入" / "当前请求" / "自本次加载"；空串 = 没有 prefill 读数。
    var prefillLabel: String = ""
    var windowRequests: Int = 0
    var windowTokensIn: Int = 0
    var windowTokensOut: Int = 0
    var requests: Int = 0
    var tokensIn: Int = 0
    var tokensOut: Int = 0
    var ttftAvgS: Double? = nil
    var source: String = ""
    var note: String = ""
    var lastRequestAt: Date? = nil
    /// 生图 / 视频专用：轮次 / 每轮耗时 / 当前这轮已用时间。
    /// 有它就**不再显示** prefill / decode —— 媒体模型没有这两个阶段。
    var media: MediaMetric? = nil
    var hasThroughput: Bool { windowPrefillTokS != nil || windowDecodeTokS != nil || prefillTokS != nil || decodeTokS != nil }
}

// ============================================================
// MARK: - 运行时行的主读数（2026-12-18 用户令：速度=瞬时，计数=累计）
// ============================================================
//
// 用户原话：「应该是预填和解码显示瞬时速度，请求、输入输出显示累计量。」
// ⇒ 运行时行不再显示 5 分钟窗口的速度与小窗口计数；窗口值只留在 tooltip / 展开区作参考。
// 界面、管理卡片、`--mgmt-list` 都走这两个属性，⛔ 不要各拼一套回落链。

extension RuntimeMetric {
    /// 运行时行的 prefill 主读数（瞬时）：逐次记录里最近一次有新增输入的 prefill 速度。
    /// 只用累计读数的引擎（日志 / Prometheus）没有逐次记录，回落到窗口 / 累计位
    /// （它们在 `source` / `prefillLabel` 里已如实写明「自本次加载」）。
    var displayPrefillTokS: Double? {
        livePrefillTokS ?? recentPrefillTokS ?? windowPrefillTokS ?? prefillTokS
    }

    /// 运行时行的 decode 主读数（瞬时）：最近窗口实际生成的总速度（`liveDecodeTokS` > 0 时用它）——
    /// 多路并发时是**所有并发生成的速度之和**（DESIGN §3.37），⛔ 不是某一路的速度；
    /// 空闲（0）或引擎不提供时回落到最近一次（聚合）速度；再没有就回落窗口 / 累计读数。
    var displayDecodeTokS: Double? {
        if let lv = liveDecodeTokS, lv > 0 { return lv }
        return recentDecodeTokS ?? windowDecodeTokS ?? decodeTokS
    }

    /// 当前并发数的显示文案：**只有 >1 才给**（DESIGN §3.38 · 2026-12-23 用户令：
    /// 「如果没有并发，只有一个会话则不显示」）。⛔ 不显示「并发 1 路 / 并发 0」。
    var concurrencyText: String? {
        guard let n = liveConcurrency, n > 1 else { return nil }
        return "并发 \(n) 路"
    }
}

// ============================================================
// MARK: - 日志会话解析（按「本次加载」切分）
// ============================================================

struct LogTotals {
    var requests = 0
    var tokensIn = 0
    var tokensOut = 0
    var prefillTokens = 0
    var prefillSeconds = 0.0
    var decodeSeconds = 0.0
    var ttftSum = 0.0
    var ttftCount = 0
    var lastRequestAt: Date? = nil

    mutating func reset() { self = LogTotals() }

    var prefillTokS: Double? { prefillSeconds > 0.05 && prefillTokens > 0 ? Double(prefillTokens) / prefillSeconds : nil }
    var decodeTokS: Double? { decodeSeconds > 0.05 && tokensOut > 0 ? Double(tokensOut) / decodeSeconds : nil }
    var ttftAvg: Double? { ttftCount > 0 ? ttftSum / Double(ttftCount) : nil }
}

protocol LogSessionProfile: AnyObject {
    var displayName: String { get }
    func isSessionStart(_ line: String) -> Bool
    func consume(_ line: String)
    var totals: LogTotals { get }
    func reset()
}

// ---- Splash：
//   `Done · input 12,345 · cached 10,000 · output 678 · tools 33·170b60fc · TTFT 1.2s · 102.4 tok/s · 3.5 tok/cycle`
//   `Done · input 7,605 · cached 7,027 · deduplicated 205 · output 114 · tools 33·… · TTFT 6.5s · …`
//
// ⚠️ 2026-11-10 修复：原来是「固定顺序」的正则，而 Splash 1.5 在 output 与 TTFT 之间插了
// `tools <n>·<hash>`（本次请求带的工具数），正则从此一条都匹配不上——实测最近的 Done 行
// 几乎全带 tools 段，界面上的请求数 / 输入输出就冻在旧值上。
// ⇒ 改成**按字段名取**：日志再加字段也不会再把解析打断。缺字段只影响用到它的那一项。
final class SplashLogProfile: LogSessionProfile {
    let displayName = "Splash 日志"
    private(set) var totals = LogTotals()

    func isSessionStart(_ line: String) -> Bool {
        line.contains("Loading ·") || line.contains("Ready ·")
    }

    func reset() { totals = LogTotals() }

    func consume(_ line: String) {
        guard line.contains("Done ·") else { return }

        // 段格式：`<名字> <值>`，值里可能再含 `·`（tools 33·170b60fc），所以只按 " · " 切
        var f: [String: String] = [:]
        var rate: Double?
        for seg in line.components(separatedBy: " · ") {
            let parts = seg.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]), val = String(parts[1])
            if val == "tok/s" { rate = Double(key); continue }   // 段形如 `102.4 tok/s`
            f[key] = val
        }

        func num(_ key: String) -> Int? {
            guard let s = f[key] else { return nil }
            return Int(s.replacingOccurrences(of: ",", with: ""))
        }
        func sec(_ key: String) -> Double? {
            guard var s = f[key] else { return nil }
            if s.hasSuffix("s") { s.removeLast() }
            return Double(s)
        }

        guard let input = num("input"), let output = num("output"),
              let ttft = sec("TTFT"), let rate = rate, rate > 0.5 else { return }
        let cached = num("cached") ?? 0
        let dedup = num("deduplicated") ?? 0

        totals.requests += 1
        totals.tokensIn += input
        totals.tokensOut += output
        totals.ttftSum += ttft
        totals.ttftCount += 1
        totals.decodeSeconds += Double(output) / rate
        let fresh = max(0, input - cached - dedup)
        // 与 Strata 同一条样本门槛（PrefillSample）：TTFT 里含准入、缓存恢复、首 token 调度这些
        // 固定开销，新读 token 太少时除出来的不是速度。少于门槛的请求只计请求数 / 输出，不进 prefill。
        if PrefillSample.usable(read: Double(fresh), promptMs: ttft * 1000) {
            totals.prefillTokens += fresh
            totals.prefillSeconds += ttft
        }
        totals.lastRequestAt = Date()
    }
}

// ---- Strata：`[strata] reading the prompt: 167,223 of 168,953 tokens, 82 s so far`
//              `[strata] done: 223 tokens in 85 s (114.9 tok/s) (stop, cancel=False)`
final class StrataLogProfile: LogSessionProfile {
    let displayName = "Strata 日志"
    private(set) var totals = LogTotals()
    private var pendingPrefillTokens = 0
    private var pendingPrefillSeconds = 0.0
    private var pendingInput = 0
    private let reRead = try! NSRegularExpression(pattern: #"reading the prompt: ([\d,]+) of ([\d,]+) tokens, (\d+) s"#)
    private let reDone = try! NSRegularExpression(pattern: #"done: ([\d,]+) tokens in (\d+) s \(([\d.]+) tok/s\)"#)

    func isSessionStart(_ line: String) -> Bool {
        line.contains("starting the engine: reading the model") || line.contains("loading the model (")
    }

    func reset() {
        totals = LogTotals()
        pendingPrefillTokens = 0
        pendingPrefillSeconds = 0
        pendingInput = 0
    }

    func consume(_ line: String) {
        if let m = reRead.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
            func g(_ i: Int) -> String? {
                guard let r = Range(m.range(at: i), in: line) else { return nil }
                return String(line[r])
            }
            if let n = g(1).flatMap({ Int($0.replacingOccurrences(of: ",", with: "")) }),
               let t = g(3).flatMap({ Double($0) }) {
                pendingPrefillTokens = n
                pendingPrefillSeconds = t
            }
            if let all = g(2).flatMap({ Int($0.replacingOccurrences(of: ",", with: "")) }) {
                pendingInput = all
            }
            return
        }
        if let m = reDone.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
            func g(_ i: Int) -> String? {
                guard let r = Range(m.range(at: i), in: line) else { return nil }
                return String(line[r])
            }
            guard let n = g(1).flatMap({ Int($0.replacingOccurrences(of: ",", with: "")) }),
                  let rate = g(3).flatMap({ Double($0) }), rate > 0.5 else { return }
            totals.requests += 1
            totals.tokensOut += n
            totals.decodeSeconds += Double(n) / rate
            totals.tokensIn += pendingInput
            // 注意：Strata 的 `reading the prompt` 把**前缀缓存命中**也算进秒数，
            // 拿它算 prefill 会得到 1 万 tok/s 这种假数。prefill 只从 /metrics 的
            // prompt_read / prompt_ms 取（那是真读进上下文的 token）。日志兜底只给 decode。
            _ = pendingPrefillTokens
            _ = pendingPrefillSeconds
            totals.lastRequestAt = Date()
            pendingPrefillTokens = 0
            pendingPrefillSeconds = 0
            pendingInput = 0
        }
    }
}

// ============================================================
// MARK: - 日志增量读取器
// ============================================================

final class LogAggregator {
    let path: String
    private let profile: LogSessionProfile
    private var offset: UInt64 = 0
    private var initialized = false
    private var carry = Data()
    private var lastError: String?

    init(path: String, profile: LogSessionProfile) {
        self.path = path
        self.profile = profile
    }

    var errorText: String? { lastError }

    /// 从上次位置读到文件尾，只解析新增的行。返回 null 表示文件不可读。
    func refresh() -> LogTotals? {
        guard let fh = FileHandle(forReadingAtPath: path) else {
            lastError = "日志不可读"
            return nil
        }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        lastError = nil

        if !initialized || size < offset {
            // 首次 / 文件被截断（轮转）：从最后一个「会话开始」标记之后开始读
            profile.reset()
            offset = findSessionStart(file: fh, size: size)
            carry = Data()
            initialized = true
        }
        guard size > offset else { return profile.totals }

        // 单次最多读 8 MB：一趟会话写不了这么多标记行，读不完的部分下一轮继续
        let want = Int(min(UInt64(8 << 20), size - offset))
        try? fh.seek(toOffset: offset)
        guard let chunk = try? fh.read(upToCount: want), !chunk.isEmpty else { return profile.totals }
        offset += UInt64(chunk.count)

        var data = carry
        data.append(chunk)
        carry = Data()
        while let nl = data.firstIndex(of: 0x0A) {
            let lineData = data[data.startIndex..<nl]
            data = data[(nl + 1)...]
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            if profile.isSessionStart(line) { profile.reset(); continue }
            profile.consume(line)
        }
        // 末尾没换行的半行留到下一轮（日志写入可能正卡在中间）
        if data.count > 0 { carry = Data(data) }
        return profile.totals
    }

    /// 往回找最后一个会话开始标记所在行的**下一个字节位置**
    private func findSessionStart(file: FileHandle, size: UInt64) -> UInt64 {
        let chunkSize: UInt64 = 1 << 20
        let maxScan: UInt64 = 24 << 20
        var hi = size
        var scanned: UInt64 = 0
        while hi > 0 && scanned < maxScan {
            let lo = hi > chunkSize ? hi - chunkSize : 0
            try? file.seek(toOffset: lo)
            guard let data = try? file.read(upToCount: Int(hi - lo)), !data.isEmpty else { break }
            var searchEnd = data.endIndex
            // 最后一块的末尾可能是不完整行，但标记判断不受影响：按行切开逐条找
            while searchEnd > data.startIndex {
                let slice = data[data.startIndex..<searchEnd]
                guard let nl = slice.lastIndex(of: 0x0A) else { break }
                let lineData = data[(nl + 1)..<searchEnd]
                if let line = String(data: lineData, encoding: .utf8), profile.isSessionStart(line) {
                    // 行首 = 换行之后那个字节（绝对偏移）
                    let lineStart = data.distance(from: data.startIndex, to: nl) + 1
                    return lo + UInt64(lineStart)
                }
                searchEnd = nl
            }
            scanned += (hi - lo)
            hi = lo
        }
        // 没找到标记：只回看最后 1 MB（老日志里没有本次会话，平均会被历史拉偏）
        return size > (1 << 20) ? size - (1 << 20) : 0
    }
}

// ============================================================
// MARK: - Prometheus /metrics
// ============================================================

enum Prometheus {
    /// 解析 `name{labels} value` 行，返回 name → value（同名多行求和）
    static func parse(_ text: String) -> [String: Double] {
        var out: [String: Double] = [:]
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2, let v = Double(parts[1]) else { continue }
            var name = String(parts[0])
            if let brace = name.firstIndex(of: "{") { name = String(name[..<brace]) }
            out[name, default: 0] += v
        }
        return out
    }

    /// 从一堆计数器里认出「预填充 / 解码」的累计 token 与秒数（llama.cpp 与 vLLM 命名不同）
    static func throughput(_ m: [String: Double]) -> (prefill: Double?, decode: Double?, requests: Int,
                                                      tokensIn: Int, tokensOut: Int, ttft: Double?) {
        func pick(_ names: [String]) -> Double? {
            for n in names where (m[n] ?? 0) > 0 { return m[n] }
            return nil
        }
        let promptTokens = pick(["llamacpp:prompt_tokens_total", "vllm:prompt_tokens_total",
                                 "tgi:prompt_tokens_total", "sglang:prompt_tokens_total"])
        let promptSeconds = pick(["llamacpp:prompt_seconds_total", "vllm:request_prefill_time_seconds_sum",
                                  "tgi:prefill_time_seconds_sum", "sglang:prompt_time_seconds_sum"])
        let genTokens = pick(["llamacpp:tokens_predicted_total", "vllm:generation_tokens_total",
                              "tgi:generated_tokens_total", "sglang:generation_tokens_total"])
        let genSeconds = pick(["llamacpp:tokens_predicted_seconds_total", "vllm:request_decode_time_seconds_sum",
                               "tgi:generation_time_seconds_sum", "sglang:decode_time_seconds_sum"])
        let requests = Int(pick(["llamacpp:requests_total", "vllm:num_requests_success_total",
                                 "tgi:requests_total", "sglang:num_requests_total"]) ?? 0)
        let ttftSum = pick(["vllm:time_to_first_token_seconds_sum", "tgi:time_to_first_token_seconds_sum"])
        let ttftCount = pick(["vllm:time_to_first_token_seconds_count", "tgi:time_to_first_token_seconds_count"])
        let prefill = (promptTokens != nil && (promptSeconds ?? 0) > 0.05)
            ? promptTokens! / promptSeconds! : nil
        let decode = (genTokens != nil && (genSeconds ?? 0) > 0.05) ? genTokens! / genSeconds! : nil
        let ttft = (ttftSum != nil && (ttftCount ?? 0) > 0) ? ttftSum! / ttftCount! : nil
        return (prefill, decode, requests, Int(promptTokens ?? 0), Int(genTokens ?? 0), ttft)
    }
}

// ============================================================
// MARK: - JSON 指标（Strata 的 /metrics）
// ============================================================
//
// Strata 的 /metrics 不是 Prometheus 文本，而是一份 JSON：
//   totals:   { requests, prompt_tokens, reused, output_tokens, prompt_ms, decode_ms }
//   requests: [ { prompt_tokens, reused, prompt_read, prompt_ms, decode_ms, decode_tok_s,
//                 output_tokens, duration_s, finish } ]
//   since:    这次加载开始的 epoch 秒
//
// 其中 prompt_read 是**真正读进上下文的** token（不含前缀缓存），
// 所以 prefill = Σprompt_read ÷ Σprompt_ms —— 这才是「refill 速度」的真值；
// 引擎日志里的 `reading the prompt: 47,721 of 47,726 tokens, 1 s` 是缓存命中，不能拿来平均。

/// 速度读数窗口（DESIGN.md §3.35，2026-11-28 用户裁定）。
enum WindowMetrics {
    /// 主窗口：近 5 分钟。
    static let windowSeconds: TimeInterval = 300
    /// 窗口内没有请求时，回落到最近几次。
    static let fallbackCount = 3
    static let windowLabel = "近 5 分钟"
}

/// prefill 读数的样本门槛（2026-11-29 用户报「怎么会是 11 tok/s」后加）。
///
/// 为什么需要：`prompt_ms` 是引擎的**整个 prompt 阶段**——准入、前缀缓存恢复、首 token 调度
/// 都在里面；`prompt_read` 却只数**真正读进来的** token。两者口径不对等：
/// 一条 prompt 几百 token、缓存命中九成的请求只读个位数 token，prompt 阶段照样要花
/// 几十毫秒到一秒多，除出来是几到几十 tok/s —— 这既不是读取速度，也不是模型慢，
/// 而是「分子只数新增、分母含全部开销」。混进 5 分钟窗口，均值就掉到十几 tok/s。
///
/// 判据：只让「读入量足够把固定开销摊薄」的请求参与 prefill 平均。
/// 被挡掉的请求照常计入请求数 / 输入输出 token / decode（那些不受此门槛影响）。
enum PrefillSample {
    /// 新读 token 的下限：低于它，prompt 阶段被固定开销支配。
    static let minReadTokens: Double = 128
    /// prompt 阶段总时长的下限（毫秒）：太短连计时分辨力都不够。
    static let minPromptMs: Double = 50
    static func usable(read: Double, promptMs: Double) -> Bool {
        read >= minReadTokens && promptMs >= minPromptMs
    }
}

enum JSONMetrics {
    static func fetch(port: Int) -> RuntimeMetric? {
        guard let body = LocalHTTP.body(port: port, path: "/metrics", timeoutMs: 800,
                                        maxBytes: 1024 * 1024),
              let data = body.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return parse(obj)
    }

    /// 纯函数：给一份 /metrics 的 JSON，算出平均 prefill / decode / 请求与 token 量。
    /// （自检直接喂合成数据，不依赖真的引擎在跑。）
    static func parse(_ obj: [String: Any]) -> RuntimeMetric? {
        guard let totals = obj["totals"] as? [String: Any] else { return nil }

        var out = RuntimeMetric()
        out.requests = (totals["requests"] as? NSNumber)?.intValue ?? 0
        out.tokensIn = (totals["prompt_tokens"] as? NSNumber)?.intValue ?? 0
        out.tokensOut = (totals["output_tokens"] as? NSNumber)?.intValue ?? 0
        if let since = (obj["since"] as? NSNumber)?.doubleValue ?? (totals["since"] as? NSNumber)?.doubleValue,
           since > 1_000_000 {
            out.uptime = Date().timeIntervalSince1970 - since
        }

        if let reqs = obj["requests"] as? [[String: Any]], !reqs.isEmpty {
            // 逐次记录先解析一遍：累计口径与窗口口径（DESIGN.md §3.35）共用同一份数据。
            let parsed: [(time: Double, read: Double, pm: Double, out: Double, dm: Double)] = reqs.map { r in
                let read = (r["prompt_read"] as? NSNumber)?.doubleValue
                    ?? (r["prompt_tokens"] as? NSNumber)?.doubleValue ?? 0
                let pm = (r["prompt_ms"] as? NSNumber)?.doubleValue ?? 0
                let ot = (r["output_tokens"] as? NSNumber)?.doubleValue ?? 0
                let dm = (r["decode_ms"] as? NSNumber)?.doubleValue ?? 0
                let tm = (r["time"] as? NSNumber)?.doubleValue ?? 0
                return (tm, read, pm, ot, dm)
            }

            // —— 最近一次（瞬时口径 · 2026-12-18 用户令）：运行时行的 prefill / decode 主值 ——
            // prefill 取最近一条过样本门槛（新读 ≥128 token）的请求；decode 取最近一条有生成耗时的请求。
            // 按 time 排序（time=0 的排在前面，不参与「最近」判定时仍按原顺序兜底）。
            let chronological = parsed.sorted { $0.time < $1.time }
            if let last = chronological.last(where: { PrefillSample.usable(read: $0.read, promptMs: $0.pm) }) {
                out.recentPrefillTokS = last.read / (last.pm / 1000)
            }
            if let last = chronological.last(where: { $0.out > 0 && $0.dm > 50 }) {
                out.recentDecodeTokS = last.out / (last.dm / 1000)
            }

            // —— 累计（自本次加载起；窗口 / 最近一次之外作对照）——
            var readTokens = 0.0, promptMs = 0.0, outTokens = 0.0, decodeMs = 0.0
            var counted = 0
            for r in parsed {
                if PrefillSample.usable(read: r.read, promptMs: r.pm) { readTokens += r.read; promptMs += r.pm }
                if r.out > 0, r.dm > 0 { outTokens += r.out; decodeMs += r.dm; counted += 1 }
            }
            if promptMs >= PrefillSample.minPromptMs { out.prefillTokS = readTokens / (promptMs / 1000) }
            if decodeMs > 50 { out.decodeTokS = outTokens / (decodeMs / 1000) }
            if counted > 0 {
                out.ttftAvgS = (promptMs / 1000) / Double(counted)
            }

            // —— 窗口（主值）：近 5 分钟；空窗回落到最近 3 次有读入的记录 ——
            let now = Date().timeIntervalSince1970
            var window = parsed.filter { $0.time > 0 && now - $0.time <= WindowMetrics.windowSeconds }
            var label = WindowMetrics.windowLabel
            if window.isEmpty {
                // time=0（引擎没给时间戳）也参与回落：按时间升序取尾部，未知时间的排在前面。
                window = Array(parsed.filter { $0.pm > 0 }
                                     .sorted { $0.time < $1.time }
                                     .suffix(WindowMetrics.fallbackCount))
                label = window.isEmpty ? "" : "最近 \(window.count) 次"
            }
            // prefill 另过一道样本门槛（PrefillSample）：缓存命中占绝大多数的请求，
            // prompt 阶段几乎全是缓存开销，混进来会把均值拉到十几 tok/s。
            // 窗口里一条合格的都没有时（长时间只做缓存续写），单独回落到最近 3 条合格样本；
            // 请求数 / 输入输出 / decode 仍按上面那一组（窗口或最近 3 次）。
            var prefillSamples = window.filter { PrefillSample.usable(read: $0.read, promptMs: $0.pm) }
            var prefillBasis = label
            if prefillSamples.isEmpty {
                prefillSamples = Array(parsed.filter { PrefillSample.usable(read: $0.read, promptMs: $0.pm) }
                                             .sorted { $0.time < $1.time }
                                             .suffix(WindowMetrics.fallbackCount))
                prefillBasis = prefillSamples.isEmpty ? "" : "最近 \(prefillSamples.count) 次有新增输入"
            }
            if !window.isEmpty {
                let wRead = window.reduce(0.0) { $0 + $1.read }
                let wOut = window.reduce(0.0) { $0 + $1.out }
                let wDm = window.reduce(0.0) { $0 + $1.dm }
                if wDm > 50 { out.windowDecodeTokS = wOut / (wDm / 1000) }
                out.windowLabel = label
                out.windowRequests = window.count
                out.windowTokensIn = Int(wRead)
                out.windowTokensOut = Int(wOut)
            }
            if !prefillSamples.isEmpty {
                let pRead = prefillSamples.reduce(0.0) { $0 + $1.read }
                let pMs = prefillSamples.reduce(0.0) { $0 + $1.pm }
                out.windowPrefillTokS = pRead / (pMs / 1000)
                out.prefillLabel = prefillBasis
            }
        }
        if let live = obj["live"] as? [String: Any] {
            // 瞬时解码速度（DESIGN §3.35 / §3.37 · 2026-12-23）：最近窗口内**所有流合计**的生成速度。
            //   · `decode_tok_s`：oMLX 包装层（逐 token 计数，全体合计）
            //   · `tok_s`：Strata 引擎（最近 2 秒；并行请求时引擎自己就是各路速度之和）
            // 0.0 = 窗口内无生成（界面回落）；字段缺失（旧引擎 / hook 降级）⇒ 保持 nil。
            let liveDecode = (live["decode_tok_s"] as? NSNumber)?.doubleValue
                ?? (live["tok_s"] as? NSNumber)?.doubleValue
            if let dv = liveDecode, dv >= 0 {
                out.liveDecodeTokS = dv
            }
            // 当前并发数（DESIGN §3.38 · 2026-12-23）：Strata `live.running` = 已受理在途请求数
            // （prefill+decode；即 `live_reqs` 长度）。字段缺失（单请求模式 / 其他引擎）⇒ 保持 nil，不编。
            if let run = (live["running"] as? NSNumber)?.intValue, run >= 0 {
                out.liveConcurrency = run
            }
            // 瞬时 prefill 速度（2026-12-27 用户令：prefill 也按全体合计）：`prefill_tok_s` = 全体并发合计。
            // 只有 >0 才收；缺失 / 0（没 prefill 或旧 wrapper）⇒ 保持 nil，走既有回落链。
            if let pv = (live["prefill_tok_s"] as? NSNumber)?.doubleValue, pv > 0 {
                out.livePrefillTokS = pv
                out.prefillLabel = "当前（Splash 全体合计）"
            }
            if let mean = (live["prefill_tok_s_mean"] as? NSNumber)?.doubleValue, mean > 0,
               out.windowPrefillTokS == nil {
                // 引擎只在请求进行中给这个值：只用来补「刚起、窗口里还没有完整记录」的那一小段。
                out.windowPrefillTokS = mean
                out.prefillLabel = "当前请求"
                if out.windowLabel.isEmpty { out.windowLabel = "当前请求" }
            }
        }
        out.source = "引擎 /metrics（\(out.windowLabel.isEmpty ? "无近期记录" : out.windowLabel) · prefill 用 prompt_read）"
        return out
    }
}

// ============================================================
// MARK: - Splash /status：当前并发数（在途请求）
// ============================================================

enum SplashStatus {
    /// `/status` 的 `active_requests` 条数 = 当前在途请求数（prefill+decode）。
    /// 读不到该字段 ⇒ nil（不编数）；0 = 空闲。
    static func activeRequests(_ obj: [String: Any]) -> Int? {
        guard let arr = obj["active_requests"] as? [[String: Any]] else { return nil }
        return arr.count
    }
}

// ============================================================
// MARK: - Splash 聚合生成速度（并发时是各路之和）
// ============================================================

/// Splash `/metrics` 的 `splash_decode_output_tokens_total` 是**所有流合计**的累计输出 token。
/// 两次采样差分 ÷ 墙钟 = 这个采样窗里全部并发生成的总速度（多路时就是各路之和），
/// 而不是日志里某一条 `Done · … tok/s`（那只是那一路的速度，DESIGN §3.37）。
final class SplashLiveSampler {
    private var prev: (at: Date, tokens: Double)?
    private var lastNonZero: (at: Date, rate: Double)?

    /// 喂一次累计计数器读数。返回 nil = 还没有可用的前一样本（不编数）；0 = 这段窗口内没有生成。
    func feed(tokens: Double, at: Date = Date()) -> Double? {
        guard let p = prev else {
            prev = (at, tokens)
            return nil
        }
        let dt = at.timeIntervalSince(p.at)
        guard dt >= 0.25 else { return nil }
        prev = (at, tokens)
        let rate: Double = tokens >= p.tokens ? (tokens - p.tokens) / dt : 0   // 回绕 / 引擎重启 ⇒ 0
        if rate > 0.01 { lastNonZero = (at, rate) }
        return rate
    }

    /// 最近一次非零的聚合速度（刚停下来那会儿用来回落显示；太旧的不算）
    func recentRate(now: Date = Date(), maxAge: TimeInterval = 120) -> Double? {
        guard let l = lastNonZero, now.timeIntervalSince(l.at) <= maxAge else { return nil }
        return l.rate
    }
}

/// Splash `/metrics` 的 `splash_prefill_input_tokens_total` / `splash_prefill_wall_milliseconds_total`
/// 是**全体合计**的累计量；两次采样差分 ÷ 引擎实际 prefill 墙钟（Δwall_ms）＝这个采样窗里
/// 全部并发 prefill 的合计速度（多路时就是各路之和）；空闲段（Δwall_ms ≤ 0）不给值。
final class SplashPrefillSampler {
    private var prev: (at: Date, tokens: Double, wallMs: Double)?
    private var lastNonZero: (at: Date, rate: Double)?

    /// nil = 首样本 或 这段没有 prefill；>0 = 本窗口全体合计 tok/s。
    func feed(tokens: Double, wallMs: Double, at: Date = Date()) -> Double? {
        guard let p = prev else {
            prev = (at, tokens, wallMs)
            return nil
        }
        prev = (at, tokens, wallMs)
        let dTok = tokens - p.tokens
        let dWall = wallMs - p.wallMs
        guard dTok >= 0, dWall > 0 else { return nil }   // 回绕 / 重启 / 没 prefill
        let rate = dTok / (dWall / 1000)
        if rate > 0.01 { lastNonZero = (at, rate) }
        return rate
    }

    /// 最近一次非零的合计 prefill 速度（刚停下来那会儿回落显示；太旧的不算）
    func recentRate(now: Date = Date(), maxAge: TimeInterval = 120) -> Double? {
        guard let l = lastNonZero, now.timeIntervalSince(l.at) <= maxAge else { return nil }
        return l.rate
    }
}

// ============================================================
// MARK: - 模型累计统计（跨加载 / 跨重启持久化）
// ============================================================
//
// 用户令（2026-12-23 · DESIGN §3.37）：模型管理的模型卡片上显示此模型的
// 累计运行时间 · 累计访问次数 · 累计输入和输出量。
// 引擎侧 totals 只覆盖「本次加载」，所以按增量累加并持久化：
//   · runningSeconds ← 进程 uptime 增量（重启从新进程的 uptime 起算）
//   · requests / tokensIn / tokensOut ← 引擎累计计数增量（计数回绕/重启归零时按新值起算）
// 上次基准一起存盘 ⇒ 应用重启或模型重载都不会重复计数 / 丢账。
// 旧版 `dk.usageCounts`（原先只用于排序的跨重启调用次数）首次迁移为累计访问次数：
// 迁移条目第一次观测只建立基准，不把当前引擎计数再加一遍。

struct LifetimeStats: Codable {
    var runningSeconds: Double = 0
    var requests: Int = 0
    var tokensIn: Int = 0
    var tokensOut: Int = 0
    // 上次观测基准（持久化：应用重启后仍能算增量）
    var lastUptime: Double = 0
    var lastRequests: Int = 0
    var lastTokensIn: Int = 0
    var lastTokensOut: Int = 0
    /// 迁移自旧 `dk.usageCounts`：第一次观测到的 requests 只当基准，不重复累加
    var pendingRequestBaseline: Bool = false

    /// 纯函数：用一次观测到的引擎读数推进累计值（自检直接喂合成读数）。
    static func advanced(_ base: LifetimeStats, uptime: TimeInterval?,
                         requests: Int?, tokensIn: Int?, tokensOut: Int?) -> LifetimeStats {
        var s = base
        // 新进程（本次 uptime 明显小于上次）⇒ 引擎侧计数一起归零
        let restarted: Bool = {
            guard let up = uptime else { return false }
            return s.lastUptime > 0 && up + 1 < s.lastUptime
        }()
        if let up = uptime {
            if restarted || s.lastUptime <= 0 { s.runningSeconds += max(0, up) }
            else { s.runningSeconds += max(0, up - s.lastUptime) }
            s.lastUptime = up
        }
        func addInt(_ cur: Int?, last: inout Int, total: inout Int) {
            guard let cur = cur else { return }
            if restarted || cur < last { total += max(0, cur) }
            else { total += max(0, cur - last) }
            last = cur
        }
        if let cur = requests {
            if s.pendingRequestBaseline {
                s.lastRequests = cur
                s.pendingRequestBaseline = false
            } else {
                addInt(cur, last: &s.lastRequests, total: &s.requests)
            }
        }
        addInt(tokensIn, last: &s.lastTokensIn, total: &s.tokensIn)
        addInt(tokensOut, last: &s.lastTokensOut, total: &s.tokensOut)
        return s
    }
}

final class LifetimeStatsStore {
    static let defaultsKey = "dk.lifetimeStats"
    static let legacyUsageKey = "dk.usageCounts"
    private var stats: [String: LifetimeStats]
    private var dirty = false
    private var lastPersistAt = Date.distantPast

    /// 读盘（含旧 usageCounts 迁移）。纯读，不写。
    static func loadAll(from defaults: UserDefaults = .standard) -> [String: LifetimeStats] {
        if let data = defaults.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([String: LifetimeStats].self, from: data) {
            return decoded
        }
        var out: [String: LifetimeStats] = [:]
        if let legacy = defaults.dictionary(forKey: legacyUsageKey) as? [String: Int] {
            for (id, n) in legacy where n > 0 {
                var s = LifetimeStats()
                s.requests = n
                s.pendingRequestBaseline = true
                out[id] = s
            }
        }
        return out
    }

    init() { stats = Self.loadAll() }

    func stats(for id: String) -> LifetimeStats? { stats[id] }

    /// 用一次观测推进该模型的累计值，返回更新后的累计统计。
    @discardableResult
    func record(id: String, uptime: TimeInterval?, requests: Int? = nil,
                tokensIn: Int? = nil, tokensOut: Int? = nil) -> LifetimeStats {
        let updated = LifetimeStats.advanced(stats[id] ?? LifetimeStats(),
                                             uptime: uptime, requests: requests,
                                             tokensIn: tokensIn, tokensOut: tokensOut)
        stats[id] = updated
        dirty = true
        return updated
    }

    /// 节流落盘（≥5 秒；force 时立刻写）
    func persist(force: Bool = false) {
        guard dirty else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastPersistAt) < 5 { return }
        if let data = try? JSONEncoder().encode(stats) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        dirty = false
        lastPersistAt = now
    }
}

// ============================================================
// MARK: - 指标仓库（按端口/日志缓存，别每帧重读）
// ============================================================

final class MetricsStore {
    private var aggregators: [String: LogAggregator] = [:]
    private var promCache: [Int: (at: Date, values: [String: Double])] = [:]
    private var splashSamplers: [Int: SplashLiveSampler] = [:]
    private var splashPrefillSamplers: [Int: SplashPrefillSampler] = [:]
    private let media = MediaMetricsStore()

    static func profile(named name: String) -> LogSessionProfile? {
        switch name.lowercased() {
        case "splash": return SplashLogProfile()
        case "strata", "flash-next", "flashnext": return StrataLogProfile()
        default: return nil
        }
    }

    private func aggregator(path: String, profile: String) -> LogAggregator? {
        let key = path + "|" + profile
        if let a = aggregators[key] { return a }
        guard let p = MetricsStore.profile(named: profile) else { return nil }
        let a = LogAggregator(path: path, profile: p)
        aggregators[key] = a
        return a
    }

    private func splashSampler(port: Int) -> SplashLiveSampler {
        if let s = splashSamplers[port] { return s }
        let s = SplashLiveSampler()
        splashSamplers[port] = s
        return s
    }

    private func splashPrefillSampler(port: Int) -> SplashPrefillSampler {
        if let s = splashPrefillSamplers[port] { return s }
        let s = SplashPrefillSampler()
        splashPrefillSamplers[port] = s
        return s
    }

    private func prometheus(port: Int) -> [String: Double]? {
        if let c = promCache[port], Date().timeIntervalSince(c.at) < 3 {
            return c.values.isEmpty ? nil : c.values
        }
        // 带引擎鉴权头（engines.json apiKeys）：Splash `/metrics` 无 key 回 401
        let headers = engineAuthHeaders(port: port, apiKeys: EngineKeys.load(),
                                        env: ProcessInfo.processInfo.environment)
        guard let body = LocalHTTP.body(port: port, path: "/metrics", timeoutMs: 500,
                                        maxBytes: 256 * 1024, headers: headers) else {
            promCache[port] = (Date(), [:])
            return nil
        }
        let vals = Prometheus.parse(body)
        promCache[port] = (Date(), vals)
        return vals.isEmpty ? nil : vals
    }

    /// 组装一个模型的运行时指标。
    /// - recipe：启动配方（里面有 log / metrics 声明）
    /// - port：服务端口（Prometheus 用）
    /// - pid：持有进程（运行时间用）
    func metric(for row: ModelRow, recipe: LaunchRecipe?) -> RuntimeMetric? {
        var out = RuntimeMetric()

        if let pid = row.pid, let start = processStartDate(pid) {
            out.uptime = Date().timeIntervalSince(start)
        }

        // ⓪ 生图 / 视频：一轮一张图、一段片子，没有 prefill / decode 这回事。
        //    配方声明了 media 就走媒体探针，并且**直接返回** —— 免得 mlx-serve 的
        //    Prometheus /metrics 把 LLM 计数器（prompt_tokens 之类）混进来当「解码速度」。
        if let recipe = recipe, let kind = recipe.mediaKind {
            if let probe = media.probe(for: recipe, port: row.port),
               var m = probe.refresh(now: Date()) {
                m.kind = kind
                out.media = m
                out.source = m.source
                out.note = m.note
                return out
            }
            // 引擎没在跑 / 日志读不到：只留运行时间，并把原因写清楚（不编轮次）
            let src = (recipe.media ?? "").lowercased()
            out.note = "媒体指标未取到（\(src) 探针不可用：引擎未运行或日志不可读）"
            if out.uptime == nil { return nil }
            return out
        }

        // ① JSON /metrics（Strata）
        if let port = row.port, let j = JSONMetrics.fetch(port: port) {
            out.prefillTokS = j.prefillTokS
            out.decodeTokS = j.decodeTokS
            // 窗口口径（DESIGN.md §3.35）：主显示用这两个，累计值只作对照。
            out.windowPrefillTokS = j.windowPrefillTokS
            out.windowDecodeTokS = j.windowDecodeTokS
            // 瞬时解码速度（DESIGN §3.35 · 2026-12-07）：这里必须一起拷——
            // 只改 parse 不改汇总层 ⇒ 界面与 --mgmt-list 同时显示「—」（历史坑）。
            out.liveDecodeTokS = j.liveDecodeTokS
            out.livePrefillTokS = j.livePrefillTokS
            out.liveConcurrency = j.liveConcurrency
            // 最近一次请求的 prefill / decode 速度（2026-12-18 用户令）：同样要在汇总层一起拷。
            out.recentPrefillTokS = j.recentPrefillTokS
            out.recentDecodeTokS = j.recentDecodeTokS
            if !j.prefillLabel.isEmpty { out.prefillLabel = j.prefillLabel }
            out.windowLabel = j.windowLabel
            out.windowRequests = j.windowRequests
            out.windowTokensIn = j.windowTokensIn
            out.windowTokensOut = j.windowTokensOut
            out.requests = j.requests
            out.tokensIn = j.tokensIn
            out.tokensOut = j.tokensOut
            out.ttftAvgS = j.ttftAvgS
            if out.uptime == nil { out.uptime = j.uptime }
            out.source = j.source
            return out
        }

        // ② Prometheus
        let wantsProm = (recipe?.metrics?.lowercased() == "prometheus")
            || ["llama.cpp", "vLLM", "SGLang", "TGI"].contains(where: { row.engine.localizedCaseInsensitiveContains($0) })
        if wantsProm, let port = row.port, let vals = prometheus(port: port) {
            let t = Prometheus.throughput(vals)
            out.prefillTokS = t.prefill
            out.decodeTokS = t.decode
            out.requests = t.requests
            out.tokensIn = t.tokensIn
            out.tokensOut = t.tokensOut
            out.ttftAvgS = t.ttft
            // Prometheus 侧只有累计计数器：窗口位填同一份值并如实标为「自本次加载」，
            // 不假装是近 5 分钟（DESIGN §3.35 的窗口口径只对能给逐次记录的 Strata 生效）。
            out.windowPrefillTokS = out.prefillTokS
            out.windowDecodeTokS = out.decodeTokS
            out.windowLabel = out.hasThroughput ? "自本次加载" : ""
            out.prefillLabel = out.prefillTokS == nil ? "" : "自本次加载"
            out.source = "引擎 /metrics（累计计数器）"
        }

        // ③ 日志
        if !out.hasThroughput,
           let recipe = recipe,
           let profileName = recipe.metrics,
           let logPath = recipe.log?.expandingTildePath,
           let agg = aggregator(path: logPath, profile: profileName),
           let totals = agg.refresh() {
            if let p = totals.prefillTokS { out.prefillTokS = p }
            if let d = totals.decodeTokS { out.decodeTokS = d }
            out.requests = totals.requests
            out.tokensIn = totals.tokensIn
            out.tokensOut = totals.tokensOut
            out.ttftAvgS = totals.ttftAvg
            out.lastRequestAt = totals.lastRequestAt
            // 日志型引擎（Splash 等）只有累计口径：窗口位填同一份值，标签如实写「自本次加载」。
            out.windowPrefillTokS = out.prefillTokS
            out.windowDecodeTokS = out.decodeTokS
            out.windowLabel = out.hasThroughput ? "自本次加载" : ""
            out.prefillLabel = out.prefillTokS == nil ? "" : "自本次加载"
            out.source = "\((MetricsStore.profile(named: profileName)?.displayName) ?? "日志") · 自本次加载起"
        } else if !out.hasThroughput, let recipe = recipe, let logPath = recipe.log {
            out.note = "日志解析不可用（\(logPath)）"
        }

        // ④ Splash 实时聚合生成速度（DESIGN §3.37 · 2026-12-23 用户令）：
        //    日志里每条 Done 行的 tok/s 只是**那一路**请求的速度；多路并发时要的是所有并发生成的
        //    速度之和。Splash 的 /metrics 给全体累计输出 token（`splash_decode_output_tokens_total`），
        //    两次采样差分 ÷ 墙钟 = 这个窗口里全部并发生成的总速度（与并发路数无关，天然是各路之和）。
        if let recipe = recipe, recipe.metrics?.lowercased() == "splash", let port = row.port {
            if let vals = prometheus(port: port),
               let tokens = vals["splash_decode_output_tokens_total"] {
                let sampler = splashSampler(port: port)
                if let rate = sampler.feed(tokens: tokens) { out.liveDecodeTokS = rate }
                if let recent = sampler.recentRate() { out.recentDecodeTokS = recent }
            }
            // ④ 扩展 · prefill 也取全体合计（2026-12-27 用户令）：
            //   `splash_prefill_input_tokens_total` ÷ `splash_prefill_wall_milliseconds_total` 增量
            //   = 引擎实际 prefill 墙钟上的全体合计速度（多路并发即各路之和）；空闲段不更新。
            if let vals = prometheus(port: port),
               let pTok = vals["splash_prefill_input_tokens_total"],
               let pWall = vals["splash_prefill_wall_milliseconds_total"] {
                let ps = splashPrefillSampler(port: port)
                if let rate = ps.feed(tokens: pTok, wallMs: pWall) {
                    out.windowPrefillTokS = rate
                    out.prefillLabel = "Splash 全体合计（当前）"
                } else if let recent = ps.recentRate() {
                    out.windowPrefillTokS = recent
                    out.prefillLabel = "Splash 全体合计（刚才）"
                }
            }
            // 当前并发数（DESIGN §3.38 · 2026-12-23）：Splash `/status` 的 active_requests 条数
            // （在途请求，含 prefill / decode）。要带引擎 key（无 key 回 401）⇒ 读不到就不显示，不编 0。
            let headers = engineAuthHeaders(port: port, apiKeys: EngineKeys.load(),
                                            env: ProcessInfo.processInfo.environment)
            if let st = LocalHTTP.json(port: port, path: "/status", timeoutMs: 500,
                                       headers: headers) as? [String: Any] {
                out.liveConcurrency = SplashStatus.activeRequests(st)
            }
        }

        if out.uptime == nil && !out.hasThroughput && out.source.isEmpty { return nil }
        return out
    }
}
