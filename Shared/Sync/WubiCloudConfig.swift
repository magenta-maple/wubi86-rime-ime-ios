import Foundation

/// 云端同步账号与 API 配置（对齐码表助手 config.userInfo / baseURL）
struct WubiCloudUserInfo: Codable, Equatable {
    var uid: Int
    var email: String
    var nickname: String
    /// 服务端下发的 token，请求头 Diary-Token 使用
    var password: String

    var isLoggedIn: Bool {
        uid > 0 && !password.isEmpty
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

    private static var defaults: UserDefaults {
        UserDefaults.standard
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
            return try? JSONDecoder().decode(WubiCloudUserInfo.self, from: data)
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

    static func logout() {
        userInfo = nil
    }
}
