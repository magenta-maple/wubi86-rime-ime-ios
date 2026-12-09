import UIKit

private enum InputJob {
    case key(KeyAction, command: Bool, rankVisible: Bool)
    case cursor(Int)
    case select(Int)
    /// 在引擎队列上执行。界面更新走 performUI，以便和按键排成一队。
    case work(() -> Void)
}

private struct InputFlags {
    var rankVisible = false
    var picking = false
    var addWord = false
    var editingCode = false
    var english = false
    var command = false
    var upper = false
    var onSymbolPage = false
    var onNumberPage = false
    /// 拨号盘页：数字直出且不自动回到字母页
    var onNumpadPage = false
    var punct: [String] = []
    var displayed: [String] = []
    var specialCount = 0
    /// 仅标点键会读宿主光标前文字，避免每个字母都做一次跨进程读取
    var context: String? = nil
}

private struct CandidatePaint {
    var preedit: String
    var texts: [String]
    var comments: [String]
    var specialCount: Int
}

/// 键盘扩展入口：Rime 五笔 + 仿系统键盘
final class KeyboardViewController: UIInputViewController, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    private let feedback = InputFeedback()
    private lazy var textProxy = TextProxyAdapter(controller: self)
    private let engine = RimeEngineLibrime()

    private lazy var keyboardView: SystemLikeKeyboardView = {
        let view = SystemLikeKeyboardView()
        view.delegate = self
        view.candidateDelegate = self
        // 须在首次 reloadKeys 前挂上，地球键才能收到 handleInputModeList
        view.inputModeSwitchTarget = self
        return view
    }()

    private var heightConstraint: NSLayoutConstraint?
    /// 键盘内容自身高度（底对齐，避免唤起动画中被宿主中间高度拉伸）
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var deleteTimer: Timer?
    private var deleteRepeatCount = 0
    /// 长按连删额外排进队列的次数。松手时只丢掉这些，保留按下时那一次删除。
    private var repeatDeletesQueued = 0
    private var engineStarted = false
    /// 冷启动时引擎在后台初始化，避免卡住键盘弹出动画
    private var engineStarting = false
    /// 引擎未就绪时暂存会进 Rime 的按键，只在引擎队列上读写
    private var pendingRimeKeys: [(key: KeyAction, flags: InputFlags)] = []
    private static let engineQueueToken = DispatchSpecificKey<UInt8>()
    private let engineQueue: DispatchQueue = {
        let queue = DispatchQueue(label: "cn.kylebing.meifeng.rime", qos: .userInteractive)
        queue.setSpecific(key: KeyboardViewController.engineQueueToken, value: 1)
        return queue
    }()
    private var inputJobs: [InputJob] = []
    private var inputBusy = false
    /// 为 true 时界面更新先攒着，等这次按键的引擎工作结束再一次性回主线程
    private var collectingUI = false
    private var pendingUI: [() -> Void] = []
    /// 最近一次编码（点造词时锁定为词条编码）
    private var lastPreedit = ""
    /// 当前栏上展示的候选（含 date/time 特殊项），与点击序号对齐
    private var displayedCandidates: [String] = []
    private var displayedCandidateComments: [String] = []
    /// 展示列表前缀中特殊候选数量（不走 Rime select）
    private var specialCandidateCount = 0
    /// 最近一次候选上屏，单独按 z 时放到候选首位
    private var lastCommitText = ""
    /// 标点候选。非空时候选栏展示这些符号，不走 Rime。
    private var punctSymbols: [String] = []
    /// 中文引号、单引号：第一次前引号，第二次后引号。
    private var quotePair = PunctuationPrefs.PairState()
    /// 最近一次查过同码词的编码，词条改字时不再重复查
    private var sameCodeLookup = ""
    /// 标点上屏后的回字母已排进下一轮，避免同一次按键排两次
    private var returnToLettersScheduled = false
    // 候选排序：只改被拖动那一条的权重，关面板时再部署。
    private var rankRows: [RankEdit] = []
    private var rankDirty = false
    private var rankTouchedUserDict = false
    private var rankPreedit = ""
    private var rankGeneration = 0
    private var rankFinishing = false
    // 宿主读不到光标前文字时，用最近上屏的字符判断数字后的半角标点。
    private var caretTail = ""
    /// 四码打满且无候选时，Rime 不再收字母；多出来的英文攒在这里，标点时一并上屏
    private var unmatchedOverflow = ""
    /// 上次按宿主 keyboardType 同步过的类型，避免输入过程中反复把用户手动切回的中文打回去
    private var lastSyncedKeyboardType: UIKeyboardType?
    /// 出现世代：收起/切走键盘后作废已排队的 async，避免读失效的 textDocumentProxy 崩扩展
    private var appearEpoch = 0

    // 键盘左右边缘是按键区域，优先交给键盘处理，避免系统边缘手势延迟回删等按键
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        [.left, .right]
    }

    /// 输入连接还在时才碰 proxy；连接断开后再读 needsInputModeSwitchKey 会 SIGSEGV
    private var isInputConnectionLive: Bool {
        isViewLoaded && view.window != nil && parent != nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        setupKeyboard()
        syncReturnKey()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadUserDictFromSync),
            name: .meifengUserDictNeedsReload,
            object: nil
        )
        startEngineIfNeeded()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        appearEpoch += 1
        let epoch = appearEpoch
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        syncReturnKey()
        keyboardView.applyTraitCollection(traitCollection)
        keyboardView.reloadPhoneLayoutFromPrefs()
        // 连接建立后再读；系统已提供底部切换入口时不在键面画地球键
        syncNeedsInputModeSwitchKey()
        // 每次键盘出现从前往引号开始，避免沿用上次的后引号。
        quotePair.reset()
        startEngineIfNeeded()
        feedback.startKeepingWarm()
        feedback.reloadFromPrefs()
        // 完全访问关闭时扩展没有网络，自动同步留到 App 前台或下次打开键盘。
        UserDictAutoSync.canReachNetwork = { [weak self] in
            self?.hasFullAccess == true
        }
        UserDictAutoSync.activate()
        keyboardView.setRecentHanziAvailable(!RecentHanziStore.characters.isEmpty)
        refreshCandidates()
        syncEnglishModeForHostField()
        // 切换输入法后系统会重布高度，下一帧再校准固定高度
        DispatchQueue.main.async { [weak self] in
            guard let self, self.appearEpoch == epoch, self.isInputConnectionLive else { return }
            self.syncNeedsInputModeSwitchKey()
            self.syncKeyboardHeight()
            self.syncEnglishModeForHostField()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 作废 will/didAppear 里排队的下一帧，防止断开连接后仍读 proxy
        appearEpoch += 1
        lastSyncedKeyboardType = nil
        feedback.stopKeepingWarm()
        // 键盘进程同样不能把 flock 带到挂起。
        UserDictAutoSync.pauseForBackground()
        // 收起键盘时把已经改过的权重部署进去。
        if keyboardView.isRankPanelVisible {
            finishCandidateRank()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let epoch = appearEpoch
        syncNeedsInputModeSwitchKey()
        applyImmediateEdgeTouchDelivery()
        // 系统可能在键盘完成转场后重新安装边缘手势，下一帧再处理一次
        DispatchQueue.main.async { [weak self] in
            guard let self, self.appearEpoch == epoch, self.isInputConnectionLive else { return }
            self.applyImmediateEdgeTouchDelivery()
            self.syncNeedsInputModeSwitchKey()
        }
    }

    /// 按系统 needsInputModeSwitchKey 决定键面是否显示地球键
    private func syncNeedsInputModeSwitchKey() {
        guard isInputConnectionLive else { return }
        keyboardView.setNeedsInputModeSwitchKey(needsInputModeSwitchKey)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncKeyboardHeight()
    }

    /// 保持宿主与键盘内容同高，内容底对齐避免唤起时纵向拉伸。同码列表出现时整块加高。
    private func syncKeyboardHeight() {
        let target = keyboardView.contentHeight
        if heightConstraint?.constant != target {
            heightConstraint?.constant = target
        }
        if keyboardHeightConstraint?.constant != target {
            keyboardHeightConstraint?.constant = target
        }
        // 裁剪超出宿主的部分：动画过程中键盘以完整高度从底部滑入
        view.clipsToBounds = true
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        syncReturnKey()
        syncEnglishModeForHostField()
    }

    /// 邮箱、网址、ASCII 框自动英文直出；其它框回到五笔。同一框内用户手动切中文后不再强制。
    private func syncEnglishModeForHostField() {
        guard isInputConnectionLive else { return }
        let type = textDocumentProxy.keyboardType ?? .default
        if lastSyncedKeyboardType != type {
            lastSyncedKeyboardType = type
            keyboardView.setHostKeyboardType(type)
        }
        let wantsEnglish: Bool
        switch type {
        case .emailAddress, .URL, .asciiCapable:
            wantsEnglish = true
        default:
            wantsEnglish = false
        }
        guard keyboardView.isEnglishMode != wantsEnglish else { return }
        if keyboardView.isRankPanelVisible {
            finishCandidateRank()
        }
        if keyboardView.isPickingRecentHanzi {
            keyboardView.endPickingRecentHanzi()
        }
        if keyboardView.isAddWordMode {
            keyboardView.endAddWord()
        }
        keyboardView.setEnglishMode(wantsEnglish)
        enqueueKey(.toggleLanguage)
    }

    private func syncReturnKey() {
        guard isInputConnectionLive else { return }
        let presentation = textProxy.returnKeyPresentation(hasComposition: !lastPreedit.isEmpty)
        keyboardView.updateReturnKey(title: presentation.title, fillStyle: presentation.fillStyle)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        keyboardView.applyTraitCollection(traitCollection)
    }

    private func setupKeyboard() {
        view.backgroundColor = .clear
        // 唤起动画中宿主高度渐增，裁剪底对齐的完整键盘，避免键面被拉扁
        view.clipsToBounds = true
        view.insetsLayoutMarginsFromSafeArea = false
        if #available(iOS 11.0, *) {
            viewRespectsSystemMinimumLayoutMargins = false
        }

        let height = view.heightAnchor.constraint(equalToConstant: SystemLikeKeyboardView.preferredHeight)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        heightConstraint = height

        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardView)
        // 固定高度 + 底对齐：系统拉高宿主时键盘整块上滑，不随中间高度拉伸
        let keyboardHeight = keyboardView.heightAnchor.constraint(
            equalToConstant: SystemLikeKeyboardView.preferredHeight
        )
        keyboardHeightConstraint = keyboardHeight
        NSLayoutConstraint.activate([
            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            keyboardHeight
        ])
    }

    private func applyImmediateEdgeTouchDelivery() {
        var currentView: UIView? = view
        var visited = Set<ObjectIdentifier>()

        // 处理键盘视图、宿主层级和窗口上的系统手势，但不禁用手势本身
        while let targetView = currentView {
            let identifier = ObjectIdentifier(targetView)
            if visited.insert(identifier).inserted {
                targetView.gestureRecognizers?.forEach {
                    $0.delaysTouchesBegan = false
                    $0.delaysTouchesEnded = false
                }
            }
            currentView = targetView.superview
        }

        if let window = view.window {
            window.gestureRecognizers?.forEach {
                $0.delaysTouchesBegan = false
                $0.delaysTouchesEnded = false
            }
        }
    }

    // 正在组字时先不重载，等这次上屏后再部署，避免打断编码。
    @objc private func reloadUserDictFromSync() {
        reloadUserDictIfIdle()
    }

    private func reloadUserDictIfIdle() {
        engineQueue.async { [weak self] in
            guard let self else { return }
            if self.engine.isReady, self.engine.snapshot()?.isComposing == true { return }
            self.startEngineOnQueue()
        }
    }

    private func startEngineIfNeeded() {
        engineQueue.async { [weak self] in
            self?.startEngineOnQueue()
        }
    }

    /// 引擎队列上启动或重部署。和 processKey 串行，避免和正在输入的会话并发。
    private func startEngineOnQueue() {
        // 先同步方案并关掉旧的 auto_select，再读部署标记，避免本轮仍按四码唯一上屏
        _ = RimeResourceDeployer.syncBundledResourcesIfNeeded()
        let needsDeploy = UserDictWriter.consumeNeedsDeploy()
        if needsDeploy, engine.isReady {
            if engine.redeploy() {
                publishCandidates()
                return
            }
            engine.stop()
            performUI { self.engineStarted = false }
        }
        guard !engine.isReady, !engineStarting else { return }

        let user = RimeResourceDeployer.resolveUserDataURL()
        let hasTable = FileManager.default.fileExists(
            atPath: user.appendingPathComponent("build/wubi86_jidian.table.bin").path
        )
        let forceFullCheck = needsDeploy || !hasTable
        engineStarting = true
        do {
            try engine.start(forceFullCheck: forceFullCheck)
            engineStarting = false
            performUI { self.engineStarted = true }
            publishCandidates()
            flushPendingRimeKeys()
        } catch {
            engineStarting = false
            pendingRimeKeys.removeAll()
            performUI { self.engineStarted = false }
        }
    }

    /// 冷启动未完成时，中文五笔相关按键先入队，避免字母直出到宿主
    private func shouldBufferKeyWhileEngineStarting(_ key: KeyAction, flags: InputFlags) -> Bool {
        guard !engine.isReady else { return false }
        if flags.english { return false }
        if flags.addWord, flags.editingCode { return false }
        if !pendingRimeKeys.isEmpty {
            switch key {
            case .character, .space, .delete, .deleteForward, .returnKey, .selectCandidate: return true
            default: return false
            }
        }
        guard case .character(let text) = key,
              let scalar = text.unicodeScalars.first else { return false }
        let value = scalar.value
        return (65...90).contains(value) || (97...122).contains(value)
    }

    private func flushPendingRimeKeys() {
        let keys = pendingRimeKeys
        pendingRimeKeys.removeAll()
        for item in keys {
            resolveQueuedKey(item.key, flags: item.flags)
        }
    }

    private func refreshCandidates() {
        if isOnEngineQueue {
            publishCandidates()
            return
        }
        engineQueue.async { [weak self] in
            self?.publishCandidates()
        }
    }

    /// 在引擎队列上取候选和备注，再把界面更新送回主线程
    private func publishCandidates() {
        guard engine.isReady, let snap = engine.snapshot() else {
            performUI { self.applyCandidatePaint(nil) }
            return
        }
        let preedit = displayPreedit(for: snap)
        let rimeCandidates = engine.allCandidates()
        let rimeTexts = rimeCandidates.map(\.text)
        let rimeComments = rimeCandidates.map(\.comment)
        let paint: CandidatePaint
        if let special = DateTimeCandidates.candidates(for: preedit) {
            paint = CandidatePaint(
                preedit: preedit,
                texts: special + rimeTexts,
                comments: Array(repeating: "", count: special.count) + rimeComments,
                specialCount: special.count
            )
        } else if Self.isSoloZ(code(for: preedit)), !lastCommitText.isEmpty {
            // 单独按 z：上次上屏排在首位，继续打拼音仍走反查
            let notes = candidateComments(rime: rimeComments, texts: rimeTexts, preedit: preedit)
            var restTexts: [String] = []
            var restComments: [String] = []
            for i in rimeTexts.indices where rimeTexts[i] != lastCommitText {
                restTexts.append(rimeTexts[i])
                restComments.append(notes.indices.contains(i) ? notes[i] : "")
            }
            paint = CandidatePaint(
                preedit: preedit,
                texts: [lastCommitText] + restTexts,
                comments: [""] + restComments,
                specialCount: 1
            )
        } else {
            paint = CandidatePaint(
                preedit: preedit,
                texts: rimeTexts,
                comments: candidateComments(rime: rimeComments, texts: rimeTexts, preedit: preedit),
                specialCount: 0
            )
        }
        performUI { self.applyCandidatePaint(paint) }
    }

    private func applyCandidatePaint(_ paint: CandidatePaint?) {
        if !punctSymbols.isEmpty { return }
        guard let paint else {
            keyboardView.hideExpandPanel()
            keyboardView.updateCandidates(preedit: "", texts: [], comments: [])
            lastPreedit = ""
            displayedCandidates = []
            displayedCandidateComments = []
            specialCandidateCount = 0
            syncReturnKey()
            return
        }
        lastPreedit = paint.preedit
        specialCandidateCount = paint.specialCount
        displayedCandidates = paint.texts
        displayedCandidateComments = paint.comments
        keyboardView.updateCandidates(preedit: paint.preedit, texts: paint.texts, comments: paint.comments)
        if displayedCandidates.isEmpty {
            keyboardView.hideExpandPanel()
        } else if keyboardView.isExpandPanelVisible {
            keyboardView.showExpandPanel(
                candidates: displayedCandidates,
                comments: displayedCandidateComments
            )
        }
        keyboardView.setCandidateRankAvailable(canRankCandidates)
        syncReturnKey()
    }

    private func candidateComments(rime: [String], texts: [String], preedit: String) -> [String] {
        guard KeyboardPrefs.showCommentInPanel, DateTimeCandidates.candidates(for: preedit) == nil else {
            return []
        }
        let typed = engine.rawInput()
        let input = typed.isEmpty ? preedit : typed
        let notes = DictLexiconIndex.shared.displayNotes(texts: texts, preedit: input)
        return texts.indices.map { i in
            let value = rime.indices.contains(i)
                ? rime[i].trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            if !value.isEmpty { return value }
            return notes.indices.contains(i) ? notes[i] : ""
        }
    }

    /// 上屏编码。引擎工作进队列，避免和正在处理的按键并发。
    private func commitRawPreedit() {
        enqueueWork { [weak self] in
            self?.commitRawOnQueue()
        }
    }

    private func insertCommittedText(_ text: String) {
        if keyboardView.isAddWordMode {
            // 上屏内容写入词条；若正在改编码则先切回词条焦点
            if keyboardView.isEditingAddWordCode {
                keyboardView.setEditingAddWordCode(false)
            }
            keyboardView.appendAddWordText(text)
        } else {
            insertIntoHost(text)
        }
    }

    // 上屏到宿主。记最近字走后台，不挡主线程。
    private func insertIntoHost(_ text: String) {
        textProxy.insertText(text)
        noteTailAppend(text)
        let copy = text
        DispatchQueue.global(qos: .utility).async { [weak self] in
            RecentHanziStore.append(text: copy)
            guard !RecentHanziStore.characters.isEmpty else { return }
            DispatchQueue.main.async {
                self?.keyboardView.setRecentHanziAvailable(true)
            }
        }
    }

    // 空码清空：四码打完仍没有候选时清空编码
    private func applyEmptyCodeClear() {
        guard KeyboardPrefs.clearEmptyCode else { return }
        guard engine.isReady, let snap = engine.peekSnapshot(), snap.isComposing else { return }
        let preedit = snap.preedit
        guard Self.isFullFourCode(code(for: preedit)), snap.candidates.isEmpty else { return }
        guard DateTimeCandidates.candidates(for: preedit) == nil else { return }
        abandonComposition()
    }

    // 四码唯一：打满四码且整表只有一个候选时上屏第一项
    private func applyUniqueFourCodeSelect() {
        guard KeyboardPrefs.autoSelectUniqueFourCode else { return }
        guard engine.isReady, let snap = engine.peekSnapshot(), snap.isComposing else { return }
        let preedit = snap.preedit
        guard Self.isFullFourCode(code(for: preedit)) else { return }
        guard DateTimeCandidates.candidates(for: preedit) == nil else { return }
        guard engine.allCandidates().count == 1 else { return }
        _ = engine.selectCandidate(index: 0)
    }

    // 当前实际输入的编码
    private func code(for preedit: String) -> String {
        let typed = engine.rawInput()
        return typed.isEmpty ? preedit : typed
    }

    private func displayPreedit(for snap: RimeContextSnapshot) -> String {
        let base = snap.preedit
        guard !unmatchedOverflow.isEmpty else { return base }
        return code(for: base) + unmatchedOverflow
    }

    /// 组字中、没有候选（也不是日期时间预置）时，编码按英文处理
    private func isUnmatchedComposition(_ snap: RimeContextSnapshot) -> Bool {
        guard snap.isComposing else { return false }
        if DateTimeCandidates.candidates(for: snap.preedit) != nil { return false }
        return snap.candidates.isEmpty
    }

    private func abandonComposition() {
        unmatchedOverflow = ""
        engine.clearComposition()
    }

    /// 组字且无候选时，把编码和多出来的英文一起上屏
    private func flushUnmatchedCompositionIfNeeded() {
        guard engine.isReady else { return }
        let unmatched = engine.peekSnapshot().map { isUnmatchedComposition($0) } ?? false
        guard unmatched || !unmatchedOverflow.isEmpty else { return }
        commitRawOnQueue()
    }

    /// 四码之后 Rime 拒收的字母，当作待上屏英文
    private func absorbRejectedLetter(_ letter: Character, beforeRaw: String) {
        let after = engine.rawInput()
        if after != beforeRaw {
            if let snap = engine.peekSnapshot(), !isUnmatchedComposition(snap) {
                unmatchedOverflow = ""
            }
            return
        }
        guard let snap = engine.peekSnapshot(), isUnmatchedComposition(snap) else { return }
        unmatchedOverflow.append(letter)
    }

    // 编码恰好是单独一个 z，用来重复上次上屏
    private static func isSoloZ(_ code: String) -> Bool {
        code.count == 1 && code.lowercased() == "z"
    }

    // 恰好四码字母且不以 z 开头（z 是反查前缀）
    private static func isFullFourCode(_ code: String) -> Bool {
        guard code.count == 4, code.first?.lowercased() != "z" else { return false }
        return code.allSatisfy { $0.isASCII && $0.isLetter }
    }

    /// 上屏：造词模式写入词条缓冲区，否则写入宿主。调用方须在引擎队列上。
    private func consumeCommit() {
        if !isOnEngineQueue {
            engineQueue.async { [weak self] in self?.consumeCommit() }
            return
        }
        if let text = engine.commitText(), !text.isEmpty {
            unmatchedOverflow = ""
            lastCommitText = text
            performUI { self.insertCommittedText(text) }
        }
        publishCandidates()
        if engine.isReady, engine.snapshot()?.isComposing == true { return }
        unmatchedOverflow = ""
        startEngineOnQueue()
    }

    /// 选中展示列表中的候选（含特殊 date/time）。真正的引擎操作在输入队列里。
    private func selectDisplayedCandidate(at index: Int) {
        enqueue(.select(index))
    }
}

