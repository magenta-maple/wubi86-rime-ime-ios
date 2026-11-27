import UIKit

protocol SystemLikeKeyboardViewDelegate: AnyObject {
    /// 触摸刚落入键区时立即反馈，必须早于键值和词条处理
    func keyboardViewDidTouchKey(_ view: SystemLikeKeyboardView, action: KeyAction)
    func keyboardView(_ view: SystemLikeKeyboardView, didTap key: KeyAction)
    func keyboardViewDidBeginDeleteRepeat(_ view: SystemLikeKeyboardView)
    func keyboardViewDidEndDeleteRepeat(_ view: SystemLikeKeyboardView)
    /// 空格长按滑移：按字符偏移移动光标
    func keyboardView(_ view: SystemLikeKeyboardView, didMoveCursorBy offset: Int)
    /// 同码列表面板改变高度，键盘整体加高，按键区保持原高
    func keyboardView(_ view: SystemLikeKeyboardView, didChangeContentHeight height: CGFloat, animated: Bool)
}

protocol SystemLikeKeyboardCandidateDelegate: AnyObject {
    func keyboardView(_ view: SystemLikeKeyboardView, didSelectCandidate index: Int)
    func keyboardViewDidTapExpandCandidates(_ view: SystemLikeKeyboardView)
    func keyboardView(_ view: SystemLikeKeyboardView, didSelectExpandedCandidate index: Int)
    func keyboardViewDidTapCode(_ view: SystemLikeKeyboardView)
    func keyboardViewDidTapAddWord(_ view: SystemLikeKeyboardView)
    func keyboardViewDidTapRankCandidates(_ view: SystemLikeKeyboardView)
    func keyboardView(_ view: SystemLikeKeyboardView, didReorderCandidateFrom source: Int, to target: Int)
    func keyboardViewDidFinishRanking(_ view: SystemLikeKeyboardView)
    func keyboardViewDidCancelAddWord(_ view: SystemLikeKeyboardView)
    func keyboardViewDidSaveAddWord(_ view: SystemLikeKeyboardView)
    func keyboardView(_ view: SystemLikeKeyboardView, didChangeAddWordEditingCode editingCode: Bool)
    func keyboardViewDidFinishPickingHanzi(_ view: SystemLikeKeyboardView, text: String)
    // 造词的编码或词条变了，用来刷新同码词
    func keyboardViewDidChangeAddWordContent(_ view: SystemLikeKeyboardView)
}

/// 仿系统三页键盘（字母 / 数字 / 符号）
final class SystemLikeKeyboardView: UIView, UIInputViewAudioFeedback {
    // 手机：候选栏 52 + 四行键区
    static let phoneHeight: CGFloat = 264
    static let candidateBarHeight: CGFloat = 52
    // 宽度低于短边该比例时视为浮动/窄分屏，沿用手机键位
    static let padExpandedWidthRatio: CGFloat = 0.55
    // 特殊键宽度上限，防止底栏地球键等被拉得过大
    static let padMaxSpecialMultiple: CGFloat = 2.8

    // Magic Keyboard 2（kylebing.cn/tools/keyboard）：数字行 13 方键 + 1.6 删除
    static let magicColumns: CGFloat = 13 + 1.6
    static let magicTabUnits: CGFloat = 1.6
    static let magicDeleteUnits: CGFloat = 1.6
    static let magicCapsUnits: CGFloat = 1.88
    static let magicShiftUnits: CGFloat = 2.465
    static let magicCommandUnits: CGFloat = 1.30
    static let magicSpaceUnits: CGFloat = 5.67
    static let magicModifierUnits: CGFloat = 1
    // 手机：以第一排 10 键为基准，第二/三排按 Magic Keyboard Caps、Shift 相对 Tab 的错位
    static var phoneSecondRowStaggerUnits: CGFloat { magicCapsUnits - magicTabUnits }
    static var phoneThirdRowStaggerUnits: CGFloat { magicShiftUnits - magicTabUnits }

    static func phoneStaggerUnits(rowIndex: Int) -> CGFloat {
        switch rowIndex {
        case 1: return phoneSecondRowStaggerUnits
        case 2: return phoneThirdRowStaggerUnits
        default: return 0
        }
    }
    // 数字键面高约为字母的 44/58
    static let magicNumberFaceRatio: CGFloat = 44.0 / 58.0
    // 13 寸 / 12.9 寸短边约 1024–1032pt；11 寸四排、13 寸五排
    static let pad13MinimumShortSide: CGFloat = 1000

    /// iPad 展开键区：与 Magic Keyboard 同一套方键网格
    struct PadMagicLayoutMetrics {
        let gap: CGFloat
        let unit: CGFloat
        let contentWidth: CGFloat
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        let numberRowHeight: CGFloat
        var letterRowHeight: CGFloat { unit }
        var faceInsets: UIEdgeInsets {
            let half = gap / 2
            return UIEdgeInsets(top: half, left: half, bottom: half, right: half)
        }
        var squareWidthRatio: CGFloat { unit / contentWidth }
        func keyAreaHeight(showingNumberRow: Bool) -> CGFloat {
            verticalPadding * 2
                + (showingNumberRow ? numberRowHeight : 0)
                + letterRowHeight * 4
        }
    }

    // 尚未量到键盘宽度时，用屏幕宽度估算
    static var preferredHeight: CGFloat {
        preferredHeight(keyboardWidth: UIScreen.main.bounds.width)
    }

