import Foundation

// 一条码表命中。权重为空表示这一行没有权重列。
struct DictLexiconHit {
    let fileURL: URL
    let groupName: String
    let text: String
    let code: String
    let weight: Int?
    let note: String
}

// 按编码 / 词面检索当前方案导入的码表，并改其中一行的权重。
final class DictLexiconIndex {
    static let shared = DictLexiconIndex()

    private var byText: [String: [DictLexiconHit]] = [:]
    private var stamp = ""
    private let lock = NSLock()

    private init() {}

    // 造词或改权重后丢弃缓存，下次查询按文件重新读。
    func invalidate() {
        lock.lock()
        stamp = ""
        byText = [:]
        lock.unlock()
    }

    // 同一词多条命中时，选出实际要改权重的那一条：权重大的优先，一样大则改用户词。
    func preferredHit(text: String, preedit: String) -> DictLexiconHit? {
        lock.lock()
        defer { lock.unlock() }
        reloadIfNeeded()
        let hits = hitsUnlocked(text: text, preedit: preedit)
        return hits.max { a, b in
            let wa = a.weight ?? Int.min
            let wb = b.weight ?? Int.min
            if wa != wb { return wa < wb }
            return Self.sourceRank(a) > Self.sourceRank(b)
        }
    }

    private func hitsUnlocked(text: String, preedit: String) -> [DictLexiconHit] {
        let prefix = preedit.lowercased().filter { $0.isLetter }
        let all = (byText[text] ?? []).filter { prefix.isEmpty || $0.code.hasPrefix(prefix) }
        guard !all.isEmpty else { return [] }
        let exact = all.filter { $0.code == prefix }
        let chosenCode: String
        if !exact.isEmpty {
            chosenCode = prefix
        } else {
            chosenCode = all.min { a, b in
                if a.code.count != b.code.count { return a.code.count < b.code.count }
                return (a.weight ?? 0) > (b.weight ?? 0)
            }?.code ?? all[0].code
        }
        return all.filter { $0.code == chosenCode }
    }

    // 候选条词后要标的备注：取码表第四列的备注，同词多条时优先当前编码命中的那条。
    func displayNotes(texts: [String], preedit: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        reloadIfNeeded()
        let prefix = preedit.lowercased().filter { $0.isLetter }
        let reverse = Self.isReverseLookup(preedit)
        return texts.map { text in
            let all = byText[text] ?? []
            guard !all.isEmpty else { return "" }
            let matched = reverse ? all : all.filter { prefix.isEmpty || $0.code.hasPrefix(prefix) }
            let pool = matched.isEmpty ? all : matched
            let exact = prefix.isEmpty ? [] : pool.filter { $0.code == prefix }
            let preferred = exact.isEmpty ? pool : exact
            return preferred.first { !$0.note.isEmpty }?.note ?? ""
        }
    }

    // 只改这一行的权重列，分组和后面的备注保持不动。
    func updateWeight(_ hit: DictLexiconHit, to weight: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        let raw = try String(contentsOf: hit.fileURL, encoding: .utf8)
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        var group = ""
        var updated = false
        for index in lines.indices {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("##") {
                group = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard !updated, let entry = Self.parseLine(line) else { continue }
            guard entry.text == hit.text, entry.code == hit.code, group == hit.groupName else { continue }
            lines[index] = Self.lineReplacingWeight(line, weight: weight)
            updated = true
        }
        guard updated else {
            throw NSError(domain: "DictLexiconIndex", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "词库里已经没有「\(hit.text)」。"
            ])
        }
        var out = lines.joined(separator: "\n")
        if normalized.hasSuffix("\n"), !out.hasSuffix("\n") {
            out += "\n"
        }
        try out.write(to: hit.fileURL, atomically: true, encoding: .utf8)
        UserDictWriter.markNeedsDeploy()
        stamp = ""
        byText = [:]
    }

    // 用户词优先于扩展、Hamster 和主词库。
    private static func sourceRank(_ hit: DictLexiconHit) -> Int {
        switch hit.fileURL.lastPathComponent {
        case "wubi86_jidian_user.dict.yaml": return 0
        case "wubi86_jidian_extra.dict.yaml": return 1
        case "wubi86_jidian_user_hamster.dict.yaml": return 2
        case "wubi86_jidian.dict.yaml": return 3
        default: return 4
        }
    }

