// ============================================================
// 供应商服务（`--serve`）：把 Dockolate（同一个 app 包里的中枢）变成那一个本地模型供应商
// ============================================================
//
// 设计：docs/中枢供应商_设计v1.md
//
// 一句话：OpenAI 兼容面在 hub 自己身上，目录/别名/上下文/思考档/互斥关系全部从 registry 派生。
//   · main 车道（互斥）：请求到达且目标未就绪 → **切换**（停占用者 → 等内存 → 起目标）
//   · aux 车道（不互斥）：请求到达且未就绪 → **就地拉起**，不动别人
//
// 这一层只做两件有副作用的事：跑配方命令（launch-*.sh）、写日志/状态文件。
// 它不托管引擎进程（引擎由启动器 detach），所以 hub 可以随时重启而不伤在跑的模型。

import Foundation
import Network

// MARK: - 日志

enum HubProviderLog {
    static var dir: String {
        let d = NSHomeDirectory() + "/Library/Logs/Dockolate"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }
    static var path: String { dir + "/provider.log" }

    private static let lock = NSLock()
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func write(_ message: String) {
        let line = "[\(stamp.string(from: Date()))] \(message)\n"
        lock.lock()
        defer { lock.unlock() }
        FileHandle.standardError.write(Data(line.utf8))
        let p = path
        if !FileManager.default.fileExists(atPath: p) {
            FileManager.default.createFile(atPath: p, contents: nil)
        }
        if let fh = FileHandle(forWritingAtPath: p) {
            fh.seekToEndOfFile()
            fh.write(Data(line.utf8))
            try? fh.close()
        }
    }

    /// 每次启动收一次旧日志（>4 MB 就滚一份 .1），免得长跑把盘填满
    static func rotateIfNeeded() {
        let p = path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: p),
              let size = attrs[.size] as? NSNumber, size.intValue > 4 * 1024 * 1024 else { return }
        let old = p + ".1"
        try? FileManager.default.removeItem(atPath: old)
        try? FileManager.default.moveItem(atPath: p, toPath: old)
    }
}

// MARK: - 极简 HTTP/1.1 服务器（只服务回环，一次一个响应）

final class HubHTTPServer {
    struct Request {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
        /// G286：对端 host（回环判定用）。nil = 拿不到 ⇒ isLoopback(nil)=false，从严按非回环处理。
        var remote: String?

        func header(_ name: String) -> String? { headers[name.lowercased()] }
    }

    final class Response {
        private let conn: NWConnection
        private let writeQueue = DispatchQueue(label: "io.github.autugit.dockolate.provider.resp")
        private var closed = false
        private(set) var status: Int?
        /// G286 自检 spy：最近一次 json 响应（SelfTest 直接调 router 时读它断言状态码与错误体）
        static var lastJSON: (code: Int, obj: [String: Any])?

        init(conn: NWConnection) { self.conn = conn }

        func json(_ code: Int, _ obj: Any, extra: [String: String] = [:]) {
            if let o = obj as? [String: Any] { Self.lastJSON = (code, o) }
            let body = (try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]))
                ?? Data("{}".utf8)
            var head = "HTTP/1.1 \(code) \(Self.reason(code))\r\n"
            head += "Content-Type: application/json; charset=utf-8\r\n"
            for (k, v) in extra { head += "\(k): \(v)\r\n" }
            head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            status = code
            send(Data(head.utf8) + body, close: true)
        }

        func beginChunked(_ code: Int, contentType: String, extra: [String: String] = [:]) {
            var head = "HTTP/1.1 \(code) \(Self.reason(code))\r\n"
            head += "Content-Type: \(contentType)\r\n"
            head += "Cache-Control: no-cache\r\n"
            for (k, v) in extra { head += "\(k): \(v)\r\n" }
            head += "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
            status = code
            send(Data(head.utf8))
        }

        func chunk(_ data: Data) {
            guard !data.isEmpty else { return }
            var out = Data(String(format: "%X\r\n", data.count).utf8)
            out.append(data)
            out.append(Data("\r\n".utf8))
            send(out)
        }

        func endChunked() { send(Data("0\r\n\r\n".utf8), close: true) }

        private func send(_ data: Data, close: Bool = false) {
            writeQueue.async {
                guard !self.closed else { return }
                if close { self.closed = true }
                self.conn.send(content: data, contentContext: .defaultMessage, isComplete: close,
                               completion: .contentProcessed { _ in
                    if close { self.conn.cancel() }
                })
            }
        }

        static func reason(_ code: Int) -> String {
            switch code {
            case 200: return "OK"
            case 201: return "Created"
            case 204: return "No Content"
            case 400: return "Bad Request"
            case 401: return "Unauthorized"
            case 404: return "Not Found"
            case 405: return "Method Not Allowed"
            case 409: return "Conflict"
            case 411: return "Length Required"
            case 413: return "Payload Too Large"
            case 500: return "Internal Server Error"
            case 502: return "Bad Gateway"
            case 503: return "Service Unavailable"
            case 507: return "Insufficient Storage"
            default: return "Status"
            }
        }
    }

    typealias Handler = (Request, Response) -> Void

    private let port: UInt16
    private let host: String
    private let handler: Handler
    private let acceptQueue = DispatchQueue(label: "io.github.autugit.dockolate.provider.accept", attributes: .concurrent)
    private let workQueue = DispatchQueue(label: "io.github.autugit.dockolate.provider.work", attributes: .concurrent)
    private var listener: NWListener?
    private let maxBody = 256 * 1024 * 1024      // 音频/长上下文：给足；超过就 413

    init(port: UInt16, host: String = "127.0.0.1", handler: @escaping Handler) {
        self.port = port
        self.host = host
        self.handler = handler
    }

    /// 被接受连接的对端 host（2026-12-23 实测：监听 0.0.0.0 时 conn.endpoint 给出对端真实地址）。
    /// 拿不到 ⇒ nil ⇒ isLoopback(nil)=false，从严。
    static func remoteHost(_ ep: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = ep else { return nil }
        switch host {
        case .name(let s, _): return s
        case .ipv4(let a): return String(describing: a)
        case .ipv6(let a): return String(describing: a)
        @unknown default: return nil
        }
    }

    func start() throws {
        guard let p = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "HubHTTPServer", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "端口不合法：\(port)"])
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host.name(host, nil), port: p)
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        l.stateUpdateHandler = { state in
            switch state {
            case .ready: HubProviderLog.write("listener 就绪：\(self.host):\(self.port)")
            case .failed(let e): HubProviderLog.write("listener 失败：\(e)")
            default: break
            }
        }
        l.start(queue: acceptQueue)
        listener = l
    }

    private func accept(_ conn: NWConnection) {
        conn.start(queue: acceptQueue)
        read(conn, buffer: Data())
    }

    private func read(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            if error != nil { conn.cancel(); return }
            var buf = buffer
            if let d = data { buf.append(d) }

            let sep = Data("\r\n\r\n".utf8)
            if let headEnd = buf.range(of: sep) {
                let head = String(decoding: buf[..<headEnd.lowerBound], as: UTF8.self)
                var lines = head.components(separatedBy: "\r\n")
                guard let startLine = lines.first, !startLine.isEmpty else {
                    self.respondQuick(conn, 400, "坏请求行")
                    return
                }
                lines.removeFirst()
                var headers: [String: String] = [:]
                for line in lines where !line.isEmpty {
                    guard let idx = line.firstIndex(of: ":") else { continue }
                    let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                    let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                    headers[k] = v
                }
                let parts = startLine.split(separator: " ", maxSplits: 2).map(String.init)
                let method = parts.first ?? "GET"
                let path = parts.count > 1 ? parts[1].components(separatedBy: "?").first ?? parts[1] : "/"
                let length = Int(headers["content-length"] ?? "0") ?? 0
                if length > self.maxBody {
                    self.respondQuick(conn, 413, "请求体过大（\(length) 字节）")
                    return
                }
                let bodyStart = headEnd.upperBound
                let have = buf.count - bodyStart
                if have >= length {
                    let body = buf.subdata(in: bodyStart..<(bodyStart + length))
                    let req = Request(method: method, path: path, headers: headers, body: body,
                                       remote: Self.remoteHost(conn.endpoint))
                    let res = Response(conn: conn)
                    self.workQueue.async { self.handler(req, res) }
                    return
                }
            }
            if isComplete { conn.cancel(); return }
            self.read(conn, buffer: buf)
        }
    }

    private func respondQuick(_ conn: NWConnection, _ code: Int, _ text: String) {
        let res = Response(conn: conn)
        res.json(code, ["error": ["message": text, "type": "invalid_request_error"]])
    }
}