extension KeyboardViewController: SystemLikeKeyboardViewDelegate {
    func keyboardViewDidTouchKey(_ view: SystemLikeKeyboardView, action: KeyAction) {
        // 触点落下即反馈，不等待换色、Rime 和候选词
        feedback.tap(sound: Self.clickSound(for: action))
    }

    // 按键类型对应系统键盘的三种点击音
    private static func clickSound(for action: KeyAction) -> KeyClickSound {
        switch action {
        case .character, .literal, .selectCandidate:
            return .standard
        case .delete, .deleteForward:
            return .delete
        default:
            return .modifier
        }
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didTap key: KeyAction) {
        switch key {
        case .shift, .alt, .switchToLetters, .switchToNumbers, .switchToNumpad, .switchToSymbols,
             .command, .dismiss, .nextInputMode, .dictation, .noop:
            handleImmediate(key)
        case .toggleLanguage:
            if keyboardView.isRankPanelVisible { return }
            if keyboardView.isPickingRecentHanzi {
                keyboardView.endPickingRecentHanzi()
            }
            if keyboardView.isAddWordMode {
                keyboardView.endAddWord()
            }
            keyboardView.toggleLanguage()
            enqueueKey(key)
        default:
            enqueueKey(key)
        }
    }

    func keyboardViewDidBeginDeleteRepeat(_ view: SystemLikeKeyboardView) {
        // 按下时已删过；此处只启动连删节奏（先进一拍再定时）
        feedback.lightTap()
        enqueueRepeatDelete()
        deleteRepeatCount = 0
        deleteTimer?.invalidate()
        // 间隔按「外观触感」里的回删速度档位换算，默认 60 毫秒
        let interval = KeyboardPrefs.deleteRepeatInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.deleteRepeatCount += 1
            self.enqueueRepeatDelete()
            self.feedback.lightTap()
        }
        RunLoop.main.add(timer, forMode: .common)
        deleteTimer = timer
    }

    func keyboardViewDidEndDeleteRepeat(_ view: SystemLikeKeyboardView) {
        deleteTimer?.invalidate()
        deleteTimer = nil
        deleteRepeatCount = 0
        dropQueuedRepeatDeletes()
    }

    private func enqueueRepeatDelete() {
        repeatDeletesQueued += 1
        enqueueKey(.delete)
    }

    /// 从队列尾丢掉还没开始的连删，按下时的那一次删除留着
    private func dropQueuedRepeatDeletes() {
        var drops = repeatDeletesQueued
        repeatDeletesQueued = 0
        guard drops > 0 else { return }
        var kept: [InputJob] = []
        kept.reserveCapacity(inputJobs.count)
        for job in inputJobs.reversed() {
            if drops > 0, case .key(.delete, _, _) = job {
                drops -= 1
                continue
            }
            kept.append(job)
        }
        inputJobs = kept.reversed()
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didChangeContentHeight height: CGFloat, animated: Bool) {
        guard heightConstraint?.constant != height || keyboardHeightConstraint?.constant != height else { return }
        heightConstraint?.constant = height
        keyboardHeightConstraint?.constant = height
        let apply = {
            self.view.layoutIfNeeded()
            self.view.superview?.layoutIfNeeded()
        }
        if animated {
            // 同码列表加高：只加高键盘自身，按键仍是原来的高度
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .allowUserInteraction], animations: apply)
        } else {
            UIView.performWithoutAnimation(apply)
        }
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didMoveCursorBy offset: Int) {
        if keyboardView.isPickingRecentHanzi { return }
        feedback.cursorStep()
        enqueue(.cursor(offset))
    }

    private func handleImmediate(_ key: KeyAction) {
        if keyboardView.isRankPanelVisible { return }
        switch key {
        case .shift:
            keyboardView.toggleShift()
        case .alt:
            keyboardView.toggleAlt()
        case .switchToLetters:
            keyboardView.setPage(.letters)
        case .switchToNumbers:
            keyboardView.setPage(.numbers)
        case .switchToNumpad:
            keyboardView.setPage(.numpad)
        case .switchToSymbols:
            keyboardView.setPage(.symbols)
        case .nextInputMode:
            break
        case .dismiss:
            dismissKeyboard()
        case .command:
            keyboardView.toggleCommand()
        case .dictation, .noop:
            break
        default:
            enqueueKey(key)
        }
    }

    private var isOnEngineQueue: Bool {
        DispatchQueue.getSpecific(key: Self.engineQueueToken) == 1
    }

    private func performUI(_ op: @escaping () -> Void) {
        if collectingUI {
            pendingUI.append(op)
        } else if Thread.isMainThread {
            op()
        } else {
            DispatchQueue.main.async(execute: op)
        }
    }

    private func enqueueKey(_ key: KeyAction) {
        let consumes = consumesCommand(key)
        let command = consumes && keyboardView.isCommandLatched
        if command {
            keyboardView.clearCommandLatch()
        }
        enqueue(.key(key, command: command, rankVisible: keyboardView.isRankPanelVisible))
    }

    private func consumesCommand(_ key: KeyAction) -> Bool {
        switch key {
        case .character, .literal, .space, .returnKey, .delete, .deleteForward, .tab:
            return true
        default:
            return false
        }
    }

    private func enqueue(_ job: InputJob) {
        inputJobs.append(job)
        pumpInputs()
    }

    private func enqueueWork(_ work: @escaping () -> Void) {
        enqueue(.work(work))
    }

    private func pumpInputs() {
        guard !inputBusy, !inputJobs.isEmpty else { return }
        let job = inputJobs.removeFirst()
        let flags = captureFlags(for: job)
        inputBusy = true
        engineQueue.async { [weak self] in
            guard let self else { return }
            self.collectingUI = true
            self.perform(job, flags: flags)
            let ops = self.pendingUI
            self.pendingUI.removeAll()
            self.collectingUI = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                ops.forEach { $0() }
                self.inputBusy = false
                self.pumpInputs()
            }
        }
    }

    private func captureFlags(for job: InputJob) -> InputFlags {
        var flags = InputFlags()
        flags.rankVisible = keyboardView.isRankPanelVisible
        flags.picking = keyboardView.isPickingRecentHanzi
        flags.addWord = keyboardView.isAddWordMode
        flags.editingCode = keyboardView.isEditingAddWordCode
        flags.english = keyboardView.isEnglishMode
        flags.upper = keyboardView.isUppercaseChordActive
        flags.onSymbolPage = keyboardView.page == .numbers
            || keyboardView.page == .symbols
            || keyboardView.page == .numpad
        flags.onNumberPage = keyboardView.page == .numbers || keyboardView.page == .numpad
        flags.onNumpadPage = keyboardView.page == .numpad
        flags.punct = punctSymbols
        flags.displayed = displayedCandidates
        flags.specialCount = specialCandidateCount
        if case .key(let key, let command, let rankVisible) = job {
            flags.command = command
            flags.rankVisible = rankVisible
            let punctKey: String? = {
                if case .character(let text) = key { return text }
                if case .literal(let text) = key { return text }
                return nil
            }()
            if let text = punctKey, !flags.english, PunctuationPrefs.item(for: text) != nil {
                flags.context = contextBeforeCaret(limit: 2)
            }
        }
        return flags
    }

    private func perform(_ job: InputJob, flags: InputFlags) {
        switch job {
        case .key(let key, _, _):
            resolveQueuedKey(key, flags: flags)
        case .cursor(let offset):
            resolveCursor(offset, flags: flags)
        case .select(let index):
            resolveSelect(index, flags: flags)
        case .work(let work):
            work()
        }
    }

    private func resolveQueuedKey(_ key: KeyAction, flags: InputFlags) {
        if flags.rankVisible { return }
        if shouldBufferKeyWhileEngineStarting(key, flags: flags) {
            pendingRimeKeys.append((key, flags))
            return
        }
        if flags.picking {
            performUI { self.handleKeyWhilePickingHanzi(key) }
            return
        }
        switch key {
        case .character(let text):
            handleCharacter(text, flags: flags)
        case .literal(let text):
            // 上划/下滑次要字符：清组词后直出
            handleLiteral(text, flags: flags)
        case .space:
            handleSpace(flags: flags)
        case .returnKey:
            handleReturn(flags: flags)
        case .delete:
            handleDelete(flags: flags)
        case .deleteForward:
            handleDeleteForward(flags: flags)
        case .selectCandidate(let index):
            handleSelectCandidateKey(index, flags: flags)
        case .toggleLanguage:
            // 切英文时把未完成的编码上屏，而不是丢掉
            if engine.isReady, engine.snapshot()?.isComposing == true || !unmatchedOverflow.isEmpty {
                commitRawOnQueue()
            } else {
                publishCandidates()
            }
        case .tab:
            if flags.command {
                _ = sendCommandModifiedKey(0xff09, flags: flags)
                return
            }
            performUI { self.textProxy.insertText("\t") }
        default:
            break
        }
    }

    private func resolveCursor(_ offset: Int, flags: InputFlags) {
        if flags.picking { return }
        if engine.isReady, engine.snapshot()?.isComposing == true {
            abandonComposition()
            publishCandidates()
        }
        performUI {
            self.textProxy.adjustTextPosition(by: offset)
            self.caretTail = ""
        }
    }

    private func resolveSelect(_ index: Int, flags: InputFlags) {
        if flags.rankVisible { return }
        if !flags.punct.isEmpty {
            guard flags.punct.indices.contains(index) else { return }
            let symbol = flags.punct[index]
            performUI { self.commitPunctuation(symbol) }
            return
        }
        guard engine.isReady, index >= 0, index < flags.displayed.count else { return }
        if index < flags.specialCount {
            let text = flags.displayed[index]
            abandonComposition()
            lastCommitText = text
            performUI { self.insertCommittedText(text) }
            publishCandidates()
            return
        }
        let rimeIndex = index - flags.specialCount
        _ = engine.selectCandidateAbsolute(index: rimeIndex)
        consumeCommit()
    }

    // Command 闩住时把这一记交给 Rime，不上屏原字符。闩已在入队时清掉。
    private func sendCommandModifiedKey(_ code: Int32, flags: InputFlags) -> Bool {
        guard flags.command else { return false }
        var mask: Int32 = 1 << 26
        if flags.upper {
            mask |= 1
        }
        guard engine.isReady else { return true }
        _ = engine.processKey(code, modifiers: mask)
        consumeCommit()
        return true
    }

    private func handleCharacter(_ text: String, flags: InputFlags) {
        if flags.command {
            guard let scalar = text.unicodeScalars.first else { return }
            var code = Int32(scalar.value)
            if (65...90).contains(code) { code += 32 }
            if scalar.isASCII, code >= 32, code < 127 {
                _ = sendCommandModifiedKey(code, flags: flags)
            }
            return
        }
        if !flags.punct.isEmpty {
            handleCharacterWhileChoosingPunctuation(text, flags: flags)
            return
        }
        let onNumOrSym = flags.onSymbolPage
        let isDigit = text.count == 1 && text.unicodeScalars.first.map { CharacterSet.decimalDigits.contains($0) } == true
        // 造词改编码：字母直接写入编码（最多 4 位），不进 Rime
        if flags.addWord, flags.editingCode {
            clearCompositionOnQueue()
            performUI { self.keyboardView.appendAddWordCode(text) }
            return
        }
        // 英文模式：直出，不走 Rime
        if flags.english {
            performUI {
                if self.keyboardView.isAddWordMode {
                    self.keyboardView.appendAddWordText(text)
                } else {
                    self.insertIntoHost(text)
                }
                if onNumOrSym {
                    self.scheduleReturnToLetters()
                }
            }
            return
        }
        // 数字直出：符号/拨号页一律直出；字母页仅在未组词时直出（组词中交给 Rime 选词）
        if isDigit {
            let composing = engine.isReady && engine.snapshot()?.isComposing == true
            if onNumOrSym || !composing {
                if composing {
                    abandonComposition()
                    publishCandidates()
                }
                performUI {
                    self.insertCommittedText(text)
                    self.scheduleReturnToLetters()
                }
                return
            }
        }
        // 中文 + Shift/Caps：大写字母直接上屏
        if flags.upper,
           let scalar = text.unicodeScalars.first,
           (65...90).contains(Int(scalar.value)) || (97...122).contains(Int(scalar.value)) {
            let upper = text.uppercased()
            if engine.isReady, engine.snapshot()?.isComposing == true {
                abandonComposition()
                publishCandidates()
            }
            performUI {
                if self.keyboardView.isAddWordMode {
                    self.keyboardView.appendAddWordText(upper)
                } else {
                    self.insertIntoHost(upper)
                }
                if onNumOrSym {
                    self.scheduleReturnToLetters()
                }
            }
            return
        }
        // 未组字时标点按设置上屏；组字且无候选时先顶英文再出标点；有候选仍交给 Rime。
        if shouldFlushUnmatchedThenPunctuate(text, flags: flags) {
            flushUnmatchedCompositionIfNeeded()
            let context = flags.context
            performUI { self.applyPunctuation(text, context: context) }
            return
        }
        if shouldApplyPunctuation(text, flags: flags) {
            let context = flags.context
            performUI { self.applyPunctuation(text, context: context) }
            return
        }
        guard engine.isReady else {
            performUI {
                if self.keyboardView.isAddWordMode {
                    self.keyboardView.appendAddWordText(text)
                } else {
                    self.insertIntoHost(text)
                }
                if onNumOrSym {
                    self.scheduleReturnToLetters()
                }
            }
            return
        }
        guard let scalar = text.unicodeScalars.first else { return }
        var code = Int32(scalar.value)
        if (65...90).contains(code) {
            code += 32
        }
        if scalar.isASCII, code >= 32, code < 127 {
            let isLowerLetter = (97...122).contains(code)
            let beforeRaw = isLowerLetter ? engine.rawInput() : ""
            _ = engine.processKey(code, modifiers: 0)
            applyEmptyCodeClear()
            applyUniqueFourCodeSelect()
            if isLowerLetter, let letterScalar = UnicodeScalar(UInt32(code)) {
                absorbRejectedLetter(Character(letterScalar), beforeRaw: beforeRaw)
            }
            consumeCommit()
            if onNumOrSym {
                performUI { self.scheduleReturnToLetters() }
            }
            return
        }
        performUI {
            if self.keyboardView.isAddWordMode {
                self.keyboardView.appendAddWordText(text)
            } else {
                self.insertIntoHost(text)
            }
            if onNumOrSym {
                self.scheduleReturnToLetters()
            }
        }
    }

    // 上划/下滑次要字符：无候选时先顶英文；有候选则清组词后直出（数字不会被 Rime 当成选词）
    private func handleLiteral(_ text: String, flags: InputFlags) {
        if flags.command {
            handleCharacter(text, flags: flags)
            return
        }
        if !flags.punct.isEmpty {
            handleCharacterWhileChoosingPunctuation(text, flags: flags)
            return
        }
        if flags.addWord, flags.editingCode {
            clearCompositionOnQueue()
            performUI { self.keyboardView.appendAddWordCode(text) }
            return
        }
        flushUnmatchedCompositionIfNeeded()
        if engine.isReady, engine.snapshot()?.isComposing == true {
            abandonComposition()
            publishCandidates()
        }
        if shouldApplyPunctuation(text, flags: flags) {
            let context = flags.context
            performUI { self.applyPunctuation(text, context: context) }
            return
        }
        performUI {
            if self.keyboardView.isAddWordMode {
                self.keyboardView.appendAddWordText(text)
            } else {
                self.insertCommittedText(text)
            }
        }
    }

    // 标点候选开着时：数字选对应项，再按标点则换成这一颗，其它键先关掉再按原逻辑处理。
    private func handleCharacterWhileChoosingPunctuation(_ text: String, flags: InputFlags) {
        if text.count == 1, let n = Int(text), (1...9).contains(n), flags.punct.indices.contains(n - 1) {
            let symbol = flags.punct[n - 1]
            performUI { self.commitPunctuation(symbol) }
            return
        }
        if shouldApplyPunctuation(text, flags: flags) {
            let context = flags.context
            performUI { self.applyPunctuation(text, context: context) }
            return
        }
        performUI { self.punctSymbols = [] }
        var cleared = flags
        cleared.punct = []
        handleCharacter(text, flags: cleared)
    }

    private func shouldApplyPunctuation(_ text: String, flags: InputFlags) -> Bool {
        guard !flags.english, PunctuationPrefs.item(for: text) != nil else { return false }
        if flags.addWord, flags.editingCode { return false }
        if engine.isReady, engine.snapshot()?.isComposing == true { return false }
        return true
    }

    private func shouldFlushUnmatchedThenPunctuate(_ text: String, flags: InputFlags) -> Bool {
        guard !flags.english, PunctuationPrefs.item(for: text) != nil else { return false }
        if flags.addWord, flags.editingCode { return false }
        let unmatched = engine.isReady && engine.peekSnapshot().map { isUnmatchedComposition($0) } == true
        return unmatched || !unmatchedOverflow.isEmpty
    }

    private func applyPunctuation(_ key: String, context: String? = nil) {
        let symbols = PunctuationPrefs.symbols(for: key)
        let mode = PunctuationPrefs.mode(for: key)
        // 数字后的半角标点直接上屏，不走候选列表。
        if let decision = halfWidthPunctuationDecision(primary: symbols.first ?? key, prefix: context) {
            commitPunctuation(
                decision.text,
                replacingPrevious: decision.replacePrevious,
                stayOnNumberPage: staysOnNumberPage(key: key, replacingPrevious: decision.replacePrevious)
            )
            return
        }
        // 造词面板占着候选栏，多项也直接写入第一项。
        if mode == .direct || keyboardView.isAddWordMode {
            commitPunctuation(quotePair.directSymbol(key: key, symbols: symbols))
            return
        }
        showPunctuation(symbols)
    }

    private func showPunctuation(_ symbols: [String]) {
        punctSymbols = symbols
        lastPreedit = ""
        specialCandidateCount = symbols.count
        displayedCandidates = symbols
        displayedCandidateComments = []
        keyboardView.hideExpandPanel()
        keyboardView.updateCandidates(preedit: "", texts: symbols, comments: [])
        keyboardView.setCandidateRankAvailable(false)
    }

    private func commitPunctuation(
        _ text: String,
        replacingPrevious: Bool = false,
        stayOnNumberPage: Bool = false
    ) {
        punctSymbols = []
        let leaveSymbolPage = keyboardView.page == .numbers || keyboardView.page == .symbols
        if replacingPrevious {
            replacePreviousCharacter(with: text)
        } else {
            insertCommittedText(text)
        }
        refreshCandidates()
        // 等这一下按键结束再换页，避免按下时拆掉符号键。数字后的「.」「:」留在数字页。
        if leaveSymbolPage, !stayOnNumberPage {
            scheduleReturnToLetters()
        }
    }

    // 数字键盘上，数字后面的半角点、冒号还要继续输入，不切回字母。
    private func staysOnNumberPage(key: String, replacingPrevious: Bool) -> Bool {
        guard keyboardView.page == .numbers, !replacingPrevious else { return false }
        return key == "." || key == ":"
    }

    private struct PunctuationCommit {
        let text: String
        let replacePrevious: Bool
    }

    // 紧挨着数字时，第一次上屏半角；再按一次，把这个半角换回中文标点。
    // 句号是「.」，逗号是「,」，冒号是「:」。
    private func halfWidthPunctuationDecision(primary: String, prefix: String?) -> PunctuationCommit? {
        let rules: [(chinese: String, ascii: String)] = [
            ("。", "."),
            ("，", ","),
            ("：", ":")
        ]
        guard let rule = rules.first(where: { $0.chinese == primary }) else { return nil }
        guard let prefix, let last = prefix.last else { return nil }
        if isPlainDigit(last) {
            return PunctuationCommit(text: rule.ascii, replacePrevious: false)
        }
        // 半角标点紧挨着数字时，再按同一个键换回中文。
        if String(last) == rule.ascii, prefix.count >= 2 {
            let previous = prefix[prefix.index(prefix.endIndex, offsetBy: -2)]
            if isPlainDigit(previous) {
                return PunctuationCommit(text: rule.chinese, replacePrevious: true)
            }
        }
        return nil
    }

    // 造词时看词条末尾；否则看宿主光标前的文字。有选区时不改写。
    private func contextBeforeCaret(limit: Int) -> String? {
        if keyboardView.isAddWordMode, !keyboardView.isEditingAddWordCode {
            return String(keyboardView.addWordText.suffix(limit))
        }
        if let selected = textDocumentProxy.selectedText, !selected.isEmpty {
            return nil
        }
        if let before = textDocumentProxy.documentContextBeforeInput {
            caretTail = String(before.suffix(8))
            return String(before.suffix(limit))
        }
        guard !caretTail.isEmpty else { return nil }
        return String(caretTail.suffix(limit))
    }

    private func isPlainDigit(_ ch: Character) -> Bool {
        (ch >= "0" && ch <= "9") || (ch >= "０" && ch <= "９")
    }

    // 删掉光标前一个字再写入，用来把半角标点换成中文。
    private func replacePreviousCharacter(with text: String) {
        if keyboardView.isAddWordMode, !keyboardView.isEditingAddWordCode {
            keyboardView.deleteAddWordBackward()
            insertCommittedText(text)
            return
        }
        textProxy.deleteBackward()
        noteTailDeleteBackward()
        insertIntoHost(text)
    }

    private func noteTailAppend(_ string: String) {
        guard !string.isEmpty else { return }
        caretTail = String((caretTail + string).suffix(8))
    }

    private func noteTailDeleteBackward() {
        if !caretTail.isEmpty { caretTail.removeLast() }
    }

    // 开关打开时，数字、标点或符号上屏后回到字母。数字页上的「.」「:」由调用方留在当前页。
    private func scheduleReturnToLetters() {
        guard KeyboardPrefs.closesSymbolPageAfterInput else { return }
        guard keyboardView.page == .numbers || keyboardView.page == .symbols else { return }
        guard !returnToLettersScheduled else { return }
        returnToLettersScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.returnToLettersScheduled = false
            guard self.keyboardView.page == .numbers || self.keyboardView.page == .symbols else { return }
            self.keyboardView.setPage(.letters)
        }
    }

    // 滑选时只处理完成、撤销和退出，避免误把字打进宿主
    private func handleKeyWhilePickingHanzi(_ key: KeyAction) {
        switch key {
        case .delete:
            keyboardView.undoRecentHanziPick()
        case .returnKey:
            keyboardView.commitPickedHanzi()
        case .toggleLanguage:
            keyboardView.endPickingRecentHanzi()
            keyboardView.toggleLanguage()
            refreshCandidates()
        case .nextInputMode, .dismiss:
            // 地球键走 handleInputModeList；收起仍可 dismiss
            if case .dismiss = key { dismissKeyboard() }
        default:
            break
        }
    }

    /// 有未上屏编码时清空，避免与造词改码冲突。须在引擎队列上调用。
    private func clearCompositionOnQueue() {
        guard engine.isReady, engine.snapshot()?.isComposing == true || !unmatchedOverflow.isEmpty else { return }
        abandonComposition()
        publishCandidates()
    }

    private func clearCompositionIfNeeded() {
        enqueueWork { [weak self] in
            self?.clearCompositionOnQueue()
        }
    }

    /// 实体错位主键盘「2」：有第二候选则上屏，没有则忽略
    private func handleSelectCandidateKey(_ index: Int, flags: InputFlags) {
        if flags.addWord, flags.editingCode { return }
        if flags.english { return }
        if !flags.punct.isEmpty {
            guard flags.punct.indices.contains(index) else { return }
            resolveSelect(index, flags: flags)
            return
        }
        guard flags.displayed.indices.contains(index) else { return }
        resolveSelect(index, flags: flags)
    }

    private func handleSpace(flags: InputFlags) {
        if sendCommandModifiedKey(0x20, flags: flags) { return }
        if !flags.punct.isEmpty {
            let symbol = flags.punct[0]
            performUI { self.commitPunctuation(symbol) }
            return
        }
        if flags.addWord, flags.editingCode { return }
        if flags.english {
            performUI {
                if self.keyboardView.isAddWordMode {
                    self.keyboardView.appendAddWordText(" ")
                } else {
                    self.insertIntoHost(" ")
                }
            }
            return
        }
        if engine.isReady, engine.snapshot()?.isComposing == true {
            if flags.specialCount > 0, !flags.displayed.isEmpty {
                resolveSelect(0, flags: flags)
                return
            }
            _ = engine.processKey(0x20, modifiers: 0)
            consumeCommit()
        } else if flags.addWord {
            performUI { self.keyboardView.appendAddWordText(" ") }
        } else {
            performUI { self.insertIntoHost(" ") }
        }
    }

    private func handleReturn(flags: InputFlags) {
        if sendCommandModifiedKey(0xff0d, flags: flags) { return }
        if !flags.punct.isEmpty {
            performUI {
                self.punctSymbols = []
                self.refreshCandidates()
            }
        }
        if KeyboardPrefs.enterClearsCode,
           engine.isReady, engine.peekSnapshot()?.isComposing == true {
            abandonComposition()
            publishCandidates()
            return
        }
        if engine.isReady, engine.snapshot()?.isComposing == true || !unmatchedOverflow.isEmpty {
            commitRawOnQueue()
        } else if flags.addWord {
            performUI { self.saveAddWordIfPossible() }
        } else {
            performUI { self.insertIntoHost("\n") }
        }
    }

    private func handleDeleteForward(flags: InputFlags) {
        if sendCommandModifiedKey(0xffff, flags: flags) { return }
        if flags.picking || flags.addWord || !flags.punct.isEmpty { return }
        let composing = engine.isReady && !(engine.snapshot()?.preedit ?? "").isEmpty
        if composing {
            _ = engine.processKey(0xffff, modifiers: 0)
            consumeCommit()
            return
        }
        performUI { self.textProxy.deleteForward() }
    }

    private func handleDelete(flags: InputFlags) {
        if sendCommandModifiedKey(0xff08, flags: flags) { return }
        if !flags.punct.isEmpty {
            performUI {
                self.punctSymbols = []
                self.refreshCandidates()
            }
            return
        }
        if flags.picking {
            performUI { self.keyboardView.undoRecentHanziPick() }
            return
        }
        if flags.addWord, flags.editingCode {
            clearCompositionOnQueue()
            performUI { self.keyboardView.deleteAddWordBackward() }
            return
        }
        let composing = engine.isReady && !(engine.snapshot()?.preedit ?? "").isEmpty
        if !unmatchedOverflow.isEmpty {
            unmatchedOverflow.removeLast()
            publishCandidates()
            return
        }
        if composing {
            _ = engine.processKey(0xff08, modifiers: 0)
            consumeCommit()
        } else if flags.addWord {
            performUI { self.keyboardView.deleteAddWordBackward() }
        } else {
            performUI {
                self.textProxy.deleteBackward()
                self.noteTailDeleteBackward()
            }
        }
    }

    private func commitRawOnQueue() {
        let overflow = unmatchedOverflow
        unmatchedOverflow = ""
        let composing = engine.isReady && engine.peekSnapshot()?.isComposing == true
        guard composing || !overflow.isEmpty else { return }
        var raw = ""
        if composing, let snap = engine.peekSnapshot() {
            raw = code(for: snap.preedit)
            _ = engine.processKey(0xff0d, modifiers: 0)
            if let text = engine.commitText(), !text.isEmpty {
                performUI { self.insertCommittedText(text + overflow) }
                publishCandidates()
                return
            }
            engine.clearComposition()
        }
        let combined = raw + overflow
        if !combined.isEmpty {
            performUI { self.insertCommittedText(combined) }
        }
        publishCandidates()
    }
}

