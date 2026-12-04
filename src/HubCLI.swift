// ============================================================
// `--cli`：给 agent / 脚本 / 人用的一次性客户端
// ============================================================
//
// 为什么要有这一层：hub 的标准面是 HTTP（OpenAI 方言 + hub 自己的补充），但 shell 里的
// agent 不该为了「问一句本地模型」去手写 curl 与 JSON 拼装。这里把每个标准动作收成一个
// 动词，参数少、可组合、默认输出人能读的文本，`--json` 时才吐原始响应。
//
// 用法（端口取自 registry.provider.port，可用 --port= 覆盖）：
//   Dockolate --cli models [--json]
//   Dockolate --cli status
//   Dockolate --cli chat  --prompt "…" [--model M] [--system S] [--think off|low|medium|high]
//                         [--max-tokens N] [--stream] [--json]
//   Dockolate --cli asr   --file x.wav [--model M] [--language ar] [--json]
//   Dockolate --cli image --prompt "…" [--size 1280x704] [--model M] [--n 1] [--seed N] [--json]
//   Dockolate --cli video --prompt "…" [--size 640x384] [--frames 40] [--steps 6] [--json]
//   Dockolate --cli ensure  --model M      （本地判定，不经 HTTP）
//   Dockolate --cli release --model M
//   Dockolate --cli dsh-sync [--json]     registry → DSH cordis.patch.yml 生成块（只在有改动时写盘）

import Foundation