// MARK: - 上游中继（流式）

/// 上游（引擎端口）→ 客户端。用 URLSession 的增量回调，chunked 解码交给系统，
/// 我们只负责把字节按 chunked 写给客户端：引擎的逐 token SSE 不能等整包。
final class HubUpstreamRelay: NSObject, URLSessionDataDelegate {
    private static let activeLock = NSLock()
    private static var active: [ObjectIdentifier: HubUpstreamRelay] = [:]

    private let port: Int
    private let path: String
    private let headers: [String: String]
    private let body: Data
    private let res: HubHTTPServer.Response
    private let tag: String
    private let onDone: () -> Void
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var began = false
    private var finished = false
    private let t0 = Date()

    init(port: Int, path: String, headers: [String: String], body: Data,
         response: HubHTTPServer.Response, tag: String, onDone: @escaping () -> Void) {
        self.port = port
        self.path = path
        self.headers = headers
        self.body = body
        self.res = response
        self.tag = tag
        self.onDone = onDone
    }

    func start() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1800        // 长程蒸馏是 20 分钟级的
        cfg.timeoutIntervalForResource = 3600
        cfg.connectionProxyDictionary = [:]         // 回环端点不得经过系统代理
        cfg.httpShouldUsePipelining = false
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        session = s
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            res.json(500, ["error": ["message": "上游 URL 不合法", "type": "server_error"]])
            finish()
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        // 密钥注入：hub 登记的引擎 key 覆盖客户端带来的（app 可零 key）；端口未登记 key 则原样透传。
        for (k, v) in engineAuthHeaders(port: port, apiKeys: EngineKeys.load(),
                                        env: ProcessInfo.processInfo.environment) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = body
        HubUpstreamRelay.activeLock.lock()
        HubUpstreamRelay.active[ObjectIdentifier(self)] = self
        HubUpstreamRelay.activeLock.unlock()
        let t = s.dataTask(with: req)
        task = t
        t.resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 502
        var pass: [String: String] = [:]
        if let h = http?.allHeaderFields {
            for (k, v) in h {
                guard let key = k as? String, let val = v as? String else { continue }
                switch key.lowercased() {
                case "content-length", "transfer-encoding", "connection", "content-encoding",
                     "keep-alive", "set-cookie":
                    continue
                default:
                    pass[key] = val
                }
            }
        }
        let ctype = pass.first { $0.key.lowercased() == "content-type" }?.value
            ?? "application/json; charset=utf-8"
        pass = pass.filter { $0.key.lowercased() != "content-type" }
        res.beginChunked(status, contentType: ctype, extra: pass)
        began = true
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        res.chunk(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if !began {
            let msg = error?.localizedDescription ?? "上游没有返回响应"
            HubProviderLog.write("✗ 转发失败 \(tag) → 127.0.0.1:\(port)：\(msg)")
            res.json(502, ["error": ["message": "转发到端口 \(port) 失败：\(msg)", "type": "server_error"]])
        } else {
            if let e = error {
                HubProviderLog.write("⚠ 流转中断 \(tag)：\(e.localizedDescription)")
            }
            res.endChunked()
            HubProviderLog.write(String(format: "⇢ %@ 完成（%.1fs）", tag, Date().timeIntervalSince(t0)))
        }
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        session?.finishTasksAndInvalidate()
        session = nil
        HubUpstreamRelay.activeLock.lock()
        HubUpstreamRelay.active.removeValue(forKey: ObjectIdentifier(self))
        HubUpstreamRelay.activeLock.unlock()
        onDone()
    }
}

// MARK: - 配方命令跑法

enum HubProc {
    struct Result {
        var code: Int32
        var output: String
        var timedOut: Bool
        var ok: Bool { code == 0 && !timedOut }
    }

    private static let lock = NSLock()
    private static var children: [Process] = []          // 长驻的 start 命令：留住 Process 收尸

    static func run(_ spec: CommandSpec, timeout: TimeInterval, tag: String) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: spec.argv[0])
        p.arguments = Array(spec.argv.dropFirst())
        var env = ProcessInfo.processInfo.environment
        env["NO_PROXY"] = "127.0.0.1,localhost,::1"
        env["no_proxy"] = "127.0.0.1,localhost,::1"
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        if env["PATH"] == nil { env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" }
        p.environment = env
        let logPath = HubProviderLog.dir + "/provider-recipe.log"
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        let fh = FileHandle(forWritingAtPath: logPath)
        fh?.seekToEndOfFile()
        fh?.write(Data("\n== \(Date()) \(tag) ==\n\(spec.display)\n".utf8))
        if let fh { p.standardOutput = fh; p.standardError = fh }
        do {
            try p.run()
        } catch {
            return Result(code: -1, output: "无法执行：\(error.localizedDescription)", timedOut: false)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if p.isRunning {
            p.terminate()
            return Result(code: -1, output: "超时（\(Int(timeout))s）已终止", timedOut: true)
        }
        return Result(code: p.terminationStatus, output: tail(logPath, 1200), timedOut: false)
    }

    /// 拉起可能长驻的命令：端口就绪即成功（进程继续跑），命令提前退出则按退出码判。
    static func startAndWait(_ spec: CommandSpec, port: Int?, timeout: TimeInterval, tag: String) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: spec.argv[0])
        p.arguments = Array(spec.argv.dropFirst())
        var env = ProcessInfo.processInfo.environment
        env["NO_PROXY"] = "127.0.0.1,localhost,::1"
        env["no_proxy"] = "127.0.0.1,localhost,::1"
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        if env["PATH"] == nil { env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" }
        p.environment = env
        let logPath = HubProviderLog.dir + "/provider-recipe.log"
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        let fh = FileHandle(forWritingAtPath: logPath)
        fh?.seekToEndOfFile()
        fh?.write(Data("\n== \(Date()) \(tag) ==\n\(spec.display)\n".utf8))
        if let fh { p.standardOutput = fh; p.standardError = fh }
        do {
            try p.run()
        } catch {
            return Result(code: -1, output: "无法执行：\(error.localizedDescription)", timedOut: false)
        }
        lock.lock(); children.append(p); lock.unlock()

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let port, LocalHTTP.connectable(port: port, timeoutMs: 500) {
                return Result(code: 0, output: "端口 \(port) 已就绪 · pid \(p.processIdentifier)", timedOut: false)
            }
            if !p.isRunning {
                // 命令自己退了：端口通就算成功（脚本可能把引擎 nohup 出去了）
                if let port, LocalHTTP.connectable(port: port, timeoutMs: 800) {
                    return Result(code: 0, output: "端口 \(port) 已就绪（命令已退出）", timedOut: false)
                }
                let code = p.terminationStatus
                return Result(code: code, output: tail(logPath, 1200), timedOut: false)
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        if p.isRunning {
            p.terminate()
            return Result(code: -1, output: "就绪超时（\(Int(timeout))s）\n" + tail(logPath, 800), timedOut: true)
        }
        return Result(code: -1, output: "就绪超时（\(Int(timeout))s）", timedOut: true)
    }

    static func tail(_ path: String, _ bytes: Int) -> String {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return "" }
        let slice = data.suffix(bytes)
        return String(decoding: slice, as: UTF8.self)
    }
}

// MARK: - 内存水位（HTTP 面）