    // 是否使用 iPad 展开键位（浮动键盘仍用手机布局）
    static func usesPadKeyLayout(keyboardWidth: CGFloat) -> Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        let shortSide = min(UIScreen.main.bounds.width, UIScreen.main.bounds.height)
        return keyboardWidth >= shortSide * padExpandedWidthRatio
    }

    // 13 寸展开键盘多一行矮数字键
    static func usesPad13KeyLayout(keyboardWidth: CGFloat) -> Bool {
        guard usesPadKeyLayout(keyboardWidth: keyboardWidth) else { return false }
        let shortSide = min(UIScreen.main.bounds.width, UIScreen.main.bounds.height)
        return shortSide >= pad13MinimumShortSide
    }

    static func padMagicLayoutMetrics(keyboardWidth: CGFloat) -> PadMagicLayoutMetrics {
        let gap = max(6, min(10, (keyboardWidth / 140).rounded()))
        let horizontalPadding = gap / 2
        let verticalPadding = gap / 2
        let contentWidth = max(keyboardWidth - horizontalPadding * 2, magicColumns * (gap + 1))
        let unit = contentWidth / magicColumns
        let letterFace = max(unit - gap, 1)
        let numberRowHeight = letterFace * magicNumberFaceRatio + gap
        return PadMagicLayoutMetrics(
            gap: gap,
            unit: max(unit, gap + 1),
            contentWidth: contentWidth,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            numberRowHeight: numberRowHeight
        )
    }

    // iPad 展开：字母行正方形；13 寸顶排数字更矮；窄键盘退回手机高度
    static func preferredHeight(keyboardWidth: CGFloat) -> CGFloat {
        guard usesPadKeyLayout(keyboardWidth: keyboardWidth) else { return phoneHeight }
        let metrics = padMagicLayoutMetrics(keyboardWidth: keyboardWidth)
        let showingNumberRow = usesPad13KeyLayout(keyboardWidth: keyboardWidth)
        return (candidateBarHeight + metrics.keyAreaHeight(showingNumberRow: showingNumberRow)).rounded()
    }

    /// 按键区高度随键盘宽度变化，同码列表多出来的高度加在上面
    var contentHeight: CGFloat {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        // 拨号盘强制四行方键高度，避免 13 寸五排高度把 3×3 撑得过大
        let base: CGFloat = {
            if page == .numpad, Self.usesPadKeyLayout(keyboardWidth: width) {
                let metrics = Self.padMagicLayoutMetrics(keyboardWidth: width)
                return (Self.candidateBarHeight + metrics.keyAreaHeight(showingNumberRow: false)).rounded()
            }
            return Self.preferredHeight(keyboardWidth: width)
        }()
        return base + max(0, sameCodeHeightConstraint?.constant ?? 0)
    }

    // 开启系统按键音
    var enableInputClicksWhenVisible: Bool { true }

    weak var delegate: SystemLikeKeyboardViewDelegate?
    weak var candidateDelegate: SystemLikeKeyboardCandidateDelegate?
    /// 地球键必须挂到 UIInputViewController，才能用系统 handleInputModeList
    weak var inputModeSwitchTarget: UIInputViewController?

    private let candidateBar = CandidateBarView()
    private let sameCodePanel = SameCodeEntriesView()
    private var sameCodeHeightConstraint: NSLayoutConstraint!
    private let rowsStack = UIStackView()
    private let popup = PopupPreviewView()
    private let expandPanel = CandidateExpandPanelView()
    private let rankPanel = CandidateRankPanelView()
    private var theme = KeyboardTheme.current(style: .light)

    private(set) var page: KeyboardPage = .letters
    /// false = 中文五笔；true = 英文直出
    private(set) var isEnglishMode = false
    /// 系统未提供底部切换入口时，在键面显示地球键
    private(set) var needsInputModeSwitchKey = false
    /// 宿主输入框类型：实体错位英文下回删左侧键用 @（邮箱）或 .（其它）
    private(set) var hostKeyboardType: UIKeyboardType = .default
    private var isShifted = false
    private var isCapsLocked = false
    /// Command 已闩住，下一记按键带 Super 修饰
    private(set) var isCommandLatched = false
    /// Q10：alt 一次性闩住
    private(set) var isAltLatched = false
    /// Q10：alt 锁定（数字锁）
    private(set) var isAltLocked = false
    private var lastAltTapAt: CFTimeInterval = 0
    /// 中文下 Shift/Caps：按键应直接上屏大写（贴近 Rime Caps 行为）
    var isUppercaseChordActive: Bool { isShifted || isCapsLocked }
    /// 用于判定双击 shift
    private var lastShiftTapAt: CFTimeInterval = 0
    private var returnTitle = "换行"
    private var returnFillStyle: KeyFillStyle = .standard
    private var keyViews: [KeyCapView] = []
    private var keyGridRows: [[(minX: CGFloat, maxX: CGFloat, key: KeyCapView)]] = []
    private var activeTouches: [ObjectIdentifier: KeyCapView] = [:]
    private var appliedPhysicalStagger = false
    private var appliedPhoneLayout: PhoneKeyboardLayout = .system
    /// 最近一次按下上屏的字符键，上划改次要字符时只替换这一颗
    private var lastCommittedCharacterKey: ObjectIdentifier?
    private var appliedLetterPointSize: CGFloat = 0
    private var appliedFaceRadius: CGFloat = -1
    private var appliedFaceInset: CGFloat = -1
    // 宽度在展开/浮动之间切换时需要整板重建键位
    private var appliedUsesPadLayout = false
    private var appliedUsesPad13Layout = false
    private var appliedPadUnit: CGFloat = 0
    private var rowHeightConstraints: [NSLayoutConstraint] = []
    private var rowsLeadingConstraint: NSLayoutConstraint!
    private var rowsTrailingConstraint: NSLayoutConstraint!
    private var rowsTopConstraint: NSLayoutConstraint!
    private var rowsBottomConstraint: NSLayoutConstraint!

    /// 造词状态由候选栏承载，键盘高度/按键布局不变
    var isAddWordMode: Bool { candidateBar.isAddWordMode }
    var isEditingAddWordCode: Bool { candidateBar.isEditingAddWordCode }
    var addWordCode: String { candidateBar.addWordCode }
    var addWordText: String { candidateBar.addWordText }
    var isPickingRecentHanzi: Bool { candidateBar.isPickingRecentHanzi }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
        reloadKeys()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 键区强制由根视图接收，避免透明子视图/键帽层级产生命中差异
    /// 地球键例外：必须交给原生 UIControl，系统才认 handleInputModeList
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.point(inside: point, with: event) else { return nil }
        if !expandPanel.isHidden || !rankPanel.isHidden {
            return super.hitTest(point, with: event)
        }

        let barPoint = convert(point, to: candidateBar)
        if candidateBar.bounds.contains(barPoint) {
            return candidateBar.hitTest(barPoint, with: event) ?? candidateBar
        }

        let stackPoint = convert(point, to: rowsStack)
        if rowsStack.bounds.contains(stackPoint) {
            if let key = keyForTouch(at: point), case .nextInputMode = key.spec.action {
                let keyPoint = convert(point, to: key)
                return key.hitTest(keyPoint, with: event) ?? key
            }
            return self
        }
        return super.hitTest(point, with: event)
    }

    private func keyForTouch(at point: CGPoint) -> KeyCapView? {
        guard rowsStack.bounds.width > 0, rowsStack.bounds.height > 0,
              !keyGridRows.isEmpty else {
            return nil
        }
        let stackPoint = convert(point, to: rowsStack)
        guard rowsStack.bounds.contains(stackPoint) else { return nil }
        // 13 寸顶排更矮，按每行实际 frame 命中；等高时结果与均分一致
        let rowIndex = rowIndexForTouch(stackPoint.y)
        let x = stackPoint.x / rowsStack.bounds.width
        return keyGridRows[rowIndex]
            .first(where: { x >= $0.minX && x < $0.maxX })?
            .key
    }

    // 行高不均时用已布局的 frame；尚未布局则按行数均分
    private func rowIndexForTouch(_ y: CGFloat) -> Int {
        let rows = rowsStack.arrangedSubviews
        if rows.count == keyGridRows.count, rows.allSatisfy({ $0.frame.height > 1 }) {
            for (index, row) in rows.enumerated() where y < row.frame.maxY {
                return index
            }
            return rows.count - 1
        }
        let rowHeight = rowsStack.bounds.height / CGFloat(keyGridRows.count)
        return min(Int(y / rowHeight), keyGridRows.count - 1)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // 同一批触点按按下时间排序，避免 Set 无序打乱编码
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard let key = keyForTouch(at: touch.location(in: self)) else { continue }
            // 地球键由自身 UIControl 接收，不要再路由一次
            if case .nextInputMode = key.spec.action { continue }
            activeTouches[ObjectIdentifier(touch)] = key
            key.beginRoutedTouch(at: touch.location(in: nil))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            activeTouches[ObjectIdentifier(touch)]?
                .moveRoutedTouch(to: touch.location(in: nil))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            activeTouches.removeValue(forKey: ObjectIdentifier(touch))?.endRoutedTouch()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            activeTouches.removeValue(forKey: ObjectIdentifier(touch))?.cancelRoutedTouch()
        }
        // 系统取消触点时不会走 touchUp，没有剩余按键就把红三角收掉
        if activeTouches.isEmpty {
            popup.hide()
        }
    }

    private func cancelActiveTouches() {
        activeTouches.values.forEach { $0.cancelRoutedTouch() }
        activeTouches.removeAll()
        lastCommittedCharacterKey = nil
        // 换页会拆掉符号键；按下时记下的三角还停在旧坐标，必须一起隐藏
        popup.hide()
    }

    private func setup() {
        backgroundColor = .clear
        clipsToBounds = false
        // 支持第一指尚未抬起时第二指继续落键，避免快速连打漏键
        isMultipleTouchEnabled = true
        candidateBar.translatesAutoresizingMaskIntoConstraints = false
        candidateBar.delegate = self
        addSubview(candidateBar)

        sameCodePanel.translatesAutoresizingMaskIntoConstraints = false
        sameCodePanel.isHidden = true
        addSubview(sameCodePanel)
        sameCodeHeightConstraint = sameCodePanel.heightAnchor.constraint(equalToConstant: 0)

        rowsStack.axis = .vertical
        // 行缝并入各键热区 inset，方块密铺无纵向盲区
        rowsStack.spacing = 0
        rowsStack.distribution = .fillEqually
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowsStack)

        popup.translatesAutoresizingMaskIntoConstraints = true
        addSubview(popup)

        expandPanel.translatesAutoresizingMaskIntoConstraints = false
        expandPanel.isHidden = true
        expandPanel.delegate = self
        addSubview(expandPanel)

        rankPanel.translatesAutoresizingMaskIntoConstraints = false
        rankPanel.isHidden = true
        rankPanel.delegate = self
        addSubview(rankPanel)

        rowsTopConstraint = rowsStack.topAnchor.constraint(equalTo: sameCodePanel.bottomAnchor)
        rowsLeadingConstraint = rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor)
        rowsTrailingConstraint = rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor)
        rowsBottomConstraint = rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor)

        NSLayoutConstraint.activate([
            // 顶边贴齐，避免圆角区域内露出另一截色带
            candidateBar.topAnchor.constraint(equalTo: topAnchor),
            candidateBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            candidateBar.trailingAnchor.constraint(equalTo: trailingAnchor),

            sameCodePanel.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            sameCodePanel.leadingAnchor.constraint(equalTo: leadingAnchor),
            sameCodePanel.trailingAnchor.constraint(equalTo: trailingAnchor),
            sameCodeHeightConstraint,

            rowsTopConstraint,
            rowsLeadingConstraint,
            rowsTrailingConstraint,
            rowsBottomConstraint,

            expandPanel.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            expandPanel.leadingAnchor.constraint(equalTo: leadingAnchor),
            expandPanel.trailingAnchor.constraint(equalTo: trailingAnchor),
            expandPanel.bottomAnchor.constraint(equalTo: bottomAnchor),

            rankPanel.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            rankPanel.leadingAnchor.constraint(equalTo: leadingAnchor),
            rankPanel.trailingAnchor.constraint(equalTo: trailingAnchor),
            rankPanel.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        // 候选栏英文提示与当前模式同步
        candidateBar.setEnglishMode(isEnglishMode)
    }

    func updateCandidates(preedit: String, texts: [String], comments: [String] = []) {
        candidateBar.update(preedit: preedit, candidates: texts, comments: comments)
    }

    func beginAddWord(code: String, text: String = "") {
        candidateBar.beginAddWord(code: code, text: text)
        candidateDelegate?.keyboardViewDidChangeAddWordContent(self)
    }

    func endAddWord() {
        candidateBar.endAddWord()
        candidateDelegate?.keyboardViewDidChangeAddWordContent(self)
    }

    func setEditingAddWordCode(_ editingCode: Bool) {
        candidateBar.setEditingAddWordCode(editingCode)
    }

    func appendAddWordText(_ text: String) {
        candidateBar.appendAddWordText(text)
        candidateDelegate?.keyboardViewDidChangeAddWordContent(self)
    }

    func appendAddWordCode(_ text: String) {
        candidateBar.appendAddWordCode(text)
        candidateDelegate?.keyboardViewDidChangeAddWordContent(self)
    }

    func deleteAddWordBackward() {
        candidateBar.deleteAddWordBackward()
        candidateDelegate?.keyboardViewDidChangeAddWordContent(self)
    }

    // 同码词放在按键上方，由宿主把整块键盘加高，键面尺寸不变
    func setSameCodeEntries(_ entries: [String], highlight: String, visible: Bool) {
        sameCodePanel.update(entries: entries, highlight: highlight, visible: visible)
        applySameCodePanelHeight(sameCodePanel.preferredHeight)
    }

    func updateSameCodeHighlight(_ text: String) {
        sameCodePanel.updateHighlight(text)
    }

    private func applySameCodePanelHeight(_ height: CGFloat) {
        guard sameCodeHeightConstraint.constant != height else {
            sameCodePanel.isHidden = height <= 0
            return
        }
        sameCodePanel.isHidden = height <= 0
        sameCodeHeightConstraint.constant = height
        delegate?.keyboardView(self, didChangeContentHeight: contentHeight, animated: true)
    }

    func setRecentHanziAvailable(_ available: Bool) {
        candidateBar.setRecentHanziAvailable(available)
    }

    // 用最近上屏的汉字进入滑选，还不是普通造词
    func beginPickingRecentHanzi(_ characters: [String]) {
        hideExpandPanel()
        candidateBar.beginPickingRecentHanzi(characters)
    }

    func endPickingRecentHanzi(resetTools: Bool = true) {
        candidateBar.endPickingRecentHanzi(resetTools: resetTools)
    }

    func undoRecentHanziPick() {
        candidateBar.undoRecentHanziPick()
    }

    func commitPickedHanzi() {
        candidateBar.commitPickedHanzi()
    }

    func showExpandPanel(candidates: [String], comments: [String] = []) {
        // 先切到「首行固定」再取可见数，面板跳过首行已显示项
        candidateBar.setExpanded(true)
        layoutIfNeeded()
        let skip = candidateBar.visibleCount
        guard candidates.count > skip else {
            hideExpandPanel()
            return
        }
        expandPanel.apply(theme: theme)
        expandPanel.reload(candidates: candidates, comments: comments, skipCount: skip)
        expandPanel.isHidden = false
        bringSubviewToFront(expandPanel)
        bringSubviewToFront(candidateBar)
    }

    func hideExpandPanel() {
        expandPanel.isHidden = true
        candidateBar.setExpanded(false)
    }

    var isExpandPanelVisible: Bool { !expandPanel.isHidden }
    var isRankPanelVisible: Bool { !rankPanel.isHidden }

    func setCandidateRankAvailable(_ available: Bool) {
        candidateBar.setCandidateRankAvailable(available)
    }

    // 盖住按键区。权重还在读的时候先显示编码。
    func showRankPanel(code: String) {
        hideExpandPanel()
        rankPanel.apply(theme: theme)
        rankPanel.showLoading(code: code)
        rankPanel.isHidden = false
        bringSubviewToFront(rankPanel)
    }

    func updateRankPanel(rows: [CandidateRankDisplay], status: String, tone: CandidateRankPanelView.StatusTone) {
        rankPanel.show(rows: rows, status: status, tone: tone)
    }

    func hideRankPanel() {
        rankPanel.isHidden = true
    }

    func applyTraitCollection(_ traits: UITraitCollection) {
        theme = KeyboardTheme.current(style: traits.userInterfaceStyle)
        backgroundColor = theme.background
        candidateBar.apply(theme: theme)
        sameCodePanel.apply(theme: theme)
        popup.apply(theme: theme)
        expandPanel.apply(theme: theme)
        rankPanel.apply(theme: theme)
        keyViews.forEach { $0.apply(theme: theme) }
        candidateBar.setEnglishMode(isEnglishMode)
    }

    /// 设置页改了 iPhone 键面方案后，下次弹出键盘时重铺键面
    func reloadPhoneLayoutFromPrefs() {
        guard KeyboardPrefs.phoneLayout != appliedPhoneLayout else { return }
        reloadKeys()
    }

    func setPage(_ page: KeyboardPage) {
        guard self.page != page else { return }
        self.page = page
        if page != .letters {
            isShifted = false
            isCapsLocked = false
        }
        clearCommandLatch()
        clearAltLatch()
        reloadKeys()
        // 拨号盘与 13 寸五排高度不同，换页后同步宿主高度；不要带动画
        delegate?.keyboardView(self, didChangeContentHeight: contentHeight, animated: false)
    }

    /// 切换中英文
    func toggleLanguage() {
        setEnglishMode(!isEnglishMode)
    }

    /// 按宿主输入框类型切入/切出英文直出；未变化时不重铺键面
    func setEnglishMode(_ english: Bool) {
        guard isEnglishMode != english else { return }
        isEnglishMode = english
        isShifted = false
        isCapsLocked = false
        lastShiftTapAt = 0
        // 英文直出时右侧工具栏收起，一并关掉展开/排序面板
        if isEnglishMode {
            hideExpandPanel()
            hideRankPanel()
        }
        reloadKeys()
        candidateBar.setEnglishMode(isEnglishMode)
    }

    /// 邮箱框用 @，网址/ASCII/普通英文用 .
    func setHostKeyboardType(_ type: UIKeyboardType) {
        guard hostKeyboardType != type else { return }
        hostKeyboardType = type
        if isEnglishMode, usesPhysicalPhoneStagger || usesQ10PhoneLayout {
            reloadKeys()
        }
    }

    /// 系统已在键盘下方提供切换入口时为 false，键面不画地球键
    func setNeedsInputModeSwitchKey(_ needs: Bool) {
        guard needsInputModeSwitchKey != needs else { return }
        needsInputModeSwitchKey = needs
        reloadKeys()
    }

    /// 单击切换一次性 shift；短时间内双击才锁定 Caps；Caps 下单击解除
    func toggleShift() {
        let now = CACurrentMediaTime()
        let isDoubleTap = (now - lastShiftTapAt) < 0.35
        lastShiftTapAt = now

        if isCapsLocked {
            isCapsLocked = false
            isShifted = false
        } else if isDoubleTap {
            // 双击锁定大写
            isCapsLocked = true
            isShifted = true
        } else {
            // 单击：开/关一次性 shift（不锁定）
            isShifted.toggle()
        }
        // 就地刷新，避免整板重建导致不跟手
        refreshShiftAppearance()
    }

    // 点一下闩住 Command，再点取消；下一记输入键用掉后也会清掉
    func toggleCommand() {
        isCommandLatched.toggle()
        refreshCommandLatchAppearance()
    }

    func clearCommandLatch() {
        guard isCommandLatched else { return }
        isCommandLatched = false
        refreshCommandLatchAppearance()
    }

    var isAltActive: Bool { isAltLatched || isAltLocked }

    /// 单击 alt 闩住一次；双击或长按锁定。再点解除。
    func toggleAlt() {
        let now = CACurrentMediaTime()
        let isDoubleTap = (now - lastAltTapAt) < 0.35
        lastAltTapAt = now
        if isAltLocked {
            isAltLocked = false
            isAltLatched = false
        } else if isDoubleTap {
            isAltLocked = true
            isAltLatched = true
        } else {
            isAltLatched.toggle()
        }
        refreshAltAppearance()
    }

    func lockAlt() {
        isAltLocked = true
        isAltLatched = true
        refreshAltAppearance()
    }

    func consumeOneShotAlt() {
        guard isAltLatched, !isAltLocked else { return }
        isAltLatched = false
        refreshAltAppearance()
    }

    func clearAltLatch(locked: Bool = true) {
        if !isAltLatched && (!locked || !isAltLocked) { return }
        isAltLatched = false
        if locked { isAltLocked = false }
        refreshAltAppearance()
    }

    private func refreshAltAppearance() {
        for key in keyViews where key.spec.action == .alt {
            key.setLatched(isAltActive)
        }
    }

    private func refreshCommandLatchAppearance() {
        for key in keyViews where key.spec.action == .command {
            key.setLatched(isCommandLatched)
        }
    }

    /// 不销毁键帽，只更新字母大小写与 shift 图标
    private func refreshShiftAppearance() {
        guard page == .letters else { return }
        let upperDisplay = isEnglishMode ? (isShifted || isCapsLocked) : true
        // 中文：点 shift 后才粗体；英文保持常规字重
        let letterWeight: UIFont.Weight = (!isEnglishMode && (isShifted || isCapsLocked)) ? .bold : .regular
        let shiftImage = (isShifted || isCapsLocked) ? "shift.fill" : "shift"

        for key in keyViews {
            switch key.spec.action {
            case .character(let old):
                guard old.count == 1, let ch = old.first, ch.isLetter else { continue }
                let base = String(ch).lowercased()
                let text = upperDisplay ? base.uppercased() : base.lowercased()
                let payload = isEnglishMode ? text : base
                key.apply(spec: KeySpec(
                    title: text,
                    action: .character(payload),
                    widthFactor: key.spec.widthFactor,
                    isSpecial: false,
                    // 保持原键是否弹预览（iPad 展开为 false）
                    showsPopup: key.spec.showsPopup,
                    titleWeight: letterWeight,
                    secondaryTitle: key.spec.secondaryTitle,
                    secondaryCorner: key.spec.secondaryCorner,
                    badgeTitle: key.spec.badgeTitle,
                    titleAnchor: key.spec.titleAnchor
                ))
            case .shift:
                key.apply(spec: KeySpec(
                    title: "",
                    action: .shift,
                    widthFactor: key.spec.widthFactor,
                    isSpecial: true,
                    showsPopup: false,
                    systemImage: shiftImage,
                    showsCornerDot: isCapsLocked,
                    symbolPointSize: key.spec.symbolPointSize,
                    // 保持左右 Shift 贴底侧对齐
                    titleAnchor: key.spec.titleAnchor
                ))
            default:
                break
            }
        }
        if usesPadKeyLayoutNow {
            refreshPad13StackedKeys()
        }
    }

    // 未按 Shift 显示主键，按下后改上符
    private static let pad13ShiftPairs: [(String, String)] = [
        ("`", "~"), ("1", "!"), ("2", "@"), ("3", "#"), ("4", "$"), ("4", "¥"),
        ("5", "%"), ("6", "^"), ("6", "……"), ("7", "&"), ("8", "*"), ("9", "("), ("0", ")"),
        ("-", "_"), ("-", "—"), ("=", "+"),
        ("[", "{"), ("]", "}"), ("\\", "|"),
        ("【", "「"), ("】", "」"), ("、", "|"),
        (";", ":"), ("'", "\""),
        (",", "<"), (".", ">"), ("/", "?"),
        ("，", "《"), ("。", "》")
    ]

    private func refreshPad13StackedKeys() {
        let shifted = isShifted || isCapsLocked
        for key in keyViews where key.spec.stacksGlyphs {
            guard case .character(let value) = key.spec.action,
                  let secondary = key.spec.secondaryTitle,
                  let pair = Self.pad13ShiftPairs.first(where: {
                      ($0.0 == value && $0.1 == secondary) || ($0.1 == value && $0.0 == secondary)
                  }) else { continue }
            let primary = shifted ? pair.1 : pair.0
            let alt = shifted ? pair.0 : pair.1
            key.apply(spec: KeySpec(
                title: primary,
                action: .character(primary),
                widthFactor: key.spec.widthFactor,
                showsPopup: false,
                secondaryTitle: alt,
                titleAnchor: key.spec.titleAnchor,
                stacksGlyphs: true,
                locksTitleAnchor: key.spec.locksTitleAnchor
            ))
        }
    }

    func updateReturnKey(title: String, fillStyle: KeyFillStyle) {
        let titleChanged = returnTitle != title
        let fillChanged = returnFillStyle != fillStyle
        returnTitle = title
        returnFillStyle = fillStyle
        guard titleChanged || fillChanged else { return }
        let pad = usesPadKeyLayoutNow
        if page == .letters || page == .numbers || page == .symbols || page == .numpad {
            for key in keyViews where key.spec.action == .returnKey {
                if pad {
                    // iPad 回车用图标，贴右下；保留当前行宽（13 寸侧键更宽）
                    key.apply(spec: padReturnKey(widthFactor: key.spec.widthFactor))
                } else {
                    key.apply(spec: phoneReturnKey(widthFactor: key.spec.widthFactor))
                }
            }
        }
    }

    private var usesPadKeyLayoutNow: Bool {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        return Self.usesPadKeyLayout(keyboardWidth: width)
    }

    /// iPhone 实体错位：第二/三排按真实键盘相对第一排偏移。默认关。
    private var usesPhysicalPhoneStagger: Bool {
        KeyboardPrefs.phoneLayout == .physical
    }

    private var usesQ10PhoneLayout: Bool {
        !usesPadKeyLayoutNow && KeyboardPrefs.phoneLayout == .blackberryQ10
    }

    /// 系统式只铺字母页前三行；实体错位、Q10 时数字/符号页同样等宽
    private var usesPhoneUniformRows: Bool {
        switch page {
        case .letters:
            return true
        case .numbers, .symbols:
            return usesPhysicalPhoneStagger || usesQ10PhoneLayout
        default:
            return false
        }
    }

    private var usesPad13KeyLayoutNow: Bool {
        // 拨号盘统一四行方键布局，不走 13 寸五排网格
        guard page != .numpad else { return false }
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        return Self.usesPad13KeyLayout(keyboardWidth: width)
    }

    private func reloadKeys() {
        // 点 .?123 时 UIControl 还在动画上下文里，重建键面会被带着缓动
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.reloadKeysUnanimated()
            self.layoutIfNeeded()
            CATransaction.commit()
        }
    }

    private func reloadKeysUnanimated() {
        cancelActiveTouches()
        rowHeightConstraints.forEach { $0.isActive = false }
        rowHeightConstraints.removeAll()
        keyGridRows.removeAll()
        rowsStack.arrangedSubviews.forEach {
            rowsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        keyViews.removeAll()

        let pad = usesPadKeyLayoutNow
        appliedUsesPadLayout = pad
        appliedUsesPad13Layout = usesPad13KeyLayoutNow
        appliedPhysicalStagger = KeyboardPrefs.phonePhysicalStagger
        appliedPhoneLayout = KeyboardPrefs.phoneLayout
        let layout = layoutForCurrentPage()
        for (rowIndex, row) in layout.enumerated() {
            let keyStart = keyViews.count
            let rowView = makeRow(row, rowIndex: rowIndex, totalRows: layout.count)
            rowsStack.addArrangedSubview(rowView)
            let rowKeys = Array(keyViews[keyStart..<keyViews.count])
            keyGridRows.append(makeHitGridRow(specs: row, rowIndex: rowIndex, keys: rowKeys))
        }
        applyTraitCollection(traitCollection)
        // 换页重建键帽后按当前宽度重设字号与等距 inset
        appliedLetterPointSize = 0
        appliedFaceRadius = -1
        appliedFaceInset = -1
        applyPadChromeIfNeeded()
        syncRowHeights()
        applyKeyFaceMetricsIfNeeded()
        refreshCommandLatchAppearance()
        refreshAltAppearance()
        refreshQ10SymLatch()
    }

    private func refreshQ10SymLatch() {
        guard usesQ10PhoneLayout else { return }
        let latched = page == .symbols || page == .numbers
        for key in keyViews {
            guard key.spec.title == "sym" else { continue }
            key.setLatched(latched)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 展开 ↔ 浮动、或 13 寸 ↔ 小 iPad 切换时键位集合不同，必须整板重建
        let pad = usesPadKeyLayoutNow
        let pad13 = usesPad13KeyLayoutNow
        if pad != appliedUsesPadLayout || pad13 != appliedUsesPad13Layout {
            reloadKeys()
            return
        }
        applyPadChromeIfNeeded()
        syncRowHeights()
        applyKeyFaceMetricsIfNeeded()
    }

    // 13 寸顶排用较矮行高，其余行等于正方形单元；其它键盘仍等高
    private func syncRowHeights() {
        let rows = rowsStack.arrangedSubviews
        guard usesPad13KeyLayoutNow, !rows.isEmpty else {
            rowsStack.distribution = .fillEqually
            rowHeightConstraints.forEach { $0.isActive = false }
            rowHeightConstraints.removeAll()
            return
        }
        rowsStack.distribution = .fill
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        let metrics = Self.padMagicLayoutMetrics(keyboardWidth: width)
        if rowHeightConstraints.count != rows.count {
            rowHeightConstraints.forEach { $0.isActive = false }
            rowHeightConstraints = rows.enumerated().map { index, row in
                let height = index == 0 ? metrics.numberRowHeight : metrics.letterRowHeight
                let constraint = row.heightAnchor.constraint(equalToConstant: height)
                // 行高锁死，多余空隙交给底边距，避免底栏被拉得比字母行更高
                constraint.priority = .required
                constraint.isActive = true
                return constraint
            }
        } else {
            for (index, constraint) in rowHeightConstraints.enumerated() {
                constraint.constant = index == 0 ? metrics.numberRowHeight : metrics.letterRowHeight
            }
        }
    }

    // iPad：按正方形单元调整键区外边距（高度由 contentHeight → 宿主约束同步）
    private func applyPadChromeIfNeeded() {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        let pad = Self.usesPadKeyLayout(keyboardWidth: width)
        if pad {
            let pad13 = Self.usesPad13KeyLayout(keyboardWidth: width)
            let metrics = Self.padMagicLayoutMetrics(keyboardWidth: width)
            let padding = metrics.horizontalPadding
            let unit = metrics.unit
            rowsLeadingConstraint.constant = padding
            rowsTrailingConstraint.constant = -padding
            rowsTopConstraint.constant = padding
            rowsBottomConstraint.constant = -padding
            // 13 寸行高已锁死；底边距让路，舍入不要灌进最下面一行
            rowsBottomConstraint.priority = pad13 ? UILayoutPriority(999) : .required
            appliedPadUnit = unit
        } else {
            rowsLeadingConstraint.constant = 0
            rowsTrailingConstraint.constant = 0
            rowsTopConstraint.constant = 0
            rowsBottomConstraint.constant = 0
            rowsBottomConstraint.priority = .required
            appliedPadUnit = 0
        }
    }

    // 展开的 iPad 键盘：等距 inset + 正方形面字号；手机保持原样
    private func applyKeyFaceMetricsIfNeeded() {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        let pad = Self.usesPadKeyLayout(keyboardWidth: width)
        let letter: CGFloat
        let wide: CGFloat
        let radius: CGFloat
        let insets: UIEdgeInsets
        if page == .numpad {
            // 拨号盘：等距缝；列数按当前页（手机 6 / iPad 8）估键面
            let columns: CGFloat = pad ? 8 : 6
            let gap = max(5, min(8, (width / 100).rounded()))
            let half = gap / 2
            insets = UIEdgeInsets(top: half, left: half, bottom: half, right: half)
            let face = max(width / columns - gap, 1)
            letter = min(24, max(18, (face * 0.38).rounded()))
            wide = max(14, (letter * 0.72).rounded())
            radius = min(8, max(5, (face * 0.12).rounded()))
        } else if pad {
            let metrics = Self.padMagicLayoutMetrics(keyboardWidth: width)
            insets = metrics.faceInsets
            let face = metrics.unit - metrics.gap
            letter = min(28, max(22, (face * 0.36).rounded()))
            wide = max(16, (letter * 0.72).rounded())
            radius = min(10, max(6.5, (face * 0.12).rounded()))
        } else {
            insets = KeyCapView.defaultFaceInsets
            letter = 20
            wide = 15
            radius = 5.5
        }
        let insetChanged = abs(insets.left - appliedFaceInset) > 0.1
        guard letter != appliedLetterPointSize || radius != appliedFaceRadius || insetChanged else { return }
        appliedLetterPointSize = letter
        appliedFaceRadius = radius
        appliedFaceInset = insets.left
        keyViews.forEach {
            $0.setFaceInsets(insets)
            $0.applyFaceMetrics(letterPointSize: letter, widePointSize: wide, cornerRadius: radius)
        }
    }

    private func makeRow(_ specs: [KeySpec], rowIndex: Int, totalRows: Int) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = true
        if usesPadKeyLayoutNow, page == .numpad {
            layoutEqualWidthRow(specs, in: container)
        } else if usesPadKeyLayoutNow {
            layoutPadMagicRow(specs, in: container)
        } else if page == .numpad {
            layoutEqualWidthRow(specs, in: container)
        } else if usesPhoneUniformRows, rowIndex <= 2 || usesQ10PhoneLayout {
            layoutUniformLetterRow(specs, rowIndex: rowIndex, in: container)
        } else {
            layoutProportionalRow(specs, in: container)
        }
        return container
    }

    /// 真机键盘宿主会跳过完全透明键隙；外层格子保留几乎不可见的像素填充
    private func prepareKeyCell(_ key: KeyCapView) {
        key.backgroundColor = UIColor.label.withAlphaComponent(0.01)
        key.layer.borderWidth = 0
    }

    /// 建立与可见布局一致的归一化格子；格子内部 padding 全部属于该键
    private func makeHitGridRow(
        specs: [KeySpec],
        rowIndex: Int,
        keys: [KeyCapView]
    ) -> [(minX: CGFloat, maxX: CGFloat, key: KeyCapView)] {
        guard specs.count == keys.count else { return [] }
        var cursor: CGFloat = 0
        var widths: [CGFloat] = []

        if usesPadKeyLayoutNow, page != .numpad {
            widths = padMagicRowWidthRatios(specs: specs)
            if let last = widths.indices.last {
                let used = widths.dropLast().reduce(CGFloat(0), +)
                widths[last] = max(0, 1 - used)
            }
        } else if page == .numpad {
            let unit = 1.0 / CGFloat(max(specs.count, 1))
            widths = specs.map { _ in unit }
        } else if usesPhoneUniformRows, rowIndex <= 2 || usesQ10PhoneLayout {
            let plan = phoneRowPlan(specs: specs, rowIndex: rowIndex)
            cursor = plan.leadingPad
            widths = plan.widths
        } else {
            let total = max(specs.reduce(CGFloat(0)) { $0 + $1.widthFactor }, 0.01)
            widths = specs.map { $0.widthFactor / total }
        }

        return zip(widths, keys).map { width, key in
            defer { cursor += width }
            return (cursor, cursor + width, key)
        }
    }

    // 普通字符键为正方形；Tab/Shift/回车等特殊键分剩余宽度（上限 2.5 倍）
    private func isPadSquareKey(_ spec: KeySpec) -> Bool {
        guard !spec.isSpecial else { return false }
        if case .character = spec.action {
            return spec.widthFactor <= 1.01
        }
        return false
    }

    private func isPadSpaceKey(_ spec: KeySpec) -> Bool {
        if case .space = spec.action { return true }
        return false
    }

    // Magic Keyboard：方键固定 1 格，Tab/Shift/删除等按设计倍数吃剩余宽度
    private func padMagicRowWidthRatios(specs: [KeySpec]) -> [CGFloat] {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        let metrics = Self.padMagicLayoutMetrics(keyboardWidth: width)
        let base = 1 / Self.magicColumns
        let u = metrics.squareWidthRatio
        let maxSpecial: CGFloat = {
            let squareFace = max(metrics.unit - metrics.gap, 1)
            let specialCell = Self.padMaxSpecialMultiple * squareFace + metrics.gap
            return specialCell / metrics.contentWidth
        }()
        let squareIndices = specs.indices.filter { isPadSquareKey(specs[$0]) }

        func designRatio(for index: Int) -> CGFloat {
            max(specs[index].widthFactor, 0.01) * base
        }

        guard let firstSquare = squareIndices.first, let lastSquare = squareIndices.last else {
            let total = max(specs.reduce(CGFloat(0)) { $0 + max($1.widthFactor, 0.01) }, 0.01)
            let ratios = specs.map { max($0.widthFactor, 0.01) / total }
            return applyPadSpecialWidthCap(ratios: ratios, specs: specs, maxSpecial: maxSpecial)
        }

        let lettersWidth = CGFloat(squareIndices.count) * u
        let leftIndices = Array(specs.indices.prefix(firstSquare))
        let rightIndices = Array(specs.indices.suffix(from: lastSquare + 1))
        let leftDesign = leftIndices.reduce(CGFloat(0)) { $0 + designRatio(for: $1) }
        let rightDesign = rightIndices.reduce(CGFloat(0)) { $0 + designRatio(for: $1) }
        let slack = 1 - lettersWidth - leftDesign - rightDesign

        var ratios = [CGFloat](repeating: 0, count: specs.count)
        for i in squareIndices { ratios[i] = u }

        var leftExtra: CGFloat = 0
        var rightExtra: CGFloat = 0
        if slack > 0.0001 {
            let hasLeft = !leftIndices.isEmpty
            let hasRight = !rightIndices.isEmpty
            if hasLeft, hasRight {
                leftExtra = slack / 2
                rightExtra = slack / 2
            } else if hasLeft {
                leftExtra = slack
            } else if hasRight {
                rightExtra = slack
            }
        }

        if !leftIndices.isEmpty {
            let each = leftExtra / CGFloat(leftIndices.count)
            for i in leftIndices {
                ratios[i] = designRatio(for: i) + each
            }
        }
        if !rightIndices.isEmpty {
            let each = rightExtra / CGFloat(rightIndices.count)
            for i in rightIndices {
                ratios[i] = designRatio(for: i) + each
            }
        }

        return applyPadSpecialWidthCap(ratios: ratios, specs: specs, maxSpecial: maxSpecial)
    }

    // 把超过倍数上限的特殊键砍掉，溢出优先补给空格；protected 的键（如左侧错位键）不动
    private func applyPadSpecialWidthCap(
        ratios: [CGFloat],
        specs: [KeySpec],
        maxSpecial: CGFloat,
        protectedIndices: Set<Int> = []
    ) -> [CGFloat] {
        var result = ratios
        var overflow: CGFloat = 0
        for i in result.indices {
            guard !protectedIndices.contains(i) else { continue }
            guard !isPadSquareKey(specs[i]), !isPadSpaceKey(specs[i]) else { continue }
            if result[i] > maxSpecial {
                overflow += result[i] - maxSpecial
                result[i] = maxSpecial
            }
        }
        guard overflow > 0.0001 else { return result }

        let spaceIndices = specs.indices.filter { isPadSpaceKey(specs[$0]) }
        if !spaceIndices.isEmpty {
            let each = overflow / CGFloat(spaceIndices.count)
            for i in spaceIndices { result[i] += each }
            return result
        }

        let receivers = specs.indices.filter {
            !protectedIndices.contains($0)
                && !isPadSquareKey(specs[$0])
                && result[$0] < maxSpecial - 0.0001
        }
        if !receivers.isEmpty {
            let each = overflow / CGFloat(receivers.count)
            for i in receivers {
                let room = maxSpecial - result[i]
                result[i] += min(each, room)
            }
        }
        return result
    }

    // 特殊键且键面只有一个信息时：左侧贴左下，右侧贴右下，中间保持居中
    private func padAutoTitleAnchor(for spec: KeySpec, index: Int, total: Int) -> KeyTitleAnchor? {
        guard spec.isSpecial, !spec.locksTitleAnchor else { return nil }
        let hasSecondary = !(spec.secondaryTitle ?? "").isEmpty
        let hasBadge = !(spec.badgeTitle ?? "").isEmpty
        if hasSecondary || hasBadge { return nil }
        let hasIcon = spec.systemImage != nil
        let hasTitle = !spec.title.isEmpty
        // 有 SF Symbol 时标题不显示，只算图标（Shift 等同时带了 title 也算单一信息）
        if hasIcon {
            // ok
        } else if hasTitle {
            // ok
        } else {
            return nil
        }
        guard total > 0 else { return nil }
        let mid = CGFloat(total - 1) / 2
        if CGFloat(index) < mid - 0.1 { return .bottomLeading }
        if CGFloat(index) > mid + 0.1 { return .bottomTrailing }
        return .center
    }

    // iPad 展开行：Magic Keyboard 比例，方键固定宽
    private func layoutPadMagicRow(_ specs: [KeySpec], in container: UIView) {
        let ratios = padMagicRowWidthRatios(specs: specs)
        var previous: KeyCapView?
        for (index, spec) in specs.enumerated() {
            let resolved: KeySpec = {
                guard let anchor = padAutoTitleAnchor(for: spec, index: index, total: specs.count) else {
                    return spec
                }
                return spec.with(titleAnchor: anchor)
            }()
            let key = KeyCapView(spec: resolved, faceInsets: KeyCapView.defaultFaceInsets)
            prepareKeyCell(key)
            key.isUserInteractionEnabled = false
            key.apply(theme: theme)
            key.translatesAutoresizingMaskIntoConstraints = false
            wire(key)
            container.addSubview(key)
            keyViews.append(key)

            let isLast = index == specs.count - 1
            var constraints: [NSLayoutConstraint] = [
                key.topAnchor.constraint(equalTo: container.topAnchor),
                key.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ]
            if let previous {
                constraints.append(key.leadingAnchor.constraint(equalTo: previous.trailingAnchor))
            } else {
                constraints.append(key.leadingAnchor.constraint(equalTo: container.leadingAnchor))
            }
            if isLast {
                constraints.append(key.trailingAnchor.constraint(equalTo: container.trailingAnchor))
            } else {
                constraints.append(
                    key.widthAnchor.constraint(equalTo: container.widthAnchor, multiplier: ratios[index])
                )
            }
            NSLayoutConstraint.activate(constraints)
            previous = key
        }
    }

    /// 拨号盘等宽行：键宽 ≥ 行高（最小正方形），有余量则拉长铺满；铺不满时居中
    private func layoutEqualWidthRow(_ specs: [KeySpec], in container: UIView) {
        let count = max(specs.count, 1)
        var keys: [KeyCapView] = []
        for spec in specs {
            let key = KeyCapView(spec: spec, faceInsets: KeyCapView.defaultFaceInsets)
            prepareKeyCell(key)
            key.isUserInteractionEnabled = false
            key.apply(theme: theme)
            key.translatesAutoresizingMaskIntoConstraints = false
            wire(key)
            container.addSubview(key)
            keyViews.append(key)
            keys.append(key)
        }

        let leftPad = UILayoutGuide()
        let rightPad = UILayoutGuide()
        container.addLayoutGuide(leftPad)
        container.addLayoutGuide(rightPad)

        var constraints: [NSLayoutConstraint] = [
            leftPad.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            rightPad.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            leftPad.widthAnchor.constraint(equalTo: rightPad.widthAnchor),
            leftPad.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
            keys[0].leadingAnchor.constraint(equalTo: leftPad.trailingAnchor),
            keys[count - 1].trailingAnchor.constraint(equalTo: rightPad.leadingAnchor)
        ]

        for (index, key) in keys.enumerated() {
            constraints.append(contentsOf: [
                key.topAnchor.constraint(equalTo: container.topAnchor),
                key.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                // 不能挤扁：宽度至少等于高度（正方形为下限）
                key.widthAnchor.constraint(greaterThanOrEqualTo: key.heightAnchor)
            ])
            if index > 0 {
                constraints.append(key.leadingAnchor.constraint(equalTo: keys[index - 1].trailingAnchor))
                constraints.append(key.widthAnchor.constraint(equalTo: keys[0].widthAnchor))
            }
        }

        // 有余量时尽量铺满（键变宽）；不够一格方时退回正方形并居中
        let fill = keys[0].widthAnchor.constraint(
            equalTo: container.widthAnchor,
            multiplier: 1 / CGFloat(count)
        )
        fill.priority = UILayoutPriority(900)
        constraints.append(fill)
        NSLayoutConstraint.activate(constraints)
    }

    /// 手机等宽行。系统式：第二排半格、Shift/回删均分。实体错位：按真实键盘相对第一排偏移，Shift 吃掉左侧空隙。
    private func phoneRowPlan(specs: [KeySpec], rowIndex: Int) -> (leadingPad: CGFloat, widths: [CGFloat]) {
        let unit: CGFloat = 0.1
        if usesQ10PhoneLayout {
            if rowIndex <= 2 {
                let each = 1 / CGFloat(max(specs.count, 1))
                return (0, specs.map { _ in each })
            }
            // 底栏只占中间 8 键，左右各空一键
            let total = max(specs.reduce(CGFloat(0)) { $0 + $1.widthFactor }, 0.01)
            let scale = 0.8 / total
            return (0.1, specs.map { $0.widthFactor * scale })
        }
        func isLetter(_ spec: KeySpec) -> Bool {
            if case .character = spec.action { return true }
            return false
        }
        let letterCount = specs.filter(isLetter).count
        if !usesPhysicalPhoneStagger {
            let leadingPad: CGFloat = rowIndex == 1 ? unit * 0.5 : 0
            let specials = specs.count - letterCount
            let remain = max(1 - leadingPad - CGFloat(letterCount) * unit, 0.01)
            let specialWidth = specials > 0 ? remain / CGFloat(specials) : unit
            let widths = specs.map { isLetter($0) ? unit : specialWidth }
            return (leadingPad, widths)
        }

        let stagger = Self.phoneStaggerUnits(rowIndex: rowIndex) * unit
        let leadingSpecials = specs.prefix { !isLetter($0) }.count
        let trailingSpecials = specs.count - leadingSpecials - letterCount
        // 回删左边的「2」等按字母宽；最后一颗（回删）吃剩余
        let midTrailing = max(trailingSpecials - 1, 0)
        let lettersWidth = CGFloat(letterCount + midTrailing) * unit
        let remain = max(1 - stagger - lettersWidth, 0.01)
        var widths: [CGFloat] = []
        widths.reserveCapacity(specs.count)
        if leadingSpecials > 0 {
            let each = stagger / CGFloat(leadingSpecials)
            for _ in 0..<leadingSpecials { widths.append(each) }
        }
        let rest = specs.dropFirst(leadingSpecials)
        for (offset, spec) in rest.enumerated() {
            let isLast = offset == rest.count - 1
            if isLetter(spec) || (!isLast && !isLetter(spec) && trailingSpecials > 1) {
                widths.append(unit)
            } else {
                widths.append(remain)
            }
        }
        return (leadingSpecials == 0 ? stagger : 0, widths)
    }

    /// 字母键等宽：以全宽 / 10 为单元；错位随系统式 / 实体键盘方案
    private func layoutUniformLetterRow(_ specs: [KeySpec], rowIndex: Int, in container: UIView) {
        let plan = phoneRowPlan(specs: specs, rowIndex: rowIndex)

        var previous: UIView?
        if plan.leadingPad > 0 {
            let pad = UIView()
            pad.isUserInteractionEnabled = false
            pad.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(pad)
            NSLayoutConstraint.activate([
                pad.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                pad.topAnchor.constraint(equalTo: container.topAnchor),
                pad.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                pad.widthAnchor.constraint(equalTo: container.widthAnchor, multiplier: plan.leadingPad)
            ])
            previous = pad
        }

        let used = plan.leadingPad + plan.widths.reduce(CGFloat(0), +)
        let trailingPad = max(0, 1 - used) > 0.001

        for (index, spec) in specs.enumerated() {
            let widthMult = plan.widths[index]
            let key = KeyCapView(spec: spec, faceInsets: KeyCapView.defaultFaceInsets)
            prepareKeyCell(key)
            // 键帽仅绘制；统一触摸面按整个外层 frame 路由事件
            key.isUserInteractionEnabled = false
            key.apply(theme: theme)
            key.translatesAutoresizingMaskIntoConstraints = false
            wire(key)
            container.addSubview(key)
            keyViews.append(key)

            var constraints: [NSLayoutConstraint] = [
                key.topAnchor.constraint(equalTo: container.topAnchor),
                key.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                key.widthAnchor.constraint(equalTo: container.widthAnchor, multiplier: widthMult)
            ]
            if let previous {
                constraints.append(key.leadingAnchor.constraint(equalTo: previous.trailingAnchor))
            } else {
                constraints.append(key.leadingAnchor.constraint(equalTo: container.leadingAnchor))
            }
            NSLayoutConstraint.activate(constraints)
            previous = key

            // 没有右侧功能键时，余量贴在末键后面（第二排 A 行）
            if index == specs.count - 1, trailingPad {
                let pad = UIView()
                pad.isUserInteractionEnabled = false
                pad.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(pad)
                NSLayoutConstraint.activate([
                    pad.leadingAnchor.constraint(equalTo: key.trailingAnchor),
                    pad.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    pad.topAnchor.constraint(equalTo: container.topAnchor),
                    pad.bottomAnchor.constraint(equalTo: container.bottomAnchor)
                ])
            }
        }
    }

    /// 底栏 / 数字符号页：按 widthFactor 比例铺满；末键吃掉舍入，避免挤没首键
    private func layoutProportionalRow(_ specs: [KeySpec], in container: UIView) {
        let totalFactor = max(specs.reduce(CGFloat(0)) { $0 + $1.widthFactor }, 0.01)
        var previous: KeyCapView?
        for (index, spec) in specs.enumerated() {
            let key = KeyCapView(spec: spec, faceInsets: KeyCapView.defaultFaceInsets)
            prepareKeyCell(key)
            // 键帽仅绘制；统一触摸面按整个外层 frame 路由事件
            key.isUserInteractionEnabled = false
            key.apply(theme: theme)
            key.translatesAutoresizingMaskIntoConstraints = false
            wire(key)
            container.addSubview(key)
            keyViews.append(key)

            let isLast = index == specs.count - 1
            var constraints: [NSLayoutConstraint] = [
                key.topAnchor.constraint(equalTo: container.topAnchor),
                key.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ]
            if let previous {
                constraints.append(key.leadingAnchor.constraint(equalTo: previous.trailingAnchor))
            } else {
                constraints.append(key.leadingAnchor.constraint(equalTo: container.leadingAnchor))
            }
            if isLast {
                // 末键只贴右，宽度随剩余空间，避免与比例约束冲突压扁首键
                constraints.append(key.trailingAnchor.constraint(equalTo: container.trailingAnchor))
            } else {
                let ratio = spec.widthFactor / totalFactor
                constraints.append(key.widthAnchor.constraint(equalTo: container.widthAnchor, multiplier: ratio))
            }
            NSLayoutConstraint.activate(constraints)
            previous = key
        }
    }

    private func wire(_ key: KeyCapView) {
        // 地球键：开启原生触摸，并挂到 InputViewController 的 handleInputModeList
        if case .nextInputMode = key.spec.action {
            key.isUserInteractionEnabled = true
            key.removeTarget(nil, action: nil, for: .allEvents)
            if let target = inputModeSwitchTarget {
                key.addTarget(
                    target,
                    action: #selector(UIInputViewController.handleInputModeList(from:with:)),
                    for: .allTouchEvents
                )
            }
        }
        key.onTouchDown = { [weak self] keyView in
            guard let self else { return }
            // 触点已落到键帽：先触感与按下态，再处理键值
            self.delegate?.keyboardViewDidTouchKey(self, action: keyView.spec.action)
            // 字符键：键上方下三角指向被按键，替代字母气泡。HDR 按下高亮时键面已够醒目，不再画三角
            if keyView.spec.showsPopup,
               case .character = keyView.spec.action,
               !KeyPressEDR.isActive(on: self.window?.windowScene?.screen) {
                self.popup.show(above: keyView, in: self)
            }
            if self.isAltActive,
               let secondary = keyView.spec.secondaryTitle,
               !secondary.isEmpty {
                switch keyView.spec.action {
                case .character, .selectCandidate:
                    self.lastCommittedCharacterKey = nil
                    self.delegate?.keyboardView(self, didTap: .literal(secondary))
                    self.consumeOneShotAlt()
                    return
                default:
                    break
                }
            }
            switch keyView.spec.action {
            case .character:
                // 一律按下即上屏，保证连打/叠按按按下顺序进编码；次要字符等抬起再替换
                self.handleTap(keyView.spec, fromTouchDown: true)
                self.lastCommittedCharacterKey = ObjectIdentifier(keyView)
            case .delete, .deleteForward:
                self.lastCommittedCharacterKey = nil
                self.handleTap(keyView.spec, fromTouchDown: true)
            case .selectCandidate:
                self.lastCommittedCharacterKey = nil
                self.handleTap(keyView.spec, fromTouchDown: true)
            default:
                break
            }
        }
        key.onTouchUp = { [weak self] keyView in
            guard let self else { return }
            self.popup.hide()
            switch keyView.spec.action {
            case .character:
                if let secondary = keyView.spec.secondaryTitle, keyView.shouldCommitSecondary,
                   self.lastCommittedCharacterKey == ObjectIdentifier(keyView) {
                    // 按下已上屏主键；上划后删掉再出次要字符，且只改这一颗
                    self.lastCommittedCharacterKey = nil
                    self.delegate?.keyboardView(self, didTap: .delete)
                    self.delegate?.keyboardView(self, didTap: .literal(secondary))
                }
                // 主键已在 touchDown 按按下顺序上屏
            case .delete, .deleteForward, .selectCandidate:
                // 已在 touchDown 处理
                return
            case .nextInputMode:
                // 已由系统 handleInputModeList 处理
                return
            case .noop, .dictation:
                // 占位键：仅触感
                return
            default:
                self.handleTap(keyView.spec, fromTouchDown: false)
            }
        }
        // 长按 / 上划 123 / .?123 进入拨号数字页
        if case .switchToNumbers = key.spec.action {
            key.onActionLongPress = { [weak self] _ in
                guard let self else { return }
                self.popup.hide()
                self.delegate?.keyboardView(self, didTap: .switchToNumpad)
            }
        }
        if case .alt = key.spec.action {
            key.onActionLongPress = { [weak self] _ in
                guard let self else { return }
                self.lockAlt()
            }
        }
        key.onLongPressBegan = { [weak self] _ in
            guard let self else { return }
            self.popup.hide()
            self.delegate?.keyboardViewDidBeginDeleteRepeat(self)
        }
        key.onLongPressEnded = { [weak self] _ in
            guard let self else { return }
            self.delegate?.keyboardViewDidEndDeleteRepeat(self)
        }
        // 空格：长按后左右滑移光标
        if case .space = key.spec.action {
            key.onSpaceCursorBegan = { [weak self] in
                guard let self else { return }
                self.popup.hide()
                // 进入光标模式时若有编码，先清组词，避免与选词冲突
            }
            key.onSpaceCursorStep = { [weak self] offset in
                guard let self else { return }
                self.delegate?.keyboardView(self, didMoveCursorBy: offset)
            }
            key.onSpaceCursorEnded = { }
        }
    }

    private func handleTap(_ spec: KeySpec, fromTouchDown: Bool = false) {
        // 字母键后取消一次性 shift（Caps 除外）；先处理键值再清 shift，否则中文大写直出会失效
        if case .character = spec.action, isShifted, !isCapsLocked, page == .letters {
            delegate?.keyboardView(self, didTap: spec.action)
            isShifted = false
            refreshShiftAppearance()
            return
        }
        delegate?.keyboardView(self, didTap: spec.action)
    }

    private func layoutForCurrentPage() -> [[KeySpec]] {
        if usesPadKeyLayoutNow {
            let showingNumberRow = usesPad13KeyLayoutNow
            switch page {
            case .letters: return padMagicLetterLayout(showingNumberRow: showingNumberRow)
            case .numbers, .symbols: return padMagicSymbolLayout(showingNumberRow: showingNumberRow)
            case .numpad: return padNumpadLayout()
            }
        }
        if usesQ10PhoneLayout {
            switch page {
            case .letters: return q10LetterLayout()
            case .symbols: return q10SymbolLayout(pageTwo: false)
            case .numbers: return q10SymbolLayout(pageTwo: true)
            case .numpad: return phoneNumpadLayout()
            }
        }
        switch page {
        case .letters:
            return letterLayout()
        case .numbers:
            return numberLayout()
        case .symbols:
            return symbolLayout()
        case .numpad:
            return phoneNumpadLayout()
        }
    }

    /// 字母上划快捷：顶排数字，其余常用符号（中英标点随模式）
    private func letterFlickSecondary(for letter: String) -> String? {
        switch letter.lowercased() {
        case "q": return "1"
        case "w": return "2"
        case "e": return "3"
        case "r": return "4"
        case "t": return "5"
        case "y": return "6"
        case "u": return "7"
        case "i": return "8"
        case "o": return "9"
        case "p": return "0"
        case "a": return "@"
        case "s": return "#"
        case "d": return "$"
        case "f": return "%"
        case "g": return "&"
        case "h": return "*"
        case "j": return "("
        case "k": return ")"
        case "l": return isEnglishMode ? "/" : "、"
        case "z": return isEnglishMode ? "-" : "—"
        case "x": return isEnglishMode ? "_" : "……"
        case "c": return isEnglishMode ? ":" : "："
        case "v": return isEnglishMode ? "?" : "？"
        case "b": return isEnglishMode ? "!" : "！"
        case "n": return isEnglishMode ? "," : "，"
        case "m": return isEnglishMode ? "." : "。"
        default: return nil
        }
    }

    /// Q10 键面符号（kylebing.cn/tools/bb-keyboard）。中线以左贴左上角，以右贴右上角。
    private static let q10TopAlt: [(String, String)] = [
        ("q", "#"), ("w", "1"), ("e", "2"), ("r", "3"), ("t", "("),
        ("y", ")"), ("u", "_"), ("i", "-"), ("o", "+"), ("p", "@")
    ]
    private static let q10HomeAlt: [(String, String)] = [
        ("a", "*"), ("s", "4"), ("d", "5"), ("f", "6"), ("g", "/"),
        ("h", ":"), ("j", ";"), ("k", "'"), ("l", "\"")
    ]
    private static let q10BottomAlt: [(String, String)] = [
        ("z", "7"), ("x", "8"), ("c", "9"), ("v", "?"), ("b", "!"),
        ("n", ","), ("m", ".")
    ]

    private func q10Letter(_ raw: String, alt: String, column: Int) -> KeySpec {
        let upperDisplay = isEnglishMode ? (isShifted || isCapsLocked) : true
        let letterWeight: UIFont.Weight = (!isEnglishMode && (isShifted || isCapsLocked)) ? .bold : .regular
        let text = upperDisplay ? raw.uppercased() : raw.lowercased()
        let payload = isEnglishMode ? text : raw.lowercased()
        return KeySpec(
            title: text,
            action: .character(payload),
            titleWeight: letterWeight,
            secondaryTitle: alt,
            secondaryCorner: column < 5 ? .leading : .trailing
        )
    }

    private func q10LetterLayout() -> [[KeySpec]] {
        let shiftImage = (isShifted || isCapsLocked) ? "shift.fill" : "shift"
        let top = Self.q10TopAlt.enumerated().map { q10Letter($0.element.0, alt: $0.element.1, column: $0.offset) }
        let home = Self.q10HomeAlt.enumerated().map { q10Letter($0.element.0, alt: $0.element.1, column: $0.offset) }
            + [phoneDeleteKey(widthFactor: 1, symbolPointSize: 20)]
        let zRow = [KeySpec(
            title: "alt",
            action: .alt,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false,
            titleWeight: .medium
        )]
            + Self.q10BottomAlt.enumerated().map { q10Letter($0.element.0, alt: $0.element.1, column: $0.offset + 1) }
            + [
                KeySpec(title: "$", action: .character("$"), widthFactor: 1, showsPopup: false),
                phoneReturnKey(widthFactor: 1)
            ]
        return [
            top,
            home,
            zRow,
            q10BottomRow(symCloses: false, shiftImage: shiftImage)
        ]
    }

    private func q10SymbolLayout(pageTwo: Bool) -> [[KeySpec]] {
        func chars(_ items: [String]) -> [KeySpec] {
            items.map { KeySpec(title: $0, action: .character($0)) }
        }
        let half = KeySpec(
            title: "1/2",
            action: pageTwo ? .switchToSymbols : .switchToNumbers,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false
        )
        let del = phoneDeleteKey(widthFactor: 1, symbolPointSize: 20)
        if pageTwo {
            return [
                chars(["[", "]", "{", "}", "<", ">", "=", "+", "±", "≠"]),
                chars(["\\", "|", "^", "~", "$", "€", "£", "¥", "•", "°"]),
                [half] + chars(["©", "®", "™", "§", "¶", "†", "※", "☆"]) + [del],
                q10BottomRow(symCloses: true)
            ]
        }
        return [
            chars(["，", "。", "？", "！", "、", "；", "：", "“", "”", "…"]),
            chars(["【", "】", "《", "》", "（", "）", "‘", "’", "—", "·"]),
            [half] + chars(["@", "#", "%", "&", "*", "~", "`", "|"]) + [del],
            q10BottomRow(symCloses: true)
        ]
    }

    private func q10BottomRow(symCloses: Bool, shiftImage: String? = nil) -> [KeySpec] {
        // 与 kylebing.cn/tools/bb-keyboard 一致：四颗 1.2 宽键 + 空格 3.2，合计中间 8 键
        let langTitle = isEnglishMode ? "英" : "中"
        let image = shiftImage ?? ((isShifted || isCapsLocked) ? "shift.fill" : "shift")
        let side: CGFloat = 1.2
        let shift = KeySpec(
            title: "⇧",
            action: .shift,
            widthFactor: side,
            isSpecial: true,
            showsPopup: false,
            systemImage: image,
            showsCornerDot: isCapsLocked,
            symbolPointSize: 15
        )
        let lang = KeySpec(
            title: langTitle,
            action: .toggleLanguage,
            widthFactor: side,
            isSpecial: true,
            showsPopup: false
        )
        let sideCount: CGFloat = needsInputModeSwitchKey ? 5 : 4
        let space = KeySpec(
            title: "",
            action: .space,
            widthFactor: 8 - side * sideCount,
            isSpecial: false,
            showsPopup: false
        )
        let sym = KeySpec(
            title: "sym",
            action: symCloses ? .switchToLetters : .switchToSymbols,
            widthFactor: side,
            isSpecial: true,
            showsPopup: false,
            titleWeight: .medium
        )
        let second = phoneSelectSecondKey(widthFactor: side, altZero: true)
        // 左1 Shift、左2 是 2（英文 @/.）；右2 sym、右1 中英
        if needsInputModeSwitchKey {
            return [shift, second, nextInputModeKey(widthFactor: side), space, sym, lang]
        }
        return [shift, second, space, sym, lang]
    }

    private func letterLayout() -> [[KeySpec]] {
        // 中文：键面始终大写；点 shift 后粗体。英文：随 shift/caps 变换大小写
        let upperDisplay = isEnglishMode ? (isShifted || isCapsLocked) : true
        let letterWeight: UIFont.Weight = (!isEnglishMode && (isShifted || isCapsLocked)) ? .bold : .regular
        func chars(_ s: String) -> [KeySpec] {
            s.map { c in
                let raw = String(c)
                let text = upperDisplay ? raw.uppercased() : raw.lowercased()
                let payload = isEnglishMode ? text : raw.lowercased()
                return KeySpec(
                    title: text,
                    action: .character(payload),
                    titleWeight: letterWeight,
                    secondaryTitle: letterFlickSecondary(for: raw)
                )
            }
        }
        let shiftImage = (isShifted || isCapsLocked) ? "shift.fill" : "shift"
        let physical = usesPhysicalPhoneStagger
        return [
            chars("qwertyuiop"),
            chars("asdfghjkl"),
            [KeySpec(
                title: "⇧",
                action: .shift,
                widthFactor: physical ? 0.87 : 1.5,
                isSpecial: true,
                showsPopup: false,
                systemImage: shiftImage,
                showsCornerDot: isCapsLocked,
                symbolPointSize: physical ? 15 : 17
            )]
                + chars("zxcvbnm")
                + (physical ? [phoneSelectSecondKey(), phoneDeleteKey()] : [phoneDeleteKey()]),
            phoneBottomRow(leadingSwitch: KeySpec(
                title: "123",
                action: .switchToNumbers,
                widthFactor: 1.4,
                isSpecial: true,
                showsPopup: false
            ))
        ]
    }

    private func numberLayout() -> [[KeySpec]] {
        func chars(_ items: [String]) -> [KeySpec] {
            items.map { KeySpec(title: $0, action: .character($0)) }
        }
        let switchKey = KeySpec(
            title: "#+=",
            action: .switchToSymbols,
            widthFactor: usesPhysicalPhoneStagger ? 0.87 : 1.5,
            isSpecial: true,
            showsPopup: false
        )
        if usesPhysicalPhoneStagger {
            return [
                chars(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]),
                chars(["-", "/", ":", ";", "(", ")", "$", "&", "@"]),
                [switchKey] + chars([".", ",", "?", "!", "'", "\""]) + [phoneDeleteKey()],
                phoneBottomRow(leadingSwitch: KeySpec(
                    title: "ABC",
                    action: .switchToLetters,
                    widthFactor: 1.4,
                    isSpecial: true,
                    showsPopup: false
                ))
            ]
        }
        return [
            chars(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]),
            chars(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""]),
            [switchKey] + chars([".", ",", "?", "!", "'"]) + [phoneDeleteKey()],
            phoneBottomRow(leadingSwitch: KeySpec(
                title: "ABC",
                action: .switchToLetters,
                widthFactor: 1.4,
                isSpecial: true,
                showsPopup: false
            ))
        ]
    }

    private func symbolLayout() -> [[KeySpec]] {
        func chars(_ items: [String]) -> [KeySpec] {
            items.map { KeySpec(title: $0, action: .character($0)) }
        }
        let switchKey = KeySpec(
            title: "123",
            action: .switchToNumbers,
            widthFactor: usesPhysicalPhoneStagger ? 0.87 : 1.5,
            isSpecial: true,
            showsPopup: false
        )
        if usesPhysicalPhoneStagger {
            return [
                chars(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="]),
                chars(["_", "\\", "|", "~", "<", ">", "€", "£", "¥"]),
                [switchKey] + chars([".", ",", "?", "!", "'", "•"]) + [phoneDeleteKey()],
                phoneBottomRow(leadingSwitch: KeySpec(
                    title: "ABC",
                    action: .switchToLetters,
                    widthFactor: 1.4,
                    isSpecial: true,
                    showsPopup: false
                ))
            ]
        }
        return [
            chars(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="]),
            chars(["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"]),
            [switchKey] + chars([".", ",", "?", "!", "'"]) + [phoneDeleteKey()],
            phoneBottomRow(leadingSwitch: KeySpec(
                title: "ABC",
                action: .switchToLetters,
                widthFactor: 1.4,
                isSpecial: true,
                showsPopup: false
            ))
        ]
    }

    private func phoneSelectSecondKey(widthFactor: CGFloat = 1, altZero: Bool = false) -> KeySpec {
        let alt: String? = altZero ? "0" : nil
        let corner: KeySecondaryCorner = .leading
        if isEnglishMode {
            let symbol = englishExtraKeySymbol
            return KeySpec(
                title: symbol,
                action: .character(symbol),
                widthFactor: widthFactor,
                isSpecial: true,
                showsPopup: false,
                titleWeight: .medium,
                secondaryTitle: alt,
                secondaryCorner: corner
            )
        }
        return KeySpec(
            title: "2",
            action: .selectCandidate(1),
            widthFactor: widthFactor,
            isSpecial: true,
            showsPopup: false,
            titleWeight: .medium,
            secondaryTitle: alt,
            secondaryCorner: corner
        )
    }

    /// 邮箱要 @，网址和其它英文环境用 .
    private var englishExtraKeySymbol: String {
        switch hostKeyboardType {
        case .emailAddress:
            return "@"
        default:
            return "."
        }
    }

    private func phoneDeleteKey(widthFactor: CGFloat = 1.5, symbolPointSize: CGFloat = 22) -> KeySpec {
        KeySpec(
            title: "⌫",
            action: .delete,
            widthFactor: widthFactor,
            isSpecial: true,
            showsPopup: false,
            systemImage: "delete.left",
            symbolPointSize: symbolPointSize
        )
    }

    // 手机拨号盘：最多 6 列，键宽 ≥ 行高；左下角固定输入切换
    private func phoneNumpadLayout() -> [[KeySpec]] {
        func k(_ s: String) -> KeySpec {
            KeySpec(title: s, action: .character(s), widthFactor: 1, showsPopup: false)
        }
        let del = KeySpec(
            title: "",
            action: .delete,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false,
            systemImage: "delete.left",
            symbolPointSize: 22
        )
        let ret = phoneReturnKey(widthFactor: 1)
        let toSymbols = KeySpec(
            title: "#+=",
            action: .switchToSymbols,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false
        )
        let back = KeySpec(
            title: isEnglishMode ? "ABC" : "五笔",
            action: .switchToLetters,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false
        )
        // 列：运算 | 运算 | 7列位 | 8 | 9 | 功能 → 底栏 0 对 8、. 对 9，五笔在最左
        return [
            [k("+"), k("-"), k("1"), k("2"), k("3"), del],
            [k("×"), k("/"), k("4"), k("5"), k("6"), ret],
            [k("("), k(")"), k("7"), k("8"), k("9"), toSymbols],
            [back, k("%"), k("="), k("0"), k("."), KeySpec(
                title: "",
                action: .dismiss,
                widthFactor: 1,
                isSpecial: true,
                showsPopup: false,
                systemImage: "keyboard.chevron.compact.down",
                symbolPointSize: 18
            )]
        ]
    }

    // 手机底栏：系统已有切换入口时不画地球键，否则 123/地球/中英/空格/回车
    private func phoneBottomRow(leadingSwitch: KeySpec) -> [KeySpec] {
        let langTitle = isEnglishMode ? "英" : "中"
        if needsInputModeSwitchKey {
            return [
                KeySpec(
                    title: leadingSwitch.title,
                    action: leadingSwitch.action,
                    widthFactor: 1.2,
                    isSpecial: true,
                    showsPopup: false
                ),
                nextInputModeKey(widthFactor: 1.0),
                KeySpec(title: langTitle, action: .toggleLanguage, widthFactor: 1.0, isSpecial: true, showsPopup: false),
                KeySpec(title: "", action: .space, widthFactor: 4.5, isSpecial: false, showsPopup: false),
                phoneReturnKey()
            ]
        }
        return [
            leadingSwitch,
            KeySpec(title: langTitle, action: .toggleLanguage, widthFactor: 1.1, isSpecial: true, showsPopup: false),
            KeySpec(title: "", action: .space, widthFactor: 5.2, isSpecial: false, showsPopup: false),
            phoneReturnKey()
        ]
    }

    private func nextInputModeKey(widthFactor: CGFloat) -> KeySpec {
        KeySpec(
            title: "",
            action: .nextInputMode,
            widthFactor: widthFactor,
            isSpecial: true,
            showsPopup: false,
            systemImage: "globe",
            symbolPointSize: 18
        )
    }

    // MARK: - iPad Magic Keyboard 布局（13 寸五排含矮数字行，11 寸四排）

    private func padMagicLetterLayout(showingNumberRow: Bool) -> [[KeySpec]] {
        let upperDisplay = isEnglishMode ? (isShifted || isCapsLocked) : true
        let letterWeight: UIFont.Weight = (!isEnglishMode && (isShifted || isCapsLocked)) ? .bold : .regular
        let shiftImage = (isShifted || isCapsLocked) ? "shift.fill" : "shift"

        func letter(_ raw: String) -> KeySpec {
            let text = upperDisplay ? raw.uppercased() : raw.lowercased()
            let payload = isEnglishMode ? text : raw.lowercased()
            return KeySpec(
                title: text,
                action: .character(payload),
                widthFactor: 1,
                showsPopup: false,
                titleWeight: letterWeight,
                secondaryTitle: letterFlickSecondary(for: raw)
            )
        }
        func shiftKey() -> KeySpec {
            KeySpec(
                title: "",
                action: .shift,
                widthFactor: Self.magicShiftUnits,
                isSpecial: true,
                showsPopup: false,
                systemImage: shiftImage,
                showsCornerDot: isCapsLocked,
                symbolPointSize: 17
            )
        }

        let numberPairs: [(String, String)]
        let qRight: [(String, String)]
        let zRight: [(String, String)]
        if isEnglishMode {
            numberPairs = [
                ("`", "~"), ("1", "!"), ("2", "@"), ("3", "#"), ("4", "$"), ("5", "%"),
                ("6", "^"), ("7", "&"), ("8", "*"), ("9", "("), ("0", ")"), ("-", "_"), ("=", "+")
            ]
            qRight = [("[", "{"), ("]", "}"), ("\\", "|")]
            zRight = [(",", "<"), (".", ">"), ("/", "?")]
        } else {
            numberPairs = [
                ("`", "~"), ("1", "!"), ("2", "@"), ("3", "#"), ("4", "¥"), ("5", "%"),
                ("6", "……"), ("7", "&"), ("8", "*"), ("9", "("), ("0", ")"), ("-", "—"), ("=", "+")
            ]
            qRight = [("【", "「"), ("】", "」"), ("、", "|")]
            zRight = [("，", "《"), ("。", "》"), ("/", "?")]
        }
        let aRight = [(";", ":"), ("'", "\"")]
        let showShifted = isShifted || isCapsLocked
        func stacked(_ pair: (String, String)) -> KeySpec {
            pad13Stacked(
                showShifted ? pair.1 : pair.0,
                showShifted ? pair.0 : pair.1
            )
        }

        // 11 寸无数字行：Q 行末键改删除（占 Magic Keyboard 的 \\ 位）
        let qTrailing: [KeySpec] = showingNumberRow
            ? qRight.map(stacked)
            : Array(qRight.prefix(2)).map(stacked) + [pad13DeleteKey(widthFactor: 1)]

        var rows: [[KeySpec]] = []
        if showingNumberRow {
            rows.append(numberPairs.map(stacked) + [pad13DeleteKey()])
        }
        rows.append(
            [pad13TabKey()]
                + Array("qwertyuiop").map { letter(String($0)) }
                + qTrailing
        )
        rows.append(
            [pad13LanguageKey()]
                + Array("asdfghjkl").map { letter(String($0)) }
                + aRight.map(stacked)
                + [padReturnKey(widthFactor: Self.magicCapsUnits)]
        )
        rows.append(
            [shiftKey()]
                + Array("zxcvbnm").map { letter(String($0)) }
                + zRight.map(stacked)
                + [shiftKey()]
        )
        rows.append(pad13BottomRow(switchTitle: ".?123", switchAction: .switchToNumbers))
        return rows
    }

    private func padMagicSymbolLayout(showingNumberRow: Bool) -> [[KeySpec]] {
        func key(_ title: String, _ width: CGFloat = 1) -> KeySpec {
            KeySpec(title: title, action: .character(title), widthFactor: width, showsPopup: false)
        }
        let flex = (Self.magicColumns - Self.magicShiftUnits) / 12
        let back = pad13BackKey(widthFactor: Self.magicCapsUnits)
        let wideBack = pad13BackKey(widthFactor: Self.magicShiftUnits)
        let numberRow = [".", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "<", ">"].map { key($0) }
            + [pad13DeleteKey()]
        let qRow = [pad13TabKey()]
            + ["[", "]", "{", "}", "#", "%", "^", "*", "+", "=", "\\", "|", "-"].map { key($0) }
        let aRow = [back]
            + ["-", "/", ":", ";", "(", ")", "¥", "&", "@", "'", "$"].map { key($0) }
            + [padReturnKey(widthFactor: Self.magicCapsUnits)]
        let zRow = [wideBack]
            + ["^^", "…", "。", ",", "、", "?", "!", "~", "“", "”", "「", "」"].map { key($0, flex) }
        let bottom = pad13BottomRow(
            switchTitle: isEnglishMode ? "ABC" : "五笔",
            switchAction: .switchToLetters
        )
        if showingNumberRow {
            return [numberRow, qRow, aRow, zRow, bottom]
        }
        return [numberRow, qRow, aRow, bottom]
    }

    // 下主字、上 Shift 符
    private func pad13Stacked(_ primary: String, _ shifted: String, widthFactor: CGFloat = 1) -> KeySpec {
        KeySpec(
            title: primary,
            action: .character(primary),
            widthFactor: widthFactor,
            showsPopup: false,
            secondaryTitle: shifted,
            stacksGlyphs: true
        )
    }

    private func pad13TabKey() -> KeySpec {
        KeySpec(
            title: "",
            action: .tab,
            widthFactor: Self.magicTabUnits,
            isSpecial: true,
            showsPopup: false,
            systemImage: "arrow.right.to.line",
            symbolPointSize: 16
        )
    }

    private func pad13DeleteKey(widthFactor: CGFloat = 1.6) -> KeySpec {
        KeySpec(
            title: "",
            action: .delete,
            widthFactor: widthFactor,
            isSpecial: true,
            showsPopup: false,
            systemImage: "delete.left",
            symbolPointSize: 18,
            locksTitleAnchor: true
        )
    }

    private func pad13LanguageKey() -> KeySpec {
        let title = isEnglishMode ? "五笔" : "abc"
        return KeySpec(
            title: title,
            action: .toggleLanguage,
            widthFactor: Self.magicCapsUnits,
            isSpecial: true,
            showsPopup: false,
            titleAnchor: .bottomLeading
        )
    }

    // 符号页左侧箭头，只占位，对齐系统键宽
    private func pad13BackKey(widthFactor: CGFloat) -> KeySpec {
        KeySpec(
            title: "",
            action: .noop,
            widthFactor: widthFactor,
            isSpecial: true,
            showsPopup: false,
            systemImage: "arrow.uturn.backward",
            symbolPointSize: 16,
            titleAnchor: .bottomLeading
        )
    }

    // 底栏对齐 Magic Keyboard：fn / control / command / space / command / option
    private func pad13BottomRow(switchTitle: String, switchAction: KeyAction) -> [KeySpec] {
        let spaceBadge = isEnglishMode ? nil : "五"
        var keys: [KeySpec] = []
        if needsInputModeSwitchKey {
            keys.append(KeySpec(
                title: "",
                action: .nextInputMode,
                widthFactor: Self.magicModifierUnits,
                isSpecial: true,
                showsPopup: false,
                systemImage: "globe",
                symbolPointSize: 18,
                locksTitleAnchor: true
            ))
        }
        keys.append(KeySpec(
            title: switchTitle,
            action: switchAction,
            widthFactor: Self.magicModifierUnits,
            isSpecial: true,
            showsPopup: false,
            locksTitleAnchor: true
        ))
        keys.append(KeySpec(
            title: "⌘",
            action: .command,
            widthFactor: Self.magicCommandUnits,
            isSpecial: true,
            showsPopup: false,
            locksTitleAnchor: true
        ))
        keys.append(KeySpec(
            title: "",
            action: .space,
            widthFactor: Self.magicSpaceUnits,
            showsPopup: false,
            badgeTitle: spaceBadge
        ))
        keys.append(KeySpec(
            title: switchTitle,
            action: switchAction,
            widthFactor: Self.magicCommandUnits,
            isSpecial: true,
            showsPopup: false,
            locksTitleAnchor: true
        ))
        keys.append(KeySpec(
            title: "",
            action: .dismiss,
            widthFactor: Self.magicModifierUnits,
            isSpecial: true,
            showsPopup: false,
            systemImage: "keyboard.chevron.compact.down",
            symbolPointSize: 18,
            locksTitleAnchor: true
        ))
        return keys
    }

    // iPad 拨号盘：等宽对齐；数字 + 常用功能 + 数学符号，不跟字母页错位
    private func padNumpadLayout() -> [[KeySpec]] {
        func k(_ s: String) -> KeySpec {
            KeySpec(title: s, action: .character(s), widthFactor: 1, showsPopup: false)
        }
        let del = KeySpec(
            title: "⌫",
            action: .delete,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false,
            systemImage: "delete.left",
            symbolPointSize: 22
        )
        let ret = padReturnKey(widthFactor: 1)
        let toSymbols = KeySpec(
            title: "#+=",
            action: .switchToSymbols,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false
        )
        return [
            // 每行 8 格等宽：左运算(0-3) / 中数字(4-6) / 右功能(7)
            [k("+"), k("-"), k("*"), k("/"), k("1"), k("2"), k("3"), del],
            [k("("), k(")"), k("%"), k("="), k("4"), k("5"), k("6"), ret],
            [k("#"), k("^"), k("π"), k("@"), k("7"), k("8"), k("9"), toSymbols],
            padNumpadBottomRow()
        ]
    }

    // 8 格底栏：切换键始终左下；0 对齐 8、. 对齐 9（列 5–6）
    private func padNumpadBottomRow() -> [KeySpec] {
        let back = padSwitchToLetters()
        func blank() -> KeySpec {
            KeySpec(title: "", action: .noop, widthFactor: 1, isSpecial: true, showsPopup: false)
        }
        return [
            KeySpec(
                title: back.title,
                action: back.action,
                widthFactor: 1,
                isSpecial: true,
                showsPopup: false
            ),
            KeySpec(title: "00", action: .character("00"), widthFactor: 1, showsPopup: false),
            KeySpec(title: ":", action: .character(":"), widthFactor: 1, showsPopup: false),
            KeySpec(title: "#", action: .character("#"), widthFactor: 1, showsPopup: false),
            blank(),
            KeySpec(title: "0", action: .character("0"), widthFactor: 1, showsPopup: false),
            KeySpec(title: ".", action: .character("."), widthFactor: 1, showsPopup: false),
            KeySpec(
                title: "",
                action: .dismiss,
                widthFactor: 1,
                isSpecial: true,
                showsPopup: false,
                systemImage: "keyboard.chevron.compact.down",
                symbolPointSize: 18
            )
        ]
    }

    private func phoneReturnKey(widthFactor: CGFloat = 2.1) -> KeySpec {
        KeySpec(
            title: returnTitle,
            action: .returnKey,
            widthFactor: widthFactor,
            isSpecial: true,
            showsPopup: false,
            fillStyle: returnFillStyle
        )
    }

    private func padReturnKey(widthFactor: CGFloat = 1.5) -> KeySpec {
        KeySpec(
            title: returnTitle,
            action: .returnKey,
            widthFactor: widthFactor,
            isSpecial: true,
            showsPopup: false,
            systemImage: "return",
            symbolPointSize: 18,
            titleAnchor: .bottomTrailing,
            fillStyle: returnFillStyle
        )
    }

    private func padSwitchToLetters() -> KeySpec {
        // 数字/符号页：中文回字母标「五笔」，英文标 ABC
        let title = isEnglishMode ? "ABC" : "五笔"
        return KeySpec(
            title: title,
            action: .switchToLetters,
            widthFactor: 1.15,
            isSpecial: true,
            showsPopup: false
        )
    }
}

extension SystemLikeKeyboardView: CandidateBarViewDelegate {
    func candidateBar(_ bar: CandidateBarView, didSelect index: Int) {
        hideExpandPanel()
        candidateDelegate?.keyboardView(self, didSelectCandidate: index)
    }

    func candidateBarDidTapExpand(_ bar: CandidateBarView) {
        candidateDelegate?.keyboardViewDidTapExpandCandidates(self)
    }

    func candidateBarDidTapCode(_ bar: CandidateBarView) {
        hideExpandPanel()
        candidateDelegate?.keyboardViewDidTapCode(self)
    }

    func candidateBarDidTapAddWord(_ bar: CandidateBarView) {
        hideExpandPanel()
        candidateDelegate?.keyboardViewDidTapAddWord(self)
    }

    func candidateBarDidTapRank(_ bar: CandidateBarView) {
        hideExpandPanel()
        candidateDelegate?.keyboardViewDidTapRankCandidates(self)
    }

    func candidateBarDidCancelAddWord(_ bar: CandidateBarView) {
        hideExpandPanel()
        candidateDelegate?.keyboardViewDidCancelAddWord(self)
    }

    func candidateBarDidSaveAddWord(_ bar: CandidateBarView) {
        hideExpandPanel()
        candidateDelegate?.keyboardViewDidSaveAddWord(self)
    }

    func candidateBar(_ bar: CandidateBarView, didChangeAddWordEditingCode editingCode: Bool) {
        candidateDelegate?.keyboardView(self, didChangeAddWordEditingCode: editingCode)
    }

    func candidateBarDidFinishPickingHanzi(_ bar: CandidateBarView, text: String) {
        candidateDelegate?.keyboardViewDidFinishPickingHanzi(self, text: text)
    }
}

extension SystemLikeKeyboardView: CandidateExpandPanelDelegate {
    func expandPanel(_ panel: CandidateExpandPanelView, didSelect index: Int) {
        candidateDelegate?.keyboardView(self, didSelectExpandedCandidate: index)
    }

    func expandPanelDidClose(_ panel: CandidateExpandPanelView) {
        hideExpandPanel()
    }
}

extension SystemLikeKeyboardView: CandidateRankPanelDelegate {
    func rankPanel(_ panel: CandidateRankPanelView, didDropFrom source: Int, to target: Int) {
        candidateDelegate?.keyboardView(self, didReorderCandidateFrom: source, to: target)
    }

    func rankPanelDidFinish(_ panel: CandidateRankPanelView) {
        candidateDelegate?.keyboardViewDidFinishRanking(self)
    }
}