enum HubCLI {
    static func run(arguments: [String]) -> Int32 {
        guard let idx = arguments.firstIndex(of: "--cli"), arguments.count > idx + 1 else {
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
        func flag(_ name: String) -> Bool { rest.contains("--\(name)") }
        let catalog = ProviderCatalog.load()
        let port = Int(opt("port") ?? "") ?? catalog.config.port
        let asJSON = flag("json")

        switch verb {
        case "models":    return models(port: port, asJSON: asJSON)
        case "status":    return status(port: port, asJSON: asJSON)
        case "chat":      return chat(port: port, catalog: catalog, opt: opt, flag: flag, asJSON: asJSON)
        case "asr":       return asr(port: port, catalog: catalog, opt: opt, asJSON: asJSON)
        case "image":     return image(port: port, catalog: catalog, opt: opt, asJSON: asJSON)
        case "video":     return video(port: port, catalog: catalog, opt: opt, asJSON: asJSON)
        case "ensure":
            guard let m = opt("model") else { print("ensure 需要 --model"); return 2 }
            return HubEnsure.run(target: m, ask: false, forceSwitch: true, asJSON: asJSON)
        case "release":
            guard let m = opt("model") else { print("release 需要 --model"); return 2 }
            return HubEnsure.release(target: m, asJSON: asJSON)
        case "dsh-sync": return dshSync(catalog: catalog, asJSON: asJSON)
        case "help", "-h", "--help":
            print(usage)
            return 0
        default:
            print("未知动词：\(verb)\n\n" + usage)
            return 2
        }
    }

    static let usage = """
    Dockolate Hub · 本地模型统一入口

      --cli models  [--json]                     列出对外模型（含车道/是否可进选单/是否在跑）
      --cli status  [--json]                     供应商自述：目录、在途、最近一次 ensure、未登记占用
      --cli chat    --prompt "…" [--model M] [--system S] [--think off|low|medium|high]
                    [--max-tokens N] [--stream] [--json]
      --cli asr     --file <音频> [--model M] [--language ar] [--json]
      --cli image   --prompt "…" [--size WxH] [--model M] [--n 1] [--seed N] [--json]
      --cli video   --prompt "…" [--size WxH] [--frames N] [--steps N] [--model M] [--json]
      --cli ensure  --model M                    本地判定：现在能不能用（会按需切换）
      --cli release --model M                    卸载并等内存回收
      --cli dsh-sync [--json]                    registry → DSH cordis.patch.yml 生成块（幂等）

    通用：--port=<端口> 覆盖 registry.provider.port。退出码：0 成功 / 2 用法 / 3 hub 不可达 / 4 被占用。
    """

    /// `--cli dsh-sync`：registry → DSH cordis.patch.yml 生成块（只在有改动时写盘，幂等）。
    private static func dshSync(catalog: ProviderCatalog, asJSON: Bool) -> Int32 {
        guard let rep = HubDshSync.sync(catalog: catalog) else {
            print("registry 没配 provider.dsh_sync.file —— DSH 同步未启用")
            return 2
        }
        if asJSON {
            let obj: [String: Any] = ["path": rep.path, "changed": rep.changed,
                                      "models": rep.models, "note": rep.note]
            if let d = try? JSONSerialization.data(withJSONObject: obj,
                                                   options: [.prettyPrinted, .withoutEscapingSlashes]) {
                print(String(decoding: d, as: UTF8.self))
            }
            return 0
        }
        if rep.changed {
            print("✓ 已写 \(rep.path) —— \(rep.models.count) 个模型：\(rep.models.joined(separator: ", "))（\(rep.note)）")
        } else if rep.models.isEmpty && !rep.note.isEmpty {
            print("· \(rep.path) 未写：\(rep.note)")
        } else {
            print("= \(rep.path) 已是最新（\(rep.models.count) 个模型）")
        }
        return 0
    }

    // ---------- 基础 ----------

    private static func getJSON(port: Int, path: String) -> (Int, Data)? {
        HubJSON.call(port: port, path: path, method: "GET", timeout: 60)
    }

    private static func models(port: Int, asJSON: Bool) -> Int32 {
        guard let (status, data) = getJSON(port: port, path: "/v1/models") else {
            FileHandle.standardError.write(Data("hub 不可达（端口 \(port)）。先起：DockolateHub --serve\n".utf8))
            return 3
        }
        if asJSON {
            print(String(decoding: data, as: UTF8.self))
            return status == 200 ? 0 : 1
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else {
            print(String(decoding: data, as: UTF8.self))
            return 1
        }
        for r in rows {
            let x = (r["x_dockolate"] as? [String: Any]) ?? [:]
            let lane = (x["lane"] as? String) ?? "?"
            let selectable = (x["selectable"] as? Bool) == true ? "可选" : "仅后台"
            let running = (x["running"] as? Bool) == true ? "运行中" : "未加载"
            let ctx = (r["context_length"] as? NSNumber)?.intValue
            print([pad((r["id"] as? String) ?? "?", 42), pad(lane, 6), pad(selectable, 7),
                   pad(running, 8), ctx.map { "ctx \($0)" } ?? ""]
                    .joined(separator: " "))
        }
        return 0
    }

    /// 按「字符数」补空格（不能用 %s：Swift String 不是 C 字符串，参数会错位）
    private static func pad(_ s: String, _ width: Int) -> String {
        let n = s.count
        return n >= width ? s : s + String(repeating: " ", count: width - n)
    }

    private static func status(port: Int, asJSON: Bool) -> Int32 {
        guard let (status, data) = getJSON(port: port, path: "/v1/hub/status") else {
            FileHandle.standardError.write(Data("hub 不可达（端口 \(port)）\n".utf8))
            return 3
        }
        if asJSON || status != 200 {
            print(String(decoding: data, as: UTF8.self))
            return status == 200 ? 0 : 1
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return 1 }
        let p = (obj["provider"] as? [String: Any]) ?? [:]
        print("hub pid \(p["pid"] ?? "-") · \(p["host"] ?? "-"):\(p["port"] ?? "-") · 运行 \(p["uptime_sec"] ?? 0)s")
        print("默认模型 \(p["default_model"] ?? "-") · swap_on_select=\(p["swap_on_select"] ?? "-") · drain=\(p["swap_drain_seconds"] ?? "-")s")
        if let mem = obj["memory"] as? [String: Any] {
            print(String(format: "内存 已用 %@ / %@ GB · 可用 %@ GB（预留 %@）· 引擎驻留 %@ GB · 映射 %@ GB%@",
                         "\(mem["used_gb"] ?? "-")", "\(mem["total_gb"] ?? "-")",
                         "\(mem["available_gb"] ?? "-")", "\(mem["reserve_gb"] ?? "-")",
                         "\(mem["engines_resident_gb"] ?? "-")", "\(mem["engines_mapped_gb"] ?? "-")",
                         (mem["deduped"] as? Bool) == true ? " · 已去重口径" : ""))
        }
        for row in (obj["models"] as? [[String: Any]]) ?? [] {
            let id = (row["id"] as? String) ?? "?"
            let lane = (row["lane"] as? String) ?? "?"
            let running = (row["running"] as? Bool) == true ? "运行中" : "未加载"
            let inflight = (row["inflight"] as? NSNumber)?.intValue ?? 0
            var line = "  " + pad(id, 42) + " " + pad(lane, 5) + " " + pad(running, 7) + " 在途 \(inflight)"
            if let last = row["last_ensure"] as? [String: Any] {
                line += " · 最近 \(last["kind"] ?? "-") \(last["seconds"] ?? 0)s"
            }
            print(line)
        }
        for s in (obj["strays"] as? [String]) ?? [] { print("  ⚠ 未登记占用：\(s)") }
        return 0
    }

    // ---------- 对话 ----------

    private static func chat(port: Int, catalog: ProviderCatalog, opt: (String) -> String?,
                             flag: (String) -> Bool, asJSON: Bool) -> Int32 {
        guard let prompt = opt("prompt") else { print("chat 需要 --prompt"); return 2 }
        let model = opt("model") ?? catalog.defaultModel?.id ?? ""
        var messages: [[String: Any]] = []
        if let sys = opt("system"), !sys.isEmpty { messages.append(["role": "system", "content": sys]) }
        messages.append(["role": "user", "content": prompt])
        var body: [String: Any] = ["model": model, "messages": messages,
                                   "stream": flag("stream")]
        if let t = Int(opt("max-tokens") ?? "") { body["max_tokens"] = t }
        if let think = opt("think") { body["reasoning_effort"] = think }
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return 2 }

        if (body["stream"] as? Bool) == true {
            return streamChat(port: port, payload: payload)
        }
        guard let (status, data) = HubJSON.call(port: port, path: "/v1/chat/completions",
                                                body: payload, timeout: 1800) else {
            FileHandle.standardError.write(Data("hub 不可达（端口 \(port)）\n".utf8))
            return 3
        }
        if asJSON {
            print(String(decoding: data, as: UTF8.self))
            return status == 200 ? 0 : 1
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first,
              let msg = first["message"] as? [String: Any] else {
            print(String(decoding: data, as: UTF8.self))
            return status == 200 ? 1 : 1
        }
        if let reasoning = msg["reasoning_content"] as? String, !reasoning.isEmpty {
            print("[思考] \(reasoning)")
        }
        print((msg["content"] as? String) ?? "")
        if let usage = obj["usage"] as? [String: Any] {
            FileHandle.standardError.write(Data("usage: \(usage)\n".utf8))
        }
        return 0
    }

    private static func streamChat(port: Int, payload: Data) -> Int32 {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1800
        cfg.connectionProxyDictionary = [:]
        let printer = SSEPrinter()
        let session = URLSession(configuration: cfg, delegate: printer, delegateQueue: nil)
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions") else { return 2 }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = payload
        let sem = DispatchSemaphore(value: 0)
        printer.onFinish = { sem.signal() }
        session.dataTask(with: req).resume()
        _ = sem.wait(timeout: .now() + 1810)
        session.finishTasksAndInvalidate()
        return printer.failed ? 1 : 0
    }

    // ---------- 音频 ----------

    private static func asr(port: Int, catalog: ProviderCatalog, opt: (String) -> String?,
                            asJSON: Bool) -> Int32 {
        guard let path = opt("file") else { print("asr 需要 --file"); return 2 }
        guard let audio = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            print("读不到文件：\(path)")
            return 2
        }
        let model = opt("model") ?? catalog.models.first { $0.api.kind == .whisper }?.id
            ?? catalog.models.first { ($0.group ?? "") == "audio" }?.id ?? ""
        let boundary = "hub-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        if let lang = opt("language") { field("language", lang) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\((path as NSString).lastPathComponent)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        guard let (status, data) = HubJSON.call(
            port: port, path: "/v1/audio/transcriptions", body: body,
            headers: ["Content-Type": "multipart/form-data; boundary=\(boundary)"],
            timeout: 1800) else {
            FileHandle.standardError.write(Data("hub 不可达（端口 \(port)）\n".utf8))
            return 3
        }
        if asJSON {
            print(String(decoding: data, as: UTF8.self))
            return status == 200 ? 0 : 1
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            print(String(decoding: data, as: UTF8.self)); return 1
        }
        if let text = obj["text"] as? String { print(text) } else { print(String(decoding: data, as: UTF8.self)) }
        return status == 200 ? 0 : 1
    }