extension KeyboardViewController: SystemLikeKeyboardCandidateDelegate {
    func keyboardView(_ view: SystemLikeKeyboardView, didSelectCandidate index: Int) {
        if view.isRankPanelVisible { return }
        feedback.tap()
        selectDisplayedCandidate(at: index)
    }

    func keyboardViewDidTapExpandCandidates(_ view: SystemLikeKeyboardView) {
        if view.isRankPanelVisible { return }
        feedback.tap()
        guard engineStarted else { return }
        if keyboardView.isExpandPanelVisible {
            keyboardView.hideExpandPanel()
            return
        }
        guard !displayedCandidates.isEmpty else { return }
        keyboardView.showExpandPanel(
            candidates: displayedCandidates,
            comments: displayedCandidateComments
        )
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didSelectExpandedCandidate index: Int) {
        if view.isRankPanelVisible { return }
        feedback.tap()
        keyboardView.hideExpandPanel()
        selectDisplayedCandidate(at: index)
    }

    func keyboardViewDidTapCode(_ view: SystemLikeKeyboardView) {
        if view.isRankPanelVisible { return }
        feedback.tap()
        // 有候选：点首位编码与点首候选一样上屏；无候选：点编码才上屏编码本身
        if !displayedCandidates.isEmpty {
            selectDisplayedCandidate(at: 0)
        } else {
            commitRawPreedit()
        }
    }

