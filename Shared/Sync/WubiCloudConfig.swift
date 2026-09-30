import Foundation

/// 云端同步账号与 API 配置（对齐码表助手 config.userInfo / baseURL）
struct WubiCloudUserInfo: Codable, Equatable {
    var uid: Int
    var email: String
    var nickname: String
    /// portal-go JWT；请求头 Authorization: Bearer <token>
    var token: String

    var isLoggedIn: Bool {
        uid > 0 && !token.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case uid, email, nickname, token, password
    }

    init(uid: Int, email: String, nickname: String, token: String) {
        self.uid = uid
        self.email = email
        self.nickname = nickname
        self.token = token
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(Int.self, forKey: .uid)
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        nickname = try c.decodeIfPresent(String.self, forKey: .nickname) ?? ""
        // 仅认 JWT token；旧版 Diary-Token 存于 password，已失效需重新登录
        if let jwt = try c.decodeIfPresent(String.self, forKey: .token), !jwt.isEmpty {
            token = jwt
        } else {
            token = ""
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uid, forKey: .uid)
        try c.encode(email, forKey: .email)
        try c.encode(nickname, forKey: .nickname)
        try c.encode(token, forKey: .token)
    }
}

enum WubiCloudConfig {
    static let defaultBaseURL = "https://kylebing.cn/portal/"
    /// 与桌面端默认同步文件名一致
    static let syncDictFileName = "wubi86_jidian_user.dict.yaml"
    /// 线上扩展词库镜像文件（只拉取，不双向同步）
    static let extraDictFileName = "wubi86_jidian_extra.dict.yaml"
    static let syncMaxContentLength = 40_000

    private static let baseURLKey = "wubi.cloud.baseURL"
    private static let userInfoKey = "wubi.cloud.userInfo"
    private static let lastSyncAtKey = "wubi.cloud.lastSyncAt"
    private static let lastExtraPullAtKey = "wubi.cloud.lastExtraPullAt"

    // App 与键盘扩展不共用 standard，登录态必须放在 App Group。
    private static var defaults: UserDefaults {
        guard let suite = UserDefaults(suiteName: AppGroupPaths.appGroupId) else { return .standard }
        let standard = UserDefaults.standard
        for key in [baseURLKey, userInfoKey, lastSyncAtKey, lastExtraPullAtKey] {
            if suite.object(forKey: key) == nil, let value = standard.object(forKey: key) {
                suite.set(value, forKey: key)
            }
        }
        return suite
    }

    /// 保证末尾带 /
    static func resolveBaseURL(_ raw: String?) -> String {
        var base = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = defaultBaseURL }
        // 服务器已强制 https
        if base.hasPrefix("http://kylebing.cn/") {
            base = "https://" + base.dropFirst("http://".count)
        }
        if !base.hasSuffix("/") { base += "/" }
        return base
    }

    static var baseURL: String {
        get { resolveBaseURL(defaults.string(forKey: baseURLKey)) }
        set { defaults.set(resolveBaseURL(newValue), forKey: baseURLKey) }
    }

    static var userInfo: WubiCloudUserInfo? {
        get {
            guard let data = defaults.data(forKey: userInfoKey) else { return nil }
            guard let info = try? JSONDecoder().decode(WubiCloudUserInfo.self, from: data) else {
                defaults.removeObject(forKey: userInfoKey)
                return nil
            }
            // 无 JWT 的旧会话视为未登录并清掉
            guard info.isLoggedIn else {
                defaults.removeObject(forKey: userInfoKey)
                return nil
            }
            return info
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: userInfoKey)
            } else {
                defaults.removeObject(forKey: userInfoKey)
            }
        }
    }

    static var isLoggedIn: Bool {
        userInfo?.isLoggedIn == true
    }

    static var lastSyncAt: Date? {
        get {
            let t = defaults.double(forKey: lastSyncAtKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: lastSyncAtKey)
            } else {
                defaults.removeObject(forKey: lastSyncAtKey)
            }
        }
    }

    static var lastExtraPullAt: Date? {
        get {
            let t = defaults.double(forKey: lastExtraPullAtKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: lastExtraPullAtKey)
            } else {
                defaults.removeObject(forKey: lastExtraPullAtKey)
            }
        }
    }

    /// 写回续签 JWT（对齐码表助手 persistRenewedUserToken）
    static func updateTokenIfNeeded(_ token: String) {
        guard !token.isEmpty else { return }
        guard var info = userInfo, info.token != token else { return }
        info.token = token
        userInfo = info
    }

    static func logout() {
        userInfo = nil
    }
}
