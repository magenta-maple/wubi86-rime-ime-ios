import CryptoKit
import Foundation

/// 云端词库 API（对齐码表助手 portal-go JWT：Bearer + X-Access-Token 续签）
enum WubiCloudAPI {
    enum APIError: LocalizedError {
        case notLoggedIn
        case invalidURL
        case httpStatus(Int)
        case serverMessage(String)
        case decodeFailed
        case contentTooLarge(Int)
        case emptyResponse
        case revisionConflict(Int)

        var errorDescription: String? {
            switch self {
            case .notLoggedIn: return "未登录，请先登录"
            case .invalidURL: return "请求地址无效"
            case .httpStatus(let code): return "网络错误（HTTP \(code)）"
            case .serverMessage(let msg): return msg
            case .decodeFailed: return "响应解析失败"
            case .contentTooLarge(let max): return "同步内容超过 \(max) 字"
            case .emptyResponse: return "服务器无返回"
            case .revisionConflict: return "版本已变化"
            }
        }
    }

    private struct PublicSystemConfig: Decodable {
        let dict_sync_max_chars: Int?
    }

    private static let maxCharsCacheLock = NSLock()
    private static var maxCharsCache: (value: Int, at: Date)?
    private static let maxCharsCacheTTL: TimeInterval = 300

    /// 公开配置中的同步字符上限；失败回退本地默认。短时缓存避免连续 push 重复请求。
    static func fetchDictSyncMaxChars(baseURL: String = WubiCloudConfig.baseURL) async -> Int {
        maxCharsCacheLock.lock()
        if let cached = maxCharsCache, Date().timeIntervalSince(cached.at) < maxCharsCacheTTL {
            let value = cached.value
            maxCharsCacheLock.unlock()
            return value
        }
        maxCharsCacheLock.unlock()

        let fallback = WubiCloudConfig.syncMaxContentLength
        do {
            let url = try makeURL(base: baseURL, path: "system-config")
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            let (data, response) = try await URLSession.shared.data(for: request)
            try validateHTTP(response)
            let envelope = try JSONDecoder().decode(Envelope<PublicSystemConfig>.self, from: data)
            let value = envelope.data?.dict_sync_max_chars ?? 0
            let maxChars = value > 0 ? value : fallback
            maxCharsCacheLock.lock()
            maxCharsCache = (maxChars, Date())
            maxCharsCacheLock.unlock()
            return maxChars
        } catch {
            return fallback
        }
    }

    private struct Envelope<T: Decodable>: Decodable {
        let success: Bool
        let message: String?
        let data: T?
    }

    private struct EmptyData: Decodable {}

    // MARK: - Register

    struct RegisterData {
        let uid: Int?
        let email_verified: Bool?

        init(uid: Int? = nil, email_verified: Bool? = nil) {
            self.uid = uid
            self.email_verified = email_verified
        }
    }

    /// POST user/register；App HMAC 免邀请码。成功后仍需邮箱验证再登录。
    @discardableResult
    static func register(
        email: String,
        password: String,
        nickname: String,
        baseURL: String = WubiCloudConfig.baseURL
    ) async throws -> RegisterData {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let nick = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mail.isEmpty, !password.isEmpty else {
            throw APIError.serverMessage("请填写邮箱和密码")
        }
        let ts = Int64(Date().timeIntervalSince1970)
        let client = WubiCloudConfig.registerClient
        let sign = appRegisterSign(client: client, email: mail, ts: ts)

        let url = try makeURL(base: baseURL, path: "user/register")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": mail,
            "password": password,
            "nickname": nick,
            "client": client,
            "ts": ts,
            "sign": sign
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        // portal 失败时常把 data 设成 ""，不能按强类型 RegisterData 解码
        let root = try decodePortalRoot(data)
        guard root.success else {
            throw APIError.serverMessage(root.message ?? "注册失败")
        }
        let payload = root.dataObject
        let uid = portalInt(payload?["uid"])
        let verified = payload?["email_verified"] as? Bool
        return RegisterData(uid: uid, email_verified: verified)
    }

    // MARK: - Login

    /// POST user/login；成功后写入 WubiCloudConfig.userInfo（含 data.token）
    /// portal 失败时 data 常为 ""，未验证邮箱时为 {code,email}，不能按强类型 LoginData 解码。
    static func login(email: String, password: String, baseURL: String = WubiCloudConfig.baseURL) async throws -> WubiCloudUserInfo {
        let url = try makeURL(base: baseURL, path: "user/login")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email,
            "password": password
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        applyRenewedToken(from: response)
        let root = try decodePortalRoot(data)
        guard root.success else {
            // 未验证邮箱：data.code == email_not_verified
            let code = root.dataObject?["code"] as? String
            if code == "email_not_verified" {
                throw APIError.serverMessage(root.message ?? "邮箱尚未验证，请查收验证邮件后再登录")
            }
            throw APIError.serverMessage(root.message ?? "登录失败")
        }
        guard let payload = root.dataObject else {
            throw APIError.serverMessage(root.message ?? "登录失败")
        }
        let token = portalString(payload["token"])
        guard !token.isEmpty else {
            throw APIError.serverMessage(root.message ?? "登录失败：未返回 token")
        }
        let uid = portalInt(payload["uid"]) ?? 0
        let mail = portalString(payload["email"])
        let info = WubiCloudUserInfo(
            uid: uid,
            email: mail.isEmpty ? email : mail,
            nickname: portalString(payload["nickname"]),
            token: token,
            avatar: portalString(payload["avatar"])
        )
        WubiCloudConfig.baseURL = baseURL
        WubiCloudConfig.userInfo = info
        return info
    }

