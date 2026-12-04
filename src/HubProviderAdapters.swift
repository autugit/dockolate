// ============================================================
// 适配层：把各家引擎的方言翻译成 hub 的标准面
// ============================================================
//
// 「所有服务都经由 hub 的标准面调用」——但引擎各有各的方言：
//   · Splash / Strata / mlx_vlm  → 已经是 OpenAI 方言（chat）
//   · whisper 端点               → POST /transcribe {"path": …}（不是 multipart）
//   · H3 (mlx-serve)             → POST /v1/video/generations（JSON，返回 base64 音视频）
//   · ComfyUI                    → 没有标准面，只有一条 env 驱动的出图脚本
// 方言在 registry 的 `api` 里**声明**（kind / path / command / env / out_dir），
// 这里只实现每种 kind 的执行方式——加一个新服务是改 registry，不是改这套代码。

import Foundation

enum HubJSON {
    /// 同步 POST/GET（本地回环，阻塞式；ASR / 视频这种长任务就是要等它算完）
    static func call(port: Int, path: String, method: String = "POST", body: Data? = nil,
                     headers: [String: String] = [:], timeout: TimeInterval = 600) -> (status: Int, data: Data)? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 30
        cfg.connectionProxyDictionary = [:]
        cfg.urlCache = nil
        let session = URLSession(configuration: cfg)
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        // 密钥注入：与 HubUpstreamRelay 同源——hub 登记的 key 覆盖客户端头，未登记透传。
        for (k, v) in engineAuthHeaders(port: port, apiKeys: EngineKeys.load(),
                                        env: ProcessInfo.processInfo.environment) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let body {
            req.httpBody = body
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        let sem = DispatchSemaphore(value: 0)
        var out: (Int, Data)?
        session.dataTask(with: req) { data, resp, _ in
            if let http = resp as? HTTPURLResponse {
                out = (http.statusCode, data ?? Data())
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 5)
        session.finishTasksAndInvalidate()
        return out
    }
}

// MARK: - multipart

struct HubMultipart {
    struct FilePart {
        var field: String
        var filename: String
        var data: Data
    }

    var fields: [String: String] = [:]
    var files: [FilePart] = []

