import BackgroundTasks
import Darwin
import Foundation
import UIKit

extension Notification.Name {
    // 一轮自动同步结束。设置页用来刷新结果。
    static let meifengAutoSyncDidFinish = Notification.Name("cn.kylebing.wubi86rime.autoSyncDidFinish")
    // 本地用户词已写回，键盘空闲时重新加载。
    static let meifengUserDictNeedsReload = Notification.Name("cn.kylebing.wubi86rime.userDictNeedsReload")
}

/// 用户词自动同步。节奏与 macOS 相同：出现后不久一次、改词约 3 秒后、进程在前台时每 10 分钟。
/// 键盘收起或 App 进后台后定时器会停；下次打开键盘会按上次同步时间补跑。系统后台刷新只是额外尝试，不保证 10 分钟。
enum UserDictAutoSync {
    static let launchDelay: TimeInterval = 2
    static let localEditDelay: TimeInterval = 3
    static let interval: TimeInterval = 10 * 60
    static let backgroundTaskIdentifier = "cn.kylebing.wubi86rime.dict-sync"

    enum Tone: String, Codable {
        case success, error, attention
    }

    struct LastResult: Codable, Equatable {
        var text: String
        var tone: Tone
    }

    private struct Store: Codable {
        var enabled: Bool = false
        var last: LastResult?
        var lastAttemptAt: Date?
    }

    private static let stateLock = NSLock()
    private static var installed = false
    private static var applying = false
    private static var running = false
    private static var pending = false
    private static var retryQueued = false
    private static var launchQueued = false
    // 进后台后禁止再抢 flock；activate 时重新打开。
    private static var allowedToRun = true
    private static var darwinObserving = false
    private static var backgroundRegistered = false
    private static var debounce: DispatchWorkItem?
    private static var delayedStart: DispatchWorkItem?
    private static var retryWork: DispatchWorkItem?
    private static var timer: Timer?
    private static var runningTask: Task<Void, Never>?
    private static var didEnterBackgroundObserver: NSObjectProtocol?
    private static var willResignActiveObserver: NSObjectProtocol?
    // flock 句柄单独保管，进后台时立刻放开，避免挂起时 0xdead10cc。
    private static let fileLockGuard = NSLock()
    private static var syncLockHandle: FileHandle?

    // 键盘没开完全访问时没有网络，由键盘扩展改成检查 hasFullAccess。
    static var canReachNetwork: () -> Bool = { true }

    static var isEnabled: Bool {
        get { loadStore().enabled }
        set {
            // 关闭时清掉上次结果，避免开关下面还留着失败提示。
            var shouldStart = false
            mutateStore { store in
                guard store.enabled != newValue else { return }
                store.enabled = newValue
                if newValue {
                    shouldStart = true
                } else {
                    store.last = nil
                }
            }
            guard shouldStart else {
                if !newValue { cancelPendingEdit() }
                return
            }
            start(delay: 0.3)
        }
    }

    static var lastResult: LastResult? {
        loadStore().last
    }

