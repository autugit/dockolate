// ============================================================
// ProviderKeys：对外接入的 API Key 存储与校验（G286 · P1-A 后端）
// ============================================================
//
// 设计：30_scratch/G285_P1_provider_design_v1.md §3 / §4 / §6，G333（2026-12-24 用户令）修订存储口径。
//   · token 形态：`dk_` + 24 随机字节的 base64url（去 `=`）＝ 35 字符。
//   · 存储（G333 · 2026-12-24 用户裁定）：内部使用、方便为主 ⇒ **明文与 SHA256 并存**（`plaintext` 字段，
//     文件 0600、原子写、留备份）。GUI 常显完整明文、不再有「只显示一次」的弹窗；`authenticate` 仍只比 hash。
//   · 旧文件（version 1，无 `plaintext`）：`revokedAt == nil && lastUsedAt == nil`（从没用过）的旧 Key 在
//     `load()` 时自动重签发补明文（旧明文从未落盘/从未被用户拿到）；已用过的旧 Key 不静默换钥，
//     留给 `reissuePlaintext(id:)` / `--keys reissue <id>` 显式重签；已吊销条目不动。
//   · mtime 缓存：文件变了重读 —— 吊销/新建即时生效，不用重启 hub（与 registry 同哲学）。
//   · GUI（P1-B）与 `--keys` CLI 共用这一个模块，不各写一套。

import Foundation
import CryptoKit
import Security

// MARK: - 数据形状

enum KeyScope: String {
    case inference   // 对话 / 语音 / 生图 / 视频 / 模型目录
    case admin       // 另含 /v1/hub/status 与 /v1/hub/ensure
}

struct KeyEntry {
    var id: String            // k_ + 8 hex（展示/索引用，⛔ 不是密钥本体）
    var name: String
    var prefix: String         // 明文前 10 字符
    var hash: String           // sha256(token) 的 64 位小写 hex（authenticate 只比它）
    var createdAt: String      // ISO8601
    var lastUsedAt: String?
    var revokedAt: String?     // 非 nil = 已吊销
    var scope: KeyScope
    var models: [String]       // ["*"] = 全部；否则对外 id 白名单
    var allowSwap: Bool        // false = 目标模型未就绪时不触发 ensure/切换，直接 409
    /// G333：明文 Key（内部使用，GUI 常显）。旧版 JSON 无此键 ⇒ nil；已吊销条目不回填。
    var plaintext: String? = nil
}

struct KeyStore {
    var version: Int = 2       // G333：v2 = 含 plaintext（parse 兼容 1/2）
    var keys: [KeyEntry] = []
}

enum RevokeResult {
    case revoked(KeyEntry)
    case alreadyRevoked(KeyEntry)
    case ambiguous(ids: [String])   // prefix 多义 ⇒ 列候选 id（CLI 退出码 2）
    case notFound(String)
}

// MARK: - 模块

enum ProviderKeys {
    static var path: String { SupportDir.path("provider-keys.json") }

    /// 自检 spy：writeAtomically0600 每落盘一次 +1（节流断言用）
    static var writeCount = 0

    private static var cache: KeyStore?
    private static var cacheMtime: Date?

    static func invalidateCache() { cache = nil; cacheMtime = nil }

