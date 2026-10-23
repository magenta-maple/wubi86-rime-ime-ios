import UIKit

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
    private var engineStarted = false
    /// 冷启动时引擎在后台初始化，避免卡住键盘弹出动画
    private var engineStarting = false
    /// 引擎未就绪时暂存会进 Rime 的按键，就绪后按序补打
    private var pendingKeysWhileStarting: [KeyAction] = []
    private var isFlushingPendingKeys = false
    /// 最近一次编码（点造词时锁定为词条编码）
    private var lastPreedit = ""
    /// 当前栏上展示的候选（含 date/time 特殊项），与点击序号对齐
    private var displayedCandidates: [String] = []
    private var displayedCandidateComments: [String] = []
    /// 展示列表前缀中特殊候选数量（不走 Rime select）
    private var specialCandidateCount = 0
    /// 标点候选。非空时候选栏展示这些符号，不走 Rime。
    private var punctSymbols: [String] = []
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

    // 键盘左右边缘是按键区域，优先交给键盘处理，避免系统边缘手势延迟回删等按键
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        [.left, .right]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        setupKeyboard()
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
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        keyboardView.updateReturnKey(textProxy.returnKeyTitle)
        keyboardView.applyTraitCollection(traitCollection)
        // 连接建立后再读；系统已提供底部切换入口时不在键面画地球键
        syncNeedsInputModeSwitchKey()
        startEngineIfNeeded()
        // 完全访问关闭时扩展没有网络，自动同步留到 App 前台或下次打开键盘。
        UserDictAutoSync.canReachNetwork = { [weak self] in
            self?.hasFullAccess == true
        }
        UserDictAutoSync.activate()
        keyboardView.setRecentHanziAvailable(!RecentHanziStore.characters.isEmpty)
        refreshCandidates()
        // 切换输入法后系统会重布高度，下一帧再校准固定高度
        DispatchQueue.main.async { [weak self] in
            self?.syncNeedsInputModeSwitchKey()
            self?.syncKeyboardHeight()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 收起键盘时把已经改过的权重部署进去。
        if keyboardView.isRankPanelVisible {
            finishCandidateRank()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncNeedsInputModeSwitchKey()
        applyImmediateEdgeTouchDelivery()
        // 系统可能在键盘完成转场后重新安装边缘手势，下一帧再处理一次
        DispatchQueue.main.async { [weak self] in
            self?.applyImmediateEdgeTouchDelivery()
            self?.syncNeedsInputModeSwitchKey()
        }
    }

    /// 按系统 needsInputModeSwitchKey 决定键面是否显示地球键
    private func syncNeedsInputModeSwitchKey() {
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
        keyboardView.updateReturnKey(textProxy.returnKeyTitle)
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
        if engineStarted, engine.snapshot()?.isComposing == true { return }
        startEngineIfNeeded()
    }

    private func startEngineIfNeeded() {
        // App 部署 / 用户词变更：优先就地 redeploy（不删 build）；失败再整引擎重启
        let needsDeploy = UserDictWriter.consumeNeedsDeploy()
        if needsDeploy, engineStarted {
            // redeploy 期间仍走主线程，避免与正在输入的 session 并发
            if engine.redeploy() {
                refreshCandidates()
                return
            }
            engine.stop()
            engineStarted = false
        }
        guard !engineStarted, !engineStarting else { return }

        let user = RimeResourceDeployer.resolveUserDataURL()
        let hasTable = FileManager.default.fileExists(
            atPath: user.appendingPathComponent("build/wubi86_jidian.table.bin").path
        )
        // 有产物时 full_check 只做增量；无产物才全量编译
        let forceFullCheck = needsDeploy || !hasTable
        engineStarting = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                try self.engine.start(forceFullCheck: forceFullCheck)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.engineStarted = true
                    self.engineStarting = false
                    self.refreshCandidates()
                    self.flushPendingKeysAfterEngineStart()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.engineStarted = false
                    self.engineStarting = false
                    self.pendingKeysWhileStarting.removeAll()
                }
            }
        }
    }

    /// 冷启动未完成时，中文五笔相关按键先入队，避免字母直出到宿主
    private func shouldBufferKeyWhileEngineStarting(_ key: KeyAction) -> Bool {
        guard engineStarting, !engineStarted else { return false }
        if keyboardView.isEnglishMode { return false }
        // 造词改编码不进 Rime
        if keyboardView.isAddWordMode, keyboardView.isEditingAddWordCode { return false }
        if !pendingKeysWhileStarting.isEmpty {
            switch key {
            case .character, .space, .delete, .returnKey: return true
            default: return false
            }
        }
        guard case .character(let text) = key,
              let scalar = text.unicodeScalars.first else { return false }
        let value = scalar.value
        return (65...90).contains(value) || (97...122).contains(value)
    }

    private func flushPendingKeysAfterEngineStart() {
        guard !pendingKeysWhileStarting.isEmpty else { return }
        let keys = pendingKeysWhileStarting
        pendingKeysWhileStarting.removeAll()
        isFlushingPendingKeys = true
        defer { isFlushingPendingKeys = false }
        for key in keys {
            handle(key: key)
        }
    }

    private func refreshCandidates() {
        // 标点候选开着时不要被 Rime 刷新盖掉。
        if !punctSymbols.isEmpty { return }
        guard engineStarted, let snap = engine.snapshot() else {
            keyboardView.hideExpandPanel()
            keyboardView.updateCandidates(preedit: "", texts: [], comments: [])
            lastPreedit = ""
            displayedCandidates = []
            displayedCandidateComments = []
            specialCandidateCount = 0
            return
        }
        lastPreedit = snap.preedit ?? ""
        let rimeCandidates = engine.allCandidates()
        let rimeTexts = rimeCandidates.map(\.text)
        let rimeComments = rimeCandidates.map(\.comment)
        // date / time 等：插入系统时间格式候选
        if let special = DateTimeCandidates.candidates(for: lastPreedit) {
            specialCandidateCount = special.count
            displayedCandidates = special + rimeTexts
            displayedCandidateComments = Array(repeating: "", count: special.count) + rimeComments
        } else {
            specialCandidateCount = 0
            displayedCandidates = rimeTexts
            displayedCandidateComments = candidateComments(rime: rimeComments, texts: rimeTexts, preedit: lastPreedit)
        }
        keyboardView.updateCandidates(preedit: lastPreedit, texts: displayedCandidates, comments: displayedCandidateComments)
        if displayedCandidates.isEmpty {
            keyboardView.hideExpandPanel()
        } else if keyboardView.isExpandPanelVisible {
            keyboardView.showExpandPanel(
                candidates: displayedCandidates,
                comments: displayedCandidateComments
            )
        }
        keyboardView.setCandidateRankAvailable(canRankCandidates)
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

    /// 上屏编码（与 express_editor Return / commit_raw_input 一致）
    private func commitRawPreedit() {
        guard engineStarted, let snap = engine.snapshot(), snap.isComposing else { return }
        let preedit = snap.preedit ?? ""
        _ = engine.processKey(0xff0d, modifiers: 0)
        if let text = engine.commitText(), !text.isEmpty {
            insertCommittedText(text)
            refreshCandidates()
        } else if !preedit.isEmpty {
            engine.clearComposition()
            insertCommittedText(preedit)
            refreshCandidates()
        } else {
            refreshCandidates()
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

    // 上屏到宿主，并把其中的汉字记入最近字（供无编码滑选造词）
    private func insertIntoHost(_ text: String) {
        RecentHanziStore.append(text: text)
        if !RecentHanziStore.characters.isEmpty {
            keyboardView.setRecentHanziAvailable(true)
        }
        textProxy.insertText(text)
        noteTailAppend(text)
    }

    // 空码清空：四码打完仍没有候选时清空编码
    private func applyEmptyCodeClear() {
        guard KeyboardPrefs.clearEmptyCode else { return }
        guard engineStarted, let snap = engine.peekSnapshot(), snap.isComposing else { return }
        let preedit = snap.preedit ?? ""
        guard Self.isFullFourCode(code(for: preedit)), snap.candidates.isEmpty else { return }
        guard DateTimeCandidates.candidates(for: preedit) == nil else { return }
        engine.clearComposition()
    }

    // 当前实际输入的编码
    private func code(for preedit: String) -> String {
        let typed = engine.rawInput()
        return typed.isEmpty ? preedit : typed
    }

    // 恰好四码字母且不以 z 开头（z 是反查前缀）
    private static func isFullFourCode(_ code: String) -> Bool {
        guard code.count == 4, code.first?.lowercased() != "z" else { return false }
        return code.allSatisfy { $0.isASCII && $0.isLetter }
    }

    /// 上屏：造词模式写入词条缓冲区，否则写入宿主
    private func consumeCommit() {
        if let text = engine.commitText(), !text.isEmpty {
            insertCommittedText(text)
        }
        refreshCandidates()
        reloadUserDictIfIdle()
    }

    /// 选中展示列表中的候选（含特殊 date/time）
    private func selectDisplayedCandidate(at index: Int) {
        if !punctSymbols.isEmpty {
            guard punctSymbols.indices.contains(index) else { return }
            commitPunctuation(punctSymbols[index])
            return
        }
        guard index >= 0, index < displayedCandidates.count else { return }
        if index < specialCandidateCount {
            let text = displayedCandidates[index]
            engine.clearComposition()
            insertCommittedText(text)
            refreshCandidates()
            return
        }
        let rimeIndex = index - specialCandidateCount
        _ = engine.selectCandidateAbsolute(index: rimeIndex)
        consumeCommit()
    }
}

extension KeyboardViewController: SystemLikeKeyboardViewDelegate {
    func keyboardViewDidTouchKey(_ view: SystemLikeKeyboardView) {
        // 触点落下即反馈，不等待 Rime 和候选词处理
        feedback.tap()
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didTap key: KeyAction) {
        handle(key: key)
    }

    func keyboardViewDidBeginDeleteRepeat(_ view: SystemLikeKeyboardView) {
        // 按下时已删过；此处只启动连删节奏（先进一拍再定时）
        feedback.lightTap()
        handleDelete()
        deleteRepeatCount = 0
        deleteTimer?.invalidate()
        let timer = Timer(timeInterval: 0.085, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.deleteRepeatCount += 1
            self.handleDelete()
            self.feedback.lightTap()
        }
        RunLoop.main.add(timer, forMode: .common)
        deleteTimer = timer
    }

    func keyboardViewDidEndDeleteRepeat(_ view: SystemLikeKeyboardView) {
        deleteTimer?.invalidate()
        deleteTimer = nil
        deleteRepeatCount = 0
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didChangeContentHeight height: CGFloat) {
        guard heightConstraint?.constant != height || keyboardHeightConstraint?.constant != height else { return }
        heightConstraint?.constant = height
        keyboardHeightConstraint?.constant = height
        // 只加高键盘自身，按键仍是原来的高度，列表出现在键区上方
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            self.view.layoutIfNeeded()
            self.view.superview?.layoutIfNeeded()
        }
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didMoveCursorBy offset: Int) {
        if keyboardView.isPickingRecentHanzi { return }
        // 有未上屏编码时先清空，再移光标
        if engineStarted, let snap = engine.snapshot(), snap.isComposing {
            engine.clearComposition()
            refreshCandidates()
        }
        textProxy.adjustTextPosition(by: offset)
        caretTail = ""
        feedback.cursorStep()
    }

    private func handle(key: KeyAction) {
        // 排序盖住按键区时不改当前编码。
        if keyboardView.isRankPanelVisible { return }
        // 引擎后台启动中：五笔字母等先排队，键面照常弹出
        if !isFlushingPendingKeys, shouldBufferKeyWhileEngineStarting(key) {
            pendingKeysWhileStarting.append(key)
            return
        }
        if keyboardView.isPickingRecentHanzi {
            handleKeyWhilePickingHanzi(key)
            return
        }
        switch key {
        case .character(let text):
            handleCharacter(text)
        case .space:
            handleSpace()
        case .returnKey:
            handleReturn()
        case .delete:
            handleDelete()
        case .shift:
            keyboardView.toggleShift()
        case .switchToLetters:
            keyboardView.setPage(.letters)
        case .switchToNumbers:
            keyboardView.setPage(.numbers)
        case .switchToSymbols:
            keyboardView.setPage(.symbols)
        case .toggleLanguage:
            if keyboardView.isPickingRecentHanzi {
                keyboardView.endPickingRecentHanzi()
            }
            if keyboardView.isAddWordMode {
                keyboardView.endAddWord()
            }
            if engineStarted, let snap = engine.snapshot(), snap.isComposing {
                engine.clearComposition()
            }
            keyboardView.toggleLanguage()
            refreshCandidates()
        case .nextInputMode:
            // 触摸全程已走 handleInputModeList，这里不会被点到
            break
        case .dismiss:
            dismissKeyboard()
        case .tab:
            if sendCommandModifiedKey(0xff09) { break }
            textProxy.insertText("\t")
        case .command:
            keyboardView.toggleCommand()
        case .dictation, .noop:
            // 听写无公开 API；空键仅占位对齐系统布局
            break
        }
    }

    // Command 闩住时把这一记交给 Rime，不上屏原字符。返回是否已作为修饰键处理
    private func sendCommandModifiedKey(_ code: Int32) -> Bool {
        guard keyboardView.isCommandLatched else { return false }
        // librime 里 macOS Command 对应 Super
        var mask: Int32 = 1 << 26
        if keyboardView.isUppercaseChordActive {
            mask |= 1
        }
        keyboardView.clearCommandLatch()
        guard engineStarted else { return true }
        _ = engine.processKey(code, modifiers: mask)
        consumeCommit()
        return true
    }

    private func handleCharacter(_ text: String) {
        if keyboardView.isCommandLatched {
            guard let scalar = text.unicodeScalars.first else {
                keyboardView.clearCommandLatch()
                return
            }
            var code = Int32(scalar.value)
            if (65...90).contains(code) { code += 32 }
            if scalar.isASCII, code >= 32, code < 127 {
                _ = sendCommandModifiedKey(code)
            } else {
                keyboardView.clearCommandLatch()
            }
            return
        }
        if !punctSymbols.isEmpty {
            handleCharacterWhileChoosingPunctuation(text)
            return
        }
        let onNumOrSym = keyboardView.page == .numbers || keyboardView.page == .symbols
        let isDigit = text.count == 1 && text.unicodeScalars.first.map { CharacterSet.decimalDigits.contains($0) } == true
        // 造词改编码：字母直接写入编码（最多 4 位），不进 Rime
        if keyboardView.isAddWordMode, keyboardView.isEditingAddWordCode {
            clearCompositionIfNeeded()
            keyboardView.appendAddWordCode(text)
            return
        }
        // 英文模式：直出，不走 Rime
        if keyboardView.isEnglishMode {
            if keyboardView.isAddWordMode {
                keyboardView.appendAddWordText(text)
            } else {
                insertIntoHost(text)
            }
            // 开关打开时，数字、标点和符号上屏后回字母。
            if onNumOrSym {
                scheduleReturnToLetters()
            }
            return
        }
        // 123 / 符号页的数字：必须直出。
        // Rime 有菜单时 1–9 会选候选；无菜单时五笔也不收数字码，等于被吞掉。
        if onNumOrSym, isDigit {
            if engineStarted, let snap = engine.snapshot(), snap.isComposing {
                engine.clearComposition()
                refreshCandidates()
            }
            insertCommittedText(text)
            scheduleReturnToLetters()
            return
        }
        // 中文 + Shift/Caps：大写字母直接上屏（Rime good_old_caps / 物理键 Shift+字母常见行为）
        // 软键盘不产生 XK_Shift，由 IME 层模拟「大写直出」
        if keyboardView.isUppercaseChordActive,
           let scalar = text.unicodeScalars.first,
           (65...90).contains(Int(scalar.value)) || (97...122).contains(Int(scalar.value)) {
            let upper = text.uppercased()
            if engineStarted, let snap = engine.snapshot(), snap.isComposing {
                engine.clearComposition()
                refreshCandidates()
            }
            if keyboardView.isAddWordMode {
                keyboardView.appendAddWordText(upper)
            } else {
                insertIntoHost(upper)
            }
            if onNumOrSym {
                scheduleReturnToLetters()
            }
            return
        }
        // 未组字时标点按设置上屏，默认直接写入第一项；组字中仍交给 Rime，避免打断选词。
        // 设为候选列表的多项标点先留在当前页，等选完再回字母。
        if shouldApplyPunctuation(text) {
            applyPunctuation(text)
            return
        }
        // 中文：字母交给 Rime；数字页上未列入标点表的符号仍直接送入
        guard engineStarted else {
            if keyboardView.isAddWordMode {
                keyboardView.appendAddWordText(text)
            } else {
                insertIntoHost(text)
            }
            if onNumOrSym {
                scheduleReturnToLetters()
            }
            return
        }
        guard let scalar = text.unicodeScalars.first else { return }
        var code = Int32(scalar.value)
        // 未按 Shift 时大写键面仍按小写五笔码送入
        if (65...90).contains(code) {
            code += 32
        }
        if scalar.isASCII, code >= 32, code < 127 {
            _ = engine.processKey(code, modifiers: 0)
            applyEmptyCodeClear()
            consumeCommit()
            if onNumOrSym {
                scheduleReturnToLetters()
            }
            return
        }
        // 非 ASCII（如 € £ ¥）直接上屏
        if keyboardView.isAddWordMode {
            keyboardView.appendAddWordText(text)
        } else {
            insertIntoHost(text)
        }
        if onNumOrSym {
            scheduleReturnToLetters()
        }
    }

    // 标点候选开着时：数字选对应项，再按标点则换成这一颗，其它键先关掉再按原逻辑处理。
    private func handleCharacterWhileChoosingPunctuation(_ text: String) {
        if text.count == 1, let n = Int(text), (1...9).contains(n), punctSymbols.indices.contains(n - 1) {
            commitPunctuation(punctSymbols[n - 1])
            return
        }
        if shouldApplyPunctuation(text) {
            applyPunctuation(text)
            return
        }
        punctSymbols = []
        handleCharacter(text)
    }

    private func shouldApplyPunctuation(_ text: String) -> Bool {
        guard !keyboardView.isEnglishMode, PunctuationPrefs.item(for: text) != nil else { return false }
        if keyboardView.isAddWordMode, keyboardView.isEditingAddWordCode { return false }
        if engineStarted, engine.snapshot()?.isComposing == true { return false }
        return true
    }

    private func applyPunctuation(_ key: String) {
        let symbols = PunctuationPrefs.symbols(for: key)
        let mode = PunctuationPrefs.mode(for: key)
        // 数字后的半角标点直接上屏，不走候选列表。
        if let decision = halfWidthPunctuationDecision(primary: symbols.first ?? key) {
            commitPunctuation(
                decision.text,
                replacingPrevious: decision.replacePrevious,
                stayOnNumberPage: staysOnNumberPage(key: key, replacingPrevious: decision.replacePrevious)
            )
            return
        }
        // 造词面板占着候选栏，多项也直接写入第一项。
        if mode == .direct || keyboardView.isAddWordMode {
            commitPunctuation(symbols.first ?? key)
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
    private func halfWidthPunctuationDecision(primary: String) -> PunctuationCommit? {
        let rules: [(chinese: String, ascii: String)] = [
            ("。", "."),
            ("，", ","),
            ("：", ":")
        ]
        guard let rule = rules.first(where: { $0.chinese == primary }) else { return nil }
        guard let prefix = contextBeforeCaret(limit: 2), let last = prefix.last else { return nil }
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

    /// 有未上屏编码时清空，避免与造词改码冲突
    private func clearCompositionIfNeeded() {
        guard engineStarted, let snap = engine.snapshot(), snap.isComposing else { return }
        engine.clearComposition()
        refreshCandidates()
    }

    private func handleSpace() {
        if sendCommandModifiedKey(0x20) { return }
        if !punctSymbols.isEmpty {
            commitPunctuation(punctSymbols[0])
            return
        }
        // 改编码时忽略空格
        if keyboardView.isAddWordMode, keyboardView.isEditingAddWordCode {
            return
        }
        if keyboardView.isEnglishMode {
            if keyboardView.isAddWordMode {
                keyboardView.appendAddWordText(" ")
            } else {
                insertIntoHost(" ")
            }
            return
        }
        if engineStarted, let snap = engine.snapshot(), snap.isComposing {
            // 有 date/time 等特殊候选时，空格选第一项
            if specialCandidateCount > 0, !displayedCandidates.isEmpty {
                selectDisplayedCandidate(at: 0)
                return
            }
            _ = engine.processKey(0x20, modifiers: 0)
            consumeCommit()
        } else if keyboardView.isAddWordMode {
            keyboardView.appendAddWordText(" ")
        } else {
            insertIntoHost(" ")
        }
    }

    private func handleReturn() {
        if sendCommandModifiedKey(0xff0d) { return }
        if !punctSymbols.isEmpty {
            punctSymbols = []
            refreshCandidates()
        }
        // 回车清码：编码中按回车只清掉编码，不上屏字母
        if KeyboardPrefs.enterClearsCode,
           engineStarted, engine.peekSnapshot()?.isComposing == true {
            engine.clearComposition()
            refreshCandidates()
            return
        }
        if engineStarted, let snap = engine.snapshot(), snap.isComposing {
            commitRawPreedit()
        } else if keyboardView.isAddWordMode {
            // 回车保存造词
            saveAddWordIfPossible()
        } else {
            insertIntoHost("\n")
        }
    }

    private func handleDelete() {
        if sendCommandModifiedKey(0xff08) { return }
        if !punctSymbols.isEmpty {
            punctSymbols = []
            refreshCandidates()
            return
        }
        if keyboardView.isPickingRecentHanzi {
            keyboardView.undoRecentHanziPick()
            return
        }
        // 改编码时 ⌫ 删编码字符
        if keyboardView.isAddWordMode, keyboardView.isEditingAddWordCode {
            clearCompositionIfNeeded()
            keyboardView.deleteAddWordBackward()
            return
        }
        // 使用候选刷新时缓存的编码状态，避免每次回删先同步查询 Rime context
        if engineStarted, !lastPreedit.isEmpty {
            _ = engine.processKey(0xff08, modifiers: 0)
            consumeCommit()
        } else if keyboardView.isAddWordMode {
            keyboardView.deleteAddWordBackward()
        } else {
            textProxy.deleteBackward()
            noteTailDeleteBackward()
        }
    }
}

extension KeyboardViewController: SystemLikeKeyboardCandidateDelegate {
    func keyboardView(_ view: SystemLikeKeyboardView, didSelectCandidate index: Int) {
        if view.isRankPanelVisible { return }
        feedback.tap()
        guard engineStarted else { return }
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
        guard engineStarted else { return }
        keyboardView.hideExpandPanel()
        selectDisplayedCandidate(at: index)
    }

    func keyboardViewDidTapCode(_ view: SystemLikeKeyboardView) {
        if view.isRankPanelVisible { return }
        feedback.tap()
        // 有候选：点首位编码与点首候选一样上屏；无候选：点编码才上屏编码本身
        if !displayedCandidates.isEmpty {
            guard engineStarted else { return }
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
        let code = lastPreedit.lowercased()
        guard !code.isEmpty else { return }
        var initialWord = ""
        if engineStarted, let snap = engine.snapshot(), let first = snap.candidates.first {
            initialWord = first.text
        } else if engineStarted {
            initialWord = engine.allCandidateTexts().first ?? ""
        }
        engine.clearComposition()
        refreshCandidates()
        keyboardView.beginAddWord(code: code, text: initialWord)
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
        engine.clearComposition()
        keyboardView.endAddWord()
        refreshCandidates()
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
        let entries = (engineStarted && !code.isEmpty) ? engine.lookupTexts(forCode: code) : []
        view.setSameCodeEntries(entries, highlight: view.addWordText, visible: !code.isEmpty)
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
        if shouldReload {
            let ok = engine.redeploy()
            _ = UserDictWriter.consumeNeedsDeploy()
            if !ok {
                UserDictWriter.markNeedsDeploy()
            }
            engine.clearComposition()
            restoreComposition(code)
        }
        if syncUserDict {
            UserDictAutoSync.noteLocalEdit()
        }
        refreshCandidates()
        rankFinishing = false
    }

    // 部署会重建会话，把排序前的编码重新输进去。
    private func restoreComposition(_ preedit: String) {
        guard engineStarted else { return }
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
        do {
            try UserDictWriter.addEntry(UserDictEntry(code: code, text: text))
            // 写库后立刻部署并重建会话，新词马上参与候选
            let ok = engine.redeploy()
            _ = UserDictWriter.consumeNeedsDeploy()
            engine.clearComposition()
            keyboardView.endAddWord()
            refreshCandidates()
            if !ok {
                // 部署失败时下次出现再试
                UserDictWriter.markNeedsDeploy()
            }
        } catch {
            UserDictWriter.markNeedsDeploy()
            engine.clearComposition()
            keyboardView.endAddWord()
            refreshCandidates()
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

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
    }

    static var characters: [Character] {
        let stored = defaults.string(forKey: key) ?? ""
        return Array(stored.filter(WubiDictEncoder.isChineseHanzi).suffix(capacity))
    }

    // 按上屏顺序追加，超出容量时丢掉最旧的
    static func append(text: String) {
        guard !text.isEmpty else { return }
        var chars = characters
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