    func keyboardViewDidTapAddWord(_ view: SystemLikeKeyboardView) {
        feedback.tap()
        if view.isRankPanelVisible {
            finishCandidateRank()
        }
        // 有编码仍走原来的造词；没编码但记过汉字时，先滑选再造词
        if !lastPreedit.isEmpty {
            startAddWordFromCurrentContext()
            return
        }
        let chars = RecentHanziStore.characters.map { String($0) }
        guard !chars.isEmpty else { return }
        keyboardView.beginPickingRecentHanzi(chars)
    }

    /// 用当前编码进造词；有首候选则作词条初值
    private func startAddWordFromCurrentContext() {
        let fallback = lastPreedit.lowercased()
        enqueueWork { [weak self] in
            guard let self else { return }
            let snap = self.engine.isReady ? self.engine.snapshot() : nil
            let code = (snap?.preedit ?? fallback).lowercased()
            guard !code.isEmpty else { return }
            let initialWord = snap?.candidates.first?.text
                ?? (self.engine.isReady ? (self.engine.allCandidateTexts().first ?? "") : "")
            self.abandonComposition()
            self.publishCandidates()
            self.performUI {
                self.keyboardView.beginAddWord(code: code, text: initialWord)
            }
        }
    }

    func keyboardViewDidFinishPickingHanzi(_ view: SystemLikeKeyboardView, text: String) {
        feedback.tap()
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else {
            keyboardView.endPickingRecentHanzi()
            refreshCandidates()
            return
        }
        keyboardView.endPickingRecentHanzi(resetTools: false)
        let code = WubiDictEncoder.encode(word: word)
        keyboardView.beginAddWord(code: code, text: word)
    }