    // App 启动时注册。系统拉起后台任务时再跑一轮，并预约下一次。
    static func registerBackgroundTask() {
        stateLock.lock()
        let already = backgroundRegistered
        if !already { backgroundRegistered = true }
        stateLock.unlock()
        guard !already else { return }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: backgroundTaskIdentifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleBackgroundRefresh()
            // 系统后台刷新本身有执行窗口，临时允许抢锁。
            stateLock.lock()
            allowedToRun = true
            stateLock.unlock()
            let work = Task {
                await runOnce()
                refresh.setTaskCompleted(success: true)
                pauseForBackground()
            }
            refresh.expirationHandler = {
                work.cancel()
                releaseSyncLock()
                stateLock.lock()
                allowedToRun = false
                stateLock.unlock()
            }
        }
    }

    // 进入后台时预约。系统可能晚于 10 分钟才执行。
    static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: backgroundTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        try? BGTaskScheduler.shared.submit(request)
    }

    // 登录后如果开关已经开着，马上补一轮。
    static func syncSoon() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { syncSoon() }
            return
        }
        setupIfNeeded()
        start(delay: 0.3)
    }

    // 安装定时器，并在距离上次尝试已超过间隔时补一轮。
    static func activate() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { activate() }
            return
        }
        stateLock.lock()
        allowedToRun = true
        stateLock.unlock()
        setupIfNeeded()
        startTimerIfNeeded()
        let last = loadStore().lastAttemptAt ?? .distantPast
        guard Date().timeIntervalSince(last) >= interval else { return }
        stateLock.lock()
        let queued = launchQueued
        if !queued { launchQueued = true }
        stateLock.unlock()
        guard !queued else { return }
        start(delay: launchDelay)
    }

    // App 进后台或键盘收起：停定时器、取消同步、立刻放开 flock。
    static func pauseForBackground() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { pauseForBackground() }
            return
        }
        cancelPendingEdit()
        stateLock.lock()
        allowedToRun = false
        delayedStart?.cancel()
        delayedStart = nil
        retryWork?.cancel()
        retryWork = nil
        timer?.invalidate()
        timer = nil
        launchQueued = false
        retryQueued = false
        pending = false
        running = false
        let task = runningTask
        runningTask = nil
        stateLock.unlock()
        task?.cancel()
        releaseSyncLock()
    }

    // 本地词库刚写入。自动同步过程中的写回不从这里再排。
    static func noteLocalEdit() {
        stateLock.lock()
        let skip = applying
        stateLock.unlock()
        guard !skip, isEnabled, WubiCloudConfig.isLoggedIn else { return }
        if !Thread.isMainThread {
            DispatchQueue.main.async { noteLocalEdit() }
            return
        }
        debounce?.cancel()
        let work = DispatchWorkItem { start(delay: 0) }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + localEditDelay, execute: work)
    }

    // 关掉自动同步后，不再补跑已经排上的改词同步。
    private static func cancelPendingEdit() {
        stateLock.lock()
        debounce?.cancel()
        debounce = nil
        stateLock.unlock()
    }

    private static func setupIfNeeded() {
        stateLock.lock()
        let already = installed
        if !already { installed = true }
        stateLock.unlock()
        guard !already else { return }
        startDarwinObserver()
        observeDidEnterBackground()
    }

    private static func startTimerIfNeeded() {
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
                start(delay: 0)
            }
        }
    }

    private static func observeDidEnterBackground() {
        if didEnterBackgroundObserver == nil {
            didEnterBackgroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { _ in
                pauseForBackground()
            }
        }
        // resignActive 更早，避免只靠 background 时 delayed start 已抢到锁。
        if willResignActiveObserver == nil {
            willResignActiveObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { _ in
                pauseForBackground()
            }
        }
    }

    private static func start(delay: TimeInterval) {
        guard isEnabled, WubiCloudConfig.isLoggedIn, canReachNetwork() else {
            stateLock.lock()
            launchQueued = false
            stateLock.unlock()
            return
        }
        stateLock.lock()
        let canRun = allowedToRun
        stateLock.unlock()
        guard canRun else {
            stateLock.lock()
            launchQueued = false
            stateLock.unlock()
            return
        }
        let fire = DispatchWorkItem {
            stateLock.lock()
            delayedStart = nil
            launchQueued = false
            let stillAllowed = allowedToRun
            stateLock.unlock()
            guard stillAllowed else { return }
            if claimRun() == false { return }
            let task = Task {
                await runOnce()
                let again = finishRun()
                if again {
                    start(delay: 0)
                }
            }
            stateLock.lock()
            runningTask = task
            stateLock.unlock()
        }
        stateLock.lock()
        delayedStart?.cancel()
        delayedStart = fire
        stateLock.unlock()
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: fire)
        } else {
            DispatchQueue.main.async(execute: fire)
        }
    }

    private static func isAllowedToRun() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return allowedToRun
    }

    private static func runOnce() async {
        guard isAllowedToRun(), isEnabled, WubiCloudConfig.isLoggedIn, canReachNetwork() else { return }
        if Task.isCancelled { return }
        markAttempt()
        guard acquireLock() != nil else {
            scheduleRetry()
            return
        }
        defer { releaseSyncLock() }
        if Task.isCancelled { return }
        do {
            let outcome = try await syncBody()
            if Task.isCancelled { return }
            // 用户中途关掉开关时，这轮结果不再写回。
            guard isEnabled else { return }
            record(outcome.text, tone: outcome.tone)
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled { return }
            guard isEnabled else { return }
            record("自动同步失败：\(error.localizedDescription)", tone: .error)
        }
    }

    // 手动上传或下载成功后记下版本，避免下一轮自动同步再整份重拉。
    static func noteCloudRevision(_ revision: Int, snapshot: UserDictDocument) {
        guard revision > 0 else { return }
        saveRevision(revision)
        try? saveBase(snapshot)
    }

    private static func syncBody() async throws -> (text: String, tone: Tone) {
        let meta = try await WubiCloudAPI.fetchMeta()
        let savedRev = loadRevision()
        let base = loadBase()
        let local = UserDictWriter.loadActiveDocument()
        let localDirty = base.map { !DictSyncDiff.sameSnapshot(local, $0) } ?? true
        if let meta, meta.revision == savedRev, savedRev > 0, !localDirty {
            return ("自动同步：本地与云端一致", .success)
        }
        if let meta, meta.revision == savedRev, savedRev > 0, let base, localDirty {
            return try await mergeAndPush(remote: base, remoteRevision: savedRev, base: base, allowRetry: true)
        }
        return try await pullMergeAndPush(allowRetry: true)
    }

    private static func pullMergeAndPush(allowRetry: Bool) async throws -> (text: String, tone: Tone) {
        let pulled = try await WubiCloudAPI.pullDict()
        let base = loadBase()
        if pulled == nil {
            let local = UserDictWriter.loadActiveDocument()
            let yaml = UserDictWriter.exportText()
            let count = local.entryCount
            let revision = try await WubiCloudAPI.pushDict(yaml: yaml, wordCount: count, baseRevision: 0)
            try saveBase(local)
            saveRevision(revision)
            return ("自动同步：云端还没有备份，已上传本地 \(count) 条", .success)
        }
        let remote = UserDictWriter.parseDocument(pulled?.yaml ?? "")
        return try await mergeAndPush(
            remote: remote,
            remoteRevision: pulled?.revision ?? 0,
            base: base,
            allowRetry: allowRetry
        )
    }

    private static func mergeAndPush(
        remote: UserDictDocument,
        remoteRevision: Int,
        base: UserDictDocument?,
        allowRetry: Bool
    ) async throws -> (text: String, tone: Tone) {
        let local = UserDictWriter.loadActiveDocument()
        // 无 base 时的路径也可能差异巨大（如本地空、云端很多）
        let probe = DictSyncDiff.compare(local: local, remote: remote)
        if probe.isLargeDivergence {
            return (
                "自动同步已暂停：\(probe.largeDivergenceHint)请到「账户同步」对比后手动选择同步方式。",
                .attention
            )
        }
        let merged = DictSyncDiff.threeWayMerge(base: base, local: local, remote: remote)
        if merged.localChanged {
            setApplying(true)
            do {
                try UserDictWriter.saveActiveDocument(merged.merged)
            } catch {
                setApplying(false)
                throw error
            }
            setApplying(false)
            postDarwin(reloadDarwinName)
        }
        var revision = remoteRevision
        if merged.needsUpload {
            let fresh = UserDictWriter.loadActiveDocument()
            if !DictSyncDiff.sameSnapshot(fresh, merged.merged) {
                noteLocalEdit()
                return ("自动同步：本地又有新改动，稍后重试", .attention)
            }
            let yaml = UserDictWriter.exportText()
            do {
                revision = try await WubiCloudAPI.pushDict(
                    yaml: yaml,
                    wordCount: merged.merged.entryCount,
                    baseRevision: remoteRevision
                )
            } catch WubiCloudAPI.APIError.revisionConflict {
                guard allowRetry else { throw WubiCloudAPI.APIError.revisionConflict(remoteRevision) }
                return try await pullMergeAndPush(allowRetry: false)
            }
        }
        try saveBase(merged.nextBase)
        if revision > 0 {
            saveRevision(revision)
        }
        return message(for: merged)
    }

    private static func message(for merged: DictSyncDiff.ThreeWayMerge) -> (text: String, tone: Tone) {
        if !merged.conflicts.isEmpty {
            let names = merged.conflicts.prefix(3).map(\.word).joined(separator: "、")
            let suffix = merged.conflicts.count > 3 ? " 等 \(merged.conflicts.count) 条" : ""
            return ("自动同步：\(names)\(suffix) 两边都改过，已保留本地，未上传", .attention)
        }
        if merged.needsUpload && merged.tookRemote > 0 {
            return ("自动同步：已收下云端 \(merged.tookRemote) 条，并上传本地改动", .success)
        }
        if merged.needsUpload {
            return ("自动同步：已上传本地改动", .success)
        }
        if merged.tookRemote > 0 || merged.dropped > 0 {
            return ("自动同步：已更新本地，收下 \(merged.tookRemote) 条，删除 \(merged.dropped) 条", .success)
        }
        return ("自动同步：本地与云端一致", .success)
    }

    private static func claimRun() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        if running {
            pending = true
            return false
        }
        running = true
        return true
    }

    private static func finishRun() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        running = false
        let again = pending
        pending = false
        return again
    }

    private static func setApplying(_ value: Bool) {
        stateLock.lock()
        applying = value
        stateLock.unlock()
    }

    private static func scheduleRetry() {
        stateLock.lock()
        let queued = retryQueued
        let canRun = allowedToRun
        if !queued, canRun { retryQueued = true }
        stateLock.unlock()
        guard !queued, canRun else { return }
        let work = DispatchWorkItem {
            stateLock.lock()
            retryWork = nil
            retryQueued = false
            stateLock.unlock()
            start(delay: 0)
        }
        stateLock.lock()
        retryWork?.cancel()
        retryWork = work
        stateLock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private static func markAttempt() {
        // 只改尝试时间，避免用旧快照把已关闭的开关写回去。
        mutateStore { store in
            guard store.enabled else { return }
            store.lastAttemptAt = Date()
        }
    }

    private static func record(_ text: String, tone: Tone) {
        var saved = false
        mutateStore { store in
            guard store.enabled else { return }
            store.last = LastResult(text: text, tone: tone)
            saved = true
        }
        if saved { postDarwin(finishDarwinName) }
    }

    // 键盘和 App 会同时改这份状态，读写放在同一把锁里。
    private static func mutateStore(_ body: (inout Store) -> Void) {
        let handle = acquireStoreLock()
        if let handle { flock(handle.fileDescriptor, LOCK_EX) }
        defer {
            if let handle {
                flock(handle.fileDescriptor, LOCK_UN)
                try? handle.close()
            }
        }
        var store = loadStore()
        body(&store)
        saveStore(store)
    }

    private static func acquireStoreLock() -> FileHandle? {
        guard let root = AppGroupPaths.containerURL else { return nil }
        let url = root.appendingPathComponent("user-dict-auto-sync.lock")
        AppGroupPaths.ensureDirectories()
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: Data())
        }
        return try? FileHandle(forUpdating: url)
    }

    private static let reloadDarwinName = "cn.kylebing.wubi86rime.userDictNeedsReload"
    private static let finishDarwinName = "cn.kylebing.wubi86rime.autoSyncDidFinish"

    // 必须是不捕获上下文的 C 回调，字符串写死，避免形成闭包捕获。
    private static let darwinCallback: CFNotificationCallback = { _, _, name, _, _ in
        let raw = (name?.rawValue as String?) ?? ""
        if raw == "cn.kylebing.wubi86rime.userDictNeedsReload" {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Notification.Name("cn.kylebing.wubi86rime.userDictNeedsReload"), object: nil)
            }
        } else if raw == "cn.kylebing.wubi86rime.autoSyncDidFinish" {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Notification.Name("cn.kylebing.wubi86rime.autoSyncDidFinish"), object: nil)
            }
        }
    }

    private static func startDarwinObserver() {
        stateLock.lock()
        let already = darwinObserving
        if !already { darwinObserving = true }
        stateLock.unlock()
        guard !already else { return }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(center, nil, darwinCallback, reloadDarwinName as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(center, nil, darwinCallback, finishDarwinName as CFString, nil, .deliverImmediately)
    }

    private static func postDarwin(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }

    private static func acquireLock() -> FileHandle? {
        stateLock.lock()
        let canRun = allowedToRun
        stateLock.unlock()
        guard canRun else { return nil }
        guard let root = AppGroupPaths.containerURL else { return nil }
        let url = root.appendingPathComponent("user-dict-sync.lock")
        AppGroupPaths.ensureDirectories()
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: Data())
        }
        guard let handle = try? FileHandle(forUpdating: url) else { return nil }
        if flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) != 0 {
            try? handle.close()
            return nil
        }
        fileLockGuard.lock()
        syncLockHandle = handle
        fileLockGuard.unlock()
        return handle
    }

    // 进后台必须马上解锁；runOnce 的 defer 再调一次也是空操作。
    private static func releaseSyncLock() {
        fileLockGuard.lock()
        let handle = syncLockHandle
        syncLockHandle = nil
        fileLockGuard.unlock()
        guard let handle else { return }
        flock(handle.fileDescriptor, LOCK_UN)
        try? handle.close()
    }

    private static func loadBase() -> UserDictDocument? {
        guard let url = baseURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return UserDictWriter.loadDocument(from: url)
    }

    private static func loadRevision() -> Int {
        guard let url = revisionURL,
              let text = try? String(contentsOf: url, encoding: .utf8),
              let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return 0 }
        return value
    }

    private static func saveRevision(_ revision: Int) {
        guard let url = revisionURL, revision > 0 else { return }
        AppGroupPaths.ensureDirectories()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? String(revision).write(to: url, atomically: true, encoding: .utf8)
    }

    private static var revisionURL: URL? {
        baseURL?.appendingPathExtension("rev")
    }

    private static func saveBase(_ document: UserDictDocument) throws {
        guard let url = baseURL else { return }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try UserDictWriter.saveDocument(document, to: url, markDeploy: false)
    }

    // 按词库路径分开快照，换目录后不沿用另一份词库的基线。
    private static var baseURL: URL? {
        guard let root = AppGroupPaths.containerURL else { return nil }
        let encoded = Data(UserDictWriter.activeURL.path.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
        return root
            .appendingPathComponent("sync-base", isDirectory: true)
            .appendingPathComponent(encoded + ".yaml")
    }

    private static var storeURL: URL? {
        AppGroupPaths.containerURL?.appendingPathComponent("user-dict-auto-sync.json")
    }

    private static func loadStore() -> Store {
        guard let url = storeURL,
              let data = try? Data(contentsOf: url),
              let store = try? JSONDecoder().decode(Store.self, from: data) else {
            return Store()
        }
        return store
    }

    private static func saveStore(_ store: Store) {
        guard let url = storeURL, let data = try? JSONEncoder().encode(store) else { return }
        AppGroupPaths.ensureDirectories()
        try? data.write(to: url, options: .atomic)
    }
}