    // MARK: - Avatar

    // GET user/avatar?email= 公开接口，返回头像地址。失败时 data 也可能是 ""。
    static func fetchAvatar(email: String, baseURL: String = WubiCloudConfig.baseURL) async throws -> String {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var components = URLComponents(url: try makeURL(base: baseURL, path: "user/avatar"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "email", value: trimmed)]
        guard let url = components?.url else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        let root = try decodePortalRoot(data)
        guard root.success else {
            throw APIError.serverMessage(root.message ?? "读取头像失败")
        }
        return portalString(root.dataObject?["avatar"])
    }

    // 已登录时刷新本地头像地址，失败则保留原来的。请求返回前若已退出，不再把旧 token 写回去。
    @discardableResult
    static func refreshStoredAvatar() async -> String {
        guard let info = WubiCloudConfig.userInfo, info.isLoggedIn, !info.email.isEmpty else { return "" }
        guard let url = try? await fetchAvatar(email: info.email), !url.isEmpty else {
            return WubiCloudConfig.userInfo?.avatar ?? ""
        }
        guard var latest = WubiCloudConfig.userInfo, latest.isLoggedIn, latest.uid == info.uid else {
            return ""
        }
        if latest.avatar != url {
            latest.avatar = url
            WubiCloudConfig.userInfo = latest
        }
        return url
    }

    // MARK: - Dict pull / push

    struct DictMeta: Decodable {
        let revision: Int
        let content_hash: String?
        let word_count: Int?
        let date_update: String?
    }

    struct PullData: Decodable {
        let title: String?
        let content: String?
        let revision: Int?
    }

    private struct PushData: Decodable {
        let revision: Int?
        let conflict: Bool?
    }

    // GET wubi/dict/meta。没有备份时返回 nil。
    static func fetchMeta(
        title: String = WubiCloudConfig.syncDictFileName,
        userInfo: WubiCloudUserInfo? = WubiCloudConfig.userInfo,
        baseURL: String = WubiCloudConfig.baseURL
    ) async throws -> DictMeta? {
        guard let userInfo, userInfo.isLoggedIn else { throw APIError.notLoggedIn }
        var components = URLComponents(url: try makeURL(base: baseURL, path: "dict/meta"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "title", value: title)]
        guard let url = components.url else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        applyAuth(userInfo, to: &request)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        applyRenewedToken(from: response)
        let envelope = try JSONDecoder().decode(Envelope<DictMeta>.self, from: data)
        guard envelope.success else {
            let msg = envelope.message ?? ""
            if msg.contains("不存在") || msg.contains("未") { return nil }
            throw APIError.serverMessage(msg.isEmpty ? "读取版本失败" : msg)
        }
        guard let meta = envelope.data, meta.revision > 0 else { return nil }
        return meta
    }