    func keyboardViewDidCancelAddWord(_ view: SystemLikeKeyboardView) {
        feedback.tap()
        enqueueWork { [weak self] in
            guard let self else { return }
            self.abandonComposition()
            self.publishCandidates()
            self.performUI { self.keyboardView.endAddWord() }
        }
    }

    func keyboardViewDidSaveAddWord(_ view: SystemLikeKeyboardView) {
        feedback.tap()
        saveAddWordIfPossible()
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didChangeAddWordEditingCode editingCode: Bool) {
        // 切到改编码时清掉中间未上屏码，避免键入同时进 Rime
        if editingCode {
            clearCompositionIfNeeded()
        }
    }

    func keyboardViewDidTapRankCandidates(_ view: SystemLikeKeyboardView) {
        feedback.tap()
        if view.isRankPanelVisible {
            finishCandidateRank()
            return
        }
        beginCandidateRank()
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didReorderCandidateFrom source: Int, to target: Int) {
        applyRankDrop(from: source, to: target)
    }

    func keyboardViewDidFinishRanking(_ view: SystemLikeKeyboardView) {
        feedback.tap()
        finishCandidateRank()
    }

    func keyboardViewDidChangeAddWordContent(_ view: SystemLikeKeyboardView) {
        guard view.isAddWordMode else {
            sameCodeLookup = ""
            view.setSameCodeEntries([], highlight: "", visible: false)
            return
        }
        let code = view.addWordCode
        // 只改词条时编码没变，高亮正在写的那条即可
        if code == sameCodeLookup {
            view.updateSameCodeHighlight(view.addWordText)
            return
        }
        sameCodeLookup = code
        let highlight = view.addWordText
        enqueueWork { [weak self] in
            guard let self else { return }
            let entries = (self.engine.isReady && !code.isEmpty) ? self.engine.lookupTexts(forCode: code) : []
            self.performUI {
                guard self.sameCodeLookup == code else { return }
                self.keyboardView.setSameCodeEntries(entries, highlight: highlight, visible: !code.isEmpty)
            }
        }
    }