    // ---------- 出图 ----------

    private static func image(port: Int, catalog: ProviderCatalog, opt: (String) -> String?,
                              asJSON: Bool) -> Int32 {
        guard let prompt = opt("prompt") else { print("image 需要 --prompt"); return 2 }
        var body: [String: Any] = ["prompt": prompt, "size": opt("size") ?? "1280x704"]
        if let m = opt("model") { body["model"] = m }
        if let n = Int(opt("n") ?? "") { body["n"] = n }
        if let s = Int(opt("seed") ?? "") { body["seed"] = s }
        if let n = opt("negative") { body["negative_prompt"] = n }
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return 2 }
        guard let (status, data) = HubJSON.call(port: port, path: "/v1/images/generations",
                                                body: payload, timeout: 1800) else {
            FileHandle.standardError.write(Data("hub 不可达（端口 \(port)）\n".utf8))
            return 3
        }
        if asJSON { print(String(decoding: data, as: UTF8.self)); return status == 200 ? 0 : 1 }
        guard status == 200,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else {
            print(String(decoding: data, as: UTF8.self))
            return 1
        }
        for r in rows {
            if let p = r["path"] as? String { print(p) }
            else if let u = r["url"] as? String { print(u) }
        }
        if let x = obj["x_dockolate"] as? [String: Any], let secs = x["seconds"] as? NSNumber {
            FileHandle.standardError.write(Data(String(format: "用时 %.1fs\n", secs.doubleValue).utf8))
        }
        return 0
    }

    // ---------- 视频 ----------

    private static func video(port: Int, catalog: ProviderCatalog, opt: (String) -> String?,
                              asJSON: Bool) -> Int32 {
        guard let prompt = opt("prompt") else { print("video 需要 --prompt"); return 2 }
        let size = opt("size") ?? "640x384"
        let parts = size.split(separator: "x").compactMap { Int($0) }
        var body: [String: Any] = [
            "prompt": prompt,
            "width": parts.count == 2 ? parts[0] : 640,
            "height": parts.count == 2 ? parts[1] : 384,
            "num_frames": Int(opt("frames") ?? "") ?? 40,
            "steps": Int(opt("steps") ?? "") ?? 6,
            "turbo": true,
            "stream": false,
        ]
        if let m = opt("model") { body["model"] = m }
        if let s = Int(opt("seed") ?? "") { body["seed"] = s } else { body["seed"] = 42 }
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return 2 }
        guard let (status, data) = HubJSON.call(port: port, path: "/v1/video/generations",
                                                body: payload, timeout: 1800) else {
            FileHandle.standardError.write(Data("hub 不可达（端口 \(port)）\n".utf8))
            return 3
        }
        if asJSON { print(String(decoding: data, as: UTF8.self)) }
        else {
            let s = String(decoding: data, as: UTF8.self)
            print(s.count > 2000 ? String(s.prefix(2000)) + " …（省略 \(s.count - 2000) 字符，用 --json 拿全量）" : s)
        }
        return status == 200 ? 0 : 1
    }
}

/// SSE 增量打印（`--stream`）
final class SSEPrinter: NSObject, URLSessionDataDelegate {
    var onFinish: (() -> Void)?
    private(set) var failed = false
    private var buffer = Data()

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
        while let r = buffer.range(of: Data("\n".utf8)) {
            let line = String(decoding: buffer[..<r.lowerBound], as: UTF8.self)
            buffer.removeSubrange(..<r.upperBound)
            handle(line.trimmingCharacters(in: .whitespaces))
        }
    }

    private func handle(_ line: String) {
        guard line.hasPrefix("data:") else { return }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return }
        guard let data = payload.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { return }
        if let delta = first["delta"] as? [String: Any] {
            if let c = delta["content"] as? String { print(c, terminator: ""); fflush(stdout) }
            if let r = delta["reasoning_content"] as? String { FileHandle.standardError.write(Data(r.utf8)) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error != nil { failed = true }
        print("")
        onFinish?()
    }
}
