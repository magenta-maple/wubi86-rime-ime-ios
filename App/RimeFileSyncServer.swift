import Foundation
import Network
import UIKit

/// 主 App 前台本地 HTTP：电脑浏览器管理 Rime 配置目录
final class RimeFileSyncServer: ObservableObject {
    static let shared = RimeFileSyncServer()

    @Published private(set) var isRunning = false
    @Published private(set) var port: UInt16 = 8765
    @Published private(set) var lastError: String?
    @Published private(set) var lanIPs: [String] = []

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "cn.kylebing.wubi86rime.filesync")
    // 单次请求上限；前端会按批次切分，避免整库一次打满
    private let maxBodyBytes = 96 * 1024 * 1024

    var accessURL: String? {
        guard isRunning, let ip = lanIPs.first ?? LocalNetworkAddress.preferredIPv4() else { return nil }
        return "http://\(ip):\(port)/"
    }

    func start(port: UInt16 = 8765) {
        stop()
        lastError = nil
        self.port = port
        lanIPs = LocalNetworkAddress.ipv4Addresses()

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        UIApplication.shared.isIdleTimerDisabled = true
                    case .failed(let error):
                        self.lastError = error.localizedDescription
                        self.isRunning = false
                        UIApplication.shared.isIdleTimerDisabled = false
                    case .cancelled:
                        self.isRunning = false
                        UIApplication.shared.isIdleTimerDisabled = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.start(queue: queue)
            self.listener = listener
            DispatchQueue.main.async {
                self.isRunning = true
                self.lanIPs = LocalNetworkAddress.ipv4Addresses()
                UIApplication.shared.isIdleTimerDisabled = true
            }
        } catch {
            lastError = error.localizedDescription
            isRunning = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        DispatchQueue.main.async {
            self.isRunning = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    func refreshAddresses() {
        lanIPs = LocalNetworkAddress.ipv4Addresses()
    }

    // MARK: - Connection

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(connection: connection, buffer: Data())
    }

    private func receiveRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                connection.cancel()
                return
            }
            var buf = buffer
            if let data, !data.isEmpty { buf.append(data) }

            guard let headerRange = buf.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete || buf.count > self.maxBodyBytes {
                    connection.cancel()
                } else {
                    self.receiveRequest(connection: connection, buffer: buf)
                }
                return
            }

            let headerData = buf.subdata(in: 0..<headerRange.lowerBound)
            guard let headerText = String(data: headerData, encoding: .utf8) else {
                self.respond(connection, status: 400, body: "bad request", contentType: "text/plain")
                return
            }
            let lines = headerText.split(separator: "\r\n", omittingEmptySubsequences: false).map(String.init)
            guard let requestLine = lines.first else {
                self.respond(connection, status: 400, body: "bad request", contentType: "text/plain")
                return
            }
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.respond(connection, status: 400, body: "bad request", contentType: "text/plain")
                return
            }
            let method = String(parts[0]).uppercased()
            let rawPath = String(parts[1])
            var headers: [String: String] = [:]
            for line in lines.dropFirst() where !line.isEmpty {
                if let idx = line.firstIndex(of: ":") {
                    let key = String(line[..<idx]).trimmingCharacters(in: .whitespaces).lowercased()
                    let value = String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                    headers[key] = value
                }
            }
            let contentLength = Int(headers["content-length"] ?? "0") ?? 0
            if contentLength > self.maxBodyBytes {
                // 返回 JSON，方便前端展示可读错误
                self.respondJSON(connection, status: 413, object: [
                    "ok": false,
                    "error": "单次上传过大（>\(self.maxBodyBytes / 1024 / 1024)MB），请分批或缩小目录"
                ])
                return
            }

            let bodyStart = headerRange.upperBound
            let already = buf.count - bodyStart
            if already >= contentLength {
                let body = contentLength > 0 ? buf.subdata(in: bodyStart..<(bodyStart + contentLength)) : Data()
                self.dispatch(connection: connection, method: method, rawPath: rawPath, headers: headers, body: body)
            } else {
                self.receiveBody(
                    connection: connection,
                    method: method,
                    rawPath: rawPath,
                    headers: headers,
                    body: contentLength > 0 ? buf.subdata(in: bodyStart..<buf.count) : Data(),
                    remaining: contentLength - already
                )
            }
        }
    }

    private func receiveBody(
        connection: NWConnection,
        method: String,
        rawPath: String,
        headers: [String: String],
        body: Data,
        remaining: Int
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 64 * 1024)) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                connection.cancel()
                return
            }
            var newBody = body
            if let data { newBody.append(data) }
            let left = remaining - (data?.count ?? 0)
            if left <= 0 {
                self.dispatch(connection: connection, method: method, rawPath: rawPath, headers: headers, body: newBody)
            } else if isComplete {
                connection.cancel()
            } else {
                self.receiveBody(connection: connection, method: method, rawPath: rawPath, headers: headers, body: newBody, remaining: left)
            }
        }
    }

    // MARK: - Routing

    private func dispatch(
        connection: NWConnection,
        method: String,
        rawPath: String,
        headers: [String: String],
        body: Data
    ) {
        let (path, query) = Self.splitPathQuery(rawPath)

        do {
            switch (method, path) {
            case ("GET", "/"), ("GET", "/index.html"):
                let html = RimeFileManagerPage.html()
                respond(connection, status: 200, body: html, contentType: "text/html; charset=utf-8")

            case ("GET", "/api/info"):
                let info: [String: Any] = [
                    "ok": true,
                    "root": RimeFileStore.rootURL.path,
                    "count": try RimeFileStore.listAll().count,
                    "ips": lanIPs
                ]
                respondJSON(connection, status: 200, object: info)

            case ("GET", "/api/files"):
                let files = try RimeFileStore.listAll().map { e -> [String: Any] in
                    [
                        "path": e.path,
                        "size": e.size,
                        "isDirectory": e.isDirectory,
                        "mtime": e.mtime
                    ]
                }
                respondJSON(connection, status: 200, object: ["ok": true, "files": files])

            case ("GET", "/api/download"):
                guard let rel = query["path"], !rel.isEmpty else {
                    respondJSON(connection, status: 400, object: ["ok": false, "error": "missing path"])
                    return
                }
                let (data, name) = try RimeFileStore.readFile(relativePath: rel)
                respond(
                    connection,
                    status: 200,
                    bodyData: data,
                    contentType: "application/octet-stream",
                    extraHeaders: ["Content-Disposition": "attachment; filename=\"\(name)\""]
                )

            case ("POST", "/api/delete"):
                let paths = try Self.jsonStringArray(body, key: "paths")
                let n = try RimeFileStore.delete(paths: paths)
                respondJSON(connection, status: 200, object: ["ok": true, "deleted": n])

            case ("POST", "/api/clear"):
                let n = try RimeFileStore.clearAll()
                respondJSON(connection, status: 200, object: ["ok": true, "cleared": n])

            case ("POST", "/api/restore-bundled"):
                // 真正复位：清空 + 内置全量覆盖 + 立即部署
                switch RimeConfigDeploy.resetToFactory() {
                case .success:
                    respondJSON(connection, status: 200, object: [
                        "ok": true,
                        "message": "reset to factory and deployed"
                    ])
                case .failure(let msg):
                    respondJSON(connection, status: 500, object: ["ok": false, "error": msg])
                }

            case ("POST", "/api/deploy"):
                // 基于当前配置目录全量部署 Rime（会尝试提升误上传的嵌套方案目录）
                switch RimeConfigDeploy.deployNow() {
                case .success:
                    respondJSON(connection, status: 200, object: ["ok": true, "message": "deployed"])
                case .failure(let msg):
                    respondJSON(connection, status: 500, object: ["ok": false, "error": msg])
                }

            case ("POST", "/api/upload"):
                let ctype = headers["content-type"] ?? ""
                guard let boundary = Self.multipartBoundary(from: ctype) else {
                    respondJSON(connection, status: 400, object: ["ok": false, "error": "expect multipart"])
                    return
                }
                let parts = Self.parseMultipart(body: body, boundary: boundary)
                var saved = 0
                var dirs = 0
                // relpaths 与 files 按出现顺序一一对应（浏览器会剥掉 filename 中的目录）
                var relpaths: [String] = []
                var fileParts: [MultipartPart] = []
                for part in parts {
                    let name = part.name ?? ""
                    if name == "dirs" {
                        let raw = String(data: part.data, encoding: .utf8) ?? part.filename ?? ""
                        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { continue }
                        try RimeFileStore.makeDirectory(relativePath: trimmed)
                        dirs += 1
                        continue
                    }
                    if name == "relpaths" || name == "paths" {
                        let raw = String(data: part.data, encoding: .utf8) ?? ""
                        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { relpaths.append(trimmed) }
                        continue
                    }
                    if name == "files" || name == "file" {
                        fileParts.append(part)
                        continue
                    }
                    // 兼容旧客户端：仅靠 multipart filename
                    if let filename = part.filename, !filename.isEmpty {
                        try RimeFileStore.writeUpload(relativePath: filename, data: part.data)
                        saved += 1
                    }
                }
                for (idx, part) in fileParts.enumerated() {
                    let path: String
                    if idx < relpaths.count {
                        path = relpaths[idx]
                    } else if let filename = part.filename, !filename.isEmpty {
                        path = filename
                    } else {
                        continue
                    }
                    try RimeFileStore.writeUpload(relativePath: path, data: part.data)
                    saved += 1
                }
                respondJSON(connection, status: 200, object: ["ok": true, "saved": saved, "dirs": dirs])

            case ("POST", "/api/mkdir"):
                let path: String
                if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                   let p = obj["path"] as? String {
                    path = p
                } else {
                    path = String(data: body, encoding: .utf8) ?? ""
                }
                try RimeFileStore.makeDirectory(relativePath: path)
                respondJSON(connection, status: 200, object: ["ok": true])

            default:
                respondJSON(connection, status: 404, object: ["ok": false, "error": "not found"])
            }
        } catch {
            respondJSON(connection, status: 500, object: ["ok": false, "error": error.localizedDescription])
        }
    }

    // MARK: - HTTP helpers

    private func respond(
        _ connection: NWConnection,
        status: Int,
        body: String,
        contentType: String,
        extraHeaders: [String: String] = [:]
    ) {
        respond(connection, status: status, bodyData: Data(body.utf8), contentType: contentType, extraHeaders: extraHeaders)
    }

    private func respond(
        _ connection: NWConnection,
        status: Int,
        bodyData: Data,
        contentType: String,
        extraHeaders: [String: String] = [:]
    ) {
        let reason = Self.statusText(status)
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(bodyData.count)\r\n"
        header += "Connection: close\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Cache-Control: no-store\r\n"
        for (k, v) in extraHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "\r\n"
        var payload = Data(header.utf8)
        payload.append(bodyData)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func respondJSON(_ connection: NWConnection, status: Int, object: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        respond(connection, status: status, bodyData: data, contentType: "application/json; charset=utf-8")
    }

    private static func statusText(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 404: return "Not Found"
        case 413: return "Payload Too Large"
        case 500: return "Internal Server Error"
        default: return "OK"
        }
    }

    private static func splitPathQuery(_ raw: String) -> (String, [String: String]) {
        let decoded = raw.removingPercentEncoding ?? raw
        let comps = decoded.split(separator: "?", maxSplits: 1).map(String.init)
        let path = comps.first ?? "/"
        var query: [String: String] = [:]
        if comps.count > 1 {
            for pair in comps[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 {
                    query[kv[0]] = kv[1].removingPercentEncoding ?? kv[1]
                } else if kv.count == 1 {
                    query[kv[0]] = ""
                }
            }
        }
        return (path, query)
    }

    private static func jsonStringArray(_ body: Data, key: String) throws -> [String] {
        guard let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              let arr = obj[key] as? [String] else {
            throw NSError(domain: "RimeFileSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "invalid json"])
        }
        return arr
    }

    private static func multipartBoundary(from contentType: String) -> String? {
        // multipart/form-data; boundary=----...
        for part in contentType.split(separator: ";") {
            let p = part.trimmingCharacters(in: .whitespaces)
            if p.lowercased().hasPrefix("boundary=") {
                return String(p.dropFirst("boundary=".count))
            }
        }
        return nil
    }

    private struct MultipartPart {
        var name: String?
        var filename: String?
        var data: Data
    }

    private static func parseMultipart(body: Data, boundary: String) -> [MultipartPart] {
        let sep = Data("--\(boundary)".utf8)
        var parts: [MultipartPart] = []
        var searchStart = 0
        while let r = body.range(of: sep, in: searchStart..<body.count) {
            searchStart = r.upperBound
            if searchStart + 1 < body.count, body[searchStart] == UInt8(ascii: "-"), body[searchStart + 1] == UInt8(ascii: "-") {
                break
            }
            // skip CRLF after boundary
            if searchStart + 1 < body.count, body[searchStart] == 13, body[searchStart + 1] == 10 {
                searchStart += 2
            }
            guard let next = body.range(of: sep, in: searchStart..<body.count) else { break }
            var partData = body.subdata(in: searchStart..<next.lowerBound)
            // trim trailing CRLF
            if partData.count >= 2, partData[partData.count - 2] == 13, partData[partData.count - 1] == 10 {
                partData.removeLast(2)
            }
            if let headerEnd = partData.range(of: Data("\r\n\r\n".utf8)) {
                let headerBlob = partData.subdata(in: 0..<headerEnd.lowerBound)
                let content = partData.subdata(in: headerEnd.upperBound..<partData.count)
                let headerStr = String(data: headerBlob, encoding: .utf8) ?? ""
                var name: String?
                var filename: String?
                for line in headerStr.split(separator: "\r\n") {
                    let lower = line.lowercased()
                    if lower.hasPrefix("content-disposition:") {
                        name = extractHeaderParam(String(line), key: "name")
                        filename = extractHeaderParam(String(line), key: "filename")
                    }
                }
                parts.append(MultipartPart(name: name, filename: filename, data: content))
            }
            searchStart = next.lowerBound
        }
        return parts
    }

    private static func extractHeaderParam(_ line: String, key: String) -> String? {
        // name="files"; filename="a.yaml"
        let pattern = "\(key)=\""
        guard let r = line.range(of: pattern, options: .caseInsensitive) else { return nil }
        let rest = line[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }
}
