import Foundation

/// 基于 librime 的引擎实现（无 Lua）
final class RimeEngineLibrime: RimeEngine {
    private let bridge = RimeBridge.shared()
    private(set) var isReady = false

    func start(forceFullCheck: Bool) throws {
        guard let dirs = RimeResourceDeployer.syncBundledResourcesIfNeeded() else {
            throw NSError(domain: "RimeEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "缺少内置 Rime 资源"])
        }
        try bridge.start(
            withSharedDir: dirs.shared.path,
            userDir: dirs.user.path,
            forceFullCheck: forceFullCheck
        )
        _ = bridge.selectSchema(RimeResourceDeployer.schemaId)
        isReady = true
    }

    func stop() {
        bridge.shutdown()
        isReady = false
    }

    func processKey(_ keyCode: Int32, modifiers: Int32) -> Bool {
        bridge.processKey(keyCode, modifiers: modifiers)
    }

    func inputSchema(_ schemaId: String) -> Bool {
        bridge.selectSchema(schemaId)
    }

    func candidates(limit: Int) -> [RimeCandidate] {
        guard let snap = bridge.currentContext() else { return [] }
        return snap.candidates.prefix(limit).map {
            RimeCandidate(text: $0.text, comment: $0.comment)
        }
    }

    func commitText() -> String? {
        bridge.currentContext()?.commitText
    }

    func clearComposition() {
        bridge.clearComposition()
    }

    // MARK: - 扩展能力

    func snapshot() -> RimeContextSnapshot? {
        bridge.currentContext()
    }

    // 只读组字状态，不取待上屏文字；四码判定时不能吞掉 commit
    func peekSnapshot() -> RimeContextSnapshot? {
        bridge.currentContextPeeking()
    }

    // 原始按键序列。反查的 preedit 可能已经去掉前缀 z，不能用来判断是不是反查
    func rawInput() -> String {
        bridge.rawInput() ?? ""
    }

    func selectCandidate(index: Int) -> Bool {
        bridge.selectCandidate(at: Int32(index))
    }

    func selectCandidateAbsolute(index: Int) -> Bool {
        bridge.selectCandidateAbsoluteIndex(Int32(index))
    }

    func changePage(backward: Bool) -> Bool {
        bridge.changePage(backward)
    }

    func allCandidates() -> [RimeCandidate] {
        bridge.allCandidates().map {
            RimeCandidate(text: $0.text, comment: $0.comment ?? "")
        }
    }

    // 造词时查同编码词条，不碰当前组字会话
    func lookupTexts(forCode code: String) -> [String] {
        bridge.lookupTexts(forCode: code)
    }

    func redeploy() -> Bool {
        bridge.deploy()
    }
}
