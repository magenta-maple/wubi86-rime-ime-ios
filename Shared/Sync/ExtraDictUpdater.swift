import Foundation

/// 线上扩展词库：拉取后写成 `wubi86_jidian_extra.dict.yaml`（对齐码表助手 updateExtraDict）
enum ExtraDictUpdater {
    static var activeURL: URL {
        RimeResourceDeployer.resolveUserDataURL()
            .appendingPathComponent(WubiCloudConfig.extraDictFileName)
    }

    /// 本地已有扩展词条数（解析失败则 0）
    static func localEntryCount() -> Int {
        loadLocalDocument().entryCount
    }

    // 读本地扩展词库全文，供页面按分类展示。
    static func loadLocalDocument() -> UserDictDocument {
        guard let text = try? String(contentsOf: activeURL, encoding: .utf8) else {
            return UserDictDocument(isGroupMode: true, groups: [])
        }
        return UserDictWriter.parseDocument(text)
    }

    /// 将 API 词条按 category 分组，覆盖写入扩展词库并部署。added 为相对本地新增的「词+编码」数。
    static func applyOnlineItems(_ items: [WubiCloudAPI.ExtraWordItem]) throws -> (added: Int, wordCount: Int, groupCount: Int) {
        let previous = localKeys()
        let document = buildDocument(from: items)
        let incoming = Set(document.allEntries.map { "\($0.text)\t\($0.code)" })
        let added = incoming.subtracting(previous).count
        let yaml = serializeExtraYAML(document)
        try yaml.write(to: activeURL, atomically: true, encoding: .utf8)
        WubiCloudConfig.lastExtraPullAt = Date()
        let deploy = RimeConfigDeploy.deployNow()
        if case .failure(let msg) = deploy {
            throw NSError(domain: "ExtraDictUpdater", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "已写入扩展词库，但部署失败：\(msg)"
            ])
        }
        return (added, document.entryCount, document.groups.count)
    }

    // 拉取前本地扩展词库的「词+编码」，用于计算新增
    private static func localKeys() -> Set<String> {
        guard let text = try? String(contentsOf: activeURL, encoding: .utf8) else { return [] }
        return Set(UserDictWriter.parseDocument(text).allEntries.map { "\($0.text)\t\($0.code)" })
    }

    /// 按 category_id 排序后按 category_name 切组（对齐桌面端）
    static func buildDocument(from items: [WubiCloudAPI.ExtraWordItem]) -> UserDictDocument {
        let sorted = items.sorted { a, b in
            if a.category_id != b.category_id { return a.category_id < b.category_id }
            return (a.id ?? 0) < (b.id ?? 0)
        }
        var groups: [UserDictGroup] = []
        var lastName: String?
        for item in sorted {
            let name = item.category_name
            // 线上 0 或未给权重都落成空列，不写成 0。
            let weight: Int? = item.weight > 0 ? item.weight : nil
            let entry = UserDictEntry(code: item.code, text: item.word, weight: weight)
            if lastName != name {
                groups.append(UserDictGroup(name: name, entries: [entry]))
                lastName = name
            } else if !groups.isEmpty {
                groups[groups.count - 1].entries.append(entry)
            }
        }
        if groups.isEmpty {
            return UserDictDocument(isGroupMode: true, groups: [UserDictGroup(name: "")])
        }
        return UserDictDocument(isGroupMode: true, groups: groups)
    }

    /// 落盘格式对齐内置扩展词库头
    static func serializeExtraYAML(_ document: UserDictDocument) -> String {
        let version = ISO8601DateFormatter().string(from: Date())
        var yaml = """
        # Rime dictionary
        # encoding: utf-8
        ---
        name: wubi86_jidian_extra
        note: "扩展词库"
        version: "\(version)"
        dict_grouped: true
        sort: original
        ...

        """
        let groups = document.groups.isEmpty ? [UserDictGroup(name: "")] : document.groups
        let body = groups.map { group -> String in
            var block = "## \(group.name)\n"
            for entry in group.entries {
                // 空权重或 0 省略，与线上镜像常见写法一致
                if let weight = entry.weight, weight > 0 {
                    block += "\(entry.text)\t\(entry.code)\t\(weight)\n"
                } else {
                    block += "\(entry.text)\t\(entry.code)\n"
                }
            }
            if block.hasSuffix("\n") { block.removeLast() }
            return block
        }.joined(separator: "\n\n")
        if !body.isEmpty {
            yaml += body
            yaml += "\n"
        }
        return yaml
    }
}
