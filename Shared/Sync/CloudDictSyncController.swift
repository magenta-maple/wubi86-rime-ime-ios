import Foundation
import Combine

/// 用户词库云端同步编排（对比 → 选方向 → 上传/下载/合并）
@MainActor
final class CloudDictSyncController: ObservableObject {
    enum DiffTab: String, CaseIterable, Identifiable {
        case onlyLocal = "仅本地"
        case onlyRemote = "仅云端"
        case changed = "内容不同"
        var id: String { rawValue }
    }

    static let previewLimit = 80

    @Published var isComparing = false
    @Published var isApplying = false
    @Published var statusMessage: String?
    @Published var statusIsError = false
    @Published var diffResult: DictSyncDiff.Result?
    @Published var remoteDocument: UserDictDocument?
    @Published var selectedTab: DiffTab = .onlyLocal
    @Published var showDiffSheet = false

    private var remoteYaml: String?

    func clearStatus() {
        statusMessage = nil
        statusIsError = false
    }

    func showTip(_ message: String, isError: Bool = false) {
        statusMessage = message
        statusIsError = isError
    }

    /// 先拉取云端并展示差异
    func compareWithRemote() async {
        guard WubiCloudConfig.isLoggedIn else {
            showTip("未登录，请先在同步设置中登录", isError: true)
            return
        }
        isComparing = true
        clearStatus()
        defer { isComparing = false }

        do {
            let local = UserDictWriter.loadActiveDocument()
            let pulled = try await WubiCloudAPI.pullDict()
            if let pulled {
                remoteYaml = pulled.yaml
                let remote = UserDictWriter.parseDocument(pulled.yaml)
                remoteDocument = remote
                let result = DictSyncDiff.compare(local: local, remote: remote)
                diffResult = result
                pickDefaultTab(result)
                showDiffSheet = true
                if result.isIdentical {
                    showTip("本地与云端完全一致")
                }
            } else {
                remoteYaml = nil
                remoteDocument = nil
                let result = DictSyncDiff.compare(local: local, remote: nil)
                diffResult = result
                selectedTab = .onlyLocal
                showDiffSheet = true
                showTip("云端尚无该文件备份，可将本地上传")
            }
        } catch {
            showTip(error.localizedDescription, isError: true)
        }
    }

    /// 本地 → 云：覆盖云端
    func uploadLocalOverwriteRemote() async {
        guard WubiCloudConfig.isLoggedIn else {
            showTip("未登录，请先登录", isError: true)
            return
        }
        isApplying = true
        defer { isApplying = false }
        do {
            let yaml = UserDictWriter.exportText()
            let count = UserDictWriter.loadActiveDocument().entryCount
            let revision = try await WubiCloudAPI.pushDict(yaml: yaml, wordCount: count)
            UserDictAutoSync.noteCloudRevision(revision, snapshot: UserDictWriter.loadActiveDocument())
            showDiffSheet = false
            showTip("已上传覆盖云端（\(count) 条）")
        } catch {
            showTip(error.localizedDescription, isError: true)
        }
    }

    /// 本地 ← 云：覆盖本地并部署
    func downloadRemoteOverwriteLocal() async {
        guard WubiCloudConfig.isLoggedIn else {
            showTip("未登录，请先登录", isError: true)
            return
        }
        if let result = diffResult, !result.hasRemote {
            showTip("云端尚无备份，无法下载", isError: true)
            return
        }
        isApplying = true
        defer { isApplying = false }
        do {
            let yaml: String
            if let cached = remoteYaml {
                yaml = cached
            } else if let pulled = try await WubiCloudAPI.pullDict() {
                yaml = pulled.yaml
            } else {
                showTip("云端尚无备份，无法下载", isError: true)
                return
            }
            try UserDictWriter.importText(yaml)
            if let meta = try? await WubiCloudAPI.fetchMeta() {
                UserDictAutoSync.noteCloudRevision(meta.revision, snapshot: UserDictWriter.loadActiveDocument())
            }
            // 下载后立即部署，键盘可马上用上
            let deploy = RimeConfigDeploy.deployNow()
            showDiffSheet = false
            switch deploy {
            case .success:
                showTip("已用云端覆盖本地并部署")
            case .failure(let msg):
                showTip("已覆盖本地，但部署失败：\(msg)", isError: true)
            }
        } catch {
            showTip(error.localizedDescription, isError: true)
        }
    }

    /// 本地 + 云：合并独有词条后再上传
    func mergeThenUpload() async {
        guard WubiCloudConfig.isLoggedIn else {
            showTip("未登录，请先登录", isError: true)
            return
        }
        if let result = diffResult, !result.hasRemote {
            await uploadLocalOverwriteRemote()
            return
        }
        isApplying = true
        defer { isApplying = false }
        do {
            let remoteDoc: UserDictDocument
            if let cached = remoteDocument {
                remoteDoc = cached
            } else if let pulled = try await WubiCloudAPI.pullDict() {
                remoteDoc = UserDictWriter.parseDocument(pulled.yaml)
                remoteYaml = pulled.yaml
                remoteDocument = remoteDoc
            } else {
                await uploadLocalOverwriteRemote()
                return
            }
            let local = UserDictWriter.loadActiveDocument()
            let (merged, added) = DictSyncDiff.mergeRemoteIntoLocal(local, remote: remoteDoc)
            try UserDictWriter.saveActiveDocument(merged)
            let yaml = UserDictWriter.exportText()
            let revision = try await WubiCloudAPI.pushDict(yaml: yaml, wordCount: merged.entryCount)
            UserDictAutoSync.noteCloudRevision(revision, snapshot: merged)
            let deploy = RimeConfigDeploy.deployNow()
            showDiffSheet = false
            var tip = "已合并（本地新增 \(added) 条）并上传"
            if case .failure(let msg) = deploy {
                tip += "；部署失败：\(msg)"
                showTip(tip, isError: true)
            } else {
                showTip(tip)
            }
        } catch {
            showTip(error.localizedDescription, isError: true)
        }
    }

    func previewItems(for tab: DiffTab) -> [DiffListRow] {
        guard let result = diffResult else { return [] }
        switch tab {
        case .onlyLocal:
            return result.onlyLocal.map { .word($0) }
        case .onlyRemote:
            return result.onlyRemote.map { .word($0) }
        case .changed:
            return result.changed.map { .changed($0) }
        }
    }

    private func pickDefaultTab(_ result: DictSyncDiff.Result) {
        if !result.onlyLocal.isEmpty {
            selectedTab = .onlyLocal
        } else if !result.onlyRemote.isEmpty {
            selectedTab = .onlyRemote
        } else if !result.changed.isEmpty {
            selectedTab = .changed
        } else {
            selectedTab = .onlyLocal
        }
    }
}

enum DiffListRow: Identifiable {
    case word(DictSyncDiff.WordItem)
    case changed(DictSyncDiff.ChangedPair)

    var id: String {
        switch self {
        case .word(let w): return "w-\(w.key)"
        case .changed(let c): return "c-\(c.id)"
        }
    }
}