    /// mtime 缓存：文件没变用缓存，变了重读；读不了/解析不了 ⇒ 空库（hub 不该因 keys 文件坏死掉）
    static func load() -> KeyStore {
        let p = path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: p),
              let mtime = attrs[.modificationDate] as? Date else {
            return KeyStore(version: 2, keys: [])
        }
        if let c = cache, let m = cacheMtime, m == mtime { return c }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return KeyStore(version: 2, keys: [])
        }
        var store = parse(root: root)
        // G333 旧文件迁移：只在确有变更时写盘（避免每次 load 都写 / 涨 writeCount）；
        // 写盘会 invalidateCache，这里随即用新 mtime 回填缓存，load → migrate → write 不成环。
        if migrateLegacy(&store) {
            try? writeAtomically0600(store)
            if let a2 = try? FileManager.default.attributesOfItem(atPath: p),
               let m2 = a2[.modificationDate] as? Date {
                cache = store
                cacheMtime = m2
            }
            return store
        }
        cache = store
        cacheMtime = mtime
        return store
    }

    /// G333 旧 Key 迁移：`revokedAt == nil && plaintext == nil && lastUsedAt == nil`（旧版、从未用过）
    /// ⇒ 自动重签发：新 token 写入 plaintext、prefix、hash（旧明文从未落盘、也从未被用户拿到）；
    /// 保留 id/name/scope/models/allowSwap/createdAt，lastUsedAt 仍 nil。
    /// 已用过的旧 Key（lastUsedAt != nil）不静默换钥（会打断正在用它的客户端）⇒ 留给显式重签；
    /// 已吊销条目不动。返回是否有变更。
    static func migrateLegacy(_ store: inout KeyStore) -> Bool {
        var changed = false
        for i in store.keys.indices {
            let k = store.keys[i]
            guard k.revokedAt == nil, k.plaintext == nil, k.lastUsedAt == nil else { continue }
            let token = generateToken()
            store.keys[i].plaintext = token
            store.keys[i].prefix = String(token.prefix(10))
            store.keys[i].hash = sha256Hex(token)
            changed = true
        }
        if changed { store.version = 2 }
        return changed
    }

    static func parse(root: [String: Any]) -> KeyStore {
        var keys: [KeyEntry] = []
        for raw in (root["keys"] as? [[String: Any]]) ?? [] {
            guard let id = raw["id"] as? String, !id.isEmpty else { continue }
            let ptRaw = raw["plaintext"] as? String
            keys.append(KeyEntry(
                id: id,
                name: (raw["name"] as? String) ?? "",
                prefix: (raw["prefix"] as? String) ?? "",
                hash: (raw["hash"] as? String) ?? "",
                createdAt: (raw["createdAt"] as? String) ?? "",
                lastUsedAt: raw["lastUsedAt"] as? String,
                revokedAt: raw["revokedAt"] as? String,
                scope: KeyScope(rawValue: (raw["scope"] as? String) ?? "") ?? .inference,
                models: (raw["models"] as? [String]) ?? ["*"],
                allowSwap: (raw["allowSwap"] as? Bool) ?? false,
                plaintext: (ptRaw?.isEmpty == false) ? ptRaw : nil))
        }
        return KeyStore(version: (root["version"] as? NSNumber)?.intValue ?? 1, keys: keys)
    }

    static func serialize(_ store: KeyStore) -> Data {
        let keys: [[String: Any]] = store.keys.map { k in
            var o: [String: Any] = [
                "id": k.id, "name": k.name, "prefix": k.prefix, "hash": k.hash,
                "createdAt": k.createdAt, "scope": k.scope.rawValue,
                "models": k.models, "allowSwap": k.allowSwap,
            ]
            o["lastUsedAt"] = k.lastUsedAt ?? NSNull()
            o["revokedAt"] = k.revokedAt ?? NSNull()
            o["plaintext"] = k.plaintext ?? NSNull()
            return o
        }
        return (try? JSONSerialization.data(withJSONObject: ["version": store.version, "keys": keys],
                                            options: [.prettyPrinted, .withoutEscapingSlashes]))
            ?? Data("{}".utf8)
    }

    // ---------- 生成与校验 ----------

    static func sha256Hex(_ s: String) -> String {
        let d = SHA256.hash(data: Data(s.utf8))
        return d.map { String(format: "%02x", $0) }.joined()
    }

    /// `dk_` + base64url(24 随机字节) 去 `=` ⇒ 恰好 32 字符主体；SecRandom 失败退 arc4random_buf
    static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        let st = SecRandomCopyBytes(nil, bytes.count, &bytes)
        if st != errSecSuccess {
            arc4random_buf(&bytes, bytes.count)
        }
        // base64url：标准 base64 字符表换 `-`/`_`、去 `=` 填充（24 字节 ⇒ 恰好 32 字符，本就无填充）
        let body = Data(bytes).base64EncodedString(options: [])
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "dk_" + body
    }

    private static func randomHex(_ n: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: n)
        if SecRandomCopyBytes(nil, bytes.count, &bytes) != errSecSuccess { arc4random_buf(&bytes, bytes.count) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func iso8601(_ d: Date = Date()) -> String { ISO8601DateFormatter().string(from: d) }

    private static func iso8601Date(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }

    /// 创建：返回（条目，完整明文 token）。重名不拒绝（name 只是标签），id 保证唯一。
    static func create(name: String, scope: KeyScope, models: [String], allowSwap: Bool) -> (KeyEntry, String) {
        var store = load()
        let token = generateToken()
        var id = ""
        repeat { id = "k_" + randomHex(4) } while store.keys.contains { $0.id == id }
        let entry = KeyEntry(id: id, name: name, prefix: String(token.prefix(10)),
                             hash: sha256Hex(token), createdAt: iso8601(), lastUsedAt: nil,
                             revokedAt: nil, scope: scope,
                             models: models.isEmpty ? ["*"] : models, allowSwap: allowSwap,
                             plaintext: token)
        store.keys.append(entry)
        try? writeAtomically0600(store)
        return (entry, token)
    }

    /// G333 显式重签明文（旧版已用过的 Key 没有明文可恢复 ⇒ 发同 id 新 token，旧 token 立即失效）。
    /// 生成新 token / 更新 plaintext·prefix·hash，清 lastUsedAt；找不到或已吊销 ⇒ nil。
    static func reissuePlaintext(id: String) -> (KeyEntry, String)? {
        var store = load()
        guard let idx = store.keys.firstIndex(where: { $0.id == id }),
              store.keys[idx].revokedAt == nil else { return nil }
        let token = generateToken()
        store.keys[idx].plaintext = token
        store.keys[idx].prefix = String(token.prefix(10))
        store.keys[idx].hash = sha256Hex(token)
        store.keys[idx].lastUsedAt = nil
        let entry = store.keys[idx]
        try? writeAtomically0600(store)
        return (entry, token)
    }

    /// 校验：SHA256(token) 与未吊销条目逐一比对（摘要定长，直接 == 即可）。
    /// 命中顺带更新 lastUsedAt —— 同一 key 5 分钟内最多落盘一次（节流）。
    static func authenticate(token: String) -> KeyEntry? {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let h = sha256Hex(t)
        var store = load()
        guard let idx = store.keys.firstIndex(where: { $0.hash == h && $0.revokedAt == nil }) else { return nil }
        if let last = iso8601Date(store.keys[idx].lastUsedAt),
           Date().timeIntervalSince(last) < 300 {
            return store.keys[idx]
        }
        store.keys[idx].lastUsedAt = iso8601()
        try? writeAtomically0600(store)
        return store.keys[idx]
    }

    /// 吊销：id 精确优先；否则 prefix 命中（多条 ⇒ ambiguous 列候选）。已吊销不重复写。
    static func revoke(idOrPrefix: String) -> RevokeResult {
        let q = idOrPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return .notFound(q) }
        var store = load()
        if let idx = store.keys.firstIndex(where: { $0.id == q }) {
            if store.keys[idx].revokedAt != nil { return .alreadyRevoked(store.keys[idx]) }
            store.keys[idx].revokedAt = iso8601()
            let e = store.keys[idx]
            try? writeAtomically0600(store)
            return .revoked(e)
        }
        let hits = store.keys.filter { $0.prefix == q }
        if hits.count > 1 { return .ambiguous(ids: hits.map { $0.id }) }
        if let e = hits.first {
            if e.revokedAt != nil { return .alreadyRevoked(e) }
            if let idx = store.keys.firstIndex(where: { $0.id == e.id }) {
                store.keys[idx].revokedAt = iso8601()
                try? writeAtomically0600(store)
            }
            return .revoked(e)
        }
        return .notFound(q)
    }

    static func rename(id: String, name: String) -> Bool {
        var store = load()
        guard let idx = store.keys.firstIndex(where: { $0.id == id }) else { return false }
        store.keys[idx].name = name
        try? writeAtomically0600(store)
        return true
    }

    // ---------- 落盘（0600 + 原子 + 备份留 10 份） ----------

    @discardableResult
    static func writeAtomically0600(_ store: KeyStore) throws -> Bool {
        SupportDir.ensure()
        let p = path
        var s = store
        s.version = 2   // G333：凡落盘即 v2（含 plaintext 字段语义）
        if FileManager.default.fileExists(atPath: p) {
            let stamp = iso8601().replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
            try? FileManager.default.copyItem(atPath: p, toPath: p + ".bak." + stamp)
            // 只留最近 10 份备份（照 HubRegistry.savePolicy 的模式）
            let dir = (p as NSString).deletingLastPathComponent
            let base = (p as NSString).lastPathComponent + ".bak."
            if let olds = try? FileManager.default.contentsOfDirectory(atPath: dir) {
                let baks = olds.filter { $0.hasPrefix(base) }.sorted(by: >).dropFirst(10)
                for b in baks { try? FileManager.default.removeItem(atPath: dir + "/" + b) }
            }
        }
        try serialize(s).write(to: URL(fileURLWithPath: p), options: .atomic)
        // .atomic 经临时文件换名，权限不保证 ⇒ 写后补 chmod 0600
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p)
        writeCount += 1
        invalidateCache()
        return true
    }
}