/// `/v1/hub/status` 的内存块。口径与 GUI 蓄水池、`--api status` 完全同一套：
/// 采样走 `MemorySampler`（活动监视器式，必要时去重），可用额度走 `ReleaseGate`，
/// 模型占用走 `MemoryAccounting`（footprint＝不可回收，mapped＝文件缓存里的权重）。
/// ⚠ 不要在这里另写一套减法：三处口径一分叉，「可用」永远对不上。
enum HubMemorySnapshot {
    static func make(reserveGB: Double, running: [ProviderRunningModel],
                     catalog: ProviderCatalog) -> [String: Any] {
        let sampler = MemorySampler()
        let r = sampler.next()
        let mm = sampler.last
        let total = r.totalGB
        let used = r.usedGB
        let free = max(0, total - used)
        let available = ReleaseGate.availableGB(reserveGB: reserveGB)

        // 已登记模型的进程树占用（footprint 与 mapped 分开，两个数含义不同）
        var resident: Double = 0
        var mapped: Double = 0
        var perModel: [String: [String: Double]] = [:]
        for m in running {
            guard let pid = m.pid, let t = MemoryAccounting.tree(rootPid: pid) else { continue }
            resident += t.footprintGiB
            mapped += t.mappedGiB
            perModel[m.id] = ["resident_gb": round2(t.footprintGiB), "mapped_gb": round2(t.mappedGiB)]
        }

        // 两个「可用」都有用，别混：
        //  · available_gb          —— 闸门口径（total − max(wired, 模型驻留) − 压缩 − 预留）。文件缓存算可回收，
        //                             所以比「活动监视器式」大；hub 的拉起/切换就用这个数。
        //  · available_activity_gb —— 活动监视器口径（total − 已用 − 预留），给人看水位、给 UI 画条。
        let availableActivity = max(0, total - used - reserveGB)
        var out: [String: Any] = [
            "total_gb": round2(total),
            "used_gb": round2(used),
            "free_gb": round2(free),
            "reserve_gb": round2(reserveGB),
            "available_gb": round2(available),
            "available_activity_gb": round2(availableActivity),
            "reclaimable_gb": round2(mm.cachedGB),
            "pct": total > 0 ? round2(used / total * 100) : 0,
            "deduped": mm.deduped,
            "app_gb": round2(mm.appGB),
            "wired_gb": round2(mm.wiredGB),
            "compressed_gb": round2(mm.compressedGB),
            "cached_gb": round2(mm.cachedGB),
            "engines_resident_gb": round2(resident),
            "engines_mapped_gb": round2(mapped),
            "engine_count": running.count,
            "models": perModel,
        ]
        out["formula"] = [
            "used_gb": "应用 + 联动 + 压缩（活动监视器式；超过物理内存时去重，见 deduped）",
            "available_gb": "闸门口径：total - max(wired, 模型驻留) - compressed - reserve；文件缓存算可回收",
            "available_activity_gb": "活动监视器口径：total - used - reserve",
            "engines_resident_gb": "已登记模型进程树 footprint 之和（不可回收）",
            "engines_mapped_gb": "这些进程树里 RSS 超出 footprint 的部分（文件缓存，可回收）",
        ]
        _ = catalog   // 口径与目录无关；参数留在这里，将来按模型预算时才用
        return out
    }

    private static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}

// MARK: - 运行时：在途计数 + 就绪/切换

final class HubProviderRuntime {
    enum Kind: String {
        case ready, started, swapped, busy, stray, failed, unknown
    }

    struct Outcome {
        var ok: Bool
        var kind: Kind
        var message: String
        var seconds: Double
        var httpStatus: Int = 200
    }

    private let lock = NSLock()
    private var inFlight: [String: Int] = [:]
    private var lastOutcome: [String: Outcome] = [:]
    private let ensureQueue = DispatchQueue(label: "io.github.autugit.dockolate.provider.ensure")
    private let startedAt = Date()
    /// 实际监听端口（`--serve --port=` 可覆盖 registry，状态里要报真的那个）
    var servingPort: Int = 0
    /// G286：实际绑定 host（registry provider.host / --host= 的生效值；与 snapshot 的「配置值」并列对照）
    var boundHost: String = "127.0.0.1"

    // ---------- 在途计数 ----------

    func startRequest(_ id: String) {
        lock.lock(); inFlight[id, default: 0] += 1; lock.unlock()
    }

    func finishRequest(_ id: String) {
        lock.lock()
        let v = (inFlight[id] ?? 0) - 1
        if v <= 0 { inFlight.removeValue(forKey: id) } else { inFlight[id] = v }
        lock.unlock()
    }

    func inFlightCount(_ ids: [String]) -> Int {
        lock.lock(); defer { lock.unlock() }
        return ids.reduce(0) { $0 + (inFlight[$1] ?? 0) }
    }

    func snapshot(_ catalog: ProviderCatalog, running: [ProviderRunningModel], strays: [String],
                  reserveGB: Double = 6) -> [String: Any] {
        lock.lock()
        let inflight = inFlight
        let last = lastOutcome
        lock.unlock()
        let mem = HubMemorySnapshot.make(reserveGB: reserveGB, running: running, catalog: catalog)
        let perModelMem = (mem["models"] as? [String: [String: Double]]) ?? [:]
        var models: [[String: Any]] = []
        for m in catalog.models {
            var row: [String: Any] = [
                "id": m.id,
                "lane": m.lane.rawValue,
                "selectable": m.selectable,
                "exposed": m.exposed,
                "resident": m.resident,
                "running": running.contains { $0.id == m.id },
                "inflight": inflight[m.id] ?? 0,
            ]
            if let p = m.port { row["port"] = p }
            if let r = m.recipe { row["recipe"] = r }
            // 在跑的模型：占用直接给到这一行（resident＝不可回收，mapped＝可回收权重）
            if let mm = perModelMem[m.id] {
                row["resident_gb"] = mm["resident_gb"] ?? 0
                row["mapped_gb"] = mm["mapped_gb"] ?? 0
            }
            if let o = last[m.id] {
                row["last_ensure"] = [
                    "ok": o.ok, "kind": o.kind.rawValue, "message": o.message,
                    "seconds": o.seconds, "at": ISO8601DateFormatter().string(from: Date()),
                ]
            }
            models.append(row)
        }
        return [
            "provider": [
                "pid": Int(getpid()),
                "host": catalog.config.host,
                "port": servingPort > 0 ? servingPort : catalog.config.port,
                // G286：配置值（host/port）之外的生效绑定值 —— 两者不一致 ⇒ 改完配置还没重启中枢
                "bound_host": boundHost,
                "bound_port": servingPort > 0 ? servingPort : catalog.config.port,
                "started_at": ISO8601DateFormatter().string(from: startedAt),
                "uptime_sec": Int(Date().timeIntervalSince(startedAt)),
                "swap_on_select": catalog.config.swapOnSelect,
                "swap_drain_seconds": catalog.config.swapDrainSeconds,
                "aux_lazy_start": catalog.config.auxLazyStart,
                "default_model": catalog.defaultModel?.id ?? "",
                "registry": catalog.source,
            ],
            "models": models,
            "memory": mem,
            "running": running.map { ["id": $0.id, "port": $0.port ?? 0, "pid": Int($0.pid ?? 0)] },
            "strays": strays,
        ]
    }

    // ---------- 占用清点 ----------

    /// 模型端口上真的在听的进程 → 已登记模型；引擎指纹对不上 → 未登记占用。
    func occupancy(_ catalog: ProviderCatalog, cfg: LauncherConfig) -> (running: [ProviderRunningModel], strays: [String]) {
        var running: [ProviderRunningModel] = []
        var strays: [String] = []
        var seen = Set<Int>()
        for m in catalog.models {
            guard let port = m.port, seen.insert(port).inserted else { continue }
            let pids = ReleaseGate.listenerPids(port)
            guard let pid = pids.first else { continue }
            let recipe = cfg.recipes.first { $0.id == m.recipe } ?? cfg.recipes.first { $0.port == port }
            let cmd = HubEnsure.commandLine(pid)
            let engine = recipe?.engine ?? m.engine
            if !HubEnsure.engineMatches(engine, cmd: cmd) {
                strays.append("端口 \(port) pid \(pid)：\(cmd.prefix(90))")
                continue
            }
            running.append(ProviderRunningModel(id: m.id, port: port, pid: pid,
                                                title: m.title ?? m.id))
        }
        return (running, strays)
    }

