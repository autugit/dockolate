// ============================================================
// 供应商核心（纯逻辑）：registry → 对外模型目录 / 路由判据
// ============================================================
//
// 设计见 docs/中枢供应商_设计v1.md。这一层**不碰网络、不碰进程**：
// 把 registry.json 译成「供应商视角的模型目录」，并回答三个问题：
//   ① 这次请求要哪个模型（别名 / 后缀思考档 / 未知回落）
//   ② 它在哪条车道（main 互斥 / aux 隐式）
//   ③ 思考档怎么落成模板参数
// 所有判据都能在 --self-test-manager 里用合成数据断言，不依赖本机真跑着哪个引擎。

import Foundation

// MARK: - 车道

enum ProviderLane: String {
    case main   // 互斥：出现在选单里；换模型 = 切换
    case aux    // 不互斥：不进选单；谁要谁用，就地拉起
}

/// 车道判据（用户令：互斥的大模型进选单，不互斥的小模型隐式后台调用）。
///
/// 显式 `lane` 优先；否则 `mutex_with` 非空即 main；再否则 `group == "main"` 算 main。
/// 只按声明判断，不从模型名/体积推断——推断会在加新模型时悄悄改道。
func providerLane(mutexWith: [String], group: String?, explicit: String?) -> ProviderLane {
    switch (explicit ?? "").lowercased() {
    case "main": return .main
    case "aux", "auxiliary", "side": return .aux
    default: break
    }
    if !mutexWith.isEmpty { return .main }
    if (group ?? "").lowercased() == "main" { return .main }
    return .aux
}

// MARK: - 模型

/// 该模型背后的「接口形态」。hub 对外的标准面固定，引擎的方言在这里声明，不在代码里硬编码。
struct ProviderAPI {
    enum Kind: String {
        case chat          // OpenAI /v1/chat/completions（Splash / Strata / mlx_vlm）
        case whisper       // 文件 → 引擎 /transcribe（JSON path），hub 翻译成 OpenAI 音频响应
        case passthrough   // 同路径 JSON 透传（H3 的 /v1/video/generations）
        case script        // 跑一条命令（env 驱动），产出文件（ComfyUI 文生图）
    }
    var kind: Kind = .chat
    var path: String? = nil            // 引擎侧路径（whisper 默认 /transcribe；passthrough 缺省同请求路径）
    var command: [String] = []          // script：argv（支持 $变量 替换）
    var env: [String: String] = [:]     // script：env（值里的 $变量 会替换）
    var readyPath: String? = nil        // 就绪判据：HTTP 2xx 才算就绪（缺省按端口可连）
    var outDir: String? = nil           // script：产出目录
    var outPrefix: String? = nil        // script：产出文件名前缀（替换后）
    var timeout: Double = 1200
}

struct ProviderModel {
    var id: String
    var aliases: [String] = []
    var title: String? = nil
    var summary: String? = nil
    var engine: String? = nil
    var recipe: String? = nil
    var port: Int? = nil
    var group: String? = nil
    var lane: ProviderLane = .aux
    var exposed: Bool = true              // 进 /v1/models
    var resident: Bool = true
    var priority: Int = 0
    var contextWindow: Int? = nil
    var maxTokens: Int? = nil
    var input: [String] = []
    var thinkingMap: [String: String?] = [:]   // 档位 → 模板档；nil 值 = 关思考
    var defaultThink: String? = nil
    var upstreamModel: String? = nil
    var mutexWith: [String] = []
    var api = ProviderAPI()

    /// 客户端选单里该出现的模型：对外 + main 车道
    var selectable: Bool { exposed && lane == .main }
}

// MARK: - 配置与目录

struct ProviderConfig {
    var host: String = "127.0.0.1"
    var port: Int = 8010
    var defaultModel: String? = nil
    var swapOnSelect: Bool = true
    var swapDrainSeconds: Double = 25
    var auxLazyStart: Bool = true
    /// `/v1/models` 的菜单口径：`selectable`（缺省，只给 main 车道选单子集）| `exposed`（旧全量，main+aux）
    var catalogScope: String = "selectable"
}

struct ProviderCatalog {
    var models: [ProviderModel] = []
    var config = ProviderConfig()
    var source: String = "absent"

    func model(id: String) -> ProviderModel? {
        models.first { $0.id == id }
    }

