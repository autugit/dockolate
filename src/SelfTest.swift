// ============================================================
// 管理器逻辑自检（--self-test-manager）
// ============================================================
//
// 这些是「不靠界面也能验」的判据：分类、内存估算、三色可行性、工作组求和、
// 配方匹配、两种日志/指标解析。跑法：`bash tests/verify_manager.sh`
// 断言用合成数据，不依赖本机真的跑着哪个引擎。

import Cocoa
import Network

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

        // G380：名字模式分隔符等价（- / _ / 空格）——只动 MatchSpec 的 name 栏，
        // path / engine 栏语义不变。夹具用合成 override，不依赖本机 registry。
        check("G380：下划线模式命中连字符名（*h3_image* ↔ MiniMax-H3-Image）",
              MatchSpec(name: ["*h3_image*"]).matches(
                  name: "MiniMax-H3-Image", path: "", engineFamily: nil, role: .main, port: nil))
        check("G380：下划线模式命中连字符名（*minimax_h3* ↔ 同名）",
              MatchSpec(name: ["*minimax_h3*"]).matches(
                  name: "MiniMax-H3-Image", path: "", engineFamily: nil, role: .main, port: nil))
        check("G380：分隔符等价不等于全匹配（*minimax_x* 仍不命中）",
              !MatchSpec(name: ["*minimax_x*"]).matches(
                  name: "MiniMax-H3-Image", path: "", engineFamily: nil, role: .main, port: nil))
        check("G380：path 栏语义不变（*/comfy_ui/* 不命中 /ComfyUI/ 路径）",
              !MatchSpec(path: ["*/comfy_ui/*"]).matches(
                  name: "ComfyUI", path: "/x/ComfyUI/models", engineFamily: nil, role: .main, port: nil))
        let h3Data = ClassifyData(engineFamilies: [:], rules: [],
                                  overrides: [ModelOverride(match: MatchSpec(name: ["*h3_image*", "*minimax_h3*"]),
                                                            category: .image)],
                                  useBuiltin: true)
        eqS("G380：MiniMax-H3-Image 走 overrides → image（不是内置 video）",
            ModelClassifier.classify(name: "MiniMax-H3-Image", path: "", role: .main,
                                     categoryHint: nil, data: h3Data).rawValue, "image")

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
                 "title": "Big A 标题", "display_name": "Big A 显示名",
                 "mutex_with": ["big-b"], "context_window": 262144, "max_tokens": 91750,
                 "input": ["text", "image"], "thinking": bigThinking] as [String: Any],
                ["id": "big-b", "aliases": ["b"], "port": 18080, "group": "main",
                 "title": "Big B 标题",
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
        // G335：modelsPayload 保留既有字段（id / 容量 / 模态 / 思考 / local / x_dockolate），并补顶层 name/display_name
        eqS("id 保留", (rowA?["id"] as? String) ?? "-", "big-a")
        eqS("context_length 保留", "\((rowA?["context_length"] as? NSNumber)?.intValue ?? -1)", "262144")
        eqS("max_tokens 保留", "\((rowA?["max_tokens"] as? NSNumber)?.intValue ?? -1)", "91750")
        eqS("input_modalities 保留", ((rowA?["input_modalities"] as? [String]) ?? []).joined(separator: ","), "text,image")
        let thinkA = rowA?["thinking"] as? [String: Any]
        check("thinking 保留（supported + default）",
              (thinkA?["supported"] as? Bool) == true && (thinkA?["default"] as? String) == "medium")
        let localA = rowA?["local"] as? [String: Any]
        check("local 保留（resident=running + summary 原口径）",
              (localA?["resident"] as? Bool) == true && (localA?["summary"] as? String) == "Big A 标题")
        eqS("顶层 name = displayLabel（display_name 优先）", (rowA?["name"] as? String) ?? "∅", "Big A 显示名")
        eqS("顶层 display_name = displayLabel", (rowA?["display_name"] as? String) ?? "∅", "Big A 显示名")
        check("name == display_name（rowA）",
              (rowA?["name"] as? String) != nil
              && (rowA?["name"] as? String) == (rowA?["display_name"] as? String))
        let rowB = rows.first { ($0["id"] as? String) == "big-b" }
        eqS("只有 title ⇒ name 回落 title", (rowB?["name"] as? String) ?? "∅", "Big B 标题")
        eqS("只有 title ⇒ display_name 回落 title", (rowB?["display_name"] as? String) ?? "∅", "Big B 标题")
        check("每条 data[] 都有非空且相等的 name/display_name",
              rows.allSatisfy { r in
                  let n = (r["name"] as? String) ?? ""
                  let d = (r["display_name"] as? String) ?? ""
                  return !n.isEmpty && n == d
              })
        eqS("displayLabel 口径：displayName 优先于 title/summary",
            ProviderModel(id: "x", title: "T", displayName: "D", summary: "S").displayLabel, "D")
        eqS("displayLabel 口径：title 优先于 summary",
            ProviderModel(id: "x", title: "T", summary: "S").displayLabel, "T")
        eqS("displayLabel 口径：summary 回落",
            ProviderModel(id: "x", summary: "S").displayLabel, "S")
        eqS("displayLabel 口径：空串按无值回落（display_name=\"\" + title=\"\" ⇒ id）",
            ProviderModel(id: "only-id", title: "", displayName: "").displayLabel, "only-id")

        let fullPayload = cat.modelsPayload(scope: "exposed") { $0.id == "big-a" }
        let fullRows = (fullPayload["data"] as? [[String: Any]]) ?? []
        eqS("scope=exposed：旧全量（aux 可发现，exposed=false 仍不进）",
            fullRows.count == 3 ? "3" : "\(fullRows.count)", "3")
        let rowAsr = fullRows.first { ($0["id"] as? String) == "asr.x" }
        let xAsr = rowAsr?["x_dockolate"] as? [String: Any]
        check("aux 模型可发现但不可选（隐式后台调用）",
              (xAsr?["selectable"] as? Bool) == false && (xAsr?["lane"] as? String) == "aux")
        eqS("两者皆无（title/display_name 都 nil）⇒ 回落 id", (rowAsr?["name"] as? String) ?? "∅", "asr.x")
        check("asr.x 的 display_name 与 name 同为 id",
              (rowAsr?["display_name"] as? String) == "asr.x")

        // G335：模型目录双读数纯函数（K / M / 不可整除只给原始整数 / 缺失 —）
        eqS("524288 → 512K（原始整数在内）", tokenCountLabel(524288), "512K（524288）")
        eqS("131072 → 128K（原始整数在内）", tokenCountLabel(131072), "128K（131072）")
        eqS("262144 → 256K（原始整数在内）", tokenCountLabel(262144), "256K（262144）")
        eqS("1048576 → 1M（原始整数在内）", tokenCountLabel(1048576), "1M（1048576）")
        eqS("不能整除 1024 ⇒ 只给原始整数（不硬凑近似）", tokenCountLabel(200000), "200000")
        eqS("缺失 ⇒ —", tokenCountLabel(nil), "—")
        eqS("双读数整行", capacityReading(context: 524288, maxTokens: 131072),
            "上下文 512K（524288） · 最大输出 128K（131072）")
        eqS("双读数缺失按 — 显示", capacityReading(context: nil, maxTokens: nil),
            "上下文 — · 最大输出 —")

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

        print("== G275 别名去重 ==")
        let ew = EngineWatcher()
        let splashPair = ["local/Acme-35B-A3B-Uncensored-MLX-4bit", "Acme-35B-A3B-Uncensored-MLX-4bit"]
        eqS("local/ 别名 + 无前缀名 ⇒ 只留一行",
            ew.dedupeModelAliases(splashPair).joined(separator: " | "),
            "Acme-35B-A3B-Uncensored-MLX-4bit")
        eqS("顺序反过来 ⇒ 仍留无前缀那条",
            ew.dedupeModelAliases(Array(splashPair.reversed())).joined(separator: " | "),
            "Acme-35B-A3B-Uncensored-MLX-4bit")
        eqS("normName 相同（仅分隔符差异）⇒ 一行",
            ew.dedupeModelAliases(["Model-7B-Instruct", "model_7b_instruct"]).joined(separator: " | "),
            "Model-7B-Instruct")
        eqS("两个真不同模型 ⇒ 仍两行",
            String(ew.dedupeModelAliases(["Acme-35B-A3B-Uncensored-MLX-4bit", "Llama-3-8B-Instruct"]).count), "2")
        eqS("都带 local/ 前缀且不同名 ⇒ 两行（留先出现的）",
            String(ew.dedupeModelAliases(["local/Alpha-7B", "local/Beta-7B"]).count), "2")
        check("别名键：local/X 与 X 同键", ew.aliasDedupeKey("local/Acme-X") == ew.aliasDedupeKey("Acme-X"))

        print("== G277 并发聚合速度：Strata live.tok_s / Splash 计数差分 ==")
        // Strata /metrics 的 live.tok_s 是并行请求速度之和（引擎内 _tok_s）；
        // oMLX 包装层用 live.decode_tok_s（逐 token 计数，也是全体合计）。
        let strataLive: [String: Any] = [
            "totals": ["requests": 1, "prompt_tokens": 100, "output_tokens": 50],
            "requests": [],
            "live": ["tok_s": 412.6, "prefill_tok_s_mean": 0.0, "decode_tok_s": NSNull()],
        ]
        if let m = JSONMetrics.parse(strataLive) {
            eq("Strata live.tok_s = 并行请求速度之和 ⇒ liveDecodeTokS", m.liveDecodeTokS ?? -1, 412.6, tol: 1e-6)
            eq("有 live.tok_s 时 decode 主值取它（不是某一路）", m.displayDecodeTokS ?? -1, 412.6, tol: 1e-6)
        } else { check("Strata live.tok_s 能解析", false) }
        let bothLive: [String: Any] = [
            "totals": ["requests": 1, "prompt_tokens": 0, "output_tokens": 0],
            "requests": [],
            "live": ["decode_tok_s": 100.0, "tok_s": 250.0],
        ]
        eq("两个字段都在时 decode_tok_s 优先（包装层口径）",
           JSONMetrics.parse(bothLive)?.liveDecodeTokS ?? -1, 100.0, tol: 1e-6)

        // Splash：/metrics 的 splash_decode_output_tokens_total 是全体合计累计计数；
        // 两次采样差分 ÷ 墙钟 = 这段时间所有并发生成的总速度（多路时是各路之和）。
        let splAgg = SplashLiveSampler()
        let splT0 = Date(timeIntervalSince1970: 1_000_000)
        check("首采样还没有基准 ⇒ nil（不编数）", splAgg.feed(tokens: 10_000, at: splT0) == nil)
        eq("3 秒内 +900 token ⇒ 300 tok/s（多路合计）",
           splAgg.feed(tokens: 10_900, at: splT0.addingTimeInterval(3)) ?? -1, 300.0, tol: 1e-6)
        eq("再过 3 秒只 +150 ⇒ 50 tok/s",
           splAgg.feed(tokens: 11_050, at: splT0.addingTimeInterval(6)) ?? -1, 50.0, tol: 1e-6)
        eq("计数回绕（引擎重启归零）⇒ 0、不出现负速度",
           splAgg.feed(tokens: 20, at: splT0.addingTimeInterval(9)) ?? -1, 0.0, tol: 1e-6)
        check("最近一次非零聚合速度可回落显示", (splAgg.recentRate(now: splT0.addingTimeInterval(20)) ?? 0) == 50.0)
        check("太旧的回落不算（>120s）", splAgg.recentRate(now: splT0.addingTimeInterval(200)) == nil)
        eqS("紧凑时长 3780s ⇒ 1时3分", shortUptime(3_780), "1时3分")
        eqS("紧凑时长 90s ⇒ 1分", shortUptime(90), "1分")

        print("== G277 模型累计统计（跨加载 / 跨重启）==")
        var ls = LifetimeStats()
        ls = LifetimeStats.advanced(ls, uptime: 60, requests: 5, tokensIn: 1_000, tokensOut: 200)
        eq("首次：运行 60s", ls.runningSeconds, 60, tol: 1e-6)
        eq("首次：访问 5 次", Double(ls.requests), 5)
        eq("首次：输入 1000 / 输出 200", Double(ls.tokensIn + ls.tokensOut), 1_200)
        ls = LifetimeStats.advanced(ls, uptime: 180, requests: 9, tokensIn: 2_500, tokensOut: 700)
        eq("同进程继续：运行累到 180s", ls.runningSeconds, 180, tol: 1e-6)
        eq("同进程：访问累到 9 次", Double(ls.requests), 9)
        eq("同进程：输入 2500 / 输出 700", Double(ls.tokensIn + ls.tokensOut), 3_200)
        ls = LifetimeStats.advanced(ls, uptime: 20, requests: 2, tokensIn: 100, tokensOut: 50)
        eq("进程重启（计数归零）：运行累到 200s", ls.runningSeconds, 200, tol: 1e-6)
        eq("进程重启：访问 11 次（不把归零当负增量）", Double(ls.requests), 11)
        eq("进程重启：输入 2600 / 输出 750", Double(ls.tokensIn + ls.tokensOut), 3_350)
        let idle = LifetimeStats.advanced(ls, uptime: nil, requests: nil, tokensIn: nil, tokensOut: nil)
        check("没读数（未运行）⇒ 累计值不变", idle.runningSeconds == ls.runningSeconds && idle.requests == ls.requests
              && idle.tokensIn == ls.tokensIn && idle.tokensOut == ls.tokensOut)
        var migrated = LifetimeStats()
        migrated.requests = 9_000
        migrated.pendingRequestBaseline = true
        migrated = LifetimeStats.advanced(migrated, uptime: 100, requests: 320, tokensIn: 10, tokensOut: 5)
        eq("迁移旧 usageCounts：首次只建请求基准、不重复加", Double(migrated.requests), 9_000)
        migrated = LifetimeStats.advanced(migrated, uptime: 130, requests: 321, tokensIn: 15, tokensOut: 6)
        eq("迁移后新增请求照常累加", Double(migrated.requests), 9_001)
        check("迁移条目的运行时间 / token 照常累计",
              migrated.runningSeconds == 130 && migrated.tokensIn == 15 && migrated.tokensOut == 6)

        print("== G281 运行时当前并发数（>1 才显示）==")
        // Strata live.running = 在途请求数（prefill+decode；live_reqs 长度）；1 路不显示。
        let strataParallel: [String: Any] = [
            "totals": ["requests": 1, "prompt_tokens": 0, "output_tokens": 0],
            "requests": [],
            "live": ["tok_s": 500.0, "running": 3, "parallel": 4],
        ]
        if let m = JSONMetrics.parse(strataParallel) {
            eq("Strata live.running ⇒ liveConcurrency", Double(m.liveConcurrency ?? -1), 3)
            eqS("并发 3 路 ⇒ 文案", m.concurrencyText ?? "-", "并发 3 路")
        } else { check("Strata live.running 能解析", false) }
        let strataSingle: [String: Any] = [
            "totals": ["requests": 1, "prompt_tokens": 0, "output_tokens": 0],
            "requests": [],
            "live": ["tok_s": 300.0, "running": 1],
        ]
        check("并发 1 路 ⇒ 不显示（concurrencyText=nil）",
              JSONMetrics.parse(strataSingle)?.concurrencyText == nil
              && JSONMetrics.parse(strataSingle)?.liveConcurrency == 1)
        let strataNoRun: [String: Any] = [
            "totals": ["requests": 1, "prompt_tokens": 0, "output_tokens": 0],
            "requests": [],
            "live": ["tok_s": 300.0],
        ]
        check("没有 running 字段 ⇒ 不编并发数", JSONMetrics.parse(strataNoRun)?.liveConcurrency == nil)

        // Splash /status 的 active_requests = 在途请求（prefill+decode）
        eq("Splash active_requests 3 条 ⇒ 并发 3", Double(SplashStatus.activeRequests(
            ["active_requests": [["id": 1], ["id": 2], ["id": 3]]]) ?? -1), 3)
        eq("Splash active_requests 空 ⇒ 0", Double(SplashStatus.activeRequests(["active_requests": []]) ?? -1), 0)
        check("Splash /status 无 active_requests 字段 ⇒ nil（不编）",
              SplashStatus.activeRequests(["ready": true]) == nil)
        var concMetric = RuntimeMetric()
        concMetric.liveConcurrency = 0
        check("并发 0 ⇒ 不显示", concMetric.concurrencyText == nil)

        print("== G348 prefill 全体合计（Splash 计数差分 + JSON live.prefill_tok_s）==")
        let pfs = SplashPrefillSampler()
        check("首个样本 ⇒ nil（不编）", pfs.feed(tokens: 1000, wallMs: 500) == nil)
        eq("1000 tok / 500 ms ⇒ 2000 tok/s", pfs.feed(tokens: 2000, wallMs: 1000) ?? -1, 2000)
        check("没 prefill 的一段（Δwall=0）⇒ nil", pfs.feed(tokens: 2000, wallMs: 1000) == nil)
        eq("刚停仍可回落 recentRate", pfs.recentRate() ?? -1, 2000)
        eq("300 tok / 100 ms ⇒ 3000 tok/s", pfs.feed(tokens: 2300, wallMs: 1100) ?? -1, 3000)
        var pfMetric = RuntimeMetric()
        pfMetric.recentPrefillTokS = 300
        pfMetric.windowPrefillTokS = 200
        pfMetric.prefillTokS = 100
        check("无 livePrefillTokS ⇒ 回落 recentPrefillTokS", pfMetric.displayPrefillTokS == 300)
        pfMetric.livePrefillTokS = 4200
        eq("livePrefillTokS 优先（全体合计）", pfMetric.displayPrefillTokS ?? -1, 4200)
        let pfJson: [String: Any] = [
            "totals": ["requests": 1, "prompt_tokens": 10, "output_tokens": 2],
            "requests": [],
            "live": ["prefill_tok_s": 5125.5, "running": 2],
        ]
        if let pm = JSONMetrics.parse(pfJson) {
            eq("JSON live.prefill_tok_s ⇒ livePrefillTokS", pm.livePrefillTokS ?? -1, 5125.5)
            eq("livePrefillTokS 当 prefill 主值", pm.displayPrefillTokS ?? -1, 5125.5)
        } else { check("JSON live.prefill_tok_s 能解析", false) }

        print("== G364 小仪表读数居中 + 收起态再紧凑（体高=弧高） ==")
        check("G364 基座体高 = 弧高 205.93（G379：162/140）", abs(dashInstrumentMetrics(cardWidth: 348).bodyH - 178.0 * 162.0 / 140.0) < 0.01)
        check("G364 900 窗体高 = 弧高 488.23（G379：162/140）", abs(dashInstrumentMetrics(cardWidth: 828).bodyH - 422.0 * 162.0 / 140.0) < 0.01)

        print("== G362 无标题栏抬头 + 图标呼吸感 + 展开→收起原地缩小 ==")
        check("G362 收起态默认 440 方（无标题栏 frame＝content）", dashCompactDefaultSide == 440)
        check("G362 基座体高 = 弧高（G364/G379：178×162/140 ≈ 205.93）", abs(dashInstrumentMetrics(cardWidth: 348).bodyH - 178.0 * 162.0 / 140.0) < 0.01)

        print("== G361 图标统一白色 + 去标题 + 藏页签 + 弧带更宽 ==")
        check("G361 基准体高 = 弧高（G364）", abs(dashInstrumentMetrics(cardWidth: 348).bodyH - 178.0 * 162.0 / 140.0) < 0.01)
        check("G361 900 窗弧高（422×162/140 ≈ 488.23）", abs(dashInstrumentMetrics(cardWidth: 828).bodyH - 422.0 * 162.0 / 140.0) < 0.01)

        print("== G360 收起态默认小方形 440（贴屏幕一角）==")
        eq("G360 收起态默认侧边 440", Double(dashCompactDefaultSide), 440)
        check("G360 默认侧边 ≥ 窗口最小宽 420", dashCompactDefaultSide >= 420)

        print("== G359 收起态单一方形仪表盘（运行时并入四角） ==")
        let g359 = dashInstrumentMetrics(cardWidth: 348)
        check("G359 基准体高 = 弧高（G364）", abs(g359.bodyH - 178.0 * 162.0 / 140.0) < 0.01)
        check("G359 420 基准三列铺满 348", g359.dialW * 2 + g359.archW + g359.spacing * 2 == 348)
        check("G359 基准比例 dial 78 / arch 178", g359.dialW == 78 && g359.archW == 178)
        let g359big = dashInstrumentMetrics(cardWidth: 828)
        check("G359 随宽缩放（900 窗：dial 更大 + 体高 = 弧高 488.23）", g359big.dialW > g359.dialW && abs(g359big.bodyH - 422.0 * 162.0 / 140.0) < 0.01)

        print("== G375 溢出指示图形：圆角扁梯形（烧瓶图标退役） ==")
        let t375 = DashMemArchView.trapezoidPath(in: NSRect(x: 0, y: 0, width: 46, height: 19), k: 1)
        check("G375 梯形：扁（宽/高 ≥ 2）", t375.bounds.width / max(1, t375.bounds.height) >= 2.0)
        check("G375 梯形：上底短于下底（顶角外侧不在形内、形内侧在形内）",
              t375.contains(NSPoint(x: 23, y: 17)) && !t375.contains(NSPoint(x: 2, y: 17)) && t375.contains(NSPoint(x: 23, y: 3)))
        check("G375 梯形：上底每边缩进 8k（y=18 处右边界 < 23+20、> 23+12）",
              t375.contains(NSPoint(x: 23 + 12, y: 18)) && !t375.contains(NSPoint(x: 23 + 20, y: 18)))

        print("== G379 弧盘顶部 popout 余量 + 圆心不动 + 服务配方类别继承 ==")
        // ① 几何：popout 外缘 65k 不越界（顶部余量 ≥1k）；圆心距底边 89k＝旧 75+14（绝对位置不动）
        check("G379 popout 外缘不越界（顶部余量 ≥1k）",
              DashMemArchView.baseSize.height / 2 - DashMemArchView.centerYOffsetBase >= DashMemArchView.popoutOuterBase + 1)
        check("G379 圆心绝对位置不动（距视图底边 89k ＝ 旧 75+14）",
              abs(DashMemArchView.baseSize.height / 2 + DashMemArchView.centerYOffsetBase - 89) < 0.001)
        // ② 服务配方类别继承（全用自检夹具，不依赖真实 registry）
        var svcReg = HubRegistry(source: "self-test", entries: [:])
        svcReg.entries["Acme-Image-26B"] = HubPolicyEntry(id: "Acme-Image-26B", recipe: "svc")
        let svcData = ClassifyData.load(from: ["modelOverrides": [["match": ["name": "*acme-image*"], "category": "image"]]])
        let svcRecipe = LaunchRecipe(id: "svc", kind: "service")
        check("G379 服务配方 + 绑定生图策略（runtimeName 路径）⇒ image",
              ModelCatalog.serviceCategory(recipe: svcRecipe, runtimeName: "acme_image_26b_bf16",
                                           registry: svcReg, data: svcData) == .image)
        check("G379 服务配方 + 绑定生图策略（无 runtimeName、绑定全一致）⇒ image",
              ModelCatalog.serviceCategory(recipe: svcRecipe, runtimeName: nil,
                                           registry: svcReg, data: svcData) == .image)
        svcReg.entries["Acme-Video-3"] = HubPolicyEntry(id: "Acme-Video-3", recipe: "svc")
        check("G379 绑定策略类别不一致 ⇒ nil（保持 .service）",
              ModelCatalog.serviceCategory(recipe: svcRecipe, runtimeName: nil,
                                           registry: svcReg, data: svcData) == nil)
        check("G379 多绑定时 runtimeName 仍取映射到的那颗 ⇒ image",
              ModelCatalog.serviceCategory(recipe: svcRecipe, runtimeName: "acme_image_26b_bf16",
                                           registry: svcReg, data: svcData) == .image)
        check("G379 没绑定策略 ⇒ nil",
              ModelCatalog.serviceCategory(recipe: svcRecipe, runtimeName: nil,
                                           registry: HubRegistry(source: "self-test", entries: [:]),
                                           data: svcData) == nil)
        // ③ build 接线：服务条目认领运行行后，条目类别＝被服务策略的类别
        var svcCfg = LauncherConfig()
        if let rec = LaunchRecipe.parse(["id": "svc", "kind": "service", "port": 8188,
                                         "title": "Svc（生图服务）", "path": "/m/svc"]) {
            svcCfg.recipes = [rec]
            var svcSnap = ModelSnapshot()
            svcSnap.rows = [ModelRow(name: "acme_image_26b_bf16", memGB: 6.0, state: .running,
                                     note: "", port: 8188, engine: "ComfyUI")]
            let svcEntries = ModelCatalog.build(units: [], runtime: svcSnap, config: svcCfg,
                                                observed: ObservedMemory(), roots: [],
                                                registry: svcReg, classify: svcData)
            let svcEntry = svcEntries.first { $0.id == "recipe:svc" }
            check("G379 build 接线：服务条目认领运行行后类别 = image",
                  svcEntry?.category == .image, "得到 \(svcEntry?.category.rawValue ?? "缺条目")")
        } else {
            check("G379 服务配方夹具能解析", false)
        }

        print("== G356 两页仪表盘合一：内存圆弧仪表 ==")
        eq("G356 圆弧仪表基准宽 140", Double(DashMemArchView.baseSize.width), 140)
        eq("G356 圆弧仪表基准高 162（G379：顶部留 popout 余量）", Double(DashMemArchView.baseSize.height), 162)
        eq("G356 圆弧悬停延时 1.5s", DashMemArchView.hoverDelay, 1.5)
        let g356segs = PoolColors.bandSegments(totalGB: 96, usedGB: 60, reserveGB: 6, wiredGB: 30, compressedGB: 4,
                                               models: [(name: "M", resident: 50, mapped: 3, color: DS.blue, icon: "text.bubble")])
        let g356view = DashMemArchView()
        g356view.update(segments: g356segs.segments, denominator: g356segs.denominator,
                        residentGB: 50, availableGB: 30, overGB: 0, swapGB: 0, totalGB: 96)
        check("G357 圆弧仪表无内部固定宽高约束（随外部约束缩放）", g356view.constraints.filter { $0.firstAttribute == .width || $0.firstAttribute == .height }.isEmpty)
        let g357dial = DashDialView(caption: "C")
        check("G357 C 盘无内部固定宽高约束", g357dial.constraints.filter { $0.firstAttribute == .width || $0.firstAttribute == .height }.isEmpty)
        check("G357 圆弧基准比例 162/140（G379）", abs(DashMemArchView.baseSize.height / DashMemArchView.baseSize.width - 162.0 / 140.0) < 0.001)

        print("== G355 悬停按 key 保留 + 刻度线槽 + 箭头在仪表盘下方 ==")
        let g355 = PoolColors.bandSegments(totalGB: 96, usedGB: 60, reserveGB: 6, wiredGB: 30, compressedGB: 4,
                                           models: [(name: "Acme", resident: 50, mapped: 3, color: DS.blue, icon: "text.bubble")])
        check("G355 每段有稳定 key", g355.segments.allSatisfy { !$0.key.isEmpty })
        check("G355 key 互不相同", Set(g355.segments.map { $0.key }).count == g355.segments.count)
        check("G355 模型段 key = model:名字", g355.segments.contains { $0.key == "model:Acme" })
        check("G355 固定段 key 齐全", ["reserve", "compressed", "kernel", "apps", "mapped", "free"].allSatisfy { k in
            g355.segments.contains { $0.key == k }
        })
        eq("G355 刻度槽高 6", Double(DashPoolBandView.tickGutter), 6)
        eq("G355 条带高 28", Double(DashPoolBandView.barHeight), 28)

        print("== G354 池条带图标 + 悬停 1.5s 小窗 ==")
        let g354 = PoolColors.bandSegments(totalGB: 96, usedGB: 60, reserveGB: 6, wiredGB: 30, compressedGB: 4,
                                           models: [(name: "Acme-35B", resident: 50, mapped: 3, color: DS.blue, icon: "text.bubble")])
        check("G354 每段都有图标", g354.segments.allSatisfy { ($0.icon ?? "").isEmpty == false })
        check("G354 每段都有 tip 文字", g354.segments.allSatisfy { $0.tip.isEmpty == false })
        check("G354 模型段 tip 带名字与驻留 GB",
              g354.segments.contains { $0.tip.contains("Acme-35B") && $0.tip.contains("驻留") })
        check("G354 模型段图标 = 传入的类型符号", g354.segments.contains { $0.icon == "text.bubble" })
        for sym in ["lock.fill", "arrow.down.right.and.arrow.up.left", "memorychip", "square.grid.2x2.fill",
                    "arrow.triangle.2.circlepath", "square.dashed", "exclamationmark.triangle.fill"] {
            check("G354 符号可用 \(sym)", NSImage(systemSymbolName: sym, accessibilityDescription: nil) != nil)
        }
        eq("G354 悬停延时 1.5s", DashPoolBandView.hoverDelay, 1.5)

        print("== G353 池条带顺序（镜像展开态）+ 溢出 ==")
        let g353a = PoolColors.bandSegments(totalGB: 96, usedGB: 60, reserveGB: 6, wiredGB: 30, compressedGB: 4,
                                            models: [(name: "M", resident: 50, mapped: 3, color: DS.blue, icon: "text.bubble")])
        check("G353 无溢出 7 段", g353a.segments.count == 7)
        check("G353 首段=预留", g353a.segments.first?.color == PoolColors.reserve)
        check("G353 末段=空闲（无溢出）", g353a.segments.last?.color == PoolColors.free)
        let ci = g353a.segments.firstIndex { $0.color == PoolColors.compressed } ?? -1
        let ki = g353a.segments.firstIndex { $0.color == PoolColors.kernel } ?? -1
        let ai = g353a.segments.firstIndex { $0.color == PoolColors.apps } ?? -1
        check("G353 顺序 压缩<系统内核<应用与其他", ci >= 0 && ki > ci && ai > ki)
        check("G353 各段之和 = 总容量", abs(g353a.segments.reduce(0) { $0 + $1.value } - 96) < 0.001)
        let g353b = PoolColors.bandSegments(totalGB: 96, usedGB: 110, reserveGB: 6, wiredGB: 30, compressedGB: 4,
                                            models: [(name: "M", resident: 50, mapped: 0, color: DS.blue, icon: "text.bubble")])
        check("G353 超容末段=溢出红", g353b.segments.last?.color == DS.red && g353b.overflowGB > 1)

        print("== G352 池条带已用三分（系统内核/应用与其他/压缩）==")
        let g352sp = PoolColors.split(usedGiB: 50, modelSum: 40, wiredGiB: 6, compressedGiB: 4)
        check("G352 三分之和 = used − Σ模型", abs(g352sp.system + g352sp.apps + g352sp.compressed - 10) < 0.001)
        check("G352 系统内核 > 压缩（权重 6 > 4）", g352sp.system > g352sp.compressed && g352sp.compressed > 0)
        check("G352 应用与其他最大（权重 40）", g352sp.apps > g352sp.system)
        check("G352 三段色与空闲灰、彼此两两不同",
              PoolColors.kernel != PoolColors.free && PoolColors.apps != PoolColors.free
              && PoolColors.kernel != PoolColors.apps && PoolColors.compressed != PoolColors.free)

        print("== G350 运行时行窄窗阈值 + 蓄水池配色 ==")
        eq("运行时行窄窗阈值 580", Double(RuntimeRowView.narrowBreak), 580)
        check("空闲色≠绿色（改灰）", PoolColors.free != DS.green)
        let pcats: [ModelCategory] = [.chat, .image, .video, .audio, .embedding]
        check("五个主要类型池色两两不同", Set(pcats.map { PoolColors.model($0) }).count == pcats.count)
        check("chat 池色与 DS.blue 不同（压暗后）", PoolColors.model(.chat) != DS.blue)

        print("== G286 ProviderKeys 鉴权（P1-A 后端）==")
        // 全部状态文件隔离进临时目录：SupportDir.override 优先于 env 与默认目录（⛔ 不碰真实 registry/keys）
        let pkTmp = NSTemporaryDirectory() + "pk-selftest-\(Int(Date().timeIntervalSince1970))"
        try? FileManager.default.createDirectory(atPath: pkTmp, withIntermediateDirectories: true)
        SupportDir.override = pkTmp
        ProviderKeys.writeCount = 0

        // #1 token 格式 · #3 hash 形状
        let pkCreated = ProviderKeys.create(name: "自检推理", scope: .inference, models: ["*"], allowSwap: false)
        check("token 格式 dk_ + 32 位 base64url",
              pkCreated.1.range(of: "^dk_[A-Za-z0-9_-]{32}$", options: .regularExpression) != nil)
        let pkEntry1 = ProviderKeys.load().keys.first { $0.id == pkCreated.0.id }
        check("hash = 64 位小写 hex 且 = sha256(token)",
              pkEntry1 != nil && pkEntry1!.hash.count == 64 && pkEntry1!.hash == ProviderKeys.sha256Hex(pkCreated.1))

        // #2 token 唯一性：连续 50 次 create 互不相同
        var pkSeen: Set<String> = []
        for i in 0..<50 { pkSeen.insert(ProviderKeys.create(name: "u\(i)", scope: .inference, models: ["*"], allowSwap: false).1) }
        check("连续 create 50 次互不相同", pkSeen.count == 50)

        // #4 verify 正确 · #5 verify 错误 · #6 verify 吊销
        check("authenticate 完整 token 命中该条目", ProviderKeys.authenticate(token: pkCreated.1)?.id == pkCreated.0.id)
        // 改第 21 个字符（取该位实际字符的「另一个」——旧写法拿末字符比对，碰巧同字时 token 没被改动 ⇒ 偶发假红）
        let pkOrigTok = pkCreated.1
        let pkFlipIdx = pkOrigTok.index(pkOrigTok.startIndex, offsetBy: 20)
        let pkFlipAlt: Character = pkOrigTok[pkFlipIdx] == "A" ? "B" : "A"
        let pkBroken = String(pkOrigTok[..<pkFlipIdx]) + String(pkFlipAlt) + String(pkOrigTok[pkOrigTok.index(after: pkFlipIdx)...])
        check("token 改 1 字符 ⇒ nil", pkBroken != pkOrigTok && ProviderKeys.authenticate(token: pkBroken) == nil)
        let pkRevRes = ProviderKeys.revoke(idOrPrefix: pkCreated.0.id)
        if case .revoked = pkRevRes { check("revoke by id 成功", true) } else { check("revoke by id 成功", false, "\(pkRevRes)") }
        check("吊销后 authenticate 原 token ⇒ nil", ProviderKeys.authenticate(token: pkCreated.1) == nil)

        // #7 prefix 歧义：合成两条同 prefix 条目（g333：v2 + 含明文，避免被旧文件迁移重签改掉 prefix），
        // revoke(prefix) ⇒ 候选 id 列表（CLI 退出码 2 语义）
        let pkDupPlainA = "dk_Dup_Ab30dSjgZe-MVqb4R23kNCTQJOv8"
        let pkDupPlainB = "dk_Dup_Ab3gZe-MVqb4R23kNCTQJOv8FaLo"
        let pkDupStore = KeyStore(version: 2, keys: [
            KeyEntry(id: "k_aaaaaaaa", name: "甲", prefix: String(pkDupPlainA.prefix(10)),
                     hash: ProviderKeys.sha256Hex("pk-dup-one"),
                     createdAt: "2026-12-23T00:00:00Z", lastUsedAt: nil, revokedAt: nil,
                     scope: .inference, models: ["*"], allowSwap: false, plaintext: pkDupPlainA),
            KeyEntry(id: "k_bbbbbbbb", name: "乙", prefix: String(pkDupPlainB.prefix(10)),
                     hash: ProviderKeys.sha256Hex("pk-dup-two"),
                     createdAt: "2026-12-23T00:00:00Z", lastUsedAt: nil, revokedAt: nil,
                     scope: .admin, models: ["*"], allowSwap: true, plaintext: pkDupPlainB),
        ])
        try? ProviderKeys.writeAtomically0600(pkDupStore)
        var pkAmbIds: [String] = []
        if case .ambiguous(let ids) = ProviderKeys.revoke(idOrPrefix: "dk_Dup_Ab3") { pkAmbIds = ids }
        check("prefix 歧义 ⇒ 列出候选 id", Set(pkAmbIds) == ["k_aaaaaaaa", "k_bbbbbbbb"])

        // 合成 registry（router 端到端用）：lane 显式 main 才进 selectable 选单
        let pkRecipes: [[String: Any]] = [
            ["id": "smoke27u", "title": "冒烟27B", "engine": "Splash", "port": 18999,
             "start": "/usr/bin/touch \(pkTmp)/pk_marker", "readyTimeoutSec": 6],
        ]
        let pkModelsRaw: [[String: Any]] = [
            ["id": "smoke27u", "title": "冒烟27B", "port": 18999, "recipe": "smoke27u", "lane": "main",
             "exposed": true, "resident": false, "priority": 1],
            ["id": "qwen4-main", "title": "主力", "port": 18998, "recipe": "smoke27u", "lane": "main",
             "exposed": true, "resident": false, "priority": 2],
        ]
        func pkWriteReg(extraProvider: [String: Any] = [:]) {
            var prov: [String: Any] = ["host": "127.0.0.1", "port": 18999]
            for (k, v) in extraProvider { prov[k] = v }
            let root: [String: Any] = ["reserveGB": 6, "provider": prov, "recipes": pkRecipes, "models": pkModelsRaw]
            try? JSONSerialization.data(withJSONObject: root).write(to: URL(fileURLWithPath: SupportDir.registry))
        }
        pkWriteReg()
        let pkCat = ProviderCatalog.load()
        check("ProviderConfig.loopbackNoAuth 默认 true", pkCat.config.loopbackNoAuth == true)

        let pkInf = ProviderKeys.create(name: "推理钥", scope: .inference, models: ["smoke27u"], allowSwap: false)
        let pkAdm = ProviderKeys.create(name: "管理钥", scope: .admin, models: ["*"], allowSwap: true)

        func pkGetReq(_ path: String, _ token: String?, remote: String = "192.168.1.5",
                      method: String = "GET", body: [String: Any] = [:]) -> HubHTTPServer.Request {
            var h: [String: String] = ["host": "localhost"]
            if let t = token { h["authorization"] = "Bearer \(t)" }
            let d = body.isEmpty ? Data() : ((try? JSONSerialization.data(withJSONObject: body)) ?? Data())
            return HubHTTPServer.Request(method: method, path: path, headers: h, body: d, remote: remote)
        }

        // #8 scope 拦截 · #9 scope 放行
        let pkR8 = HubAuthProvider.check(pkGetReq("/v1/hub/status", pkInf.1), catalog: pkCat)
        check("inference key → /v1/hub/status ⇒ 403 insufficient_scope",
              pkR8.status == 403
              && ((pkR8.body?["error"] as? [String: Any])?["code"] as? String) == "insufficient_scope")
        let pkR9 = HubAuthProvider.check(pkGetReq("/v1/hub/status", pkAdm.1), catalog: pkCat)
        check("admin key → /v1/hub/status ⇒ 放行且带出 entry",
              pkR9.status == nil && pkR9.entry?.id == pkAdm.0.id)

        // #10 白名单过滤 /v1/models
        let pkPayload = pkCat.modelsPayload(scope: "selectable") { _ in false }
        let pkFiltered = HubAuthProvider.filterModels(pkPayload, entry: pkInf.0)
        let pkData = (pkFiltered["data"] as? [[String: Any]]) ?? []
        check("白名单 models=[smoke27u] ⇒ data 只剩该 1 条",
              pkData.count == 1 && (pkData.first?["id"] as? String) == "smoke27u")

        // #11 白名单拒绝端到端：chat 白名单外模型 ⇒ 404 model_not_found
        let pkRes11 = HubHTTPServer.Response(conn: NWConnection(
            to: NWEndpoint.hostPort(host: NWEndpoint.Host.name("127.0.0.1", nil),
                                    port: NWEndpoint.Port(rawValue: 18999)!),
            using: NWParameters.tcp))
        HubHTTPServer.Response.lastJSON = nil
        HubProviderRouter.handle(pkGetReq("/v1/chat/completions", pkInf.1, method: "POST",
                                          body: ["model": "qwen4-main"]), pkRes11, runtime: HubProviderRuntime())
        check("chat 白名单外模型 ⇒ 404 model_not_found",
              HubHTTPServer.Response.lastJSON?.code == 404
              && ((HubHTTPServer.Response.lastJSON?.obj["error"] as? [String: Any])?["code"] as? String) == "model_not_found")

        // #12 allowSwap 严格：未就绪 + allowSwap=false ⇒ 409，且配方启动命令零执行（spy）
        let pkInfNoSwap = ProviderKeys.create(name: "不换钥", scope: .inference, models: ["*"], allowSwap: false)
        HubHTTPServer.Response.lastJSON = nil
        HubProviderRouter.handle(pkGetReq("/v1/chat/completions", pkInfNoSwap.1, method: "POST",
                                          body: ["model": "smoke27u"]), pkRes11, runtime: HubProviderRuntime())
        check("allowSwap=false + 未就绪 ⇒ 409 model_not_loaded",
              HubHTTPServer.Response.lastJSON?.code == 409
              && ((HubHTTPServer.Response.lastJSON?.obj["error"] as? [String: Any])?["code"] as? String) == "model_not_loaded")
        check("allowSwap=false ⇒ 配方启动命令零执行（spy）",
              !FileManager.default.fileExists(atPath: pkTmp + "/pk_marker"))

        // #13 allowSwap 放行：ensure 真执行（spy 有执行记录）
        let pkInfSwap = ProviderKeys.create(name: "可换钥", scope: .inference, models: ["*"], allowSwap: true)
        HubHTTPServer.Response.lastJSON = nil
        HubProviderRouter.handle(pkGetReq("/v1/chat/completions", pkInfSwap.1, method: "POST",
                                          body: ["model": "smoke27u"]), pkRes11, runtime: HubProviderRuntime())
        check("allowSwap=true ⇒ ensure 真执行配方命令（spy 有记录）",
              FileManager.default.fileExists(atPath: pkTmp + "/pk_marker"))

        // #14 isLoopback 纯函数逐值
        check("127.0.0.1 ⇒ 回环", HubAuthProvider.isLoopback(host: "127.0.0.1"))
        check("::1 ⇒ 回环", HubAuthProvider.isLoopback(host: "::1"))
        check("localhost ⇒ 回环", HubAuthProvider.isLoopback(host: "localhost"))
        check("192.168.1.5 ⇒ 非回环", !HubAuthProvider.isLoopback(host: "192.168.1.5"))
        check("nil ⇒ 非回环（从严）", !HubAuthProvider.isLoopback(host: nil))

        // #15 回环免 key · #16 回环强制 key（工头裁定 1 全分支）
        let pkR15 = HubAuthProvider.check(pkGetReq("/v1/models", nil, remote: "127.0.0.1"), catalog: pkCat)
        check("回环 + loopbackNoAuth=true + 无 key ⇒ 匿名放行（全量权限）",
              pkR15.status == nil && pkR15.entry == nil)
        pkWriteReg(extraProvider: ["auth": ["loopback_no_auth": false]])
        let pkCat2 = ProviderCatalog.load()
        check("registry auth.loopback_no_auth=false 解析生效", pkCat2.config.loopbackNoAuth == false)
        let pkR16a = HubAuthProvider.check(pkGetReq("/v1/models", nil, remote: "127.0.0.1"), catalog: pkCat2)
        check("回环强制 key：无 key ⇒ 401", pkR16a.status == 401)
        let pkR16b = HubAuthProvider.check(pkGetReq("/v1/models", pkAdm.1, remote: "127.0.0.1"), catalog: pkCat2)
        check("回环强制 key：有效 key ⇒ 放行", pkR16b.status == nil)
        let pkR16c = HubAuthProvider.check(pkGetReq("/v1/models", "dummy-token-not-dk", remote: "127.0.0.1"), catalog: pkCat)
        check("回环免 key 模式 + 非 dk_ dummy token ⇒ 匿名放行（现有客户端兼容）", pkR16c.status == nil)
        let pkR16d = HubAuthProvider.check(pkGetReq("/v1/models", "dk_invalid000000000000000000000000000", remote: "127.0.0.1"), catalog: pkCat)
        check("回环免 key 模式 + dk_ 无效 token ⇒ 401", pkR16d.status == 401)
        pkWriteReg()

        // #17 头解析：x-api-key 也认；畸形头（无 Bearer 前缀）⇒ 401
        var pkH17: [String: String] = ["host": "localhost"]
        pkH17["x-api-key"] = pkAdm.1
        let pkR17a = HubAuthProvider.check(HubHTTPServer.Request(method: "GET", path: "/v1/hub/status",
                                                                 headers: pkH17, body: Data(), remote: "192.168.1.5"),
                                           catalog: pkCat)
        check("x-api-key 头认证通过（admin）", pkR17a.status == nil && pkR17a.entry?.id == pkAdm.0.id)
        var pkH17b: [String: String] = ["host": "localhost"]
        pkH17b["authorization"] = "Basic abc123"
        let pkR17b = HubAuthProvider.check(HubHTTPServer.Request(method: "GET", path: "/v1/models",
                                                                 headers: pkH17b, body: Data(), remote: "192.168.1.5"),
                                           catalog: pkCat)
        check("畸形头（无 Bearer 前缀）⇒ 401", pkR17b.status == 401)

        // #18 keys 文件权限 0600
        let pkAttrs = try? FileManager.default.attributesOfItem(atPath: SupportDir.path("provider-keys.json"))
        check("provider-keys.json 权限 0600", (pkAttrs?[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        // #19 lastUsedAt 节流：同一 key 5 分钟内两次认证只落盘一次（写计数 spy）
        let pkFresh = ProviderKeys.create(name: "节流钥", scope: .inference, models: ["*"], allowSwap: false)
        ProviderKeys.writeCount = 0
        _ = ProviderKeys.authenticate(token: pkFresh.1)
        let pkWC1 = ProviderKeys.writeCount
        _ = ProviderKeys.authenticate(token: pkFresh.1)
        check("lastUsedAt 节流：5 分钟内两次认证只落盘一次", pkWC1 == 1 && ProviderKeys.writeCount == 1)

        // #19a–#19h G333（2026-12-24 用户令）：明文存储 + 旧文件迁移 + 显式重签 + 已吊销不迁移
        // ⛔ 全部在隔离目录 pkTmp 内做，不碰真实 provider-keys.json
        let g333Path = SupportDir.path("provider-keys.json")
        func g333WriteV1(_ keys: [[String: Any]]) {
            let root: [String: Any] = ["version": 1, "keys": keys]
            let d = (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])) ?? Data()
            try? d.write(to: URL(fileURLWithPath: g333Path), options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: g333Path)
            ProviderKeys.invalidateCache()
        }
        // ① create ⇒ plaintext == token；serialize → parse 回读一致；v2
        let g333Fresh = ProviderKeys.create(name: "明文钥", scope: .inference, models: ["*"], allowSwap: false)
        let g333FreshEntry = ProviderKeys.load().keys.first { $0.id == g333Fresh.0.id }
        check("create 后条目 plaintext == token（G333）", g333FreshEntry?.plaintext == g333Fresh.1)
        let g333RoundRaw = (try? JSONSerialization.jsonObject(with: ProviderKeys.serialize(ProviderKeys.load()))) as? [String: Any]
        let g333Round = ProviderKeys.parse(root: g333RoundRaw ?? [:])
        check("serialize → parse 回读：version 2 且 plaintext 一致",
              ProviderKeys.load().version == 2 && g333Round.version == 2
              && g333Round.keys.first { $0.id == g333Fresh.0.id }?.plaintext == g333Fresh.1)

        // ② v1 旧文件、活跃、lastUsedAt == nil ⇒ load() 自动补明文（换 hash、保留其余字段），只写盘一次
        let g333OldHash = ProviderKeys.sha256Hex("legacy-unused-old-token")
        g333WriteV1([[
            "id": "k_legacy001", "name": "旧钥", "prefix": "dk_Legacy01",
            "hash": g333OldHash, "createdAt": "2026-12-20T00:00:00Z",
            "lastUsedAt": NSNull(), "revokedAt": NSNull(),
            "scope": "admin", "models": ["*"], "allowSwap": true,
        ]])
        ProviderKeys.writeCount = 0
        let g333M1 = ProviderKeys.load()
        let g333E1 = g333M1.keys.first { $0.id == "k_legacy001" }
        let g333E1PT = g333E1?.plaintext ?? ""
        check("旧版未用过的活跃 Key ⇒ 自动补明文（dk_ + 32 位）",
              g333E1PT.range(of: "^dk_[A-Za-z0-9_-]{32}$", options: .regularExpression) != nil)
        check("自动补明文：prefix = 明文前 10 · hash = sha256(明文) · 旧 hash 已替换",
              g333E1?.prefix == String(g333E1PT.prefix(10))
              && g333E1?.hash == ProviderKeys.sha256Hex(g333E1PT) && g333E1?.hash != g333OldHash)
        check("自动补明文：id/name/scope/models/allowSwap/createdAt 保留、lastUsedAt 仍空",
              g333E1?.name == "旧钥" && g333E1?.scope == .admin && g333E1?.models == ["*"]
              && g333E1?.allowSwap == true && g333E1?.createdAt == "2026-12-20T00:00:00Z"
              && g333E1?.lastUsedAt == nil)
        let g333WC = ProviderKeys.writeCount
        let g333M1b = ProviderKeys.load()
        check("迁移只落盘一次：writeCount=1，二次 load 不重写且明文一致",
              g333WC == 1 && ProviderKeys.writeCount == 1
              && g333M1b.keys.first { $0.id == "k_legacy001" }?.plaintext == g333E1PT)
        let g333DiskRoot = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: g333Path)))) as? [String: Any]
        let g333DiskEntry = ((g333DiskRoot?["keys"] as? [[String: Any]]) ?? []).first
        let g333DiskPerm = ((try? FileManager.default.attributesOfItem(atPath: g333Path))?[.posixPermissions] as? NSNumber)?.intValue
        check("迁移后磁盘文件 version 2 · 含 plaintext · 权限 0600",
              (g333DiskRoot?["version"] as? NSNumber)?.intValue == 2
              && (g333DiskEntry?["plaintext"] as? String) == g333E1PT && g333DiskPerm == 0o600)

        // ③ v1 旧文件、活跃、lastUsedAt != nil ⇒ 不静默换钥；reissuePlaintext 才发新 token（旧 token 失效、新 token 生效）
        let g333UsedTok = ProviderKeys.generateToken()
        let g333UsedHash = ProviderKeys.sha256Hex(g333UsedTok)
        g333WriteV1([[
            "id": "k_legacy002", "name": "旧已用", "prefix": String(g333UsedTok.prefix(10)),
            "hash": g333UsedHash, "createdAt": "2026-12-20T00:00:00Z",
            "lastUsedAt": "2026-12-21T00:00:00Z", "revokedAt": NSNull(),
            "scope": "inference", "models": ["*"], "allowSwap": false,
        ]])
        ProviderKeys.writeCount = 0
        let g333E2 = ProviderKeys.load().keys.first { $0.id == "k_legacy002" }
        check("旧版已用过的活跃 Key ⇒ 不自动迁移（plaintext 仍空、hash 不变、不写盘）",
              g333E2 != nil && g333E2?.plaintext == nil && g333E2?.hash == g333UsedHash
              && ProviderKeys.writeCount == 0)
        check("迁移前旧 token 仍可鉴权", ProviderKeys.authenticate(token: g333UsedTok)?.id == "k_legacy002")
        let g333Re = ProviderKeys.reissuePlaintext(id: "k_legacy002")
        let g333ReTok = g333Re?.1 ?? ""
        let g333ReEntry = ProviderKeys.load().keys.first { $0.id == "k_legacy002" }
        check("reissuePlaintext ⇒ 新明文（dk_ + 32 位、!= 旧 token）落存储、清 lastUsedAt",
              g333Re != nil && g333ReTok != g333UsedTok
              && g333ReTok.range(of: "^dk_[A-Za-z0-9_-]{32}$", options: .regularExpression) != nil
              && g333ReEntry?.plaintext == g333ReTok && g333ReEntry?.prefix == String(g333ReTok.prefix(10))
              && g333ReEntry?.hash == ProviderKeys.sha256Hex(g333ReTok) && g333ReEntry?.lastUsedAt == nil)
        let g333RePerm = ((try? FileManager.default.attributesOfItem(atPath: g333Path))?[.posixPermissions] as? NSNumber)?.intValue
        check("writeAtomically0600 后文件 0600（重签落盘）", g333RePerm == 0o600)
        check("重签后旧 token 失效、新 token 生效（同一 id）",
              ProviderKeys.authenticate(token: g333UsedTok) == nil
              && ProviderKeys.authenticate(token: g333ReTok)?.id == "k_legacy002")
        check("reissuePlaintext：不存在的 id ⇒ nil", ProviderKeys.reissuePlaintext(id: "k_nope999") == nil)

        // ④ 已吊销条目不动（即使 lastUsedAt == nil 且无明文）
        let g333RevHash = ProviderKeys.sha256Hex("legacy-revoked-token")
        g333WriteV1([
            ["id": "k_legacy003", "name": "旧已吊销", "prefix": "dk_Legacy03",
             "hash": g333RevHash, "createdAt": "2026-12-20T00:00:00Z",
             "lastUsedAt": NSNull(), "revokedAt": "2026-12-22T00:00:00Z",
             "scope": "admin", "models": ["*"], "allowSwap": true],
            ["id": "k_legacy004", "name": "旧吊销+已用", "prefix": "dk_Legacy04",
             "hash": ProviderKeys.sha256Hex("legacy-revoked-token-2"),
             "createdAt": "2026-12-20T00:00:00Z",
             "lastUsedAt": "2026-12-21T00:00:00Z", "revokedAt": "2026-12-22T00:00:00Z",
             "scope": "inference", "models": ["*"], "allowSwap": false],
        ])
        ProviderKeys.writeCount = 0
        let g333M4 = ProviderKeys.load()
        check("已吊销条目不动：plaintext 仍空、hash 不变、不写盘",
              g333M4.keys.count == 2 && g333M4.keys.allSatisfy { $0.plaintext == nil && $0.revokedAt != nil }
              && g333M4.keys.first { $0.id == "k_legacy003" }?.hash == g333RevHash
              && ProviderKeys.writeCount == 0)
        check("已吊销条目 reissuePlaintext ⇒ nil", ProviderKeys.reissuePlaintext(id: "k_legacy003") == nil)

        // #20 provider.set 保真：未知键保留、目标键已改、备份存在、非法值拒绝
        let pkReg3: [String: Any] = [
            "reserveGB": 6,
            "provider": ["host": "127.0.0.1", "port": 18999, "custom_unknown": ["keep": true]],
            "unknown_root_key": [1, 2, 3],
            "recipes": pkRecipes,
            "models": pkModelsRaw,
        ]
        try? JSONSerialization.data(withJSONObject: pkReg3).write(to: URL(fileURLWithPath: SupportDir.registry))
        let pkSetRc = AdminAPI.run(arguments: ["--api", "{\"op\":\"provider.set\",\"provider\":{\"host\":\"0.0.0.0\"}}"])
        let pkBack = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: SupportDir.registry)))) as? [String: Any]
        let pkBackProv = pkBack?["provider"] as? [String: Any]
        check("provider.set ⇒ 退出码 0 且目标键已改",
              pkSetRc == 0 && (pkBackProv?["host"] as? String) == "0.0.0.0")
        check("provider.set ⇒ 未知键原样保留",
              (pkBackProv?["custom_unknown"] as? [String: Any])?["keep"] as? Bool == true
              && (pkBack?["unknown_root_key"] as? [Int]) == [1, 2, 3])
        let pkBaks = ((try? FileManager.default.contentsOfDirectory(atPath: pkTmp)) ?? []).filter { $0.hasPrefix("registry.json.bak.") }
        check("provider.set ⇒ 备份文件存在", !pkBaks.isEmpty)
        let pkBadRc = AdminAPI.run(arguments: ["--api", "{\"op\":\"provider.set\",\"provider\":{\"host\":\"999.1.1.1\"}}"])
        check("provider.set ⇒ 非法 IPv4 拒绝（退出码 4）", pkBadRc == 4)

        // #21 401 体不泄露完整 token（只允许 prefix ≤10 字符）
        let pkLeakTok = "dk_fullleakxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        let pkR21 = HubAuthProvider.check(pkGetReq("/v1/models", pkLeakTok), catalog: pkCat)
        let pkBody21 = String(data: (try? JSONSerialization.data(withJSONObject: pkR21.body ?? [:])) ?? Data(),
                               encoding: .utf8) ?? ""
        check("401 体只含前缀 ≤10 字符、不含完整 token",
              pkR21.status == 401 && !pkBody21.contains(pkLeakTok) && pkBody21.contains("dk_fulllea…"))

        // #22 bound 对照：配置 host 与生效 bound_host/bound_port 并列
        let pkSnapCat = ProviderCatalog.parse(root: ["provider": ["host": "0.0.0.0", "port": 18999], "models": []])
        let pkRT2 = HubProviderRuntime()
        pkRT2.servingPort = 18999
        pkRT2.boundHost = "127.0.0.1"
        let pkSnapProv = (pkRT2.snapshot(pkSnapCat, running: [], strays: [])["provider"]) as? [String: Any]
        check("snapshot 同时含配置 host 与生效 bound_host/bound_port",
              (pkSnapProv?["host"] as? String) == "0.0.0.0"
              && (pkSnapProv?["bound_host"] as? String) == "127.0.0.1"
              && (pkSnapProv?["bound_port"] as? NSNumber)?.intValue == 18999)

        print("== G337 组合引擎：完整进程树 + 后代活动 + 子引擎端口归并 ==")
        // 合成树：outer（外层监听）→ shim（包装脚本，**不进**过滤后的进程表）→ frontend（内层 HTTP）→ native（推理）
        let tOuter: pid_t = 90010, tShim: pid_t = 90011, tFront: pid_t = 90012, tNative: pid_t = 90013
        let fullTree: [pid_t: pid_t] = [tShim: tOuter, tFront: tShim, tNative: tFront]
        let treeFromOuter = EngineTree.pids(root: tOuter, ppid: fullTree)
        check("完整 pid 树穿过不在进程表里的包装脚本到达最内层推理进程",
              Set(treeFromOuter) == Set([tOuter, tShim, tFront, tNative]), "\(treeFromOuter)")
        check("包装脚本不在 pid→ppid 表里也不会断链（外层直接连到内层）",
              Set(EngineTree.pids(root: tOuter, ppid: [tOuter: 1, tNative: tOuter])) == Set([tOuter, tNative]))
        eqS("树遍历防环（父子成环不无限展开）", String(EngineTree.pids(root: 7, ppid: [7: 8, 8: 7]).count), "2")

        let tNow = Date(timeIntervalSince1970: 2_000_000)
        check("只有内层推理在算 ⇒ 整棵树判在运行（外层壳没有计算量也算）",
              EngineTree.running(root: tOuter, ppid: fullTree,
                                 lastActive: [tNative: tNow.addingTimeInterval(-2)], now: tNow, window: 12))
        check("活动超出 12s 窗口 ⇒ 不再算在运行",
              !EngineTree.running(root: tOuter, ppid: fullTree,
                                  lastActive: [tNative: tNow.addingTimeInterval(-20)], now: tNow, window: 12))
        check("无关进程的活动不算进这棵树",
              !EngineTree.running(root: tOuter, ppid: fullTree,
                                  lastActive: [99_999: tNow], now: tNow, window: 12))

        // 活动采样：首拍只建基准；CPU 或 GPU 时间增量 ≥ 阈值才算这拍在算
        let prevR: [pid_t: UInt64] = [tOuter: 1_000_000_000, tNative: 9_000_000_000]
        check("首拍只建基准（prev 为空 ⇒ 不把首拍当活动）",
              EngineTree.active(curCPU: prevR, curGPU: [:], prevCPU: [:], prevGPU: [:],
                                threshold: 0.03).isEmpty)
        check("内层推理 CPU 增量 ≥ 阈值 ⇒ 只有它进活动集合",
              EngineTree.active(curCPU: [tOuter: 1_000_000_000, tNative: 9_400_000_000], curGPU: [:],
                                prevCPU: prevR, prevGPU: [:], threshold: 0.03) == Set([tNative]))
        check("GPU 时间增量也贡献活动判定",
              EngineTree.active(curCPU: [tNative: 9_400_000_000], curGPU: [tNative: 50_000_000],
                                prevCPU: [tNative: 9_400_000_000], prevGPU: [tNative: 0],
                                threshold: 0.03).contains(tNative))
        check("增量低于阈值不算（口径不放宽）",
              EngineTree.active(curCPU: [tNative: 9_010_000_000], curGPU: [:],
                                prevCPU: [tNative: 9_000_000_000], prevGPU: [:], threshold: 0.03).isEmpty)

        // 子引擎内端口归并：外层已认领整棵树时，后代监听的端口不另起行
        let mergeIn = EngineTree.innerPorts(holderByPort: [39_100: tOuter, 39_101: tFront], ppid: fullTree)
        check("外层已认领 ⇒ 后代监听的内层端口被归并（不产出第二行）", mergeIn == Set([39_101]))
        check("归并只看树归属、不依赖端口号大小/扫描顺序（内层端口号更小也归并）",
              EngineTree.innerPorts(holderByPort: [200: tOuter, 100: tFront], ppid: fullTree) == Set([100]))
        check("独立引擎（端口 holder 无祖先 holder）的端口不归并",
              EngineTree.innerPorts(holderByPort: [39_100: tOuter, 40_001: 99_100], ppid: fullTree).isEmpty)
        check("同一进程监听多个端口不算内层",
              EngineTree.innerPorts(holderByPort: [39_100: tOuter, 39_102: tOuter], ppid: fullTree).isEmpty)

        // ---- G372：收起态运行状态点（转速 / 拖尾 / 光晕纯函数）----
        let dotR30 = dashDotRevs(kind: .chat, speed: 30)
        let dotR100 = dashDotRevs(kind: .chat, speed: 100)
        let dotR300 = dashDotRevs(kind: .chat, speed: 300)
        check("状态点：转速随速度单调加快（30 < 100 < 300 tok/s）", dotR30 < dotR100 && dotR100 < dotR300)
        check("状态点：转速封顶 1 圈/秒、最慢 6 秒/圈",
              dashDotRevs(kind: .chat, speed: 1e9) <= 1.0 + 1e-9 && dashDotRevs(kind: .chat, speed: 0.0001) >= 1.0 / 6.0 - 1e-6)
        check("状态点：测不到速度 ⇒ 3 秒/圈", abs(dashDotRevs(kind: .chat, speed: nil) - 1.0 / 3.0) < 1e-6)
        check("状态点：prefill 3000 比 decode 30 转得快", dashDotRevs(kind: .prefill, speed: 3000) > dotR30)
        check("状态点：媒体步/秒单调（0.2 < 1.0）", dashDotRevs(kind: .media, speed: 0.2) < dashDotRevs(kind: .media, speed: 1.0))
        check("状态点：拖尾随转速变长", dashDotTailAngle(revs: 0.5) > dashDotTailAngle(revs: 0.2))
        check("状态点：拖尾封顶 1.2 rad", dashDotTailAngle(revs: 9.0) <= 1.2 + 1e-9)
        check("状态点：光晕随转速增强 0..1",
              dashDotGlow(revs: 1.0) > dashDotGlow(revs: 0.3) && dashDotGlow(revs: 1.0) <= 1.0 + 1e-9 && dashDotGlow(revs: 1.0 / 6.0) <= 1e-6)
        check("状态点：轨道在环内缘内侧（37.5 + 2.7 < 42）",
              DashMemArchView.dotOrbitBase + DashMemArchView.dotRadiusBase < 50 - 16 / 2)
        check("状态点：回位缓动 smoothstep 单调且端点固定（G373）",
              dashDotReturnEase(0) == 0 && abs(dashDotReturnEase(1) - 1) < 1e-9
              && abs(dashDotReturnEase(0.5) - 0.5) < 1e-9 && dashDotReturnEase(0.25) < dashDotReturnEase(0.75))
        check("状态点：回位缓动夹在 0..1（长帧/越界不回弹）", dashDotReturnEase(-1) == 0 && dashDotReturnEase(2) == 1)

        // ---- G374：读数主次关系范式（3 位显示 / 首位大其余 60% / 文字与单位 60%）----
        check("读数：28.0 保持 3 位（2 位整数+1 位小数）", Readout.value3(28.0).num == "28.0" && Readout.value3(28.0).suffix == "")
        check("读数：118.3 → 118（3 位整数无小数）", Readout.value3(118.3).num == "118")
        check("读数：3 → 3.00（1 位整数+2 位小数）", Readout.value3(3.0).num == "3.00")
        check("读数：2140 → 2.1K", Readout.value3(2140).num == "2.1" && Readout.value3(2140).suffix == "K")
        check("读数：12345 → 12.3K、123456 → 123K", Readout.value3(12345).num == "12.3" && Readout.value3(123456).num == "123")
        check("读数：1234567 → 1.2M", Readout.value3(1_234_567).num == "1.2" && Readout.value3(1_234_567).suffix == "M")
        check("读数：999.6 进位跨档 → 1.0K（不超 3 位）", Readout.value3(999.6).num == "1.0" && Readout.value3(999.6).suffix == "K")
        check("读数：计数保持整数（42 次 / 3 路）", Readout.count(42).num == "42" && Readout.count(3).num == "3")
        let ra = Readout.attributed([.text("驻 "), .number("28.0"), .text("G")], size: 13, weight: .semibold, color: DS.ink)
        let rs = (0..<ra.length).map { (ra.attribute(.font, at: $0, effectiveRange: nil) as? NSFont)?.pointSize ?? 0 }
        check("读数：文字/单位/数字其余位 60%、首位 100%（底部同基线）",
              rs.count == 7 && abs(rs[0] - 7.8) < 0.01 && abs(rs[2] - 13) < 0.01 && abs(rs[3] - 7.8) < 0.01 && abs(rs[6] - 7.8) < 0.01)
        check("读数：小字号比例 = 0.60", abs(Readout.smallRatio - 0.60) < 1e-9)

        SupportDir.override = nil

        print("")
        print(fail == 0 ? "全部通过：\(pass) 条" : "失败 \(fail) 条 / 共 \(pass + fail) 条")
        return fail == 0 ? 0 : 1
    }
}