    /// GET wubi/dict/pull?title=…；content 为 YAML 原文
    /// 云端无备份时返回 nil
    static func pullDict(
        title: String = WubiCloudConfig.syncDictFileName,
        userInfo: WubiCloudUserInfo? = WubiCloudConfig.userInfo,
        baseURL: String = WubiCloudConfig.baseURL
    ) async throws -> (title: String, yaml: String, revision: Int)? {
        guard let userInfo, userInfo.isLoggedIn else { throw APIError.notLoggedIn }
        var components = URLComponents(url: try makeURL(base: baseURL, path: "dict/pull"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "title", value: title)]
        guard let url = components.url else { throw APIError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        applyAuth(userInfo, to: &request)

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        applyRenewedToken(from: response)
        let envelope = try JSONDecoder().decode(Envelope<PullData>.self, from: data)
        guard envelope.success else {
            let msg = envelope.message ?? ""
            if msg.contains("不存在") || msg.contains("未") || msg.lowercased().contains("not found") {
                return nil
            }
            throw APIError.serverMessage(msg.isEmpty ? "拉取失败" : msg)
        }
        guard let payload = envelope.data, let yaml = payload.content, !yaml.isEmpty else {
            return nil
        }
        return (payload.title ?? title, yaml, payload.revision ?? 0)
    }

    /// PUT wubi/dict/push。baseRevision 为空时按旧客户端整份覆盖。返回写入后的版本。
    @discardableResult
    static func pushDict(
        title: String = WubiCloudConfig.syncDictFileName,
        yaml: String,
        wordCount: Int,
        baseRevision: Int? = nil,
        userInfo: WubiCloudUserInfo? = WubiCloudConfig.userInfo,
        baseURL: String = WubiCloudConfig.baseURL
    ) async throws -> Int {
        guard let userInfo, userInfo.isLoggedIn else { throw APIError.notLoggedIn }
        let maxChars = await fetchDictSyncMaxChars(baseURL: baseURL)
        guard yaml.count < maxChars else {
            throw APIError.contentTooLarge(maxChars)
        }
        let url = try makeURL(base: baseURL, path: "dict/push")
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(userInfo, to: &request)

        // 原文上传，与云端 utf8mb4 存储一致
        var body: [String: Any] = [
            "title": title,
            "content": yaml,
            "contentSize": yaml.count,
            "wordCount": wordCount
        ]
        if let baseRevision {
            body["baseRevision"] = baseRevision
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        applyRenewedToken(from: response)
        let envelope = try JSONDecoder().decode(Envelope<PushData>.self, from: data)
        if envelope.data?.conflict == true || (envelope.message ?? "").contains("版本已变化") {
            throw APIError.revisionConflict(envelope.data?.revision ?? 0)
        }
        guard envelope.success else {
            throw APIError.serverMessage(envelope.message ?? "上传失败")
        }
        WubiCloudConfig.lastSyncAt = Date()
        return envelope.data?.revision ?? 0
    }

    // MARK: - Extra dict（线上分类词库，只拉不推）

    /// 扩展词库词条（POST wubi/word/export-extra）
    struct ExtraWordItem: Decodable, Equatable {
        let id: Int?
        let code: String
        let word: String
        let priority: FlexibleInt?
        let comment: String?
        let category_id: Int
        let category_name: String

        var weight: Int {
            priority?.value ?? 0
        }
    }

    /// 兼容服务端 priority 为 Int / String
    struct FlexibleInt: Decodable, Equatable {
        let value: Int
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let i = try? c.decode(Int.self) {
                value = i
            } else if let s = try? c.decode(String.self), let i = Int(s.trimmingCharacters(in: .whitespaces)) {
                value = i
            } else {
                value = 0
            }
        }
    }

    /// POST wubi/word/export-extra：拉取线上扩展词库全部分类词条
    static func pullExtraDict(
        userInfo: WubiCloudUserInfo? = WubiCloudConfig.userInfo,
        baseURL: String = WubiCloudConfig.baseURL
    ) async throws -> [ExtraWordItem] {
        guard let userInfo, userInfo.isLoggedIn else { throw APIError.notLoggedIn }
        let url = try makeURL(base: baseURL, path: "word/export-extra")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(userInfo, to: &request)
        request.httpBody = Data("{}".utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        applyRenewedToken(from: response)
        let envelope = try JSONDecoder().decode(Envelope<[ExtraWordItem]>.self, from: data)
        guard envelope.success, let list = envelope.data else {
            throw APIError.serverMessage(envelope.message ?? "拉取扩展词库失败")
        }
        return list
    }

    // MARK: - Helpers

    // portal 的 data 可能是对象、""、数字等；先宽松读 success/message。
    private struct PortalRoot {
        let success: Bool
        let message: String?
        let dataObject: [String: Any]?
    }

    private static func decodePortalRoot(_ data: Data) throws -> PortalRoot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decodeFailed
        }
        let success = root["success"] as? Bool ?? false
        let message = root["message"] as? String
        let dataObject = root["data"] as? [String: Any]
        return PortalRoot(success: success, message: message, dataObject: dataObject)
    }

    // QueryMap 数字常是 NSNumber；个别字段也可能是字符串。
    private static func portalInt(_ value: Any?) -> Int? {
        switch value {
        case let n as NSNumber: return n.intValue
        case let i as Int: return i
        case let s as String: return Int(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    private static func portalString(_ value: Any?) -> String {
        switch value {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case .none, is NSNull: return ""
        default: return String(describing: value!)
        }
    }

    // portal-go：HMAC-SHA256(secret, client + "\n" + email + "\n" + ts) 十六进制小写
    private static func appRegisterSign(client: String, email: String, ts: Int64) -> String {
        let payload = "\(client)\n\(email)\n\(ts)"
        let key = SymmetricKey(data: Data(WubiCloudConfig.registerSecret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(payload.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    private static func makeURL(base: String, path: String) throws -> URL {
        let root = WubiCloudConfig.resolveBaseURL(base)
        let cleaned = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: root + cleaned) else { throw APIError.invalidURL }
        return url
    }

    /// portal-go：Authorization: Bearer <jwt>
    private static func applyAuth(_ user: WubiCloudUserInfo, to request: inout URLRequest) {
        request.setValue("Bearer \(user.token)", forHTTPHeaderField: "Authorization")
    }

    /// 响应头 X-Access-Token 续签写回本地
    private static func applyRenewedToken(from response: URLResponse) {
        guard let http = response as? HTTPURLResponse else { return }
        if let renewed = http.value(forHTTPHeaderField: "X-Access-Token"), !renewed.isEmpty {
            WubiCloudConfig.updateTokenIfNeeded(renewed)
        }
    }

    private static func validateHTTP(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.httpStatus(http.statusCode)
        }
    }
}