    var selectable: [ProviderModel] { models.filter { $0.selectable } }

    var defaultModel: ProviderModel? {
        if let d = config.defaultModel, let m = model(id: d) { return m }
        // 没有显式默认：取优先级最高的 main（再退第一个对外模型）
        let mains = models.filter { $0.exposed && $0.lane == .main }
        return mains.max(by: { $0.priority < $1.priority }) ?? models.first { $0.exposed }
    }

    static func load(path: String = SupportDir.registry) -> ProviderCatalog {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderCatalog(source: "absent")
        }
        return parse(root: root, source: path)
    }

    /// 从 registry 根对象解析（自检直接用合成 JSON 走这条）
    static func parse(root: [String: Any], source: String = "memory") -> ProviderCatalog {
        var cat = ProviderCatalog(source: source)
        if let p = root["provider"] as? [String: Any] {
            if let v = p["host"] as? String, !v.isEmpty { cat.config.host = v }
            if let v = (p["port"] as? NSNumber)?.intValue { cat.config.port = v }
            if let v = p["default_model"] as? String, !v.isEmpty { cat.config.defaultModel = v }
            if let v = p["swap_on_select"] as? Bool { cat.config.swapOnSelect = v }
            if let v = (p["swap_drain_seconds"] as? NSNumber)?.doubleValue { cat.config.swapDrainSeconds = v }
            if let v = p["aux_lazy_start"] as? Bool { cat.config.auxLazyStart = v }
            if let v = p["catalog_scope"] as? String, !v.isEmpty { cat.config.catalogScope = v.lowercased() }
        }
        for raw in (root["models"] as? [[String: Any]]) ?? [] {
            guard let id = raw["id"] as? String, !id.isEmpty else { continue }
            var m = ProviderModel(id: id)
            m.aliases = (raw["aliases"] as? [String]) ?? []
            m.title = raw["title"] as? String
            m.summary = raw["summary"] as? String
            m.engine = raw["engine"] as? String
            m.recipe = raw["recipe"] as? String
            m.port = (raw["port"] as? NSNumber)?.intValue
            m.group = raw["group"] as? String
            m.exposed = (raw["exposed"] as? Bool) ?? true
            m.resident = (raw["resident"] as? Bool) ?? true
            m.priority = (raw["priority"] as? NSNumber)?.intValue ?? 0
            m.contextWindow = (raw["context_window"] as? NSNumber)?.intValue
            m.maxTokens = (raw["max_tokens"] as? NSNumber)?.intValue
            m.input = (raw["input"] as? [String]) ?? []
            m.mutexWith = (raw["mutex_with"] as? [String]) ?? []
            m.upstreamModel = raw["upstream_model"] as? String
            if let t = raw["thinking"] as? [String: Any] {
                m.defaultThink = t["default"] as? String
                if let map = t["map"] as? [String: Any] {
                    for (k, v) in map {
                        // NSNull = 该档位关思考（模板里是 null）
                        m.thinkingMap[k.lowercased()] = (v as? String)
                    }
                }
            }
            if let a = raw["api"] as? [String: Any] {
                if let k = a["kind"] as? String, let kind = ProviderAPI.Kind(rawValue: k) { m.api.kind = kind }
                m.api.path = a["path"] as? String
                m.api.command = (a["command"] as? [String]) ?? []
                m.api.env = (a["env"] as? [String: String]) ?? [:]
                m.api.readyPath = a["ready_path"] as? String
                m.api.outDir = a["out_dir"] as? String
                m.api.outPrefix = a["out_prefix"] as? String
                if let t = (a["timeout"] as? NSNumber)?.doubleValue { m.api.timeout = t }
            }
            m.lane = providerLane(mutexWith: m.mutexWith, group: m.group, explicit: raw["lane"] as? String)
            cat.models.append(m)
        }
        return cat
    }
}

// MARK: - 名字解析（别名 / 后缀思考档 / 未知回落）