    // 第三列是权重。有备注时留在后面，不整行重写。
    private static func lineReplacingWeight(_ line: String, weight: Int) -> String {
        let value = String(weight)
        if line.contains("\t") {
            var parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            while parts.count < 3 { parts.append("") }
            parts[2] = value
            return parts.joined(separator: "\t")
        }
        var parts = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        if parts.count >= 3 {
            parts[2] = value
            return parts.joined(separator: " ")
        }
        return line + "\t" + value
    }

    private static func isReverseLookup(_ preedit: String) -> Bool {
        let trimmed = preedit.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("z")
    }

    private struct ParsedLine {
        var text: String
        var code: String
        var weight: Int?
        var note: String
    }

    // 缺权重列或空列记为 nil，方便和写成 0 的行区分。
    private static func parseLine(_ line: String) -> ParsedLine? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { return nil }
        let parts: [String]
        if line.contains("\t") {
            parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        } else {
            parts = line.split(whereSeparator: { $0 == " " }).map(String.init)
        }
        guard parts.count >= 2 else { return nil }
        var text = parts[0]
        var code = parts[1].replacingOccurrences(of: "\r", with: "")
        let weight: Int?
        if parts.count >= 3 {
            let raw = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
            weight = Int(raw)
        } else {
            weight = nil
        }
        let firstLooksLikeCode = text.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
        }
        let secondHasCJK = code.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        let note = parts.count >= 4
            ? parts[3...].joined(separator: "\t")
                .replacingOccurrences(of: "\r", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        if firstLooksLikeCode && secondHasCJK {
            swap(&text, &code)
        }
        return ParsedLine(text: text, code: code.lowercased(), weight: weight, note: note)
    }

    private func reloadIfNeeded() {
        let files = lexiconFiles()
        let next = files.map { url -> String in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let size = values?.fileSize ?? 0
            return "\(url.path)|\(modified)|\(size)"
        }.joined(separator: "\n")
        guard next != stamp else { return }
        var texts: [String: [DictLexiconHit]] = [:]
        for url in files {
            index(url: url, texts: &texts)
        }
        byText = texts
        stamp = next
    }

    // 主词库加上它 import_tables 里列出的码表。
    private func lexiconFiles() -> [URL] {
        let dir = RimeResourceDeployer.resolveUserDataURL()
        let mainURL = dir.appendingPathComponent(WubiDictEncoder.selectedMainDictName)
        var urls: [URL] = []
        if FileManager.default.fileExists(atPath: mainURL.path) {
            urls.append(mainURL)
        }
        guard let text = try? String(contentsOf: mainURL, encoding: .utf8) else { return urls }
        let header = text.split(separator: "\n", omittingEmptySubsequences: false)
            .prefix { $0.trimmingCharacters(in: .whitespaces) != "..." }
        var inImport = false
        for lineSub in header {
            let trimmed = lineSub.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("import_tables:") {
                inImport = true
                continue
            }
            guard inImport else { continue }
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard trimmed.hasPrefix("-") else { break }
            var name = trimmed
            while name.hasPrefix("-") {
                name.removeFirst()
            }
            name = name.trimmingCharacters(in: .whitespaces)
            if let hash = name.firstIndex(of: "#") {
                name = String(name[..<hash]).trimmingCharacters(in: .whitespaces)
            }
            guard !name.isEmpty else { continue }
            let file = name.hasSuffix(".dict.yaml") ? name : name + ".dict.yaml"
            let url = dir.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: url.path), !urls.contains(url) {
                urls.append(url)
            }
        }
        return urls
    }

    private func index(url: URL, texts: inout [String: [DictLexiconHit]]) {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return }
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var group = ""
        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("##") {
                group = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let entry = Self.parseLine(line) else { continue }
            let hit = DictLexiconHit(
                fileURL: url,
                groupName: group,
                text: entry.text,
                code: entry.code,
                weight: entry.weight,
                note: entry.note
            )
            texts[entry.text, default: []].append(hit)
        }
    }
}
