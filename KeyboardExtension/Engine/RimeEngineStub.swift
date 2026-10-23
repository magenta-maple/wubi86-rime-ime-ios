import Foundation

/// M1-M2 占位引擎：直通字符，不跑 Rime
final class RimeEngineStub: RimeEngine {
    private(set) var isReady = false
    private var buffer = ""

    func start(forceFullCheck: Bool) throws {
        _ = forceFullCheck
        isReady = true
    }

    func stop() {
        isReady = false
        buffer = ""
    }

    func processKey(_ keyCode: Int32, modifiers: Int32) -> Bool {
        _ = modifiers
        // Stub：仅记录可见 ASCII，真实五笔逻辑在 M3
        if keyCode == 0x08 {
            if !buffer.isEmpty { buffer.removeLast() }
            return true
        }
        if let scalar = UnicodeScalar(UInt32(keyCode)), scalar.isASCII, Character(scalar).isLetter {
            buffer.append(Character(scalar))
            return true
        }
        return false
    }

    func inputSchema(_ schemaId: String) -> Bool {
        schemaId == "wubi86_jidian"
    }

    func candidates(limit: Int) -> [RimeCandidate] {
        guard !buffer.isEmpty else { return [] }
        return [RimeCandidate(text: buffer, comment: "stub")].prefix(limit).map { $0 }
    }

    func allCandidates() -> [RimeCandidate] {
        candidates(limit: 100)
    }

    func commitText() -> String? {
        guard !buffer.isEmpty else { return nil }
        let text = buffer
        buffer = ""
        return text
    }

    func clearComposition() {
        buffer = ""
    }
}
