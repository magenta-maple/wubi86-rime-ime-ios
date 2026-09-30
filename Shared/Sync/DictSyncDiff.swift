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

    /// 对照上次同步快照做三方合并。nextBase 只推进双方已经一致的词条。
    struct ThreeWayMerge: Equatable {
        var merged: UserDictDocument
        var nextBase: UserDictDocument
        var conflicts: [WordItem]
        var tookRemote: Int
        var dropped: Int
        var needsUpload: Bool
        var localChanged: Bool
    }

    static func threeWayMerge(base: UserDictDocument?, local: UserDictDocument, remote: UserDictDocument) -> ThreeWayMerge {
        let baseMap = base.map(syncIndex) ?? [:]
        let localMap = syncIndex(local)
        let remoteMap = syncIndex(remote)
        let keys = Set(baseMap.keys).union(localMap.keys).union(remoteMap.keys)

        var chosen: [String: WordItem] = [:]
        var conflictKeys = Set<String>()
        var conflicts: [WordItem] = []
        var tookRemote = 0
        var dropped = 0

        for key in keys.sorted() {
            let decision = pick(base: baseMap[key], local: localMap[key], remote: remoteMap[key])
            switch decision {
            case .use(let item):
                chosen[key] = item
                if let remoteItem = remoteMap[key], sameContent(item, remoteItem) {
                    if let localItem = localMap[key] {
                        if !sameContent(localItem, remoteItem) { tookRemote += 1 }
                    } else {
                        tookRemote += 1
                    }
                }
            case .drop:
                if localMap[key] != nil { dropped += 1 }
            case .conflict(let item):
                conflicts.append(item)
                conflictKeys.insert(key)
                // 冲突时文件里先留本地版本，避免未上传就把云端改掉。
                if let localItem = localMap[key] {
                    chosen[key] = localItem
                }
            }
        }

        let merged = document(from: chosen, template: local)
        let mergedMap = syncIndex(merged)
        var baseNext: [String: WordItem] = [:]
        if conflictKeys.isEmpty {
            baseNext = mergedMap
        } else {
            for (key, item) in remoteMap {
                if conflictKeys.contains(key) {
                    if let old = baseMap[key] { baseNext[key] = old }
                    continue
                }
                if let kept = chosen[key], sameContent(kept, item) {
                    baseNext[key] = item
                }
            }
            for key in conflictKeys {
                if let old = baseMap[key] { baseNext[key] = old }
            }
        }

        return ThreeWayMerge(
            merged: merged,
            nextBase: document(from: baseNext, template: local),
            conflicts: conflicts,
            tookRemote: tookRemote,
            dropped: dropped,
            needsUpload: conflictKeys.isEmpty && !mapsEqual(mergedMap, remoteMap),
            localChanged: !mapsEqual(mergedMap, localMap)
        )
    }

    // 自动同步上传前确认本地没有又被改过。
    static func sameSnapshot(_ lhs: UserDictDocument, _ rhs: UserDictDocument) -> Bool {
        mapsEqual(syncIndex(lhs), syncIndex(rhs))
    }

    private enum Pick {
        case use(WordItem)
        case drop
        case conflict(WordItem)
    }

    // 有快照时：只一边改过就采用那边；两边都改且内容不同则冲突。
    private static func pick(base: WordItem?, local: WordItem?, remote: WordItem?) -> Pick {
        switch (base, local, remote) {
        case let (_, local?, remote?) where sameContent(local, remote):
            return .use(local)
        case (nil, let local?, .some(_)):
            return .conflict(local)
        case let (base?, local?, remote?):
            let localChanged = !sameContent(local, base)
            let remoteChanged = !sameContent(remote, base)
            if localChanged && remoteChanged { return .conflict(local) }
            if remoteChanged { return .use(remote) }
            return .use(local)
        case let (base?, local?, nil):
            if sameContent(local, base) { return .drop }
            return .conflict(local)
        case let (base?, nil, remote?):
            if sameContent(remote, base) { return .drop }
            return .conflict(remote)
        case (_, let local?, nil):
            return .use(local)
        case (_, nil, let remote?):
            return .use(remote)
        default:
            return .drop
        }
    }

    // 键带分组名，避免不同分组里的同词同码被当成一条。
    private static func syncIndex(_ document: UserDictDocument) -> [String: WordItem] {
        var map: [String: WordItem] = [:]
        for group in document.groups {
            for entry in group.entries {
                let key = "\(group.name)\t\(entry.text)\t\(entry.code)"
                map[key] = WordItem(
                    key: key,
                    word: entry.text,
                    code: entry.code,
                    priority: String(entry.weight),
                    groupName: group.name
                )
            }
        }
        return map
    }

    private static func sameContent(_ lhs: WordItem, _ rhs: WordItem) -> Bool {
        lhs.priority == rhs.priority && lhs.groupName == rhs.groupName
    }

    private static func mapsEqual(_ lhs: [String: WordItem], _ rhs: [String: WordItem]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (key, item) in lhs {
            guard let other = rhs[key], sameContent(item, other) else { return false }
        }
        return true
    }

    // 按本地分组顺序放回词条；分组变了或是云端新词则追加到对应组。
    private static func document(from chosen: [String: WordItem], template: UserDictDocument) -> UserDictDocument {
        var result = template
        var used = Set<String>()
        for index in result.groups.indices {
            var kept: [UserDictEntry] = []
            for entry in result.groups[index].entries {
                let key = "\(result.groups[index].name)\t\(entry.text)\t\(entry.code)"
                guard let item = chosen[key] else { continue }
                var updated = entry
                updated.weight = Int(item.priority) ?? updated.weight
                kept.append(updated)
                used.insert(key)
            }
            result.groups[index].entries = kept
        }
        let extras = chosen.keys.filter { !used.contains($0) }.sorted()
        for key in extras {
            guard let item = chosen[key] else { continue }
            let entry = UserDictEntry(
                code: item.code,
                text: item.word,
                weight: Int(item.priority) ?? 0
            )
            if let index = result.groups.firstIndex(where: { $0.name == item.groupName }) {
                result.groups[index].entries.append(entry)
            } else {
                result.groups.append(UserDictGroup(name: item.groupName, entries: [entry]))
                if !item.groupName.isEmpty {
                    result.isGroupMode = true
                }
            }
        }
        return result
    }
}