    static func parse(body: Data, contentType: String) -> HubMultipart? {
        guard let boundaryRange = contentType.range(of: "boundary=") else { return nil }
        var boundary = String(contentType[boundaryRange.upperBound...])
        if boundary.hasPrefix("\"") { boundary = boundary.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        if let semi = boundary.firstIndex(of: ";") { boundary = String(boundary[..<semi]) }
        let delimiter = Data(("--" + boundary).utf8)
        var result = HubMultipart()

        // 按 boundary 切段（二进制安全：用 Data 的 range 查找，不转字符串）
        var parts: [Data] = []
        var searchStart = body.startIndex
        while let r = body.range(of: delimiter, in: searchStart..<body.endIndex) {
            if r.lowerBound > searchStart {
                parts.append(body.subdata(in: searchStart..<r.lowerBound))
            }
            searchStart = r.upperBound
        }
        let headerSep = Data("\r\n\r\n".utf8)
        let crlf = Data("\r\n".utf8)
        for raw in parts {
            var chunk = raw
            if chunk.starts(with: crlf) { chunk = Data(chunk.dropFirst(2)) }
            guard let hs = chunk.range(of: headerSep) else { continue }
            let headText = String(decoding: chunk[..<hs.lowerBound], as: UTF8.self)
            var content = chunk.subdata(in: hs.upperBound..<chunk.endIndex)
            if content.count >= 2, content.suffix(2).elementsEqual(crlf) {
                content = Data(content.dropLast(2))
            }
            var name = ""
            var filename: String? = nil
            for line in headText.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("content-disposition") {
                name = value(of: "name", in: line) ?? ""
                filename = value(of: "filename", in: line)
            }
            guard !name.isEmpty else { continue }
            if let f = filename, !f.isEmpty {
                result.files.append(FilePart(field: name, filename: f, data: content))
            } else if let s = String(data: content, encoding: .utf8) {
                result.fields[name] = s
            }
        }
        return result
    }

    private static func value(of key: String, in header: String) -> String? {
        guard let r = header.range(of: key + "=\"") else { return nil }
        let rest = header[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }
}

// MARK: - 方言执行

enum HubAdapter {
    struct AudioResult {
        var ok: Bool
        var status: Int
        var payload: [String: Any]
        var note: String
    }

    /// whisper 端点：文件 → 引擎 /transcribe（JSON path）→ OpenAI 音频响应
    static func transcribe(model: ProviderModel, port: Int, multipart: HubMultipart,
                           timeout: TimeInterval = 900) -> AudioResult {
        guard let file = multipart.files.first else {
            return AudioResult(ok: false, status: 400,
                               payload: ["error": ["message": "请求里没有文件字段（期望 name=\"file\"）",
                                                   "type": "invalid_request_error"]],
                               note: "缺文件")
        }
        let ext = (file.filename as NSString).pathExtension.isEmpty ? "wav" : (file.filename as NSString).pathExtension
        let tmp = NSTemporaryDirectory() + "hub-asr-\(UUID().uuidString).\(ext)"
        do {
            try file.data.write(to: URL(fileURLWithPath: tmp))
        } catch {
            return AudioResult(ok: false, status: 500,
                               payload: ["error": ["message": "无法暂存上传文件：\(error.localizedDescription)",
                                                   "type": "server_error"]], note: tmp)
        }
        defer { try? FileManager.default.removeItem(atPath: tmp) }

        var body: [String: Any] = ["path": tmp]
        if let lang = multipart.fields["language"], !lang.isEmpty { body["language"] = lang }
        if let task = multipart.fields["task"], !task.isEmpty { body["task"] = task }
        if let wt = multipart.fields["word_timestamps"] {
            body["word_timestamps"] = ["true", "1", "yes"].contains(wt.lowercased())
        } else {
            body["word_timestamps"] = true
        }
        let path = model.api.path ?? "/transcribe"
        guard let json = try? JSONSerialization.data(withJSONObject: body) else {
            return AudioResult(ok: false, status: 500,
                               payload: ["error": ["message": "内部编码失败", "type": "server_error"]], note: "")
        }
        guard let (status, data) = HubJSON.call(port: port, path: path, body: json, timeout: timeout) else {
            return AudioResult(ok: false, status: 502,
                               payload: ["error": ["message": "引擎端口 \(port) 不可达", "type": "server_error"]],
                               note: "unreachable")
        }
        guard status == 200, let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            let text = String(decoding: data.prefix(400), as: UTF8.self)
            return AudioResult(ok: false, status: status == 200 ? 502 : status,
                               payload: ["error": ["message": "ASR 引擎返回 \(status)：\(text)",
                                                   "type": "server_error"]],
                               note: "engine \(status)")
        }
        // 引擎响应 → OpenAI：text 必有，verbose_json 才带 segments/language
        // whisper 端点不返回顶层 text（只有 segments），这里拼出来——客户端按 OpenAI 契约读书。
        var text = (obj["text"] as? String) ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let segs = obj["segments"] as? [[String: Any]] {
            text = segs.compactMap { $0["text"] as? String }
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var out: [String: Any] = ["text": text]
        if let lang = obj["language"] { out["language"] = lang }
        if let segs = obj["segments"] { out["segments"] = segs }
        if !model.id.isEmpty { out["model"] = model.id }
        return AudioResult(ok: true, status: 200, payload: out, note: "ok")
    }

    /// script 引擎：env 变量替换后跑命令，返回产出文件路径
    static func runScript(model: ProviderModel, vars: [String: String]) -> (ok: Bool, files: [String], log: String) {
        guard !model.api.command.isEmpty else {
            return (false, [], "registry 里「\(model.id)」没有声明 api.command")
        }
        var table = vars
        table["model"] = model.id
        let argv = model.api.command.map { substitute($0, table) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        var env = ProcessInfo.processInfo.environment
        env["NO_PROXY"] = "127.0.0.1,localhost,::1"
        env["no_proxy"] = "127.0.0.1,localhost,::1"
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        if env["PATH"] == nil { env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" }
        for (k, v) in model.api.env { env[k] = substitute(v, table) }
        p.environment = env
        let logPath = HubProviderLog.dir + "/provider-tool.log"
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        let fh = FileHandle(forWritingAtPath: logPath)
        fh?.seekToEndOfFile()
        fh?.write(Data("\n== \(Date()) \(model.id) ==\n\(argv.joined(separator: " "))\n".utf8))
        if let fh { p.standardOutput = fh; p.standardError = fh }
        do { try p.run() } catch {
            return (false, [], "无法执行：\(error.localizedDescription)")
        }
        let deadline = Date().addingTimeInterval(model.api.timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        var ok = true
        if p.isRunning {
            p.terminate()
            ok = false
        } else if p.terminationStatus != 0 {
            ok = false
        }
        let log = HubProc.tail(logPath, 1600)
        guard ok else { return (false, [], log) }

        // 找回产出：目录里以 prefix 开头、最近改动的文件（最多等 8s 落盘）
        guard let dir = model.api.outDir.map({ substitute($0, table) }) else { return (true, [], log) }
        let prefix = model.api.outPrefix.map { substitute($0, table) } ?? ""
        let deadline2 = Date().addingTimeInterval(8)
        while Date() < deadline2 {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir))?
                .filter { prefix.isEmpty || $0.hasPrefix(prefix) } ?? []
            var best: (String, Date)?
            for n in names {
                let full = dir + "/" + n
                if let attrs = try? FileManager.default.attributesOfItem(atPath: full),
                   let m = attrs[.modificationDate] as? Date,
                   Date().timeIntervalSince(m) < 3600,
                   best == nil || m > best!.1 {
                    best = (full, m)
                }
            }
            if let b = best { return (true, [b.0], log) }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return (true, [], log)
    }

    static func substitute(_ template: String, _ table: [String: String]) -> String {
        var out = template
        // 长键优先，避免 $w 吃掉 $width
        for key in table.keys.sorted(by: { $0.count > $1.count }) {
            out = out.replacingOccurrences(of: "$" + key, with: table[key] ?? "")
        }
        return out
    }
}