    // ---------- 就绪 / 切换 ----------

    /// 就绪判据：声明了 `api.ready_path` 就必须 HTTP 2xx（服务类引擎端口先绑后加载，
    /// 只看「端口可连」会在它还没加载完时就把请求打进去——ComfyUI 实测踩过）；
    /// 否则退化为端口可连。
    func isReady(_ model: ProviderModel) -> Bool {
        guard let port = model.port else { return false }
        if let path = model.api.readyPath {
            guard let (status, _) = HubJSON.call(port: port, path: path, method: "GET", timeout: 5) else {
                return false
            }
            return (200..<300).contains(status)
        }
        return LocalHTTP.connectable(port: port, timeoutMs: 400)
    }

    func ensureReady(_ model: ProviderModel, catalog: ProviderCatalog) -> Outcome {
        let t0 = Date()
        if isReady(model) {
            return Outcome(ok: true, kind: .ready, message: "「\(model.id)」已在运行", seconds: 0)
        }
        var out = Outcome(ok: false, kind: .failed, message: "未知原因", seconds: 0)
        ensureQueue.sync {
            out = self.performEnsure(model, catalog: catalog, t0: t0)
        }
        out.seconds = Date().timeIntervalSince(t0)
        lock.lock(); lastOutcome[model.id] = out; lock.unlock()
        return out
    }

    private func performEnsure(_ model: ProviderModel, catalog: ProviderCatalog, t0: Date) -> Outcome {
        let cfg = LauncherConfig.load()
        guard let recipe = cfg.recipes.first(where: { $0.id == model.recipe })
                ?? cfg.recipes.first(where: { $0.port == model.port }),
              let startCmd = recipe.start else {
            return Outcome(ok: false, kind: .unknown,
                           message: "registry 里没有「\(model.id)」的配方（recipe \(model.recipe ?? "?")）",
                           seconds: 0, httpStatus: 503)
        }
        let (running, strays) = occupancy(catalog, cfg: cfg)

        if model.lane == .aux {
            // aux：只看预算，不动别人
            if let est = recipe.estMemGB {
                let avail = ReleaseGate.availableGB(reserveGB: cfg.reserveGB)
                if avail < est + cfg.reserveGB {
                    return Outcome(ok: false, kind: .busy,
                                   message: String(format: "内存不够拉起「%@」：可用 %.1f GB，需要 %.1f GB（含预留 %.1f）",
                                                   model.id, avail, est, cfg.reserveGB),
                                   seconds: 0, httpStatus: 507)
                }
            }
            HubProviderLog.write("aux 车道：拉起「\(model.id)」（recipe \(recipe.id)）")
            let r = HubProc.startAndWait(startCmd, port: recipe.port,
                                         timeout: recipe.readyTimeoutSec, tag: "aux \(model.id)")
            if r.ok {
                let readyDeadline = Date().addingTimeInterval(recipe.readyTimeoutSec)
                while Date() < readyDeadline && !isReady(model) { Thread.sleep(forTimeInterval: 0.5) }
            }
            if r.ok {
                HubProviderLog.write("aux 车道：✓「\(model.id)」就绪（\(String(format: "%.1f", Date().timeIntervalSince(t0)))s）")
                return Outcome(ok: true, kind: .started,
                               message: String(format: "就绪拉起「%@」（%.1fs）", model.id, Date().timeIntervalSince(t0)),
                               seconds: Date().timeIntervalSince(t0))
            }
            HubProviderLog.write("aux 车道：✗「\(model.id)」拉起失败：\(r.output.suffix(400))")
            return Outcome(ok: false, kind: .failed,
                           message: "拉起「\(model.id)」失败：\n" + r.output.suffix(800),
                           seconds: 0, httpStatus: 503)
        }

        // ---------- main 车道 ----------
        if !catalog.config.swapOnSelect {
            let plan = catalog.swapPlan(target: model, running: running, strays: strays)
            if !plan.strays.isEmpty {
                return Outcome(ok: false, kind: .stray,
                               message: "有未登记引擎在跑：" + plan.strays.joined(separator: "；"),
                               seconds: 0, httpStatus: 409)
            }
            if !plan.blockers.isEmpty {
                return Outcome(ok: false, kind: .busy,
                               message: "「\(model.id)」与在跑的 " + plan.blockers.map { $0.id }.joined(separator: "、")
                                        + " 互斥；swap_on_select 已关闭，请在 Dockolate 里手动切换",
                               seconds: 0, httpStatus: 409)
            }
        }

        let plan = catalog.swapPlan(target: model, running: running, strays: strays)
        if !plan.strays.isEmpty {
            HubProviderLog.write("拒绝拉起「\(model.id)」：有未登记占用 " + plan.strays.joined(separator: "；"))
            return Outcome(ok: false, kind: .stray,
                           message: "有未登记引擎在跑：" + plan.strays.joined(separator: "；")
                                    + "。先用 --release 收掉，或把它登记进 registry.json",
                           seconds: 0, httpStatus: 409)
        }

        var stoppedNote = ""
        var freedGB: Double = 0
        if !plan.blockers.isEmpty {
            let blockerIDs = plan.blockers.map { $0.id }
            // ① 等在途请求排空（只统计经过本 hub 的请求）
            let drainDeadline = Date().addingTimeInterval(catalog.config.swapDrainSeconds)
            while Date() < drainDeadline && inFlightCount(blockerIDs) > 0 {
                Thread.sleep(forTimeInterval: 0.5)
            }
            let pending = inFlightCount(blockerIDs)
            if pending > 0 {
                let msg = "「\(model.id)」要与 " + blockerIDs.joined(separator: "、")
                          + " 互换，但它还有 \(pending) 个在途请求；等了 "
                          + "\(Int(catalog.config.swapDrainSeconds))s 仍未排空"
                HubProviderLog.write("拒绝切换：" + msg)
                return Outcome(ok: false, kind: .busy, message: msg, seconds: 0, httpStatus: 409)
            }
            let baseline = ReleaseGate.availableGB(reserveGB: cfg.reserveGB)
            HubProviderLog.write("切换：停 " + blockerIDs.joined(separator: "、") + " → 起「\(model.id)」")
            for b in plan.blockers {
                let bRecipe = cfg.recipes.first { $0.id == catalog.model(id: b.id)?.recipe }
                    ?? cfg.recipes.first { $0.port == b.port }
                if let stop = bRecipe?.stop {
                    _ = HubProc.run(stop, timeout: 150, tag: "stop \(b.id)")
                }
                if let p = b.port { _ = ReleaseGate.waitPortFree(p, timeout: 45) }
            }
            // ② 等内存真回来（端口释放 ≠ 内存释放）
            let need = (recipe.estMemGB ?? 0) + cfg.reserveGB
            let gate = ReleaseGate.waitMemory(atLeast: need,
                                              expectGB: recipe.estMemGB ?? 0,
                                              baselineGB: baseline,
                                              reserveGB: cfg.reserveGB,
                                              timeout: 120)
            freedGB = gate.freedGB
            if !gate.ok {
                let msg = "已停止 " + blockerIDs.joined(separator: "、") + "，但内存没还回来："
                          + gate.detail + "；为免两个模型叠在残骸上，未拉起「\(model.id)」"
                HubProviderLog.write("切换失败：" + msg)
                return Outcome(ok: false, kind: .failed, message: msg, seconds: 0, httpStatus: 507)
            }
            stoppedNote = "停止 " + blockerIDs.joined(separator: "、")
                          + String(format: "（回收 %.1f GB）→ ", freedGB)
        }

        // ③ 起目标
        HubProviderLog.write("拉起「\(model.id)」（recipe \(recipe.id)）")
        let r = HubProc.startAndWait(startCmd, port: recipe.port,
                                     timeout: recipe.readyTimeoutSec, tag: "main \(model.id)")
        guard r.ok else {
            HubProviderLog.write("拉起「\(model.id)」失败：\(r.output.suffix(400))")
            return Outcome(ok: false, kind: .failed,
                           message: stoppedNote + "拉起「\(model.id)」失败：\n" + r.output.suffix(800),
                           seconds: 0, httpStatus: 503)
        }
        // 起完还要等「真就绪」（服务类引擎端口先绑后加载）
        let readyDeadline = Date().addingTimeInterval(recipe.readyTimeoutSec)
        while Date() < readyDeadline && !isReady(model) { Thread.sleep(forTimeInterval: 0.5) }
        let elapsed = Date().timeIntervalSince(t0)
        let message = stoppedNote + String(format: "拉起「%@」，用时 %.1fs", model.id, elapsed)
        HubProviderLog.write("切换完成：" + message)
        return Outcome(ok: true, kind: plan.blockers.isEmpty ? .started : .swapped,
                       message: message, seconds: elapsed)
    }
}

