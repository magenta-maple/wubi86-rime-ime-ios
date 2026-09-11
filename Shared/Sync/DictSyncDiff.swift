import Foundation

/// 对比本地与线上词库差异（对齐码表助手 DictSyncDiff.js）
/// 唯一键：词 + 编码；权重不同视为内容变更
enum DictSyncDiff {
    struct WordItem: Identifiable, Equatable {
        var id: String { key }
        let key: String
        let word: String
        let code: String
        let priority: String
        let groupName: String
    }

    struct ChangedPair: Identifiable, Equatable {
        var id: String { local.key }
        let local: WordItem
        let remote: WordItem
    }

    struct Result: Equatable {
        let localCount: Int
        let remoteCount: Int
        let onlyLocal: [WordItem]
        let onlyRemote: [WordItem]
        let changed: [ChangedPair]
        let sameCount: Int
        let hasRemote: Bool

        var isIdentical: Bool {
            hasRemote && onlyLocal.isEmpty && onlyRemote.isEmpty && changed.isEmpty
        }
    }

    static func flatten(_ document: UserDictDocument) -> [WordItem] {
        var list: [WordItem] = []
        for group in document.groups {
            let groupName = group.name
            for entry in group.entries {
                list.append(WordItem(
                    key: "\(entry.text)\t\(entry.code)",
                    word: entry.text,
                    code: entry.code,
                    priority: String(entry.weight),
                    groupName: groupName
                ))
            }
        }
        return list
    }

    static func compare(local: UserDictDocument, remote: UserDictDocument?) -> Result {
        let localWords = flatten(local)
        let remoteWords = remote.map(flatten) ?? []

        var localMap: [String: WordItem] = [:]
        for item in localWords { localMap[item.key] = item }
        var remoteMap: [String: WordItem] = [:]
        for item in remoteWords { remoteMap[item.key] = item }

        var onlyLocal: [WordItem] = []
        var onlyRemote: [WordItem] = []
        var changed: [ChangedPair] = []
        var sameCount = 0

        for (key, localItem) in localMap {
            guard let remoteItem = remoteMap[key] else {
                onlyLocal.append(localItem)
                continue
            }
            if localItem.priority == remoteItem.priority {
                sameCount += 1
            } else {
                changed.append(ChangedPair(local: localItem, remote: remoteItem))
            }
        }
        for (key, remoteItem) in remoteMap where localMap[key] == nil {
            onlyRemote.append(remoteItem)
        }

        // 稳定排序便于展示
        onlyLocal.sort { $0.key < $1.key }
        onlyRemote.sort { $0.key < $1.key }
        changed.sort { $0.local.key < $1.local.key }

        return Result(
            localCount: localWords.count,
            remoteCount: remoteWords.count,
            onlyLocal: onlyLocal,
            onlyRemote: onlyRemote,
            changed: changed,
            sameCount: sameCount,
            hasRemote: remote != nil
        )
    }

    /// 增量合并：把云端独有词条并入本地（对齐 syncDictWords）
    static func mergeRemoteIntoLocal(_ local: UserDictDocument, remote: UserDictDocument) -> (document: UserDictDocument, added: Int) {
        var result = local
        var added = 0

        if result.isGroupMode || remote.isGroupMode || result.shouldPreserveGroupHeaders {
            // 分组合并
            var groupIndexByName: [String: Int] = [:]
            for (i, g) in result.groups.enumerated() {
                groupIndexByName[g.name] = i
            }
            for remoteGroup in remote.groups {
                if let idx = groupIndexByName[remoteGroup.name] {
                    var existingKeys = Set(result.groups[idx].entries.map { "\($0.text)\t\($0.code)" })
                    for entry in remoteGroup.entries {
                        let key = "\(entry.text)\t\(entry.code)"
                        if existingKeys.contains(key) {
                            // 同词同码已存在：内容不同时追加一份（与桌面端一致，留给用户去重）
                            if let localEntry = result.groups[idx].entries.first(where: { $0.text == entry.text && $0.code == entry.code }),
                               localEntry.weight != entry.weight {
                                result.groups[idx].entries.append(entry)
                                added += 1
                            }
                        } else {
                            result.groups[idx].entries.append(entry)
                            existingKeys.insert(key)
                            added += 1
                        }
                    }
                } else {
                    result.groups.append(remoteGroup)
                    groupIndexByName[remoteGroup.name] = result.groups.count - 1
                    added += remoteGroup.entries.count
                }
            }
            if !result.isGroupMode && result.shouldPreserveGroupHeaders {
                result.isGroupMode = true
            }
        } else {
            // 扁平合并
            var existingKeys = Set(result.allEntries.map { "\($0.text)\t\($0.code)" })
            if result.groups.isEmpty {
                result.groups = [UserDictGroup(name: "", entries: [])]
            }
            for entry in remote.allEntries {
                let key = "\(entry.text)\t\(entry.code)"
                if existingKeys.contains(key) {
                    if let localEntry = result.allEntries.first(where: { $0.text == entry.text && $0.code == entry.code }),
                       localEntry.weight != entry.weight {
                        result.groups[0].entries.append(entry)
                        added += 1
                    }
                } else {
                    result.groups[0].entries.append(entry)
                    existingKeys.insert(key)
                    added += 1
                }
            }
        }
        return (result, added)
    }
}