    // 两个及以上五笔候选才排序。标点、日期时间和拼音反查的顺序不由权重决定。
    private var canRankCandidates: Bool {
        guard punctSymbols.isEmpty, specialCandidateCount == 0 else { return false }
        guard !keyboardView.isEnglishMode, !keyboardView.isAddWordMode, !keyboardView.isPickingRecentHanzi else { return false }
        guard displayedCandidates.count >= 2, !lastPreedit.isEmpty else { return false }
        if DateTimeCandidates.candidates(for: lastPreedit) != nil { return false }
        let compact = lastPreedit.lowercased().filter { $0.isASCII && ($0.isLetter || $0 == "'") }
        if compact.range(of: #"^z[a-z]*'?$"#, options: .regularExpression) != nil { return false }
        return true
    }

    // 先盖住按键区，再在后台对上词库权重。
    private func beginCandidateRank() {
        guard canRankCandidates else { return }
        rankFinishing = false
        rankDirty = false
        rankTouchedUserDict = false
        rankRows = []
        rankPreedit = lastPreedit
        rankGeneration += 1
        let generation = rankGeneration
        let preedit = lastPreedit
        let comments = displayedCandidateComments
        var items: [(text: String, comment: String)] = []
        items.reserveCapacity(displayedCandidates.count)
        for (index, raw) in displayedCandidates.enumerated() {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let comment = index < comments.count ? comments[index] : ""
            items.append((text, comment))
        }
        keyboardView.showRankPanel(code: preedit)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = items.map { item -> RankEdit in
                let hit = DictLexiconIndex.shared.preferredHit(text: item.text, preedit: preedit)
                // 面板备注跟候选条同一套：已算好的 comment，缺了再退回码表第四列。
                let comment = item.comment.isEmpty ? (hit?.note ?? "") : item.comment
                return RankEdit(
                    text: item.text,
                    comment: comment,
                    weight: hit?.weight ?? 0,
                    hasWeight: hit?.weight != nil,
                    hit: hit
                )
            }
            DispatchQueue.main.async {
                guard let self, generation == self.rankGeneration, self.keyboardView.isRankPanelVisible else { return }
                self.rankRows = loaded
                let adjustable = loaded.filter { $0.hit != nil }.count
                if loaded.isEmpty {
                    self.publishRankRows("没有可以排序的候选。", tone: .warning)
                } else if adjustable == 0 {
                    self.publishRankRows("这些候选不在词库里，不能改权重。", tone: .warning)
                } else {
                    self.publishRankRows("拖动一行调整顺序。幅度 \(KeyboardPrefs.candidateRankStep) 是相对旁边那条候选的权重差。", tone: .neutral)
                }
            }
        }
    }