// MARK: - 入站鉴权（G286 · 设计 §4：scope / 白名单 / allowSwap / 回环免 key）

enum HubAuthProvider {
    struct Check {
        var status: Int?              // nil = 放行
        var body: [String: Any]?
        var entry: KeyEntry?          // 认证通过的 key（匿名回环 = nil ⇒ 全量权限）
    }

    /// admin 面：含整机内存水位与全部模型（含未 exposed），inference key 不该看到机器画像
    static let adminPaths: Set<String> = ["/v1/hub/status", "/v1/hub/ensure"]

    /// 推理面：两种 scope 都能过（admin ⊇ inference）
    static let inferencePaths: Set<String> = [
        "/v1/models", "/models",
        "/v1/chat/completions", "/v1/completions",
        "/v1/audio/transcriptions", "/v1/audio/translations",
        "/v1/images/generations",
        "/v1/video/generations", "/v1/videos/generations",
    ]

    /// 纯函数：nil / 解析失败 ⇒ false（从严按非回环处理）
    static func isLoopback(host: String?) -> Bool {
        guard let h = host?.trimmingCharacters(in: .whitespaces).lowercased(), !h.isEmpty else { return false }
        return h == "127.0.0.1" || h == "::1" || h == "localhost"
    }

    /// 头解析：`Authorization: Bearer <token>` 与 `x-api-key: <token>` 都认；
    /// 畸形头（无 Bearer 前缀）⇒ nil（按缺 key 处理 ⇒ 非回环时 401）。
    static func extractToken(_ req: HubHTTPServer.Request) -> String? {
        if let auth = req.header("authorization") {
            let t = auth.trimmingCharacters(in: .whitespaces)
            guard t.lowercased().hasPrefix("bearer ") else { return nil }
            let v = String(t.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        if let k = req.header("x-api-key") {
            let v = k.trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        return nil
    }

    /// 中间件主判（工头裁定 1）：
    ///  · /health · /healthz 匿名；
    ///  · 回环 + loopbackNoAuth=true：无 key / 非 dk_ 头 ⇒ 匿名放行（现有本机客户端零改动）；
    ///    dk_ 头 ⇒ 严格认证（无效/已吊销 ⇒ 401），命中按该 key 的 scope/白名单走；
    ///  · 回环但 loopbackNoAuth=false，或一律非回环：必须有效 key，缺/错都 401。
    static func check(_ req: HubHTTPServer.Request, catalog: ProviderCatalog) -> Check {
        if req.path == "/health" || req.path == "/healthz" {
            return Check(status: nil, body: nil, entry: nil)
        }
        let token = extractToken(req)
        if isLoopback(host: req.remote) && catalog.config.loopbackNoAuth {
            if token == nil || !token!.hasPrefix("dk_") {
                return Check(status: nil, body: nil, entry: nil)
            }
            guard let entry = ProviderKeys.authenticate(token: token!) else {
                return Check(status: 401, body: unauthorizedBody(echoToken: token), entry: nil)
            }
            return scopeCheck(entry: entry, path: req.path)
        }
        guard let token else {
            return Check(status: 401, body: missingKeyBody(), entry: nil)
        }
        guard let entry = ProviderKeys.authenticate(token: token) else {
            return Check(status: 401, body: unauthorizedBody(echoToken: token), entry: nil)
        }
        return scopeCheck(entry: entry, path: req.path)
    }

    private static func scopeCheck(entry: KeyEntry, path: String) -> Check {
        if adminPaths.contains(path), entry.scope != .admin {
            return Check(status: 403, body: [
                "error": [
                    "message": "This API key (scope: \(entry.scope.rawValue)) cannot access \(path). Use an admin key.",
                    "type": "invalid_request_error",
                    "code": "insufficient_scope",
                ]
            ], entry: entry)
        }
        return Check(status: nil, body: nil, entry: entry)
    }

    // ---------- 错误体（设计 §4.4：OpenAI 风格；401 只回显 prefix ≤10 字符） ----------

    static func missingKeyBody() -> [String: Any] {
        ["error": [
            "message": "Missing API key. Pass it as 'Authorization: Bearer ***' or 'x-api-key' header.",
            "type": "invalid_request_error",
            "code": "invalid_api_key",
        ]]
    }

    static func unauthorizedBody(echoToken: String?) -> [String: Any] {
        let echo: String
        if let t = echoToken, t.count >= 3 { echo = String(t.prefix(10)) + "…" } else { echo = "…" }
        return ["error": [
            "message": "Incorrect API key provided: \(echo)",
            "type": "invalid_request_error",
            "code": "invalid_api_key",
        ]]
    }

    static func modelNotFoundBody(_ id: String) -> [String: Any] {
        ["error": [
            "message": "The model '\(id)' does not exist or is not visible to this API key.",
            "type": "invalid_request_error",
            "code": "model_not_found",
        ]]
    }

    static func modelNotLoadedBody(_ id: String) -> [String: Any] {
        ["error": [
            "message": "Model '\(id)' is not resident and this API key has allowSwap=false. "
                     + "Ask an admin to ensure it first, or use a key with allowSwap=true.",
            "type": "invalid_request_error",
            "code": "model_not_loaded",
        ]]
    }

    // ---------- 白名单与 allowSwap ----------

    /// 白名单对所有 key 生效（含 admin）；["*"] = 全部；匿名回环无白名单。
    static func allows(entry: KeyEntry?, modelID: String) -> Bool {
        guard let e = entry else { return true }
        return e.models.contains("*") || e.models.contains(modelID)
    }

    /// /v1/models（含 /models 别名）按 key 白名单过滤 data[]
    static func filterModels(_ payload: [String: Any], entry: KeyEntry?) -> [String: Any] {
        guard let e = entry, !e.models.contains("*"),
              var data = payload["data"] as? [[String: Any]] else { return payload }
        let allowed = Set(e.models)
        data = data.filter { allowed.contains(($0["id"] as? String) ?? "") }
        var out = payload
        out["data"] = data
        return out
    }

    /// allowSwap 严格语义（工头裁定 3）：推理路由解析出目标模型后、未就绪且该 key allowSwap=false
    /// ⇒ 409 model_not_loaded，⛔ 不触发任何 ensure / 切换副作用。匿名回环与 admin 显式 ensure 不受约束。
    static func swapGate(entry: KeyEntry?, model: ProviderModel, runtime: HubProviderRuntime) -> [String: Any]? {
        guard let e = entry, !e.allowSwap, !runtime.isReady(model) else { return nil }
        return modelNotLoadedBody(model.id)
    }
}

// MARK: - 路由

enum HubProviderRouter {
    static func handle(_ req: HubHTTPServer.Request, _ res: HubHTTPServer.Response,
                       runtime: HubProviderRuntime) {
        let method = req.method.uppercased()
        // G286 入站鉴权中间件：先于任何路由 / ensure（设计 §4.2）
        let authCatalog = ProviderCatalog.load()
        let auth = HubAuthProvider.check(req, catalog: authCatalog)
        if let st = auth.status, let body = auth.body {
            res.json(st, body)
            return
        }
        let entry = auth.entry
        switch (method, req.path) {
        case ("GET", "/healthz"), ("GET", "/health"):
            res.json(200, ["status": "ok", "pid": Int(getpid())])

        case ("GET", "/v1/models"), ("GET", "/models"):
            let catalog = ProviderCatalog.load()
            var payload = catalog.modelsPayload(scope: catalog.config.catalogScope) { m in runtime.isReady(m) }
            payload = HubAuthProvider.filterModels(payload, entry: entry)
            res.json(200, payload)

        case ("GET", "/v1/hub/status"):
            let catalog = ProviderCatalog.load()
            let cfg = LauncherConfig.load()
            let (running, strays) = runtime.occupancy(catalog, cfg: cfg)
            res.json(200, runtime.snapshot(catalog, running: running, strays: strays,
                                           reserveGB: cfg.reserveGB))

        case ("POST", "/v1/chat/completions"), ("POST", "/v1/completions"):
            chat(req, res, runtime: runtime, entry: entry)

        case ("POST", "/v1/audio/transcriptions"), ("POST", "/v1/audio/translations"):
            audio(req, res, runtime: runtime, entry: entry)

        case ("POST", "/v1/images/generations"):
            images(req, res, runtime: runtime, entry: entry)

        case ("POST", "/v1/video/generations"), ("POST", "/v1/videos/generations"):
            video(req, res, runtime: runtime, entry: entry)

        case ("POST", "/v1/hub/ensure"):
            ensure(req, res, runtime: runtime, entry: entry)

        default:
            res.json(404, ["error": ["message": "没有这个路径：\(method) \(req.path)", "type": "invalid_request_error"]])
        }
    }

    // ---------- 对话 ----------

    private static func chat(_ req: HubHTTPServer.Request, _ res: HubHTTPServer.Response,
                             runtime: HubProviderRuntime, entry: KeyEntry?) {
        let catalog = ProviderCatalog.load()
        guard var payload = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] else {
            res.json(400, ["error": ["message": "请求体不是合法 JSON", "type": "invalid_request_error"]])
            return
        }
        let requested = (payload["model"] as? String) ?? ""
        var extra: [String: String] = [:]
        let resolution: ProviderResolution
        if let r = catalog.resolve(requested) {
            resolution = r
        } else if let d = catalog.defaultModel {
            HubProviderLog.write("⚠ model=\(requested.isEmpty ? "<空>" : requested) 不是已知模型，回落 \(d.id)")
            extra["X-Dockolate-Fallback"] = d.id
            resolution = ProviderResolution(model: d, matchedBy: "default")
        } else {
            res.json(400, ["error": ["message": "registry 里没有任何对外模型，无法回落", "type": "invalid_request_error"]])
            return
        }
        let model = resolution.model
        guard let port = model.port else {
            res.json(503, ["error": ["message": "「\(model.id)」没有声明端口", "type": "server_error"]])
            return
        }

        // G286：白名单 + allowSwap 严格门 —— 在 ensure/切换之前，409 不产生任何拉起/切换副作用
        if !HubAuthProvider.allows(entry: entry, modelID: model.id) {
            res.json(404, HubAuthProvider.modelNotFoundBody(model.id))
            return
        }
        if let gate = HubAuthProvider.swapGate(entry: entry, model: model, runtime: runtime) {
            res.json(409, gate)
            return
        }

        // 就绪：main 走切换、aux 就地拉起（两者都是阻塞的，客户端等你）
        runtime.startRequest(model.id)
        let ensure = runtime.ensureReady(model, catalog: catalog)
        guard ensure.ok else {
            runtime.finishRequest(model.id)
            HubProviderLog.write("✗ \(model.id) 未能就绪（\(ensure.kind.rawValue)）：\(ensure.message)")
            res.json(ensure.httpStatus, [
                "error": [
                    "message": ensure.message,
                    "type": ensure.kind == .busy ? "model_busy" : "server_error",
                    "requested": model.id,
                    "kind": ensure.kind.rawValue,
                ]
            ], extra: extra)
            return
        }

        // 上游模型名改写（引擎只认自己的 id）
        if let up = model.upstreamModel, payload["model"] as? String != up {
            payload["model"] = up
        }
        // 思考档 → 模板参数
        if let plan = ProviderCatalog.thinkPlan(model: model, nameLevel: resolution.thinkFromName, payload: payload) {
            var ctk = (payload["chat_template_kwargs"] as? [String: Any]) ?? [:]
            if plan.enable {
                ctk["enable_thinking"] = true
                if ctk["reasoning_effort"] == nil { ctk["reasoning_effort"] = plan.effort }
            } else {
                ctk["enable_thinking"] = false
                ctk.removeValue(forKey: "reasoning_effort")
            }
            payload["chat_template_kwargs"] = ctk
            // OpenAI 云端词汇：Splash 自己认顶层 reasoning_effort，别的不认就丢
            payload.removeValue(forKey: "reasoning")
            if (model.engine ?? "").lowercased() == "splash" {
                payload["reasoning_effort"] = plan.enable ? (plan.effort ?? "medium") : "none"
            } else {
                payload.removeValue(forKey: "reasoning_effort")
            }
            HubProviderLog.write("思考档：\(model.id) → \(plan.enable ? (plan.effort ?? "medium") : "off")（\(plan.source)）")
        }
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            runtime.finishRequest(model.id)
            res.json(400, ["error": ["message": "改写后的请求体无法编码", "type": "invalid_request_error"]])
            return
        }

        var headers: [String: String] = [:]
        for (k, v) in req.headers {
            switch k {
            case "host", "content-length", "connection", "accept-encoding", "transfer-encoding":
                continue
            default: headers[k] = v
            }
        }
        let stream = (payload["stream"] as? Bool) ?? false
        HubProviderLog.write("→ \(req.path) model=\(model.id) lane=\(model.lane.rawValue) "
                             + "ensure=\(ensure.kind.rawValue) stream=\(stream) port=\(port)")
        let tag = "\(model.id) \(req.path)"
        let relay = HubUpstreamRelay(port: port, path: req.path, headers: headers, body: body,
                                     response: res, tag: tag) {
            runtime.finishRequest(model.id)
        }
        relay.start()
    }

    // ---------- 就绪探测 / 拉起（按模型 id，不转发请求本身） ----------

    private static func ensure(_ req: HubHTTPServer.Request, _ res: HubHTTPServer.Response,
                               runtime: HubProviderRuntime, entry: KeyEntry?) {
        let catalog = ProviderCatalog.load()
        guard let payload = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any],
              let requested = (payload["model"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
              !requested.isEmpty else {
            res.json(400, ["error": ["message": "请求体需要 {\"model\":\"<模型 id>\"}",
                                     "type": "invalid_request_error"]])
            return
        }
        guard let model = catalog.resolve(requested)?.model else {
            res.json(400, ["error": ["message": "registry 里没有模型「\(requested)」",
                                     "type": "invalid_request_error"]])
            return
        }
        // G286：白名单对所有 key 生效（含 admin）；ensure 本体是管理动作，不受 allowSwap 约束
        if !HubAuthProvider.allows(entry: entry, modelID: model.id) {
            res.json(404, HubAuthProvider.modelNotFoundBody(model.id))
            return
        }
        runtime.startRequest(model.id)
        let e = runtime.ensureReady(model, catalog: catalog)
        runtime.finishRequest(model.id)
        if e.ok {
            res.json(200, ["ok": true, "model": model.id, "kind": e.kind.rawValue,
                            "seconds": e.seconds, "message": e.message])
        } else {
            res.json(e.httpStatus, ["error": [
                "message": e.message,
                "type": e.kind == .busy ? "model_busy" : "server_error",
                "requested": model.id,
                "kind": e.kind.rawValue,
            ]])
        }
    }

    // ---------- 音频（multipart 透传） ----------

    private static func audio(_ req: HubHTTPServer.Request, _ res: HubHTTPServer.Response,
                              runtime: HubProviderRuntime, entry: KeyEntry?) {
        let catalog = ProviderCatalog.load()
        let requested = formField(req.body, name: "model")
            ?? ((try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any])?["model"] as? String
            ?? ""
        let resolution = catalog.resolve(requested) ?? catalog.defaultModel.map { ProviderResolution(model: $0, matchedBy: "default") }
        guard let model = resolution?.model, let port = model.port else {
            res.json(400, ["error": ["message": "无法确定音频模型（requested=\(requested)）", "type": "invalid_request_error"]])
            return
        }
        // G286：白名单 + allowSwap 严格门（在 ensure 之前，409 无副作用）
        if !HubAuthProvider.allows(entry: entry, modelID: model.id) {
            res.json(404, HubAuthProvider.modelNotFoundBody(model.id))
            return
        }
        if let gate = HubAuthProvider.swapGate(entry: entry, model: model, runtime: runtime) {
            res.json(409, gate)
            return
        }
        runtime.startRequest(model.id)
        let ensure = runtime.ensureReady(model, catalog: catalog)
        guard ensure.ok else {
            runtime.finishRequest(model.id)
            res.json(ensure.httpStatus, ["error": ["message": ensure.message,
                                                   "type": "server_error", "requested": model.id]])
            return
        }
        let ctype = req.header("content-type") ?? "application/octet-stream"
        HubProviderLog.write("→ \(req.path) model=\(model.id) lane=\(model.lane.rawValue) api=\(model.api.kind.rawValue) port=\(port)")

        switch model.api.kind {
        case .whisper:
            // 引擎方言：文件路径 + JSON。hub 负责把 multipart 落成临时文件再翻译回来。
            guard let multipart = HubMultipart.parse(body: req.body, contentType: ctype) else {
                runtime.finishRequest(model.id)
                res.json(400, ["error": ["message": "multipart 解析失败（content-type=\(ctype)）",
                                          "type": "invalid_request_error"]])
                return
            }
            let t0 = Date()
            let out = HubAdapter.transcribe(model: model, port: port, multipart: multipart)
            runtime.finishRequest(model.id)
            HubProviderLog.write(String(format: "⇢ %@ %@ %@（%.1fs）", model.id, req.path,
                                        out.ok ? "ok" : "失败：\(out.note)",
                                        Date().timeIntervalSince(t0)))
            res.json(out.status, out.payload)
        default:
            var headers: [String: String] = [:]
            for (k, v) in req.headers {
                switch k {
                case "host", "content-length", "connection", "accept-encoding", "transfer-encoding":
                    continue
                default: headers[k] = v
                }
            }
            let relay = HubUpstreamRelay(port: port, path: model.api.path ?? req.path, headers: headers,
                                         body: req.body, response: res, tag: "\(model.id) \(req.path)") {
                runtime.finishRequest(model.id)
            }
            relay.start()
        }
    }

    // ---------- 文生图（ComfyUI · 脚本方言） ----------

    private static func images(_ req: HubHTTPServer.Request, _ res: HubHTTPServer.Response,
                               runtime: HubProviderRuntime, entry: KeyEntry?) {
        let catalog = ProviderCatalog.load()
        guard let body = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] else {
            res.json(400, ["error": ["message": "请求体不是合法 JSON", "type": "invalid_request_error"]])
            return
        }
        let requested = body["model"] as? String ?? ""
        let model = catalog.resolve(requested)?.model
            ?? catalog.models.first { ($0.group ?? "") == "image" && $0.exposed }
        guard let model, let port = model.port else {
            res.json(400, ["error": ["message": "registry 里没有可用的出图模型（requested=\(requested)）",
                                      "type": "invalid_request_error"]])
            return
        }
        let prompt = (body["prompt"] as? String) ?? ""
        guard !prompt.isEmpty else {
            res.json(400, ["error": ["message": "prompt 不能为空", "type": "invalid_request_error"]])
            return
        }
        let size = (body["size"] as? String) ?? "1280x704"
        let parts = size.split(separator: "x").compactMap { Int($0) }
        let w = parts.count == 2 ? parts[0] : 1280
        let h = parts.count == 2 ? parts[1] : 704
        let n = max(1, min(4, (body["n"] as? NSNumber)?.intValue ?? 1))
        let seed = (body["seed"] as? NSNumber)?.intValue ?? (Int(Date().timeIntervalSince1970) % 100_000)
        let prefix = "hub_" + String(Int(Date().timeIntervalSince1970))

        // G286：白名单 + allowSwap 严格门（在 ensure 之前，409 无副作用）
        if !HubAuthProvider.allows(entry: entry, modelID: model.id) {
            res.json(404, HubAuthProvider.modelNotFoundBody(model.id))
            return
        }
        if let gate = HubAuthProvider.swapGate(entry: entry, model: model, runtime: runtime) {
            res.json(409, gate)
            return
        }
        runtime.startRequest(model.id)
        let ensure = runtime.ensureReady(model, catalog: catalog)
        guard ensure.ok else {
            runtime.finishRequest(model.id)
            res.json(ensure.httpStatus, ["error": ["message": ensure.message,
                                                   "type": ensure.kind == .busy ? "model_busy" : "server_error",
                                                   "requested": model.id]])
            return
        }
        guard model.api.kind == .script else {
            runtime.finishRequest(model.id)
            res.json(501, ["error": ["message": "「\(model.id)」的 api.kind 不是 script，hub 不知道怎么出图",
                                      "type": "server_error"]])
            return
        }
        let t0 = Date()
        var files: [String] = []
        var log = ""
        for i in 0..<n {
            let vars: [String: String] = [
                "prompt": prompt,
                "negative": (body["negative_prompt"] as? String) ?? "",
                "size": "\(w)x\(h)", "w": "\(w)", "h": "\(h)",
                "n": "\(n)", "seed": "\(seed + i)",
                "prefix": n > 1 ? "\(prefix)_\(i + 1)" : prefix,
                "out_dir": model.api.outDir ?? "",
            ]
            let r = HubAdapter.runScript(model: model, vars: vars)
            log = r.log
            if !r.ok {
                runtime.finishRequest(model.id)
                HubProviderLog.write("✗ 出图失败 \(model.id)：\(r.log.suffix(300))")
                res.json(503, ["error": ["message": "出图失败（「\(model.id)」）：\n" + String(r.log.suffix(800)),
                                          "type": "server_error"]])
                return
            }
            files.append(contentsOf: r.files)
        }
        runtime.finishRequest(model.id)
        let seconds = Date().timeIntervalSince(t0)
        HubProviderLog.write(String(format: "⇢ %@ /v1/images/generations 完成（%.1fs · %d 张）",
                                    model.id, seconds, files.count))
        var data: [[String: Any]] = []
        for f in files {
            var item: [String: Any] = ["url": "file://" + f, "path": f]
            if (body["response_format"] as? String) == "b64_json",
               let d = try? Data(contentsOf: URL(fileURLWithPath: f)) {
                item["b64_json"] = d.base64EncodedString()
            }
            data.append(item)
        }
        res.json(200, [
            "created": Int(Date().timeIntervalSince1970),
            "data": data,
            "x_dockolate": ["model": model.id, "port": port, "size": "\(w)x\(h)",
                            "seconds": seconds, "log_tail": String(log.suffix(600))],
        ])
    }

    // ---------- 视频（H3 · 同路径 JSON 透传） ----------

    private static func video(_ req: HubHTTPServer.Request, _ res: HubHTTPServer.Response,
                              runtime: HubProviderRuntime, entry: KeyEntry?) {
        let catalog = ProviderCatalog.load()
        guard var body = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] else {
            res.json(400, ["error": ["message": "请求体不是合法 JSON", "type": "invalid_request_error"]])
            return
        }
        let requested = body["model"] as? String ?? ""
        let model = catalog.resolve(requested)?.model
            ?? catalog.models.first { ($0.group ?? "") == "gen" }
        guard let model, let port = model.port else {
            res.json(400, ["error": ["message": "registry 里没有可用的视频模型（requested=\(requested)）",
                                      "type": "invalid_request_error"]])
            return
        }
        // G286：白名单 + allowSwap 严格门（在 ensure 之前，409 无副作用）
        if !HubAuthProvider.allows(entry: entry, modelID: model.id) {
            res.json(404, HubAuthProvider.modelNotFoundBody(model.id))
            return
        }
        if let gate = HubAuthProvider.swapGate(entry: entry, model: model, runtime: runtime) {
            res.json(409, gate)
            return
        }
        runtime.startRequest(model.id)
        let ensure = runtime.ensureReady(model, catalog: catalog)
        guard ensure.ok else {
            runtime.finishRequest(model.id)
            res.json(ensure.httpStatus, ["error": ["message": ensure.message,
                                                   "type": ensure.kind == .busy ? "model_busy" : "server_error",
                                                   "requested": model.id]])
            return
        }
        if let up = model.upstreamModel { body["model"] = up }
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else {
            runtime.finishRequest(model.id)
            res.json(400, ["error": ["message": "请求体无法编码", "type": "invalid_request_error"]])
            return
        }
        let path = model.api.path ?? "/v1/video/generations"
        HubProviderLog.write("→ \(req.path) model=\(model.id) lane=\(model.lane.rawValue) port=\(port)（视频，最长 \(Int(model.api.timeout))s）")
        let t0 = Date()
        guard let (status, data) = HubJSON.call(port: port, path: path, body: payload,
                                                timeout: model.api.timeout) else {
            runtime.finishRequest(model.id)
            res.json(502, ["error": ["message": "视频引擎端口 \(port) 不可达", "type": "server_error"]])
            return
        }
        runtime.finishRequest(model.id)
        HubProviderLog.write(String(format: "⇢ %@ %@ → %d（%.1fs）", model.id, path, status,
                                    Date().timeIntervalSince(t0)))
        let obj = (try? JSONSerialization.jsonObject(with: data))
            ?? ["error": ["message": String(decoding: data.prefix(800), as: UTF8.self), "type": "server_error"]]
        res.json(status, obj)
    }

