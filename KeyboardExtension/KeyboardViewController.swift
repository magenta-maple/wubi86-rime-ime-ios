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
        return view
    }()

    private var heightConstraint: NSLayoutConstraint?
    /// 键盘内容自身高度（底对齐，避免唤起动画中被宿主中间高度拉伸）
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var deleteTimer: Timer?
    private var deleteRepeatCount = 0
    private var engineStarted = false
    /// 最近一次编码（点造词时锁定为词条编码）
    private var lastPreedit = ""
    /// 当前栏上展示的候选（含 date/time 特殊项），与点击序号对齐
    private var displayedCandidates: [String] = []
    /// 展示列表前缀中特殊候选数量（不走 Rime select）
    private var specialCandidateCount = 0
    /// 标点候选。非空时候选栏展示这些符号，不走 Rime。
    private var punctSymbols: [String] = []
    /// 最近一次查过同码词的编码，词条改字时不再重复查
    private var sameCodeLookup = ""
    /// 标点上屏后的回字母已排进下一轮，避免同一次按键排两次
    private var returnToLettersScheduled = false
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
            self?.syncKeyboardHeight()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyImmediateEdgeTouchDelivery()
        // 系统可能在键盘完成转场后重新安装边缘手势，下一帧再处理一次
        DispatchQueue.main.async { [weak self] in
            self?.applyImmediateEdgeTouchDelivery()
        }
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
            if engine.redeploy() {
                refreshCandidates()
                return
            }
            engine.stop()
            engineStarted = false
        }
        guard !engineStarted else { return }
        do {
            let user = RimeResourceDeployer.resolveUserDataURL()
            let hasTable = FileManager.default.fileExists(
                atPath: user.appendingPathComponent("build/wubi86_jidian.table.bin").path
            )
            // 有产物时 full_check 只做增量；无产物才全量编译
            try engine.start(forceFullCheck: needsDeploy || !hasTable)
            engineStarted = true
        } catch {
            engineStarted = false
        }
    }

    private func refreshCandidates() {
        // 标点候选开着时不要被 Rime 刷新盖掉。
        if !punctSymbols.isEmpty { return }
        guard engineStarted, let snap = engine.snapshot() else {
            keyboardView.hideExpandPanel()
            keyboardView.updateCandidates(preedit: "", texts: [])
            lastPreedit = ""
            displayedCandidates = []
            specialCandidateCount = 0
            return
        }
        lastPreedit = snap.preedit ?? ""
        let rimeTexts = engine.allCandidateTexts()
        // date / time 等：插入系统时间格式候选
        if let special = DateTimeCandidates.candidates(for: lastPreedit) {
            specialCandidateCount = special.count
            displayedCandidates = special + rimeTexts
        } else {
            specialCandidateCount = 0
            displayedCandidates = rimeTexts
        }
        keyboardView.updateCandidates(preedit: lastPreedit, texts: displayedCandidates)
        if displayedCandidates.isEmpty {
            keyboardView.hideExpandPanel()
        } else if keyboardView.isExpandPanelVisible {
            keyboardView.showExpandPanel(candidates: displayedCandidates)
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

    // 上屏到宿主，并把其中的汉字记入最近 10 字
    private func insertIntoHost(_ text: String) {
        RecentHanziStore.append(text: text)
        if !RecentHanziStore.characters.isEmpty {
            keyboardView.setRecentHanziAvailable(true)
        }
        textProxy.insertText(text)
        noteTailAppend(text)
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
        case .dismiss:
            dismissKeyboard()
        }
    }

    private func handleCharacter(_ text: String) {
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
            // 标点、符号这一下已经上屏，再回字母；数字留在 123 / 符号页
            if onNumOrSym, !isDigit {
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
            if onNumOrSym, !isDigit {
                scheduleReturnToLetters()
            }
            return
        }
        // 未组字时标点走与 Mac 相同的方案；组字中仍交给 Rime，避免打断选词。
        // 多项标点先留在当前页，等选完再回字母。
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
            if onNumOrSym, !isDigit {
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
            consumeCommit()
            if onNumOrSym, !isDigit {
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
        if onNumOrSym, !isDigit {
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
        keyboardView.hideExpandPanel()
        keyboardView.updateCandidates(preedit: "", texts: symbols)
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

    // 标点、符号上屏后回到字母；数字不走这里
    private func scheduleReturnToLetters() {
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
        case .dismiss:
            dismissKeyboard()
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
        if !punctSymbols.isEmpty {
            punctSymbols = []
            refreshCandidates()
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
        feedback.tap()
        guard engineStarted else { return }
        selectDisplayedCandidate(at: index)
    }

    func keyboardViewDidTapExpandCandidates(_ view: SystemLikeKeyboardView) {
        feedback.tap()
        guard engineStarted else { return }
        if keyboardView.isExpandPanelVisible {
            keyboardView.hideExpandPanel()
            return
        }
        guard !displayedCandidates.isEmpty else { return }
        keyboardView.showExpandPanel(candidates: displayedCandidates)
    }

    func keyboardView(_ view: SystemLikeKeyboardView, didSelectExpandedCandidate index: Int) {
        feedback.tap()
        guard engineStarted else { return }
        keyboardView.hideExpandPanel()
        selectDisplayedCandidate(at: index)
    }

    func keyboardViewDidTapCode(_ view: SystemLikeKeyboardView) {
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

// 最近上屏的汉字，最多 10 个，供无编码时滑选造词
enum RecentHanziStore {
    static let capacity = 10
    private static let key = "keyboard.recentHanzi"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
    }

    static var characters: [Character] {
        let stored = defaults.string(forKey: key) ?? ""
        return Array(stored.filter(WubiDictEncoder.isChineseHanzi).suffix(capacity))
    }

    // 按上屏顺序追加，只留最后 10 个汉字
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