    // 松手后只改被拖动的那一条，再按新权重放回它实际会排到的位置。
    private func applyRankDrop(from: Int, to: Int) {
        guard rankRows.indices.contains(from), from != to else { return }
        guard let hit = rankRows[from].hit else {
            publishRankRows("「\(rankRows[from].text)」不在词库里，不能改权重。", tone: .warning)
            return
        }
        let step = KeyboardPrefs.candidateRankStep
        let weights = rankRows.map(\.weight)
        guard let newWeight = CandidateRankWeight.placed(weights: weights, from: from, to: to, step: step) else {
            return
        }
        let oldWeight = rankRows[from].weight
        let hadWeight = rankRows[from].hasWeight
        guard newWeight != oldWeight || !hadWeight else {
            publishRankRows("幅度 \(step) 没有拉开「\(rankRows[from].text)」和旁边候选的差距。", tone: .warning)
            return
        }
        let text = rankRows[from].text
        do {
            try DictLexiconIndex.shared.updateWeight(hit, to: newWeight)
        } catch {
            publishRankRows(error.localizedDescription, tone: .error)
            return
        }
        if hit.fileURL.lastPathComponent == "wubi86_jidian_user.dict.yaml" {
            rankTouchedUserDict = true
        }
        rankDirty = true
        var moving = rankRows.remove(at: from)
        moving.weight = newWeight
        moving.hasWeight = true
        moving.edited = true
        let others = rankRows.map(\.weight)
        let index = CandidateRankWeight.index(for: newWeight, among: others)
        rankRows.insert(moving, at: index)
        if index == to {
            let shownOld = hadWeight ? String(oldWeight) : "无"
            publishRankRows("「\(text)」权重 \(shownOld) → \(newWeight)。点完成后重新加载词库。", tone: .neutral)
        } else {
            publishRankRows("幅度 \(step) 大于和旁边候选的差距，「\(text)」现在是第 \(index + 1) 位，权重 \(newWeight)。", tone: .warning)
        }
    }