    /// 从 multipart 里取一个文本字段（够用即可：只认 `name="x"` 后紧跟的那段值）
    static func formField(_ body: Data, name: String) -> String? {
        guard let text = String(data: body, encoding: .utf8) ?? String(data: body, encoding: .isoLatin1) else {
            return nil
        }
        let marker = "name=\"\(name)\""
        guard let r = text.range(of: marker) else { return nil }
        let rest = text[r.upperBound...]
        guard let sep = rest.range(of: "\r\n\r\n") else { return nil }
        let value = rest[sep.upperBound...]
        if let end = value.range(of: "\r\n") {
            return String(value[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
}

// MARK: - CLI

enum HubProviderCLI {
    static func run(arguments: [String]) -> Int32 {
        HubProviderLog.rotateIfNeeded()
        let catalog = ProviderCatalog.load()
        var port = catalog.config.port
        if let a = arguments.first(where: { $0.hasPrefix("--port=") }),
           let v = Int(a.replacingOccurrences(of: "--port=", with: "")) { port = v }
        // G286：--host= 覆盖 registry provider.host（缺省取配置值）；registry 的 host 到这里才算真接线
        var host = catalog.config.host
        if let a = arguments.first(where: { $0.hasPrefix("--host=") }) {
            let v = String(a.dropFirst("--host=".count)).trimmingCharacters(in: .whitespaces)
            if !v.isEmpty { host = v }
        }
        guard port > 0, port < 65536, let p = UInt16(exactly: port) else {
            print("端口不合法：\(port)")
            return 2
        }
        let runtime = HubProviderRuntime()
        runtime.servingPort = port
        runtime.boundHost = host
        let server = HubHTTPServer(port: p, host: host) { req, res in
            HubProviderRouter.handle(req, res, runtime: runtime)
        }
        do {
            try server.start()
        } catch {
            HubProviderLog.write("启动失败：\(error.localizedDescription)")
            print("启动失败：\(error.localizedDescription)")
            return 1
        }
        HubProviderLog.write("Dockolate Hub 供应商已启动：http://\(host):\(p)/v1"
                             + " · registry=\(catalog.source) · main=\(catalog.selectable.map { $0.id }.joined(separator: ","))"
                             + " · 默认=\(catalog.defaultModel?.id ?? "-")")
        writeStateFile(port: port, catalog: catalog, runtime: runtime)
        signal(SIGTERM) { _ in
            HubProviderLog.write("收到 SIGTERM，退出")
            exit(0)
        }
        signal(SIGINT) { _ in exit(0) }

        // 心跳：状态文件每 15s 落一次，供 GUI / --provider-status / 排障读
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler {
            let c = ProviderCatalog.load()
            writeStateFile(port: port, catalog: c, runtime: runtime)
        }
        timer.resume()
        providerTimer = timer
        dispatchMain()
    }

    private static var providerTimer: DispatchSourceTimer?

    private static var statePath: String { SupportDir.path("provider.json") }

    static func writeStateFile(port: Int, catalog: ProviderCatalog, runtime: HubProviderRuntime) {
        SupportDir.ensure()
        let cfg = LauncherConfig.load()
        let (running, strays) = runtime.occupancy(catalog, cfg: cfg)
        var snap = runtime.snapshot(catalog, running: running, strays: strays,
                                    reserveGB: cfg.reserveGB)
        snap["generated_at"] = ISO8601DateFormatter().string(from: Date())
        snap["interval_sec"] = 15
        let data = (try? JSONSerialization.data(withJSONObject: snap,
                                                options: [.prettyPrinted, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        try? data.write(to: URL(fileURLWithPath: statePath), options: .atomic)
    }

    /// `--provider-models`：打印 /v1/models 会给出的那份目录（不探测端口）
    static func printModels() -> Int32 {
        let catalog = ProviderCatalog.load()
        let payload = catalog.modelsPayload(scope: catalog.config.catalogScope) { _ in false }
        let data = (try? JSONSerialization.data(withJSONObject: payload,
                                                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
            ?? Data("{}".utf8)
        print(String(decoding: data, as: UTF8.self))
        return 0
    }

    /// `--provider-status`：打一次真实清点（含在途计数、最近一次 ensure）
    static func printStatus() -> Int32 {
        let catalog = ProviderCatalog.load()
        let cfg = LauncherConfig.load()
        var rows: [[String: Any]] = []
        for m in catalog.models {
            let running = m.port.map { ReleaseGate.listenerPids($0).count > 0 } ?? false
            rows.append([
                "id": m.id,
                "lane": m.lane.rawValue,
                "selectable": m.selectable,
                "exposed": m.exposed,
                "running": running,
                "port": m.port ?? 0,
                "recipe": m.recipe ?? "",
            ])
        }
        // G286：生效绑定值 —— provider.json <60s 新鲜才报（否则标 stale）；与 registry 配置值 host/port 并列
        var boundHost: String = "unknown"
        var boundPort = 0
        var providerPid = 0
        var stateStale = true
        if let d = try? Data(contentsOf: URL(fileURLWithPath: statePath)),
           let snapObj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
           let gen = snapObj["generated_at"] as? String,
           let when = ISO8601DateFormatter().date(from: gen),
           Date().timeIntervalSince(when) < 60 {
            stateStale = false
            if let p = snapObj["provider"] as? [String: Any] {
                boundHost = (p["bound_host"] as? String) ?? "unknown"
                boundPort = (p["bound_port"] as? NSNumber)?.intValue ?? 0
                providerPid = (p["pid"] as? NSNumber)?.intValue ?? 0
            }
        }
        let obj: [String: Any] = [
            "registry": catalog.source,
            "provider": [
                "host": catalog.config.host,
                "port": catalog.config.port,
                "bound_host": boundHost,
                "bound_port": boundPort,
                "provider_pid": providerPid,
                "state_file_stale": stateStale,
                "default_model": catalog.defaultModel?.id ?? "",
                "swap_on_select": catalog.config.swapOnSelect,
                "swap_drain_seconds": catalog.config.swapDrainSeconds,
                "aux_lazy_start": catalog.config.auxLazyStart,
                "serving": LocalHTTP.connectable(port: catalog.config.port, timeoutMs: 400),
            ],
            "models": rows,
            "state_file": statePath,
            "state_file_exists": FileManager.default.fileExists(atPath: statePath),
            "config": ["reserveGB": cfg.reserveGB, "recipes": cfg.recipes.count],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj,
                                                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
            ?? Data("{}".utf8)
        print(String(decoding: data, as: UTF8.self))
        return 0
    }
}
