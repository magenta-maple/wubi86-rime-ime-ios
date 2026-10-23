import Foundation

/// 对比本地与线上用户词库。同一条看分组 + 词 + 编码，权重和备注用来判断是否一致。
enum DictSyncDiff {
    struct WordItem: Identifiable, Equatable {
        var id: String { key }
        let key: String
        let word: String
        let code: String
        let priority: String
        let note: String
        let groupName: String

        var brief: String { "\(word)  \(code)" }

        var detail: String {
            var parts: [String] = []
            if !priority.isEmpty { parts.append("权重 \(priority)") }
            if !note.isEmpty { parts.append("备注 \(note)") }
            if !groupName.isEmpty { parts.append(groupName) }
            return parts.isEmpty ? "无权重、备注" : parts.joined(separator: "  ")
        }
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

        var divergentCount: Int {
            onlyLocal.count + onlyRemote.count + changed.count
        }

        var isLargeDivergence: Bool {
            guard !isIdentical else { return false }
            if localCount == 0 && remoteCount >= 5 { return true }
            if localCount <= 2 && remoteCount >= 20 { return true }
            if hasRemote && remoteCount == 0 && localCount >= 5 { return true }
            if hasRemote && remoteCount <= 2 && localCount >= 20 { return true }
            if divergentCount >= 30 { return true }
            let total = max(localCount, remoteCount, 1)
            if divergentCount >= 10 && Double(divergentCount) / Double(total) >= 0.5 {
                return true
            }
            return false
        }

        var largeDivergenceHint: String {
            if localCount == 0 && remoteCount > 0 {
                return "本地词库为空，云端有 \(remoteCount) 条。若选「本地 → 云」会清空云端。"
            }
            if hasRemote && remoteCount == 0 && localCount > 0 {
                return "云端无备份或为空，本地有 \(localCount) 条。若选「本地 ← 云」会清空本地。"
            }
            if localCount <= 2 && remoteCount >= 20 {
                return "本地仅 \(localCount) 条，云端有 \(remoteCount) 条，差异很大。"
            }
            if hasRemote && remoteCount <= 2 && localCount >= 20 {
                return "云端仅 \(remoteCount) 条，本地有 \(localCount) 条，差异很大。"
            }
            return "本地 \(localCount) 条、云端 \(remoteCount) 条，共 \(divergentCount) 条不一致，请确认同步方式。"
        }
    }

    static func flatten(_ document: UserDictDocument) -> [WordItem] {
        var list: [WordItem] = []
        for group in document.groups {
            for entry in group.entries {
                list.append(WordItem(
                    key: identityKey(group: group.name, text: entry.text, code: entry.code),
                    word: entry.text,
                    code: entry.code,
                    priority: priorityText(entry.weight),
                    note: entry.note,
                    groupName: group.name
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
            if localItem.priority == remoteItem.priority && localItem.note == remoteItem.note {
                sameCount += 1
            } else {
                changed.append(ChangedPair(local: localItem, remote: remoteItem))
            }
        }
        for (key, remoteItem) in remoteMap where localMap[key] == nil {
            onlyRemote.append(remoteItem)
        }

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

    static func mergeRemoteIntoLocal(_ local: UserDictDocument, remote: UserDictDocument) -> (document: UserDictDocument, added: Int) {
        var result = local
        var added = 0

        if result.isGroupMode || remote.isGroupMode || result.shouldPreserveGroupHeaders {
            var groupIndexByName: [String: Int] = [:]
            for (i, g) in result.groups.enumerated() {
                groupIndexByName[g.name] = i
            }
            for remoteGroup in remote.groups {
                if let idx = groupIndexByName[remoteGroup.name] {
                    var existingKeys = Set(result.groups[idx].entries.map {
                        identityKey(group: result.groups[idx].name, text: $0.text, code: $0.code)
                    })
                    for entry in remoteGroup.entries {
                        let key = identityKey(group: remoteGroup.name, text: entry.text, code: entry.code)
                        guard !existingKeys.contains(key) else { continue }
                        result.groups[idx].entries.append(entry)
                        existingKeys.insert(key)
                        added += 1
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
            var existingKeys = Set(result.allEntries.map {
                identityKey(group: "", text: $0.text, code: $0.code)
            })
            if result.groups.isEmpty {
                result.groups = [UserDictGroup(name: "", entries: [])]
            }
            for entry in remote.allEntries {
                let key = identityKey(group: "", text: entry.text, code: entry.code)
                guard !existingKeys.contains(key) else { continue }
                result.groups[0].entries.append(entry)
                existingKeys.insert(key)
                added += 1
            }
        }
        return (result, added)
    }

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
        let baseMap = base.map(indexMap) ?? [:]
        let localMap = indexMap(local)
        let remoteMap = indexMap(remote)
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
                if let localItem = localMap[key] {
                    chosen[key] = localItem
                }
            }
        }

        let merged = document(from: chosen, template: local)
        let mergedMap = indexMap(merged)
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

    static func sameSnapshot(_ lhs: UserDictDocument, _ rhs: UserDictDocument) -> Bool {
        mapsEqual(indexMap(lhs), indexMap(rhs))
    }

    private enum Pick {
        case use(WordItem)
        case drop
        case conflict(WordItem)
    }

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

    private static func identityKey(group: String, text: String, code: String) -> String {
        "\(group)\t\(text)\t\(code)"
    }

    private static func indexMap(_ document: UserDictDocument) -> [String: WordItem] {
        var map: [String: WordItem] = [:]
        for item in flatten(document) {
            map[item.key] = item
        }
        return map
    }

    private static func sameContent(_ lhs: WordItem, _ rhs: WordItem) -> Bool {
        lhs.priority == rhs.priority && lhs.note == rhs.note && lhs.groupName == rhs.groupName
    }

    private static func priorityText(_ weight: Int?) -> String {
        weight.map(String.init) ?? ""
    }

    private static func weightValue(_ priority: String) -> Int? {
        let raw = priority.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return Int(raw)
    }

    private static func mapsEqual(_ lhs: [String: WordItem], _ rhs: [String: WordItem]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (key, item) in lhs {
            guard let other = rhs[key], sameContent(item, other) else { return false }
        }
        return true
    }

    private static func document(from chosen: [String: WordItem], template: UserDictDocument) -> UserDictDocument {
        var result = template
        var used = Set<String>()
        for index in result.groups.indices {
            var kept: [UserDictEntry] = []
            for entry in result.groups[index].entries {
                let key = identityKey(
                    group: result.groups[index].name,
                    text: entry.text,
                    code: entry.code
                )
                guard let item = chosen[key] else { continue }
                var updated = entry
                updated.weight = weightValue(item.priority)
                updated.note = item.note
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
                weight: weightValue(item.priority),
                note: item.note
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
