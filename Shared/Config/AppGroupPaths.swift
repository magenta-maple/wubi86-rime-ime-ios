import Foundation

/// App Group 路径：共享用户词、部署目录与配置
enum AppGroupPaths {
    static let appGroupId = "group.cn.kylebing.wubi86rime"

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId)
    }

    static var rimeUserDataURL: URL? {
        containerURL?.appendingPathComponent("rime", isDirectory: true)
    }

    static var userDictURL: URL? {
        rimeUserDataURL?.appendingPathComponent("wubi86_jidian_user.dict.yaml")
    }

    /// 确保共享目录存在；Full Access 关闭时可能失败
    @discardableResult
    static func ensureDirectories() -> Bool {
        guard let rimeUserDataURL else { return false }
        do {
            try FileManager.default.createDirectory(at: rimeUserDataURL, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }
}