    private func publishRankRows(_ status: String, tone: CandidateRankPanelView.StatusTone) {
        let showComment = KeyboardPrefs.showCommentInPanel
        let rows = rankRows.map { row in
            CandidateRankDisplay(
                text: row.text,
                comment: showComment ? row.comment : "",
                weightText: row.hasWeight ? String(row.weight) : "—",
                adjustable: row.hit != nil,
                edited: row.edited
            )
        }
        keyboardView.updateRankPanel(rows: rows, status: status, tone: tone)
    }

    // 改过的权重已经写进码表。这里重新编译，再把原来的编码输回去。
    private func finishCandidateRank() {
        guard !rankFinishing else { return }
        rankFinishing = true
        rankGeneration += 1
        let code = rankPreedit
        let shouldReload = rankDirty
        let syncUserDict = rankTouchedUserDict
        rankDirty = false
        rankTouchedUserDict = false
        rankRows = []
        rankPreedit = ""
        keyboardView.hideRankPanel()
        enqueueWork { [weak self] in
            guard let self else { return }
            if shouldReload {
                let ok = self.engine.redeploy()
                _ = UserDictWriter.consumeNeedsDeploy()
                if !ok {
                    UserDictWriter.markNeedsDeploy()
                }
                self.abandonComposition()
                self.restoreComposition(code)
            }
            if syncUserDict {
                UserDictAutoSync.noteLocalEdit()
            }
            self.publishCandidates()
            self.performUI { self.rankFinishing = false }
        }
    }

    // 部署会重建会话，把排序前的编码重新输进去。须在引擎队列上调用。
    private func restoreComposition(_ preedit: String) {
        guard engine.isReady else { return }
        for scalar in preedit.unicodeScalars {
            let value = Int32(scalar.value)
            guard (0x20...0x7E).contains(value) else { continue }
            _ = engine.processKey(value, modifiers: 0)
        }
    }

    private func saveAddWordIfPossible() {
        let code = keyboardView.addWordCode
        let text = keyboardView.addWordText
        guard !code.isEmpty, !text.isEmpty else { return }
        enqueueWork { [weak self] in
            guard let self else { return }
            do {
                try UserDictWriter.addEntry(UserDictEntry(code: code, text: text))
                let ok = self.engine.redeploy()
                _ = UserDictWriter.consumeNeedsDeploy()
                if !ok {
                    UserDictWriter.markNeedsDeploy()
                }
            } catch {
                UserDictWriter.markNeedsDeploy()
            }
            self.abandonComposition()
            self.publishCandidates()
            self.performUI { self.keyboardView.endAddWord() }
        }
    }
}

// 排序列表里的一行。hit 为空表示这字不在码表里，不能改权重。
private struct RankEdit {
    var text: String
    var comment: String
    var weight: Int
    var hasWeight: Bool
    var hit: DictLexiconHit?
    var edited = false
}

// 最近上屏的汉字，供无编码时滑选造词。容量按宽屏够用留余量，栏上再按宽度截取显示。
enum RecentHanziStore {
    static let capacity = 32
    private static let key = "keyboard.recentHanzi"
    private static let lock = NSLock()

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
    }

    static var characters: [Character] {
        lock.lock()
        defer { lock.unlock() }
        let stored = defaults.string(forKey: key) ?? ""
        return Array(stored.filter(WubiDictEncoder.isChineseHanzi).suffix(capacity))
    }

    // 按上屏顺序追加，超出容量时丢掉最旧的
    static func append(text: String) {
        guard !text.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        let stored = defaults.string(forKey: key) ?? ""
        var chars = Array(stored.filter(WubiDictEncoder.isChineseHanzi).suffix(capacity))
        var changed = false
        for ch in text where WubiDictEncoder.isChineseHanzi(ch) {
            chars.append(ch)
            changed = true
        }
        guard changed else { return }
        if chars.count > capacity {
            chars.removeFirst(chars.count - capacity)
        }
        defaults.set(String(chars), forKey: key)
    }
}