/// 名字后缀能表达的档位（与旧网关同一张表，老配置不改）。
let providerThinkLevels: [String] = ["off", "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]

struct ProviderResolution {
    var model: ProviderModel
    var thinkFromName: String? = nil
    var matchedBy: String = "id"       // id / alias / contains / default
}

extension ProviderCatalog {
    /// `q27u` / `…-off` / 大小写不一致 / 带前缀的怪名字都归一到一个模型；不认识的返回 nil。
    func resolve(_ requested: String) -> ProviderResolution? {
        let raw = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if let m = model(id: raw) { return ProviderResolution(model: m) }
        let lower = raw.lowercased()
        if let m = models.first(where: { $0.id.lowercased() == lower }) {
            return ProviderResolution(model: m, matchedBy: "id")
        }
        if let hit = models.first(where: { m in m.aliases.contains { $0.lowercased() == lower } }) {
            return ProviderResolution(model: hit, matchedBy: "alias")
        }
        // 后缀思考档：`xxx-off` / `xxx_high`
        let (base, level) = providerSplitThinkSuffix(raw)
        if level != nil {
            if let m = model(id: base) { return ProviderResolution(model: m, thinkFromName: level, matchedBy: "id") }
            let bl = base.lowercased()
            if let m = models.first(where: { $0.id.lowercased() == bl }) {
                return ProviderResolution(model: m, thinkFromName: level, matchedBy: "id")
            }
            if let m = models.first(where: { m in m.aliases.contains { $0.lowercased() == bl } }) {
                return ProviderResolution(model: m, thinkFromName: level, matchedBy: "alias")
            }
        }
        // 兜底：子串最长命中（`my-fn-lane` 这种）——与旧网关一致
        var best: (len: Int, model: ProviderModel)?
        for m in models {
            var pats = [m.id] + m.aliases
            pats.append(contentsOf: m.aliases.map { $0 })
            for p in pats where !p.isEmpty {
                if lower.contains(p.lowercased()) {
                    if best == nil || p.count > best!.len { best = (p.count, m) }
                }
            }
        }
        if let b = best { return ProviderResolution(model: b.model, thinkFromName: level, matchedBy: "contains") }
        return nil
    }
}

func providerSplitThinkSuffix(_ name: String) -> (String, String?) {
    let low = name.lowercased()
    for sep in ["-", "_"] {
        // 长档位优先：`xhigh` 不能被 `high` 抢先
        for level in providerThinkLevels.sorted(by: { $0.count > $1.count }) {
            let suffix = sep + level
            if low.hasSuffix(suffix), name.count > suffix.count {
                return (String(name.dropLast(suffix.count)), level)
            }
        }
    }
    return (name, nil)
}

// MARK: - 思考档

struct ProviderThinkPlan {
    var enable: Bool
    var effort: String?      // 模板档 low / medium / xhigh；nil = 关思考
    var source: String       // 说明这段档位从哪来（日志用）
}

extension ProviderCatalog {
    /// 客户端给的思考档：顶层 `reasoning_effort` 或 `reasoning: {effort|enabled}`。
    static func wireEffort(_ payload: [String: Any]) -> String? {
        if let s = payload["reasoning_effort"] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty {
            return s.trimmingCharacters(in: .whitespaces).lowercased()
        }
        if let r = payload["reasoning"] as? [String: Any] {
            if let s = r["effort"] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty {
                return s.trimmingCharacters(in: .whitespaces).lowercased()
            }
            if let en = r["enabled"] as? Bool, en == false { return "none" }
        }
        return nil
    }

    /// 决定这次请求的思考档。返回 nil = 客户端已经自己给了 `chat_template_kwargs.enable_thinking`，
    /// 一律不覆盖（DSH 的档位优先）。
    static func thinkPlan(model: ProviderModel, nameLevel: String?, payload: [String: Any]) -> ProviderThinkPlan? {
        if let ctk = payload["chat_template_kwargs"] as? [String: Any], ctk["enable_thinking"] != nil {
            return nil
        }
        let wire = wireEffort(payload)
        let word = (wire ?? nameLevel ?? model.defaultThink ?? "medium").lowercased()
        let src = wire != nil ? "请求档位 \(word)" : (nameLevel != nil ? "名字后缀 \(word)" : "注册表默认 \(word)")
        // 模板只认 low / medium / xhigh；关思考 = nil
        let effort: String?
        if let mapped = model.thinkingMap[word] {
            effort = mapped
        } else {
            effort = ["low": "low", "medium": "medium", "high": "xhigh", "xhigh": "xhigh",
                      "max": "xhigh", "ultra": "xhigh", "minimal": "low"][word] ?? "medium"
        }
        return ProviderThinkPlan(enable: effort != nil, effort: effort, source: src)
    }
}

// MARK: - 切换判定

struct ProviderRunningModel {
    var id: String
    var port: Int?
    var pid: Int32? = nil
    var title: String = ""
}

struct ProviderSwapPlan {
    var targetRunning = false
    var blockers: [ProviderRunningModel] = []
    var strays: [String] = []
}

extension ProviderCatalog {
    /// 要拉起 target 时，谁挡路。互斥是**双向**的：对方点名我，也算冲突（与 --ensure 同一口径）。
    func swapPlan(target: ProviderModel, running: [ProviderRunningModel], strays: [String] = []) -> ProviderSwapPlan {
        var plan = ProviderSwapPlan()
        plan.strays = strays
        for r in running {
            if r.id == target.id { plan.targetRunning = true; continue }
            let other = model(id: r.id)
            let blocked = target.mutexWith.contains(r.id) || (other?.mutexWith.contains(target.id) ?? false)
            if blocked { plan.blockers.append(r) }
        }
        return plan
    }
}

// MARK: - /v1/models 载荷

extension ProviderCatalog {
    /// 对外目录。`isRunning` 由调用方注入（真实探测 / 自检里给合成值）。
    ///
    /// 两层契约（2026-12-05）：缺省只返回 **selectable 子集**（main 车道、exposed）——
    /// 通用客户端（Hermes 的模型发现、DSH 的「Fetch available models」）拿到的就是干净的选单；
    /// `scope: "exposed"` 恢复旧全量（main + aux 可发现）；
    /// 全量登记（含未 exposed 车道）只在 `/v1/hub/status`。
    func modelsPayload(scope: String? = nil, isRunning: (ProviderModel) -> Bool) -> [String: Any] {
        let s = (scope ?? "selectable").lowercased()
        var data: [[String: Any]] = []
        for m in models where (s == "exposed" ? m.exposed : m.selectable) {
            var entry: [String: Any] = [
                "id": m.id,
                "object": "model",
                "owned_by": "dockolate",
            ]
            if let c = m.contextWindow { entry["context_length"] = c }
            if let t = m.maxTokens { entry["max_tokens"] = t }
            if !m.input.isEmpty { entry["input_modalities"] = m.input }
            if !m.thinkingMap.isEmpty {
                entry["thinking"] = [
                    "supported": true,
                    "levels": ["off", "minimal", "low", "medium", "high", "xhigh"],
                    "default": m.defaultThink ?? "medium",
                ]
            }
            let running = isRunning(m)
            entry["local"] = ["resident": running, "summary": m.summary ?? m.title ?? ""]
            var x: [String: Any] = [
                "lane": m.lane.rawValue,
                "selectable": m.selectable,
                "exposed": m.exposed,
                "resident": m.resident,
                "running": running,
            ]
            if let g = m.group { x["group"] = g }
            if let p = m.port { x["port"] = p }
            if !m.mutexWith.isEmpty { x["mutex_with"] = m.mutexWith }
            if let r = m.recipe { x["recipe"] = r }
            entry["x_dockolate"] = x
            data.append(entry)
        }
        return ["object": "list", "data": data]
    }
}

// MARK: - 密钥注入（转发面）

/// 引擎鉴权头，三源优先级：engines.json `apiKeys[port]` > env `DOCKOLATE_KEY_<port>` > env `DOCKOLATE_KEY`。
/// 探测（EngineProbe）与转发注入（HubUpstreamRelay / HubJSON.call）同源。
/// 转发面用它**覆盖**客户端带来的 Authorization——app 侧可以零 key、只填 baseURL；
/// 端口没登记 key 时返回空字典，客户端头原样透传。
func engineAuthHeaders(port: Int, apiKeys: [Int: String], env: [String: String]) -> [String: String] {
    if let k = apiKeys[port], !k.isEmpty { return ["Authorization": "Bearer \(k)"] }
    if let k = env["DOCKOLATE_KEY_\(port)"], !k.isEmpty { return ["Authorization": "Bearer \(k)"] }
    if let k = env["DOCKOLATE_KEY"], !k.isEmpty { return ["Authorization": "Bearer \(k)"] }
    return [:]
}
