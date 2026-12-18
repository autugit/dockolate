// ============================================================
// 管理器逻辑自检（--self-test-manager）
// ============================================================
//
// 这些是「不靠界面也能验」的判据：分类、内存估算、三色可行性、工作组求和、
// 配方匹配、两种日志/指标解析。跑法：`bash tests/verify_manager.sh`
// 断言用合成数据，不依赖本机真的跑着哪个引擎。

import Cocoa

final class SelfTest {
    private var pass = 0
    private var fail = 0

    private func check(_ name: String, _ cond: Bool, _ detail: String = "") {
        if cond { pass += 1; print("  ✓ \(name)\(detail.isEmpty ? "" : "（\(detail)）")") }
        else { fail += 1; print("  ✗ \(name)\(detail.isEmpty ? "" : "（\(detail)）")") }
    }

    private func eq(_ name: String, _ got: Double, _ want: Double, tol: Double = 0.01) {
        check(name, abs(got - want) <= tol, String(format: "%.3f ≈ %.3f", got, want))
    }

    private func eqS(_ name: String, _ got: String, _ want: String) {
        check(name, got == want, "得到「\(got)」")
    }

    func run() -> Int {
        print("== 分类 ==")
        eqS("对话模型 → chat", ModelClassifier.classify(
            name: "My-Chat-Model-27B-4bit", path: "/m/my-chat-model", role: .main,
            categoryHint: nil).rawValue, "chat")
        eqS("Qwen-Image → image", ModelClassifier.classify(
            name: "Qwen-Image-2.1", path: "/m/Qwen-Image-2.1/transformer", role: .main,
            categoryHint: nil).rawValue, "image")
        eqS("Wan2.2-I2V → video", ModelClassifier.classify(
            name: "Wan2.2-I2V-A14B", path: "/m/wan", role: .main, categoryHint: nil).rawValue, "video")
        eqS("Embedding → embedding", ModelClassifier.classify(
            name: "Qwen3-Embedding-0.6B", path: "/m/emb", role: .main,
            categoryHint: nil).rawValue, "embedding")
        eqS("whisper → audio", ModelClassifier.classify(
            name: "whisper-large-v3", path: "/m/whisper", role: .main,
            categoryHint: nil).rawValue, "audio")
        eqS("草稿头 → part", ModelClassifier.classify(
            name: "My-Chat-Model-27B-DFlash2", path: "/m/dflash", role: .mtp,
            categoryHint: nil).rawValue, "part")
        eqS("配方显式声明优先", ModelClassifier.classify(
            name: "whatever", path: "/m/x", role: .main, categoryHint: "image").rawValue, "image")

        print("== 内存估算 ==")
        let chat = MemoryEstimator.estimate(weightsGB: 16.0, category: .chat, observedGB: nil)
        eq("对话：权重 + 15% 开销", chat.gb, 18.4)
        check("估算依据写清权重与开销", chat.basis.contains("权重 16.0") && chat.basis.contains("开销估算 2.4"),
              chat.basis)
        let observed = MemoryEstimator.estimate(weightsGB: 16.0, category: .chat, observedGB: 26.4)
        eq("有实测峰值就用实测", observed.gb, 26.4)
        check("实测依据标注", observed.basis.contains("实测峰值"), observed.basis)
        let tiny = MemoryEstimator.estimate(weightsGB: 1.0, category: .chat, observedGB: 0.4)
        check("实测比估算小时仍按估算（防止加载中读到的半截）", tiny.gb >= 1.0 + 2.0 - 0.001,
              String(format: "%.2f", tiny.gb))

        // 2026-11-10 用户令：实测 > 配方声明 > 启发式。合成数据覆盖两种形态：
        //   MLX 引擎实测远大于权重（配方按权重写的数偏小）；mmap 引擎实测远小于权重（偏大）。
        let declaredLoses = MemoryEstimator.estimate(weightsGB: 24, category: .chat,
                                                     observedGB: 50, declaredGB: 30)
        eq("实测优先于配方声明", declaredLoses.gb, 50)
        check("依据标成实测", declaredLoses.basis.contains("实测峰值"), declaredLoses.basis)
        let moe = MemoryEstimator.estimate(weightsGB: 90, category: .chat, observedGB: 54)
        eq("MoE（专家留 SSD）按实测算，不按权重 + 开销", moe.gb, 54)
        let declaredOnly = MemoryEstimator.estimate(weightsGB: 24, category: .chat,
                                                    observedGB: nil, declaredGB: 30)
        eq("没实测时才用配方声明", declaredOnly.gb, 30)

        print("== 内存口径（footprint / RSS / 映射）==")
        // MLX：权重与 KV 在 Metal 里 ⇒ footprint 可以比 RSS 大 —— 旧口径按 RSS 会少算
        let mlx = MemoryAccounting.split(weightGiB: 24, footprintGiB: 50, rssGiB: 13)
        eq("MLX：驻留取 footprint", mlx.resident, 50)
        eq("MLX：没有可回收映射（RSS 反而更小）", mlx.mapped, 0)
        eq("MLX：驻留已超权重，未载入为 0", mlx.unloaded, 0)
        // mmap：专家留 SSD，RSS 比 footprint 多出的就是文件缓存里那份（可回收）
        let mmapCase = MemoryAccounting.split(weightGiB: 90, footprintGiB: 54, rssGiB: 66)
        eq("mmap：驻留 = footprint", mmapCase.resident, 54)
        eq("mmap：映射 = RSS − footprint", mmapCase.mapped, 12)
        eq("mmap：未载入 = 权重 − 驻留 − 映射", mmapCase.unloaded, 24)
        let noise = MemoryAccounting.split(weightGiB: 2, footprintGiB: 2.0, rssGiB: 2.2)
        eq("差 < 0.5 GB 视为噪声，不报映射", noise.mapped, 0)

        print("== 三色可行性 ==")
        let budget = MemoryBudget(totalGB: 96, usedGB: 42.6, reserveGB: 6)   // 可用 47.4
        eq("可用内存 = 总 − 已用 − 余量", budget.availableGB, 47.4)
        eqS("30 GB → 宽裕（≤ 可用×85%）", MemoryBudget.fit(estGB: 30, budget: budget).text(canLaunch: true), "可拉起")
        eqS("45 GB → 勉强（≤ 可用）", MemoryBudget.fit(estGB: 45, budget: budget).text(canLaunch: true), "勉强够")
        eqS("60 GB → 放不下", MemoryBudget.fit(estGB: 60, budget: budget).text(canLaunch: true), "内存不足")
        eqS("没配方时不说「可拉起」", MemoryBudget.fit(estGB: 30, budget: budget).text(canLaunch: false), "内存够")
        eqS("估算为 0（部件）→ 不可单独起",
             MemoryBudget.fit(estGB: 0, budget: budget).text(canLaunch: false), "不可单独起")
        let tight = MemoryBudget(totalGB: 96, usedGB: 92, reserveGB: 6)
        eq("已用 + 余量超过总量时可用为 0（不出现负数）", tight.availableGB, 0, tol: 0.0001)

        print("== 配方 ==")
        let recipe = LaunchRecipe.parse([
            "id": "x", "title": "X", "engine": "MyEngine", "port": 12345,
            "modelPatterns": ["My-Chat-Model-27B"], "path": "/m/my-chat-model",
            "start": "/bin/echo start", "stop": ["/bin/echo", "stop"],
            "log": "~/logs/x.log", "metrics": "prometheus", "estMemGB": 26,
        ])!
        check("字符串命令按 shell 解析", recipe.start?.isShell == true && recipe.start?.argv[0] == "/bin/bash")
        check("数组命令按 argv 解析", recipe.stop?.isShell == false && recipe.stop?.argv == ["/bin/echo", "stop"])
        check("log 的 ~ 展开", recipe.log?.hasPrefix(NSHomeDirectory()) == true)
        eq("estMemGB 解析", recipe.estMemGB ?? 0, 26)
        check("按路径相等匹配", recipe.matches(name: "别的名字", path: "/m/my-chat-model", engine: nil, port: nil))
        check("按名字匹配", recipe.matches(name: "My-Chat-Model-27B-4bit", path: nil, engine: nil, port: nil))
        check("按引擎+端口匹配", recipe.matches(name: "x", path: nil, engine: "MyEngine", port: 12345))
        check("引擎相同但端口不同不匹配", !recipe.matches(name: "x", path: nil, engine: "MyEngine", port: 9000))
        check("HF 缓存里的同名副本不算同一个（路径不同、名字只在路径里）",
              !recipe.matches(name: "localfourbit",
                              path: NSHomeDirectory() + "/.cache/huggingface/hub/models--o--My-Chat-Model-27B/snapshots/x",
                              engine: nil, port: nil))

        print("== Splash 日志解析 ==")
        let splash = SplashLogProfile()
        splash.reset()
        splash.consume("Ready · model · context 256K · http://127.0.0.1:18080")
        // 最后两条是真实行：Splash 1.5 在 output 与 TTFT 之间插了 `tools <n>·<hash>`（还可能带
        // deduplicated）。曾经按固定顺序写的正则在这里全灭，界面上的请求数 / 输入输出就冻住 ——
        // 这两条是那次回归的哨兵，别为了「看着干净」把 tools 段删掉。
        let done: [(line: String, input: Int, output: Int, ttft: Double, rate: Double, cached: Int, dedup: Int)] = [
            ("Done · input 4,184 · cached 0 · output 900 · TTFT 3.5s · 74.0 tok/s · 2.1 tok/cycle",
             4184, 900, 3.5, 74.0, 0, 0),
            ("Done · input 805 · cached 672 · output 71 · TTFT 0.2s · 48.4 tok/s · 4.1 tok/cycle",
             805, 71, 0.2, 48.4, 672, 0),
            ("Done · input 1,000 · cached 0 · output 100 · TTFT 1.0s · 50.0 tok/s · 2.0 tok/cycle",
             1000, 100, 1.0, 50.0, 0, 0),
            ("Done · input 85,534 · cached 82,304 · output 10,777 · tools 33·170b60fc · TTFT 3.9s · 102.4 tok/s · 3.5 tok/cycle",
             85534, 10777, 3.9, 102.4, 82304, 0),
            ("Done · input 76,060 · cached 70,272 · deduplicated 2,048 · output 114 · tools 33·170b60fc · TTFT 6.5s · 153.2 tok/s · 5.1 tok/cycle",
             76060, 114, 6.5, 153.2, 70272, 2048),
        ]
        splash.consume("Error · not_found · GET /api/ps")
        for d in done { splash.consume(d.line) }

        let expIn = done.reduce(0) { $0 + $1.input }
        let expOut = done.reduce(0) { $0 + $1.output }
        let expFresh = done.reduce(0) { $0 + max(0, $1.input - $1.cached - $1.dedup) }
        let expTtft = done.reduce(0.0) { $0 + $1.ttft }
        eq("请求数（带 tools 段的行也要算）", Double(splash.totals.requests), Double(done.count))
        eq("输入 token 合计", Double(splash.totals.tokensIn), Double(expIn))
        eq("输出 token 合计", Double(splash.totals.tokensOut), Double(expOut))
        // decode = Σoutput ÷ Σ(output ÷ 每请求速率)
        eq("平均 decode（按 token 加权）", splash.totals.decodeTokS ?? 0,
           Double(expOut) / done.reduce(0.0) { $0 + Double($1.output) / $1.rate }, tol: 0.2)
        // prefill 只算「新读进来」的 token：Σ(input − cached − deduplicated) ÷ ΣTTFT
        eq("平均 prefill（剔除缓存命中）", splash.totals.prefillTokS ?? 0,
           Double(expFresh) / expTtft, tol: 0.5)

        print("== Strata /metrics（JSON）解析 ==")
        let json: [String: Any] = [
            "since": Date().timeIntervalSince1970 - 600,
            "totals": ["requests": 3, "prompt_tokens": 3000, "output_tokens": 600,
                       "prompt_ms": 1500, "decode_ms": 6000],
            "requests": [
                ["prompt_tokens": 1000, "prompt_read": 1000, "prompt_ms": 500,
                 "output_tokens": 200, "decode_ms": 2000],
                ["prompt_tokens": 1000, "prompt_read": 100, "prompt_ms": 100,
                 "output_tokens": 200, "decode_ms": 2000],
                ["prompt_tokens": 1000, "prompt_read": 900, "prompt_ms": 900,
                 "output_tokens": 200, "decode_ms": 2000],
            ],
        ]
        if let m = JSONMetrics.parse(json) {
            // prefill 样本门槛（PrefillSample）：read=100 那条不够 128，不进 prefill 平均
            eq("prefill 用 prompt_read ÷ prompt_ms（样本门槛内）", m.prefillTokS ?? 0, 1900.0 / 1.4, tol: 0.5)
            eq("decode 用 output ÷ decode_ms", m.decodeTokS ?? 0, 600.0 / 6.0, tol: 0.5)
            eq("请求数", Double(m.requests), 3)
            eq("输入 token", Double(m.tokensIn), 3000)
            eq("输出 token", Double(m.tokensOut), 600)
            // 窗口口径（DESIGN.md §3.35）：这份合成数据没有 time ⇒ 回落到最近 3 次
            eq("回落标签＝最近 3 次", m.windowLabel == "最近 3 次" ? 1 : 0, 1)
            eq("回落窗口 prefill", m.windowPrefillTokS ?? 0, 1900.0 / 1.4, tol: 0.5)
            eq("回落窗口 decode", m.windowDecodeTokS ?? 0, 600.0 / 6.0, tol: 0.5)
            eq("回落窗口计数", Double(m.windowRequests), 3)
            check("运行时间来自 since", (m.uptime ?? 0) > 590 && (m.uptime ?? 0) < 610,
                  String(format: "%.0f s", m.uptime ?? 0))
        } else {
            check("JSON 指标能解析", false)
        }

        print("== 速度窗口：近 5 分钟 vs 窗口外 ==")
        let nowTs = Date().timeIntervalSince1970
        let windowed: [String: Any] = [
            "since": nowTs - 3600,
            "totals": ["requests": 4, "prompt_tokens": 0, "output_tokens": 0, "prompt_ms": 0, "decode_ms": 0],
            "requests": [
                // 窗口内两条：新读 1000 token / 500 ms ⇒ 2000 tok/s；输出 200 / 2000 ms
                ["time": nowTs - 30, "prompt_tokens": 1000, "prompt_read": 1000, "prompt_ms": 500,
                 "output_tokens": 200, "decode_ms": 2000],
                ["time": nowTs - 60, "prompt_tokens": 1000, "prompt_read": 500, "prompt_ms": 500,
                 "output_tokens": 200, "decode_ms": 2000],
                // 窗口外两条（把累计值拖低）：旧的慢请求（新读 200 / 400 ms ⇒ 500 tok/s）
                ["time": nowTs - 3000, "prompt_tokens": 200, "prompt_read": 200, "prompt_ms": 400,
                 "output_tokens": 10, "decode_ms": 2000],
                ["time": nowTs - 4000, "prompt_tokens": 200, "prompt_read": 200, "prompt_ms": 400,
                 "output_tokens": 10, "decode_ms": 2000],
            ],
        ]
        if let m = JSONMetrics.parse(windowed) {
            eq("标签＝近 5 分钟", m.windowLabel == "近 5 分钟" ? 1 : 0, 1)
            eq("窗口只算窗口内两条（1500/1000ms）", m.windowPrefillTokS ?? 0, 1500.0, tol: 1.0)
            eq("窗口 decode 只算窗口内", m.windowDecodeTokS ?? 0, 400.0 / 4.0, tol: 0.1)
            eq("窗口请求数", Double(m.windowRequests), 2)
            check("累计值被窗口外的旧请求拖低（≠窗口值）", (m.prefillTokS ?? 0) < (m.windowPrefillTokS ?? 0),
                  String(format: "累计 %.0f < 窗口 %.0f", m.prefillTokS ?? 0, m.windowPrefillTokS ?? 0))
        } else {
            check("窗口口径能解析", false)
        }
        check("不是 Strata 形状的 JSON 不认", JSONMetrics.parse(["foo": 1]) == nil)

        // 2026-11-29 用户报「居然会出现 11 tok/s」：现场是缓存续写把 prefill 均值拖到个位数。
        // 真实记录：一条读了 3,486 个新 token（1,416.6 ms），另几条只读 5 个 token、prompt 阶段
        // 却花 69–1,293 ms（那几乎全是缓存恢复/准入开销）。旧算法 (3486+10)/(1.4166+1.2474+0.0687)
        // = 1,279 tok/s；混进更多缓存续写就掉到十几。
        print("== prefill 样本门槛：缓存续写不拖低读数（2026-11-29 用户报 11 tok/s）==")
        let cachedMix: [String: Any] = [
            "since": nowTs - 3600,
            "totals": ["requests": 3, "prompt_tokens": 0, "output_tokens": 0, "prompt_ms": 0, "decode_ms": 0],
            "requests": [
                ["time": nowTs - 30, "prompt_tokens": 3486, "prompt_read": 3486, "prompt_ms": 1416.6,
                 "output_tokens": 4625, "decode_ms": 43872.4],
                ["time": nowTs - 100, "prompt_tokens": 336, "prompt_read": 5, "prompt_ms": 1247.4,
                 "output_tokens": 1718, "decode_ms": 13663.9],
                ["time": nowTs - 120, "prompt_tokens": 335, "prompt_read": 5, "prompt_ms": 68.7,
                 "output_tokens": 2373, "decode_ms": 16715.3],
            ],
        ]
        if let m = JSONMetrics.parse(cachedMix) {
            eq("只认真读了新输入的那条（3486/1.4166s）", m.windowPrefillTokS ?? 0, 3486.0 / 1.4166, tol: 1.0)
            check("缓存续写不进 prefill", (m.windowPrefillTokS ?? 0) > 2000,
                  String(format: "%.0f tok/s（旧算法 %.0f）", m.windowPrefillTokS ?? 0, 3496.0 / 2.7327))
            eq("decode 仍算窗口内全部三条", m.windowDecodeTokS ?? 0, 8716.0 / 74.2516, tol: 0.5)
            eq("请求数仍算全部三条", Double(m.windowRequests), 3)
            eq("输入 token 仍是窗口内全部新读", Double(m.windowTokensIn), 3496)
            eqS("prefill 来源＝近 5 分钟", m.prefillLabel, "近 5 分钟")
        } else {
            check("缓存续写样本能解析", false)
        }

        // 窗口里全是缓存续写（长时间只续写同一个会话）：prefill 单独回落到最近一条合格样本，
        // 请求数 / decode 仍按窗口。这是「prefill —」与「拿 5 token 除以 1.2 秒」之间的折中。
        let cacheOnly: [String: Any] = [
            "since": nowTs - 3600,
            "totals": ["requests": 3, "prompt_tokens": 0, "output_tokens": 0, "prompt_ms": 0, "decode_ms": 0],
            "requests": [
                ["time": nowTs - 900, "prompt_tokens": 816, "prompt_read": 816, "prompt_ms": 2848.5,
                 "output_tokens": 1662, "decode_ms": 11560.0],
                ["time": nowTs - 60, "prompt_tokens": 336, "prompt_read": 5, "prompt_ms": 1247.4,
                 "output_tokens": 1718, "decode_ms": 13663.9],
                ["time": nowTs - 90, "prompt_tokens": 338, "prompt_read": 5, "prompt_ms": 1293.3,
                 "output_tokens": 3000, "decode_ms": 23001.4],
            ],
        ]
        if let m = JSONMetrics.parse(cacheOnly) {
            eq("窗口无合格样本 ⇒ prefill 回落最近一条 (816/2.8485s)", m.windowPrefillTokS ?? 0, 816.0 / 2.8485, tol: 0.5)
            eqS("回落来源如实写", m.prefillLabel, "最近 1 次有新增输入")
            eq("窗口请求数只数窗口内两条", Double(m.windowRequests), 2)
            eq("窗口 decode 只算窗口内", m.windowDecodeTokS ?? 0, 4718.0 / 36.6653, tol: 0.5)
        } else {
            check("纯缓存续写样本能解析", false)
        }

        // 一条合格样本都没有：prefill 不编数字，decode 照常。
        let cacheOnlyNoFallback: [String: Any] = [
            "since": nowTs - 3600,
            "totals": ["requests": 1, "prompt_tokens": 0, "output_tokens": 0, "prompt_ms": 0, "decode_ms": 0],
            "requests": [
                ["time": nowTs - 60, "prompt_tokens": 336, "prompt_read": 5, "prompt_ms": 1247.4,
                 "output_tokens": 1718, "decode_ms": 13663.9],
            ],
        ]
        if let m = JSONMetrics.parse(cacheOnlyNoFallback) {
            check("没有合格样本 ⇒ prefill 为 —（不拿 5 token 算速度）", m.windowPrefillTokS == nil,
                  String(format: "%.1f", m.windowPrefillTokS ?? -1))
            check("decode 不受影响", (m.windowDecodeTokS ?? 0) > 100, String(format: "%.1f", m.windowDecodeTokS ?? 0))
            check("prefill 来源留空", m.prefillLabel.isEmpty, m.prefillLabel)
        } else {
            check("单条缓存续写能解析", false)
        }

        // 瞬时解码速度（DESIGN §3.35 · 2026-12-07 补段 · 卡 t_0e03a680）：
        // live.decode_tok_s = 最近 3 秒实际生成的 token/秒（引擎逐 token 计数）。
        // 0.0 也如实进字段（界面据此只显示窗口值）；字段缺失 ⇒ nil（旧引擎 / hook 降级）。
        print("== 瞬时解码速度：live.decode_tok_s ==")
        let liveJSON: [String: Any] = [
            "since": nowTs - 600,
            "totals": ["requests": 1, "prompt_tokens": 100, "output_tokens": 50],
            "requests": [
                ["time": nowTs - 10, "prompt_read": 100, "prompt_ms": 200,
                 "output_tokens": 50, "decode_ms": 1000],
            ],
            "live": ["prefill_tok_s_mean": 500.0, "decode_tok_s": 118.3],
        ]
        if let m = JSONMetrics.parse(liveJSON) {
            eq("瞬时 decode = live.decode_tok_s", m.liveDecodeTokS ?? -1, 118.3, tol: 1e-6)
            eq("窗口 decode 仍按 requests[]（不被瞬时值污染）", m.windowDecodeTokS ?? 0, 50.0, tol: 0.01)
        } else {
            check("带 live 块的 JSON 能解析", false)
        }
        let liveZeroJSON: [String: Any] = [
            "since": nowTs - 600,
            "totals": ["requests": 1, "prompt_tokens": 100, "output_tokens": 50],
            "requests": [
                ["time": nowTs - 10, "prompt_read": 100, "prompt_ms": 200,
                 "output_tokens": 50, "decode_ms": 1000],
            ],
            "live": ["prefill_tok_s_mean": 500.0, "decode_tok_s": 0.0],
        ]
        if let m = JSONMetrics.parse(liveZeroJSON) {
            eq("瞬时 0 如实进字段（界面只显示窗口值）", m.liveDecodeTokS ?? -1, 0.0, tol: 1e-6)
        } else {
            check("瞬时 0 的 JSON 能解析", false)
        }
        check("没有 live 块 ⇒ 瞬时为 nil（不编数）", JSONMetrics.parse(json)?.liveDecodeTokS == nil)

        // 速度=瞬时 / 计数=累计（DESIGN §3.35 · 2026-12-18 用户令）：
        // 用户报「输入输出一直偏小、好像不是累计」——之前显示的是 5 分钟窗口里那几个小数字；
        // 口径改成：prefill / decode 显示瞬时（prefill = 最近一次有新增输入的请求；
        // decode = 最近 3 秒引擎计数，空闲回落最近一次请求）；请求 / 输入 / 输出显示自本次加载累计。
        print("== 瞬时速度 + 累计计数（2026-12-18 用户令）==")
        let recentJSON: [String: Any] = [
            "since": nowTs - 3600,
            "totals": ["requests": 42, "prompt_tokens": 99_999, "output_tokens": 8_888],
            "requests": [
                // 窗口外：新读 2000 / 1000ms ⇒ 2000 tok/s；输出 100 / 1000ms
                ["time": nowTs - 400, "prompt_read": 2000, "prompt_ms": 1000,
                 "output_tokens": 100, "decode_ms": 1000],
                // 窗口内：500 / 500ms ⇒ 1000 tok/s；输出 100 / 1000ms ⇒ 100 tok/s
                ["time": nowTs - 100, "prompt_read": 500, "prompt_ms": 500,
                 "output_tokens": 100, "decode_ms": 1000],
                // 窗口内、最近一条有新增输入：1000 / 500ms ⇒ 2000 tok/s；输出 300 / 1500ms ⇒ 200
                ["time": nowTs - 10, "prompt_read": 1000, "prompt_ms": 500,
                 "output_tokens": 300, "decode_ms": 1500],
                // 时间上最后一条是缓存续写（只读 5 token）⇒ prefill 的「最近一次」必须跳过它；
                // 它自己的 decode 50 / 500ms = 100 tok/s 是最近一次解码速度。
                ["time": nowTs - 5, "prompt_read": 5, "prompt_ms": 1200,
                 "output_tokens": 50, "decode_ms": 500],
            ],
            "live": ["prefill_tok_s_mean": 0.0, "decode_tok_s": 0.0],
        ]
        if let m = JSONMetrics.parse(recentJSON) {
            eq("瞬时 prefill = 最近一条合格样本（跳过末尾的缓存续写）", m.recentPrefillTokS ?? -1,
               2000.0, tol: 0.5)
            eq("最近一次 decode = 50 / 0.5s", m.recentDecodeTokS ?? -1, 100.0, tol: 0.5)
            // 主读数（瞬时）优先于窗口：窗口 prefill = (500+1000)/1000ms = 1500，decode = 450/3s = 150
            eq("窗口 prefill 仍是 1500（只作 tooltip 参考）", m.windowPrefillTokS ?? -1, 1500.0, tol: 0.5)
            eq("窗口 decode 仍是 150（只作 tooltip 参考）", m.windowDecodeTokS ?? -1, 150.0, tol: 0.5)
            eq("行上 prefill 取瞬时 2000，不是窗口 1500", m.displayPrefillTokS ?? -1, 2000.0, tol: 0.5)
            eq("行上 decode：live=0 空闲 ⇒ 回落最近一次 100", m.displayDecodeTokS ?? -1, 100.0, tol: 0.5)
            eq("请求数 = 累计 42（不是窗口 3）", Double(m.requests), 42)
            eq("输入 token = 累计 99999（不是窗口 1505）", Double(m.tokensIn), 99_999)
            eq("输出 token = 累计 8888（不是窗口 450）", Double(m.tokensOut), 8_888)
            eq("窗口计数仍保留（附注）", Double(m.windowRequests), 3)
        } else {
            check("瞬时/累计合成数据能解析", false)
        }
        // live 有生成时 decode 用瞬时（最近 3 秒），prefill 不受影响
        var recentLive = recentJSON
        recentLive["live"] = ["prefill_tok_s_mean": 0.0, "decode_tok_s": 117.5]
        if let m = JSONMetrics.parse(recentLive) {
            eq("decode 有生成时用瞬时 117.5", m.displayDecodeTokS ?? -1, 117.5, tol: 1e-6)
            eq("最近一次 decode 不被 live 污染", m.recentDecodeTokS ?? -1, 100.0, tol: 0.5)
        } else {
            check("带 live 的合成数据能解析", false)
        }

        // 服务类配方（ComfyUI）运行时行的模型名（DESIGN §3.36 · 2026-12-18 用户令）：
        // 行首只显示「ComfyUI（生图服务）· ComfyUI」没有模型名 → 用引擎自报的权重名映射登记的策略名。
        print("== 服务类运行时行的模型名（ComfyUI）==")
        var reg = HubRegistry(source: "self-test", entries: [:])
        reg.entries["Acme-Image-26B"] = HubPolicyEntry(id: "Acme-Image-26B", recipe: "comfyui")
        reg.entries["Acme-Video-3"] = HubPolicyEntry(id: "Acme-Video-3", recipe: "comfyui")
        eqS("权重名 → 登记的策略名", displayModelName("acme_image_26b_bf16", recipeID: "comfyui", registry: reg),
            "Acme-Image-26B")
        eqS("同引擎多模型按名字区分",
            displayModelName("acme_video_3_pruned_int8", recipeID: "comfyui", registry: reg),
            "Acme-Video-3")
        eqS("认不出的权重名原样显示（不编名字）",
            displayModelName("some_unknown_weights", recipeID: "comfyui", registry: reg), "some_unknown_weights")
        eqS("别家配方的策略不参与匹配",
            displayModelName("acme_image_26b_bf16", recipeID: "other-engine", registry: reg), "acme_image_26b_bf16")
        if let comfyR = LaunchRecipe.parse(["id": "comfyui", "kind": "service", "port": 8188,
                                            "media": "comfyui", "title": "ComfyUI（生图服务）"]) {
            let withModel = CatalogEntry(id: "recipe:comfyui", title: "ComfyUI（生图服务）", subtitle: "",
                                         category: .service, runtimeName: "acme_image_26b_bf16",
                                         engineName: "ComfyUI", recipe: comfyR)
            eqS("ComfyUI 运行时行显示模型名（不是引擎名）",
                runtimeRowTitle(entry: withModel, registry: reg), "Acme-Image-26B")
            let justStarted = CatalogEntry(id: "recipe:comfyui", title: "ComfyUI（生图服务）", subtitle: "",
                                           category: .service, runtimeName: "ComfyUI",
                                           engineName: "ComfyUI", recipe: comfyR)
            eqS("刚启动还没模型名 ⇒ 照旧显示条目名（不编）",
                runtimeRowTitle(entry: justStarted, registry: reg), "ComfyUI（生图服务）")
        } else {
            check("comfyui 服务配方能解析", false)
        }

        print("== 目录归组与对账 ==")
        // 真实形态：主权重在 `<模型目录>/transformer`，部件在同级 vae / text_encoder 下
        var mainID = ModelIdentity()
        mainID.family = "Qwen-Image-2.1"
        mainID.quant = "8bit"
        mainID.role = .main
        mainID.bytes = 16 * 1_073_741_824
        mainID.files = 3
        var partID = ModelIdentity()
        partID.family = "Qwen-Image-2.1"
        partID.role = .vae
        partID.bytes = 3 * 1_073_741_824
        partID.files = 1
        let units = [
            DiskUnit(path: "~/models/Qwen-Image-2.1/transformer", realPath: "/m/Qwen-Image-2.1/transformer",
                     source: "自定义目录", identity: mainID),
            DiskUnit(path: "~/models/Qwen-Image-2.1/vae", realPath: "/m/Qwen-Image-2.1/vae",
                     source: "自定义目录", identity: partID),
        ]
        let entries = ModelCatalog.build(units: units, runtime: ModelSnapshot(),
                                         config: LauncherConfig(), observed: ObservedMemory(),
                                         roots: ["/m"])
        check("同一目录下的草稿头并进主模型一行", entries.count == 1,
              "得到 \(entries.count) 行")
        if let e = entries.first {
            eq("盘占用按主 + 部件合计", e.diskGB, 19.0, tol: 0.05)
            check("分类为生图", e.category == .image, e.category.rawValue)
            check("没有配方就不可拉起", !e.canLaunch && e.blockedReason != nil, e.blockedReason ?? "")
        }

        print("== 内存口径（GPU 显存重复计数）==")
        let normal = MemoryMath.usedGB(internalGB: 20, wiredGB: 6, compressedGB: 2, totalGB: 96)
        eq("常规机器：应用 + 联动 + 压缩", normal.used, 28)
        check("常规机器不走去重", !normal.deduped)
        let gpu = MemoryMath.usedGB(internalGB: 61.5, wiredGB: 69.7, compressedGB: 7.7, totalGB: 96)
        eq("应用/联动超物理内存时去重（取较大者 + 压缩）", gpu.used, 77.4)
        check("去重标记置位", gpu.deduped)
        let capped = MemoryMath.usedGB(internalGB: 200, wiredGB: 200, compressedGB: 50, totalGB: 96)
        eq("永远不会超过物理内存", capped.used, 96)

        print("== 按钮可用性（拉起 / 卸载）==")
        var studio = ModelIdentity()
        studio.family = "Some-Chat-27B"
        studio.role = .main
        studio.bytes = 16 * 1_073_741_824
        studio.files = 3
        let soloUnits = [DiskUnit(path: "~/models/Some-Chat-27B", realPath: "/m/Some-Chat-27B",
                                  source: "用户模型目录", identity: studio)]
        var cfg = LauncherConfig()
        if let rec = LaunchRecipe.parse([
            "id": "solo", "title": "Some-Chat-27B", "path": "/m/Some-Chat-27B",
            "port": 12345, "start": "/bin/echo start", "stop": "/bin/echo stop",
        ]) { cfg.recipes = [rec] }
        let idleEntries = ModelCatalog.build(units: soloUnits, runtime: ModelSnapshot(),
                                             config: cfg, observed: ObservedMemory(), roots: ["/m"])
        check("未运行：可拉起", idleEntries.first?.canLaunch == true)
        check("未运行：**不能**卸载（有 stop 配方也不行）", idleEntries.first?.canStop == false,
              "canStop=\(idleEntries.first?.canStop ?? false)")
        var snap = ModelSnapshot()
        snap.rows = [ModelRow(name: "Some-Chat-27B", memGB: 20, state: .running, note: "",
                              port: 12345, engine: "MyEngine")]
        let liveEntries = ModelCatalog.build(units: soloUnits, runtime: snap,
                                             config: cfg, observed: ObservedMemory(), roots: ["/m"])
        check("运行中：可卸载", liveEntries.first?.canStop == true)
        check("运行中：不能重复拉起", liveEntries.first?.canLaunch == false)

        print("== 媒体指标（生图 / 视频：轮次 · 每轮耗时 · 当前这轮）==")
        let comfyR = LaunchRecipe.parse(["id": "c", "port": 12346, "media": "comfyui",
                                         "category": "service", "path": "/m/comfy"])
        check("comfyui 配方 → 图片媒体", comfyR?.mediaKind == .image)
        check("没声明 media 的配方不走媒体口径", recipe.mediaKind == nil, recipe.media ?? "nil")
        let vidR = LaunchRecipe.parse(["id": "v", "port": 12347, "media": "mlxserve",
                                       "category": "video", "modelPatterns": ["Some-Video-Model"]])
        check("mlxserve + video 配方 → 视频媒体", vidR?.mediaKind == .video)
        check("只有端口的配方按端口认领运行行（服务卡片不会再出两张）",
              comfyR?.matches(name: "ComfyUI", path: nil, engine: "ComfyUI", port: 12346) == true)
        check("端口不同不认领", comfyR?.matches(name: "ComfyUI", path: nil, engine: nil, port: 12346 + 1) == false)

        // ComfyUI /history：毫秒时间戳 → 轮次与每轮耗时
        let history: [String: Any] = [
            "a": ["status": ["messages": [["execution_start", ["timestamp": 1_790_000_000_000.0]],
                                          ["execution_success", ["timestamp": 1_790_000_044_600.0]]]]],
            "b": ["status": ["messages": [["execution_start", ["timestamp": 1_790_000_100_000.0]],
                                          ["execution_success", ["timestamp": 1_790_000_143_700.0]]]]],
            "c": ["status": ["messages": [["execution_start", ["timestamp": 1_790_000_200_000.0]],
                                          ["execution_error", ["timestamp": 1_790_000_201_000.0]]]]],
        ]
        let h = ComfyMediaProbe.parseHistory(history)
        eq("轮次只算成功出图", Double(h.rounds), 2)
        eq("失败 / 中断单独计", Double(h.failed), 1)
        eq("第 1 轮 44.6 秒", h.durations.first ?? 0, 44.6, tol: 0.05)
        eq("第 2 轮 43.7 秒", h.durations.last ?? 0, 43.7, tol: 0.05)

        // 一轮批量出多张：数 outputs 里的图，temp 预览不算
        let batch: [String: Any] = [
            "a": ["status": ["messages": [["execution_start", ["timestamp": 1_790_000_000_000.0]],
                                          ["execution_success", ["timestamp": 1_790_000_040_000.0]]]],
                  "outputs": ["9": ["images": [["filename": "a.png", "type": "output"],
                                               ["filename": "b.png", "type": "output"],
                                               ["filename": "c.png", "type": "temp"]]]]],
        ]
        let bh = ComfyMediaProbe.parseHistory(batch)
        eq("一轮批量出 2 张（temp 预览不算）", Double(bh.images), 2)
        eqS("一轮多张时的文案", mediaSummaryLine(MediaMetric(kind: .image, rounds: 1, products: 2,
                                                        durations: [40])).first ?? "",
            "已出 1 轮 · 2 张")

        // mlx-serve 日志：一轮的开始 / 步进度 / 出片
        let mp = MlxServeMediaProbe(kind: .video, logPath: "/tmp/不存在的日志", port: 18080)
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        mp.feedForTest("[minimax-h3] 576x384 124 frames (37 latent, 207 audio), 20 steps", now: t0)
        mp.feedForTest("[minimax-h3] step 12/20 sigma 0.9076 (2781 ms)", now: t0.addingTimeInterval(40))
        let mid = mp.snapshotForTest(at: t0.addingTimeInterval(40))
        eq("当前这轮已用 40 秒", mid.currentElapsedS ?? -1, 40, tol: 0.5)
        eq("步进度", Double(mid.currentStep ?? -1), 12)
        eq("总步数", Double(mid.currentStepTotal ?? -1), 20)
        check("还没出片就不算一轮", mid.rounds == 0)
        mp.feedForTest("[video] -> 124f 584x384 (82280448 rgb bytes)", now: t0.addingTimeInterval(78))
        let finished = mp.snapshotForTest(at: t0.addingTimeInterval(78))
        eq("出片后轮次 +1", Double(finished.rounds), 1)
        eq("这一轮 78 秒", finished.lastS ?? -1, 78, tol: 0.5)
        check("出片后当前没有任务", finished.currentElapsedS == nil)
        eq("帧数", Double(finished.lastFrames ?? 0), 124)
        eqS("分辨率", finished.lastSize ?? "", "584×384")

        // 观测不到起点的那一轮：只计轮次、不进平均（界面据实写「耗时未观测」）
        let old = MlxServeMediaProbe(kind: .video, logPath: "/tmp/不存在的日志", port: 18080)
        old.feedForTest("[minimax-h3] 576x384 124 frames (0 latent, 0 audio), 20 steps",
                        now: t0, adoptAsHistorical: true)
        old.feedForTest("[video] -> 124f 576x384 (0 rgb bytes)", now: t0.addingTimeInterval(78))
        let adopted = old.snapshotForTest(at: t0.addingTimeInterval(78))
        check("历史轮次计入轮次但**不记耗时**", adopted.rounds == 1 && adopted.durations.isEmpty,
              "轮次 \(adopted.rounds) / 耗时 \(adopted.durations.count)")

        // 文案口径
        eqS("9.4 秒 → 一位小数", mediaSeconds(9.4), "9.4 秒")
        eqS("45.6 秒 → 取整", mediaSeconds(45.6), "46 秒")
        eqS("130 秒 → 分秒", mediaSeconds(130), "2 分 10 秒")
        let demoMedia = MediaMetric(kind: .image, rounds: 2, durations: [43.7, 45.9],
                                    currentElapsedS: 12, currentIndex: 3)
        eqS("摘要 = 几张 · 每张多久 · 当前这张",
            mediaSummaryLine(demoMedia).joined(separator: " | "),
            "已出 2 张 | 平均 44.8 秒/张 | 当前第 3 张 12 秒")

        print("== 供应商层（Hub 当集成供应商）==")
        // 合成 registry：不依赖本机真跑着哪个引擎
        let bigThinking: [String: Any] = ["default": "medium",
                                          "map": ["off": NSNull(), "low": "low",
                                                  "medium": "medium", "high": "xhigh"] as [String: Any]]
        let root: [String: Any] = [
            "provider": ["port": 18010, "default_model": "big-a",
                         "swap_on_select": true, "swap_drain_seconds": 3] as [String: Any],
            "models": [
                ["id": "big-a", "aliases": ["a"], "port": 18000, "group": "main",
                 "mutex_with": ["big-b"], "context_window": 262144, "max_tokens": 91750,
                 "input": ["text", "image"], "thinking": bigThinking] as [String: Any],
                ["id": "big-b", "aliases": ["b"], "port": 18080, "group": "main",
                 "mutex_with": ["big-a"]] as [String: Any],
                ["id": "small-vlm", "aliases": ["judge"], "port": 18022,
                 "group": "judge", "exposed": false] as [String: Any],
                ["id": "asr.x", "aliases": ["asr"], "port": 18791,
                 "group": "audio", "input": ["audio"]] as [String: Any],
            ] as [[String: Any]],
        ]
        let cat = ProviderCatalog.parse(root: root)
        check("车道：互斥模型 → main", cat.model(id: "big-a")?.lane == .main)
        check("车道：无互斥且非 main 组 → aux", cat.model(id: "small-vlm")?.lane == .aux)
        eqS("选单只含 main 车道（aux 不进选单）",
            cat.selectable.map { $0.id }.sorted().joined(separator: ","), "big-a,big-b")
        eqS("默认模型取自 provider.default_model", cat.defaultModel?.id ?? "-", "big-a")
        eqS("别名解析（大小写无关）", cat.resolve("A")?.model.id ?? "-", "big-a")
        eqS("名字后缀思考档", cat.resolve("big-a-high")?.thinkFromName ?? "-", "high")
        check("未知名字不硬塞给某个模型", cat.resolve("Qwen-Online-9000") == nil)

        let thinkOff = ProviderCatalog.thinkPlan(model: cat.model(id: "big-a")!,
                                                 nameLevel: nil, payload: ["reasoning_effort": "off"])
        check("off 档 → 关思考且不带档位", thinkOff != nil && thinkOff!.enable == false && thinkOff!.effort == nil)
        let thinkHigh = ProviderCatalog.thinkPlan(model: cat.model(id: "big-a")!,
                                                  nameLevel: nil,
                                                  payload: ["reasoning": ["effort": "high"]])
        eqS("high 档 → 模板 xhigh", thinkHigh?.effort ?? "-", "xhigh")
        let thinkPinned = ProviderCatalog.thinkPlan(model: cat.model(id: "big-a")!, nameLevel: "low",
                                                    payload: ["chat_template_kwargs": ["enable_thinking": true]])
        check("客户端自带 enable_thinking 时不覆盖（DSH 档位优先）", thinkPinned == nil)

        let modelsPayload = cat.modelsPayload { $0.id == "big-a" }
        let rows = (modelsPayload["data"] as? [[String: Any]]) ?? []
        eqS("缺省菜单口径：/v1/models 只含 selectable 子集（aux 不涌进选单）",
            rows.map { ($0["id"] as? String) ?? "" }.sorted().joined(separator: ","), "big-a,big-b")
        let rowA = rows.first { ($0["id"] as? String) == "big-a" }
        let xA = rowA?["x_dockolate"] as? [String: Any]
        check("main 模型标 selectable + 运行态", (xA?["selectable"] as? Bool) == true
              && (xA?["running"] as? Bool) == true && (xA?["lane"] as? String) == "main")

        let fullPayload = cat.modelsPayload(scope: "exposed") { $0.id == "big-a" }
        let fullRows = (fullPayload["data"] as? [[String: Any]]) ?? []
        eqS("scope=exposed：旧全量（aux 可发现，exposed=false 仍不进）",
            fullRows.count == 3 ? "3" : "\(fullRows.count)", "3")
        let rowAsr = fullRows.first { ($0["id"] as? String) == "asr.x" }
        let xAsr = rowAsr?["x_dockolate"] as? [String: Any]
        check("aux 模型可发现但不可选（隐式后台调用）",
              (xAsr?["selectable"] as? Bool) == false && (xAsr?["lane"] as? String) == "aux")

        var rootScope = root
        var provScope = (rootScope["provider"] as? [String: Any]) ?? [:]
        provScope["catalog_scope"] = "exposed"
        rootScope["provider"] = provScope
        let catScope = ProviderCatalog.parse(root: rootScope)
        eqS("provider.catalog_scope 被解析（exposed）", catScope.config.catalogScope, "exposed")
        eqS("catalog_scope 缺省 selectable", cat.config.catalogScope, "selectable")

        // 密钥注入：三源优先级（engines.json apiKeys > DOCKOLATE_KEY_<port> > DOCKOLATE_KEY）
        check("没登记 key → 空头（客户端头透传）",
              engineAuthHeaders(port: 7, apiKeys: [:], env: [:]).isEmpty)
        eqS("apiKeys 压过 env",
            engineAuthHeaders(port: 9, apiKeys: [9: "k-file"],
                              env: ["DOCKOLATE_KEY_9": "k-port", "DOCKOLATE_KEY": "k-global"])["Authorization"] ?? "-",
            "Bearer k-file")
        eqS("env 端口级次之",
            engineAuthHeaders(port: 9, apiKeys: [:],
                              env: ["DOCKOLATE_KEY_9": "k-port", "DOCKOLATE_KEY": "k-global"])["Authorization"] ?? "-",
            "Bearer k-port")
        eqS("env 全局兜底",
            engineAuthHeaders(port: 8, apiKeys: [:], env: ["DOCKOLATE_KEY": "k-global"])["Authorization"] ?? "-",
            "Bearer k-global")

        // 一步登记：model.add 连带写对外条目（纯函数断言）
        let existingModels: [[String: Any]] = [
            ["id": "big-a", "group": "main", "exposed": true],
            ["id": "big-b", "group": "main", "exposed": true],
            ["id": "asr.x", "group": "audio", "exposed": true],
        ]
        let recipeChat: [String: Any] = ["id": "omlx-new-35b", "engine": "oMLX", "port": 8001, "category": "chat"]
        let d1 = AdminAPI.deriveModelEntry(recipe: recipeChat, existingModels: existingModels)
        check("chat recipe → main 组条目（exposed / 不驻留 / 引擎名小写）",
              (d1.entry["group"] as? String) == "main" && (d1.entry["exposed"] as? Bool) == true
              && (d1.entry["resident"] as? Bool) == false && (d1.entry["engine"] as? String) == "omlx")
        eqS("main 条目指向既有 main 的互斥（双向写入由调用方做）",
            d1.mutexWith.sorted().joined(separator: ","), "big-a,big-b")
        check("缺 upstream_model / context_window 出警告",
              d1.warnings.contains { $0.contains("upstream_model") } && d1.warnings.contains { $0.contains("context_window") })
        let d2 = AdminAPI.deriveModelEntry(recipe: ["id": "img-x", "engine": "ComfyUI", "port": 8188, "category": "image"],
                                           existingModels: existingModels)
        check("非 chat recipe → group=category、无互斥",
              (d2.entry["group"] as? String) == "image" && d2.mutexWith.isEmpty)
        let d3 = AdminAPI.deriveModelEntry(recipe: recipeChat, existingModels: existingModels,
                                           override: ["id": "Acme-35B", "upstream_model": "X-35B", "context_window": 1048576])
        eqS("entry override 改对外 id", (d3.entry["id"] as? String) ?? "-", "Acme-35B")
        check("override 补齐两字段后不再警告",
              !d3.warnings.contains { $0.contains("upstream_model") } && !d3.warnings.contains { $0.contains("context_window") })

        // DSH 生成块：渲染 + 拼接（cordis.patch.yml providers.local.models）
        let names = ["big-a": "手写显示名"]
        let yamlA = dshModelsYaml(models: [cat.model(id: "big-a")!], existingNames: names)
        check("条目 dash 在 10 空格 + id", yamlA.contains("          - id: big-a"))
        check("手写显示名保留", yamlA.contains("            name: 手写显示名"))
        var mNew = ProviderModel(id: "new-x")
        mNew.title = "Title"
        mNew.input = ["text", "image"]
        mNew.contextWindow = 123
        mNew.maxTokens = 45
        mNew.thinkingMap = ["off": nil, "low": "low", "medium": "medium", "high": "xhigh"]
        let yamlN = dshModelsYaml(models: [mNew])
        check("新 id 无手写名 ⇒ 回落 title", yamlN.contains("            name: Title"))
        check("contextWindow / maxTokens 渲染", yamlN.contains("            contextWindow: 123") && yamlN.contains("            maxTokens: 45"))
        check("input 两模态都渲染", yamlN.contains("              - text") && yamlN.contains("              - image"))
        check("reasoningEfforts: off → null", yamlN.contains("              off: null"))
        check("reasoningEfforts: high → xhigh（map 驱动）", yamlN.contains("              high: xhigh"))
        check("compat 模板渲染", yamlN.contains("                  $var: thinking.effort"))

        let fixture = [
            "- id: ui-settings-general",
            "  name: \"general\"",
            "- id: llm-pi-ai",
            "  name: \"pi-ai\"",
            "  config:",
            "    providers:",
            "      local:",
            "        displayName: L",
            "        retryPolicy:",
            "          mode: normal",
            "        models:",
            "          - id: old-hand",
            "            name: 旧手写名",
            "      qwen38-local:",
            "        displayName: Q",
            "        models:",
            "          - id: compat-one",
            "          - id: old-hand",
            "            name: 兼容源同名",
        ]
        let exNames = dshExistingNames(fileLines: fixture, entry: "llm-pi-ai", provider: "local")
        check("手写名提取只扫目标块（兼容源同名 id 不串）", exNames["old-hand"] == "旧手写名")
        let (spliced, changed1, _) = dshSpliceModels(lines: fixture, entry: "llm-pi-ai", provider: "local", block: yamlN)
        check("首次拼接 = changed", changed1)
        check("旧手写块整体被换掉", !spliced.contains(where: { $0.contains("旧手写名") })
              && spliced.contains(where: { $0.contains("兼容源同名") }))
        check("新块进入 + 标记在场", spliced.contains(where: { $0.contains("- id: new-x") })
              && spliced.contains(where: { $0.contains("DOCKOLATE:BEGIN") }) && spliced.contains(where: { $0.contains("DOCKOLATE:END") }))
        check("兄弟 provider（兼容源）不受影响", spliced.contains("          - id: compat-one") && spliced.contains("      qwen38-local:"))
        check("provider 块其它字段不动（displayName/retryPolicy）", spliced.contains("        displayName: L") && spliced.contains("          mode: normal"))
        let (_, changed2, _) = dshSpliceModels(lines: spliced, entry: "llm-pi-ai", provider: "local", block: yamlN)
        check("二次拼接同内容 = 幂等（changed=false）", !changed2)
        var mOther = ProviderModel(id: "other-y")
        let (spliced3, changed3, _) = dshSpliceModels(lines: spliced, entry: "llm-pi-ai", provider: "local", block: dshModelsYaml(models: [mOther]))
        check("内容变 ⇒ 标记内替换", changed3 && spliced3.contains(where: { $0.contains("- id: other-y") })
              && !spliced3.contains(where: { $0.contains("- id: new-x") }))
        check("找不到条目 ⇒ note 不崩", dshSpliceModels(lines: fixture, entry: "nope", provider: "local", block: yamlN).2.contains("找不到条目"))

        let runningA = [ProviderRunningModel(id: "big-a", port: 18000)]
        let swapPlan = cat.swapPlan(target: cat.model(id: "big-b")!, running: runningA)
        eqS("互换：在跑的互斥模型成为 blocker",
            swapPlan.blockers.map { $0.id }.joined(separator: ","), "big-a")
        let selfPlan = cat.swapPlan(target: cat.model(id: "big-a")!, running: runningA)
        check("目标已在跑 → targetRunning 且无 blocker", selfPlan.targetRunning && selfPlan.blockers.isEmpty)
        let auxPlan = cat.swapPlan(target: cat.model(id: "small-vlm")!, running: runningA)
        check("aux 目标不会被 main 模型挡住（不清内存）", auxPlan.blockers.isEmpty && !auxPlan.targetRunning)

        let multipart = "----x\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nasr\r\n----x\r\n"
        eqS("multipart 里取 model 字段",
            HubProviderRouter.formField(Data(multipart.utf8), name: "model") ?? "-", "asr")

        print("== 名称归一 ==")
        check("版本点不被当扩展名吃掉", normName("My-Chat-Model-27B-4bit-MTP") == "mychatmodel27b4bitmtp",
              normName("My-Chat-Model-27B-4bit-MTP"))
        check("权重扩展名剥掉", normName("model-Q4_K_M.gguf") == "modelq4km")

        print("")
        print(fail == 0 ? "全部通过：\(pass) 条" : "失败 \(fail) 条 / 共 \(pass + fail) 条")
        return fail == 0 ? 0 : 1
    }
}