// MARK: - CLI（`--keys list|create|reissue|revoke|rename`；设计 §6）

enum ProviderKeysCLI {
    static let usage = """
    Dockolate --keys list [--json]            # 明文直接显示（已吊销显示 —）
    Dockolate --keys create <名字> [--scope inference|admin] [--models id1,id2|*] [--allow-swap]
    Dockolate --keys reissue <id>             # 重签明文（旧 Key 立即失效）
    Dockolate --keys revoke <id|prefix>
    Dockolate --keys rename <id> <新名字>
    退出码：0 成功｜2 用法/歧义｜3 找不到｜1 IO 失败
    """

    static func run(arguments: [String]) -> Int32 {
        guard let idx = arguments.firstIndex(of: "--keys"), arguments.count > idx + 1 else {
            print(usage)
            return 2
        }
        let verb = arguments[idx + 1]
        let rest = Array(arguments.dropFirst(idx + 2))
        func opt(_ name: String) -> String? {
            if let a = rest.first(where: { $0.hasPrefix("--\(name)=") }) {
                return String(a.dropFirst(name.count + 3))
            }
            if let i = rest.firstIndex(of: "--\(name)"), i + 1 < rest.count { return rest[i + 1] }
            return nil
        }
        let positional = rest.filter { !$0.hasPrefix("--") }

        switch verb {
        case "list":
            let store = ProviderKeys.load()
            if rest.contains("--json") {
                let arr = store.keys.map { k -> [String: Any] in
                    ["id": k.id, "name": k.name, "prefix": k.prefix, "plaintext": k.plaintext ?? "",
                     "scope": k.scope.rawValue,
                     "models": k.models, "allowSwap": k.allowSwap,
                     "createdAt": k.createdAt, "lastUsedAt": k.lastUsedAt ?? "",
                     "revokedAt": k.revokedAt ?? ""]
                }
                let data = (try? JSONSerialization.data(withJSONObject: arr,
                                                        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
                    ?? Data("[]".utf8)
                print(String(decoding: data, as: UTF8.self))
                return 0
            }
            if store.keys.isEmpty {
                print("还没有 Key。用 --keys create <名字> 建一个。")
                return 0
            }
            print(["id", "name", "prefix", "key", "scope", "models", "allowSwap", "lastUsed", "状态"].joined(separator: "\t"))
            for k in store.keys {
                let models = k.models.contains("*") ? "全部" : "白名单 \(k.models.count) 个"
                let status = k.revokedAt == nil ? "有效" : "已吊销 \(k.revokedAt ?? "")"
                // G333：未吊销 Key 明文直接显示；已吊销显示 —（明文不回填、不展示）
                let shown = k.revokedAt == nil ? (k.plaintext ?? "—") : "—"
                print([k.id, k.name, k.prefix, shown, k.scope.rawValue, models,
                       k.allowSwap ? "是" : "否", k.lastUsedAt ?? "—", status].joined(separator: "\t"))
            }
            return 0

        case "create":
            guard let name = positional.first, !name.isEmpty else {
                print("create 需要名字：--keys create <名字>")
                return 2
            }
            let scopeWord = (opt("scope") ?? "inference").lowercased()
            guard let scope = KeyScope(rawValue: scopeWord) else {
                print("scope 只认 inference / admin（收到：\(scopeWord)）")
                return 2
            }
            var models: [String] = ["*"]
            if let m = opt("models"), !m.isEmpty {
                let parsed = m.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if !parsed.isEmpty { models = parsed }
            }
            let allowSwap = rest.contains("--allow-swap")
            let (_, token) = ProviderKeys.create(name: name, scope: scope, models: models, allowSwap: allowSwap)
            print("已创建「\(name)」（scope=\(scope.rawValue) · models=\(models.joined(separator: ",")) · allowSwap=\(allowSwap)）")
            print("Key: \(token)")
            print("存储: \(ProviderKeys.path) (0600，明文 + hash 并存；GUI 卡片常显)")
            return 0

        case "reissue":
            guard let id = positional.first, !id.isEmpty else {
                print("reissue 需要 <id>（见 --keys list）")
                return 2
            }
            guard let (e, token) = ProviderKeys.reissuePlaintext(id: id) else {
                print("没有可重签的 id（不存在或已吊销）：\(id)")
                return 3
            }
            print("已重签「\(e.name)」（\(e.id)）：新 Key 已写入存储，旧 Key 立即失效。")
            print("Key: \(token)")
            return 0

        case "revoke":
            guard let q = positional.first, !q.isEmpty else {
                print("revoke 需要 id 或 prefix")
                return 2
            }
            switch ProviderKeys.revoke(idOrPrefix: q) {
            case .revoked(let e):
                print("已吊销 \(e.id)「\(e.name)」（原创建于 \(e.createdAt)）")
                return 0
            case .alreadyRevoked(let e):
                print("\(e.id)「\(e.name)」已是吊销态（\(e.revokedAt ?? "")），不重复写")
                return 0
            case .ambiguous(let ids):
                print("「\(q)」歧义，候选 id：\(ids.joined(separator: ", "))")
                return 2
            case .notFound(let q2):
                print("没有这个 id / prefix：\(q2)")
                return 3
            }

        case "rename":
            guard positional.count >= 2 else {
                print("rename 需要 <id> <新名字>")
                return 2
            }
            if ProviderKeys.rename(id: positional[0], name: positional[1]) {
                print("已改名 \(positional[0]) → 「\(positional[1])」")
                return 0
            }
            print("没有这个 id：\(positional[0])")
            return 3

        default:
            print(usage)
            return 2
        }
    }
}