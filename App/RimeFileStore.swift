import Foundation

/// Rime 用户目录文件操作（供本机 Web 同步服务调用）
enum RimeFileStore {
    struct Entry: Codable {
        let path: String
        let size: Int64
        let isDirectory: Bool
        let mtime: TimeInterval
    }

    static var rootURL: URL {
        RimeResourceDeployer.resolveUserDataURL()
    }

    /// 解析相对路径，禁止越出根目录
    static func resolve(_ relative: String) throws -> URL {
        let trimmed = relative.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let root = rootURL.standardizedFileURL
        if trimmed.isEmpty { return root }
        let target = root.appendingPathComponent(trimmed).standardizedFileURL
        let rootPath = root.path
        let targetPath = target.path
        guard targetPath == rootPath || targetPath.hasPrefix(rootPath + "/") else {
            throw StoreError.pathEscape
        }
        return target
    }

    static func listAll() throws -> [Entry] {
        let root = rootURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var result: [Entry] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: Set(keys))
            let rel = String(url.path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !rel.isEmpty else { continue }
            result.append(Entry(
                path: rel,
                size: Int64(values.fileSize ?? 0),
                isDirectory: values.isDirectory ?? false,
                mtime: values.contentModificationDate?.timeIntervalSince1970 ?? 0
            ))
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// 批量删除（目录递归）
    @discardableResult
    static func delete(paths: [String]) throws -> Int {
        var count = 0
        for path in paths {
            let url = try resolve(path)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            try FileManager.default.removeItem(at: url)
            count += 1
        }
        if count > 0 { UserDictWriter.markNeedsDeploy() }
        return count
    }

    /// 清空 Rime 目录全部内容
    @discardableResult
    static func clearAll() throws -> Int {
        let root = rootURL
        let items = try FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: []
        )
        var count = 0
        for item in items {
            try FileManager.default.removeItem(at: item)
            count += 1
        }
        // 清掉版本标记，便于之后按需恢复内置方案
        let defaults = UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
        defaults.removeObject(forKey: RimeResourceDeployer.resourceVersionKey)
        if count > 0 { UserDictWriter.markNeedsDeploy() }
        return count
    }

    /// 规范化相对路径：允许子目录，禁止 `..` 越界
    static func sanitizeRelativePath(_ raw: String) throws -> String {
        var s = raw.replacingOccurrences(of: "\\", with: "/")
        while s.hasPrefix("./") { s.removeFirst(2) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !s.isEmpty else { throw StoreError.invalidName }
        let parts = s.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains(".."), !parts.contains("") else { throw StoreError.invalidName }
        return parts.joined(separator: "/")
    }

    /// 写入上传文件（relative 可含子目录，自动建父目录）
    static func writeUpload(relativePath: String, data: Data) throws {
        let name = try sanitizeRelativePath(relativePath)
        let dest = try resolve(name)
        let parent = dest.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try data.write(to: dest, options: .atomic)
        UserDictWriter.markNeedsDeploy()
    }

    /// 仅创建空目录（批量上传目录结构时用）
    static func makeDirectory(relativePath: String) throws {
        let name = try sanitizeRelativePath(relativePath)
        let dest = try resolve(name)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        UserDictWriter.markNeedsDeploy()
    }

    static func readFile(relativePath: String) throws -> (Data, String) {
        let url = try resolve(relativePath)
        guard !((try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false) else {
            throw StoreError.isDirectory
        }
        let data = try Data(contentsOf: url)
        return (data, url.lastPathComponent)
    }

    /// 恢复内置方案（旧接口：不覆盖已有用户词，不部署）
    static func restoreBundled() throws {
        let defaults = UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
        defaults.removeObject(forKey: RimeResourceDeployer.resourceVersionKey)
        let marker = rootURL.appendingPathComponent(".resource_version")
        try? FileManager.default.removeItem(at: marker)
        _ = try RimeResourceDeployer.forceSyncBundledResources(overwriteUserDict: false)
        UserDictWriter.markNeedsDeploy()
    }

    /// 复位最原始配置：清空 → 覆盖拷贝内置（含用户词模板）→ 由调用方部署
    static func resetToFactoryFiles() throws {
        _ = try clearAll()
        _ = try RimeResourceDeployer.forceSyncBundledResources(overwriteUserDict: true)
    }

    enum StoreError: LocalizedError {
        case pathEscape
        case invalidName
        case isDirectory
        case missingBundled

        var errorDescription: String? {
            switch self {
            case .pathEscape: return "路径越界"
            case .invalidName: return "非法文件名"
            case .isDirectory: return "目标是目录"
            case .missingBundled: return "找不到内置方案资源"
            }
        }
    }
}
