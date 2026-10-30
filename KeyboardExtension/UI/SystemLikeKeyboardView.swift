import UIKit

protocol SystemLikeKeyboardViewDelegate: AnyObject {
    /// 触摸刚落入键区时立即反馈，必须早于键值和词条处理
    func keyboardViewDidTouchKey(_ view: SystemLikeKeyboardView)
    func keyboardView(_ view: SystemLikeKeyboardView, didTap key: KeyAction)
    func keyboardViewDidBeginDeleteRepeat(_ view: SystemLikeKeyboardView)
    func keyboardViewDidEndDeleteRepeat(_ view: SystemLikeKeyboardView)
    /// 空格长按滑移：按字符偏移移动光标
    func keyboardView(_ view: SystemLikeKeyboardView, didMoveCursorBy offset: Int)
    /// 同码列表面板改变高度，键盘整体加高，按键区保持原高
    func keyboardView(_ view: SystemLikeKeyboardView, didChangeContentHeight height: CGFloat)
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
    // 特殊键最大宽度 = 普通键 × 该倍数；据此反推普通正方形边长
    static let padMaxSpecialMultiple: CGFloat = 2.5
    // 方键缩小后横屏边缘键需要更长，放宽上限
    static let padLandscapeMaxSpecialMultiple: CGFloat = 3.0
    // 方键相对理论边长再收一档；横屏更小，竖屏几乎不动
    static let padPortraitSquareScale: CGFloat = 0.97
    static let padLandscapeSquareScale: CGFloat = 0.88
    // 宽度低于短边该比例时视为浮动/窄分屏，沿用手机键位
    static let padExpandedWidthRatio: CGFloat = 0.55

    // 展开键盘是否横屏（宽明显大于短边）
    static func padIsLandscape(keyboardWidth: CGFloat) -> Bool {
        let shortSide = min(UIScreen.main.bounds.width, UIScreen.main.bounds.height)
        return keyboardWidth > shortSide * 1.05
    }

    static func padSquareScale(keyboardWidth: CGFloat) -> CGFloat {
        padIsLandscape(keyboardWidth: keyboardWidth) ? padLandscapeSquareScale : padPortraitSquareScale
    }

    static func padSpecialMultiple(keyboardWidth: CGFloat) -> CGFloat {
        padIsLandscape(keyboardWidth: keyboardWidth) ? padLandscapeMaxSpecialMultiple : padMaxSpecialMultiple
    }

    /// iPad 键区度量：普通键正方形，四向间隙一致
    struct PadLayoutMetrics {
        let gap: CGFloat
        let unit: CGFloat
        let contentWidth: CGFloat
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        let maxSpecialMultiple: CGFloat
        var faceInsets: UIEdgeInsets {
            let half = gap / 2
            return UIEdgeInsets(top: half, left: half, bottom: half, right: half)
        }
        var keyAreaHeight: CGFloat { verticalPadding * 2 + unit * 4 }
        // 正方形键占行宽比例（相对键区内容宽）
        var squareWidthRatio: CGFloat { unit / contentWidth }
        // 特殊键格子宽：使可见键面 = 普通键面 × 倍数（扣除等距 gap）
        var maxSpecialWidthRatio: CGFloat {
            let squareFace = max(unit - gap, 1)
            let specialCell = maxSpecialMultiple * squareFace + gap
            return specialCell / contentWidth
        }
    }

    // 尚未量到键盘宽度时，用屏幕宽度估算
    static var preferredHeight: CGFloat {
        preferredHeight(keyboardWidth: UIScreen.main.bounds.width)
    }

    // 13 寸键面：字母行仍是正方形单元；顶排数字行更矮（键面高约为字母的 44/58）
    struct Pad13LayoutMetrics {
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
        // 顶排 + 三行字母 + 底栏
        var keyAreaHeight: CGFloat { verticalPadding * 2 + numberRowHeight + letterRowHeight * 4 }
    }

    // 与系统 13 寸网格对齐：13 个方键 + 删除/Tab（108/70）
    static let pad13Columns: CGFloat = 13 + 108.0 / 70.0
    static let pad13TabUnits: CGFloat = 108.0 / 70.0
    static let pad13SideUnits: CGFloat = 124.0 / 70.0
    static let pad13ShiftUnits: CGFloat = 159.0 / 70.0
    static let pad13NumberFaceRatio: CGFloat = 44.0 / 58.0
    // Q 行字母区相对 Tab 设计起点再左移（方键格）
    static let pad13QRowLeftNudge: CGFloat = 0.25
    // 13 寸 / 12.9 寸短边约 1024–1032pt；11 寸及更小仍用四行
    static let pad13MinimumShortSide: CGFloat = 1000

    // 是否使用 iPad 系统式展开键位（浮动键盘仍用手机布局）
    static func usesPadKeyLayout(keyboardWidth: CGFloat) -> Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        let shortSide = min(UIScreen.main.bounds.width, UIScreen.main.bounds.height)
        return keyboardWidth >= shortSide * padExpandedWidthRatio
    }

    // 仅 13 寸展开键盘走五排系统键面
    static func usesPad13KeyLayout(keyboardWidth: CGFloat) -> Bool {
        guard usesPadKeyLayout(keyboardWidth: keyboardWidth) else { return false }
        let shortSide = min(UIScreen.main.bounds.width, UIScreen.main.bounds.height)
        return shortSide >= pad13MinimumShortSide
    }

    static func pad13LayoutMetrics(keyboardWidth: CGFloat) -> Pad13LayoutMetrics {
        let gap = max(6, min(10, (keyboardWidth / 140).rounded()))
        // 只留缝宽外边距，不整体缩键盘；方键变小后余量给两侧功能键
        let horizontalPadding = gap / 2
        let verticalPadding = gap / 2
        let contentWidth = max(keyboardWidth - horizontalPadding * 2, pad13Columns * (gap + 1))
        let unit = (contentWidth / pad13Columns) * padSquareScale(keyboardWidth: keyboardWidth)
        let letterFace = max(unit - gap, 1)
        // 数字键面更矮，宽度仍跟字母方键一致
        let numberRowHeight = letterFace * pad13NumberFaceRatio + gap
        return Pad13LayoutMetrics(
            gap: gap,
            unit: max(unit, gap + 1),
            contentWidth: contentWidth,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            numberRowHeight: numberRowHeight
        )
    }

    // 11 寸：主字母区 10 方键居中；两侧功能键吃余量拉长
    // 方键边长按「Z 行左键顶到约 2.5×」反推： (W−10u)/2 + u = 2.5×(u−gap)+gap ⇒ u = (W + 3×gap) / 13
    static func padLayoutMetrics(keyboardWidth: CGFloat) -> PadLayoutMetrics {
        let gap = max(6, min(10, (keyboardWidth / 140).rounded()))
        // 左右各留 gap/2，加上键面 inset gap/2，边缘到键面视觉间距 = gap
        let horizontalPadding = gap / 2
        let verticalPadding = gap / 2
        let slots: CGFloat = 13
        let contentWidth = max(keyboardWidth - horizontalPadding * 2, slots * (gap + 1))
        // 方键再收一点；横屏收得更多，余量给边缘功能键拉长
        let unit = ((contentWidth + 3 * gap) / slots) * padSquareScale(keyboardWidth: keyboardWidth)
        return PadLayoutMetrics(
            gap: gap,
            unit: max(unit, gap + 1),
            contentWidth: contentWidth,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            maxSpecialMultiple: padSpecialMultiple(keyboardWidth: keyboardWidth)
        )
    }

    // 首行 10 方键居中后的左侧起点（相对内容宽）
    private static func padCenteredLetterBase(squareWidthRatio u: CGFloat) -> CGFloat {
        max(0, (1 - 10 * u) / 2)
    }

    // 相对首行字母块起点的错位（单位：方键格）；对齐实体键盘：A 在 Q/W 缝，Z 在 A/S 缝
    private static func padStaggerUnits(rowIndex: Int) -> CGFloat {
        switch rowIndex {
        case 1: return 0.5 // A 行：半格
        case 2: return 1.0 // Z 行：再半格，相对 Q 共一格
        default: return 0
        }
    }

    // Magic Keyboard：空格对齐 Z 行 C…M（相对字母起点偏 2 格，共 5 格）
    private static let padSpaceLetterOffset: CGFloat = 2
    private static let padSpaceLetterCount: CGFloat = 5

    // iPad 展开：行高 = 正方形单元边长；13 寸多一行矮数字键；窄键盘退回手机高度
    static func preferredHeight(keyboardWidth: CGFloat) -> CGFloat {
        guard usesPadKeyLayout(keyboardWidth: keyboardWidth) else { return phoneHeight }
        if usesPad13KeyLayout(keyboardWidth: keyboardWidth) {
            let metrics = pad13LayoutMetrics(keyboardWidth: keyboardWidth)
            return (candidateBarHeight + metrics.keyAreaHeight).rounded()
        }
        let metrics = padLayoutMetrics(keyboardWidth: keyboardWidth)
        return (candidateBarHeight + metrics.keyAreaHeight).rounded()
    }

    /// 按键区高度随键盘宽度变化，同码列表多出来的高度加在上面
    var contentHeight: CGFloat {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        // 拨号盘强制四行方键高度，避免 13 寸五排高度把 3×3 撑得过大
        let base: CGFloat = {
            if page == .numpad, Self.usesPadKeyLayout(keyboardWidth: width) {
                let metrics = Self.padLayoutMetrics(keyboardWidth: width)
                return (Self.candidateBarHeight + metrics.keyAreaHeight).rounded()
            }
            return Self.preferredHeight(keyboardWidth: width)
        }()
        return base + max(0, sameCodeHeightConstraint?.constant ?? 0)
    }

    // 开启系统按键音（配合 UIDevice.playInputClick）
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
    private var isShifted = false
    private var isCapsLocked = false
    /// Command 已闩住，下一记按键带 Super 修饰
    private(set) var isCommandLatched = false
    /// 中文下 Shift/Caps：按键应直接上屏大写（贴近 Rime Caps 行为）
    var isUppercaseChordActive: Bool { isShifted || isCapsLocked }
    /// 用于判定双击 shift
    private var lastShiftTapAt: CFTimeInterval = 0
    private var returnTitle = "换行"
    private var keyViews: [KeyCapView] = []
    private var keyGridRows: [[(minX: CGFloat, maxX: CGFloat, key: KeyCapView)]] = []
    private var activeTouches: [ObjectIdentifier: KeyCapView] = [:]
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
        for touch in touches {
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
        delegate?.keyboardView(self, didChangeContentHeight: contentHeight)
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

    func setPage(_ page: KeyboardPage) {
        guard self.page != page else { return }
        self.page = page
        if page != .letters {
            isShifted = false
            isCapsLocked = false
        }
        clearCommandLatch()
        reloadKeys()
        // 拨号盘与 13 寸五排高度不同，换页后同步宿主高度
        delegate?.keyboardView(self, didChangeContentHeight: contentHeight)
    }

    /// 切换中英文
    func toggleLanguage() {
        isEnglishMode.toggle()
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
                    symbolPointSize: 17,
                    // 保持左右 Shift 贴底侧对齐
                    titleAnchor: key.spec.titleAnchor
                ))
            default:
                break
            }
        }
        if usesPad13KeyLayoutNow {
            // 13 寸：Shift 时上符与主键对调
            refreshPad13StackedKeys()
        } else if usesPadKeyLayoutNow, !isEnglishMode {
            // 中文 iPad：Shift 时 ，。 与 !? 对调，贴近系统
            refreshPadChinesePunctuationKeys()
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

    // 中文未按 Shift：，/! 。/?；按下后主次对调
    private func refreshPadChinesePunctuationKeys() {
        let shifted = isShifted || isCapsLocked
        for key in keyViews {
            guard case .character(let value) = key.spec.action else { continue }
            let pair: (String, String)?
            switch value {
            case "，", "!":
                pair = shifted ? ("!", "，") : ("，", "!")
            case "。", "?":
                pair = shifted ? ("?", "。") : ("。", "?")
            case ",", "!":
                // 兼容半角
                pair = shifted ? ("!", ",") : (",", "!")
            case ".", "?":
                pair = shifted ? ("?", ".") : (".", "?")
            default:
                pair = nil
            }
            guard let pair else { continue }
            key.apply(spec: KeySpec(
                title: pair.0,
                action: .character(pair.0),
                widthFactor: key.spec.widthFactor,
                isSpecial: false,
                showsPopup: false,
                secondaryTitle: pair.1
            ))
        }
    }

    func updateReturnKey(_ title: String) {
        returnTitle = title
        let pad = usesPadKeyLayoutNow
        if page == .letters || page == .numbers || page == .symbols || page == .numpad {
            for key in keyViews where key.spec.action == .returnKey {
                if pad {
                    // iPad 回车用图标，贴右下；保留当前行宽（13 寸侧键更宽）
                    key.apply(spec: padReturnKey(widthFactor: key.spec.widthFactor))
                } else {
                    key.apply(spec: KeySpec(
                        title: title,
                        action: .returnKey,
                        widthFactor: 2.1,
                        isSpecial: true,
                        showsPopup: false
                    ))
                }
            }
        }
    }

    private var usesPadKeyLayoutNow: Bool {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        return Self.usesPadKeyLayout(keyboardWidth: width)
    }

    private var usesPad13KeyLayoutNow: Bool {
        // 拨号盘统一四行方键布局，不走 13 寸五排网格
        guard page != .numpad else { return false }
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        return Self.usesPad13KeyLayout(keyboardWidth: width)
    }

    private func reloadKeys() {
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
        let metrics = Self.pad13LayoutMetrics(keyboardWidth: width)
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
            let padding: CGFloat
            let unit: CGFloat
            if pad13 {
                let metrics = Self.pad13LayoutMetrics(keyboardWidth: width)
                padding = metrics.horizontalPadding
                unit = metrics.unit
            } else {
                let metrics = Self.padLayoutMetrics(keyboardWidth: width)
                padding = metrics.horizontalPadding
                unit = metrics.unit
            }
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
        if usesPad13KeyLayoutNow {
            let metrics = Self.pad13LayoutMetrics(keyboardWidth: width)
            insets = metrics.faceInsets
            let face = metrics.unit - metrics.gap
            letter = min(28, max(22, (face * 0.36).rounded()))
            wide = max(16, (letter * 0.72).rounded())
            radius = min(10, max(6.5, (face * 0.12).rounded()))
        } else if page == .numpad {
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
            let metrics = Self.padLayoutMetrics(keyboardWidth: width)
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
        if usesPad13KeyLayoutNow {
            // 13 寸：Q/A/Z 行保留实物错位；顶排/底栏等走另一套
            layoutPad13Row(specs, rowIndex: rowIndex, in: container)
        } else if usesPadKeyLayoutNow, page == .numpad {
            layoutEqualWidthRow(specs, in: container)
        } else if usesPadKeyLayoutNow {
            // 11 寸字母/符号：主区居中 + 行错位；两侧功能键拉长
            layoutPadRow(specs, rowIndex: rowIndex, in: container)
        } else if page == .numpad {
            layoutEqualWidthRow(specs, in: container)
        } else if page == .letters, rowIndex <= 2 {
            // 手机字母页前三行：字母键统一为宽度 1/10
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

        if usesPad13KeyLayoutNow {
            // 与 layoutPad13Row 同一套：方键固定宽，边缘功能键吃余量
            widths = pad13RowWidthRatios(specs: specs, rowIndex: rowIndex)
            if let last = widths.indices.last {
                let used = widths.dropLast().reduce(CGFloat(0), +)
                widths[last] = max(0, 1 - used)
            }
        } else if page == .numpad {
            let unit = 1.0 / CGFloat(max(specs.count, 1))
            widths = specs.map { _ in unit }
        } else if usesPadKeyLayoutNow {
            // 与 layoutPadRow 同一套：居中主区 + 错位
            widths = padRowWidthRatios(specs: specs, rowIndex: rowIndex)
        } else if page == .letters, rowIndex <= 2 {
            let unit: CGFloat = 0.1
            cursor = rowIndex == 1 ? unit * 0.5 : 0
            let letterCount = specs.filter {
                if case .character = $0.action { return true }
                return false
            }.count
            let specialCount = specs.count - letterCount
            let specialWidth = rowIndex == 2 && specialCount > 0
                ? (1 - CGFloat(letterCount) * unit) / CGFloat(specialCount)
                : unit
            widths = specs.map {
                if case .character = $0.action { return unit }
                return specialWidth
            }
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

    private func padRowWidthRatios(specs: [KeySpec], rowIndex: Int) -> [CGFloat] {
        let metrics = Self.padLayoutMetrics(
            keyboardWidth: bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        )
        let u = metrics.squareWidthRatio
        let maxSpecial = metrics.maxSpecialWidthRatio
        let squareIndices = specs.indices.filter { isPadSquareKey(specs[$0]) }

        // 底栏无方键：有空格则按 Magic Keyboard 对齐 C…M；否则按 weight 比例
        guard let firstSquare = squareIndices.first, let lastSquare = squareIndices.last else {
            if specs.contains(where: { isPadSpaceKey($0) }) {
                return padBottomRowWidthRatios(specs: specs)
            }
            let total = max(specs.reduce(CGFloat(0)) { $0 + max($1.widthFactor, 0.01) }, 0.01)
            let ratios = specs.map { max($0.widthFactor, 0.01) / total }
            return applyPadSpecialWidthCap(ratios: ratios, specs: specs, maxSpecial: maxSpecial)
        }

        let squareCount = squareIndices.count
        // 主字母区相对首行 10 方键居中；A/Z 再叠半格/一格错位；两侧功能键吃余量拉长
        let baseLeft = Self.padCenteredLetterBase(squareWidthRatio: u)
        let stagger = Self.padStaggerUnits(rowIndex: rowIndex)
        var letterStart = baseLeft + stagger * u
        let lettersWidth = CGFloat(squareCount) * u
        // 极窄时才回退，避免挤出右键
        if letterStart + lettersWidth > 1 {
            letterStart = max(0, 1 - lettersWidth - maxSpecial)
        }
        let letterEnd = letterStart + lettersWidth
        let rightWidth = max(0, 1 - letterEnd)
        let leftWidth = letterStart

        var ratios = [CGFloat](repeating: 0, count: specs.count)
        for i in squareIndices { ratios[i] = u }

        let leftIndices = Array(specs.indices.prefix(firstSquare))
        let rightIndices = Array(specs.indices.suffix(from: lastSquare + 1))
        distributePadFlexWidth(leftWidth, to: leftIndices, specs: specs, ratios: &ratios)
        distributePadFlexWidth(rightWidth, to: rightIndices, specs: specs, ratios: &ratios)
        // 不封顶：居中后余量本就该给两侧功能键
        return ratios
    }

    // 同一侧多个特殊键时按 widthFactor 分宽度
    private func distributePadFlexWidth(
        _ width: CGFloat,
        to indices: [Int],
        specs: [KeySpec],
        ratios: inout [CGFloat]
    ) {
        guard !indices.isEmpty else { return }
        let total = max(indices.reduce(CGFloat(0)) { $0 + max(specs[$1].widthFactor, 0.01) }, 0.01)
        for i in indices {
            ratios[i] = width * (max(specs[i].widthFactor, 0.01) / total)
        }
    }

    // 底栏：空格固定占 C…M，左右剩余按 weight 分给功能键（含右侧预留空键）
    private func padBottomRowWidthRatios(specs: [KeySpec]) -> [CGFloat] {
        let metrics = Self.padLayoutMetrics(
            keyboardWidth: bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        )
        let u = metrics.squareWidthRatio
        // 与居中后的 Z 行同一基准：字母起点 base+1u，C 再 +2u → 空格宽 5u
        let row3LetterStart = Self.padCenteredLetterBase(squareWidthRatio: u)
            + Self.padStaggerUnits(rowIndex: 2) * u
        let spaceStart = row3LetterStart + Self.padSpaceLetterOffset * u
        let spaceWidth = Self.padSpaceLetterCount * u

        guard let spaceIdx = specs.firstIndex(where: { isPadSpaceKey($0) }) else {
            let total = max(specs.reduce(CGFloat(0)) { $0 + max($1.widthFactor, 0.01) }, 0.01)
            return specs.map { max($0.widthFactor, 0.01) / total }
        }

        var ratios = [CGFloat](repeating: 0, count: specs.count)
        ratios[spaceIdx] = spaceWidth
        let leftIndices = Array(specs.indices.prefix(spaceIdx))
        let rightIndices = Array(specs.indices.suffix(from: spaceIdx + 1))
        distributePadFlexWidth(spaceStart, to: leftIndices, specs: specs, ratios: &ratios)
        distributePadFlexWidth(max(0, 1 - spaceStart - spaceWidth), to: rightIndices, specs: specs, ratios: &ratios)
        // 不跑 2.5× 封顶，避免空格被撑偏、偏离 C–M
        return ratios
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

    // iPad 展开行：错位排布 + 方键固定宽
    private func layoutPadRow(_ specs: [KeySpec], rowIndex: Int, in container: UIView) {
        let ratios = padRowWidthRatios(specs: specs, rowIndex: rowIndex)
        var previous: KeyCapView?
        for (index, spec) in specs.enumerated() {
            // 单一信息的特殊键按所在侧贴底对齐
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
                // 末键贴右，吃掉舍入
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

    /// 字母键等宽：以全宽 / 10 为单元；第二行两侧各空半键；第三行 Shift/删格均分余量
    private func layoutUniformLetterRow(_ specs: [KeySpec], rowIndex: Int, in container: UIView) {
        let unit: CGFloat = 0.1
        let sidePad: CGFloat = (rowIndex == 1) ? unit * 0.5 : 0

        var previous: UIView?
        if sidePad > 0 {
            let pad = UIView()
            pad.isUserInteractionEnabled = false
            pad.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(pad)
            NSLayoutConstraint.activate([
                pad.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                pad.topAnchor.constraint(equalTo: container.topAnchor),
                pad.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                pad.widthAnchor.constraint(equalTo: container.widthAnchor, multiplier: sidePad)
            ])
            previous = pad
        }

        let letterCount = specs.filter {
            if case .character = $0.action { return true }
            return false
        }.count
        let specialWidth: CGFloat = {
            guard rowIndex == 2 else { return unit }
            let remain = 1 - CGFloat(letterCount) * unit
            let specials = specs.count - letterCount
            return specials > 0 ? remain / CGFloat(specials) : unit
        }()

        for (index, spec) in specs.enumerated() {
            let isLetter: Bool = {
                if case .character = spec.action { return true }
                return false
            }()
            let widthMult = isLetter ? unit : specialWidth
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

            // 末键后补右侧 pad（第二行）；只贴边，宽度由左侧合计自然剩出
            if index == specs.count - 1, sidePad > 0 {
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

    // 13 寸一行：中间方键固定边长，左右功能键分剩余宽度
    private func layoutPad13Row(_ specs: [KeySpec], rowIndex: Int, in container: UIView) {
        let ratios = pad13RowWidthRatios(specs: specs, rowIndex: rowIndex)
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

    private func pad13RowWidthRatios(specs: [KeySpec], rowIndex: Int) -> [CGFloat] {
        // 字母页 Q/A/Z 三行：Tab/侧键/Shift 网格 + 行错位，与实物键盘一致
        if page == .letters, (1...3).contains(rowIndex) {
            return pad13StaggeredRowWidthRatios(specs: specs, rowIndex: rowIndex)
        }
        return pad13FlexRowWidthRatios(specs: specs)
    }

    // 实物键盘错位：以 Tab 设计宽为 Q 行锚点；A/Z 再叠半格/一格；余量摊进本行方键
    private func pad13StaggeredRowWidthRatios(specs: [KeySpec], rowIndex: Int) -> [CGFloat] {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        let metrics = Self.pad13LayoutMetrics(keyboardWidth: width)
        let base = 1 / Self.pad13Columns
        let u = metrics.unit / metrics.contentWidth
        let tabAnchor = Self.pad13TabUnits * base
        let squareIndices = specs.indices.filter { isPadSquareKey(specs[$0]) }

        guard let firstSquare = squareIndices.first, let lastSquare = squareIndices.last else {
            let maxSpecial: CGFloat = {
                let squareFace = max(metrics.unit - metrics.gap, 1)
                let specialCell = Self.padSpecialMultiple(keyboardWidth: width) * squareFace + metrics.gap
                return specialCell / metrics.contentWidth
            }()
            let total = max(specs.reduce(CGFloat(0)) { $0 + max($1.widthFactor, 0.01) }, 0.01)
            let ratios = specs.map { max($0.widthFactor, 0.01) / total }
            return applyPadSpecialWidthCap(ratios: ratios, specs: specs, maxSpecial: maxSpecial)
        }

        let squareCount = squareIndices.count
        let lettersWidth = CGFloat(squareCount) * u
        let leftIndices = Array(specs.indices.prefix(firstSquare))
        let rightIndices = Array(specs.indices.suffix(from: lastSquare + 1))

        var letterStart = tabAnchor + Self.padStaggerUnits(rowIndex: rowIndex - 1) * u
        if rowIndex == 1 {
            letterStart = max(0, letterStart - Self.pad13QRowLeftNudge * u)
        }
        letterStart = min(max(letterStart, 0), max(0, 1 - lettersWidth))

        let leftWidth = letterStart
        let rightWidth = max(0, 1 - letterStart - lettersWidth)
        let squareSlack = max(0, 1 - leftWidth - lettersWidth - rightWidth)
        let squareUnit = u + squareSlack / CGFloat(squareCount)

        var ratios = [CGFloat](repeating: 0, count: specs.count)
        for i in squareIndices { ratios[i] = squareUnit }
        if !leftIndices.isEmpty {
            let each = leftWidth / CGFloat(leftIndices.count)
            for i in leftIndices { ratios[i] = each }
        }
        if !rightIndices.isEmpty {
            let each = rightWidth / CGFloat(rightIndices.count)
            for i in rightIndices { ratios[i] = each }
        }
        return ratios
    }

    // 顶排数字、符号页、底栏等：设计宽度 + 左右均分余量（不动 Q/A/Z）
    private func pad13FlexRowWidthRatios(specs: [KeySpec]) -> [CGFloat] {
        let width = bounds.width > 1 ? bounds.width : UIScreen.main.bounds.width
        let metrics = Self.pad13LayoutMetrics(keyboardWidth: width)
        let base = 1 / Self.pad13Columns
        let u = metrics.unit / metrics.contentWidth
        let maxSpecial: CGFloat = {
            let squareFace = max(metrics.unit - metrics.gap, 1)
            let specialCell = Self.padSpecialMultiple(keyboardWidth: width) * squareFace + metrics.gap
            return specialCell / metrics.contentWidth
        }()
        let squareIndices = specs.indices.filter { isPadSquareKey(specs[$0]) }

        guard let firstSquare = squareIndices.first, let lastSquare = squareIndices.last else {
            let total = max(specs.reduce(CGFloat(0)) { $0 + max($1.widthFactor, 0.01) }, 0.01)
            let ratios = specs.map { max($0.widthFactor, 0.01) / total }
            return applyPadSpecialWidthCap(ratios: ratios, specs: specs, maxSpecial: maxSpecial)
        }

        let lettersWidth = CGFloat(squareIndices.count) * u
        let leftIndices = Array(specs.indices.prefix(firstSquare))
        let rightIndices = Array(specs.indices.suffix(from: lastSquare + 1))

        func designRatio(for index: Int) -> CGFloat {
            max(specs[index].widthFactor, 0.01) * base
        }
        let leftDesign = leftIndices.reduce(CGFloat(0)) { $0 + designRatio(for: $1) }
        let rightDesign = rightIndices.reduce(CGFloat(0)) { $0 + designRatio(for: $1) }
        var slack = 1 - lettersWidth - leftDesign - rightDesign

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
            self.delegate?.keyboardViewDidTouchKey(self)
            // 字符键：键上方下三角指向被按键，替代字母气泡。HDR 按下高亮时键面已够醒目，不再画三角
            if keyView.spec.showsPopup,
               case .character = keyView.spec.action,
               !KeyPressEDR.isActive(on: self.window?.windowScene?.screen) {
                self.popup.show(above: keyView, in: self)
            }
            switch keyView.spec.action {
            case .character:
                // 有次要字符时等抬起，才能下滑选次要键
                if keyView.spec.secondaryTitle != nil { break }
                self.handleTap(keyView.spec, fromTouchDown: true)
            case .delete, .deleteForward:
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
                if let secondary = keyView.spec.secondaryTitle, keyView.shouldCommitSecondary {
                    // 下滑次要字符直出，避免数字进 Rime 被当成选词
                    self.delegate?.keyboardView(self, didTap: .literal(secondary))
                } else if keyView.spec.secondaryTitle != nil {
                    self.handleTap(keyView.spec, fromTouchDown: false)
                }
                // 无次要字符已在 touchDown 处理
            case .delete, .deleteForward:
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
        // 长按 123 / .?123 进入拨号数字页
        if case .switchToNumbers = key.spec.action {
            key.onActionLongPress = { [weak self] _ in
                guard let self else { return }
                self.popup.hide()
                self.delegate?.keyboardView(self, didTap: .switchToNumpad)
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
        if usesPad13KeyLayoutNow {
            switch page {
            case .letters: return pad13LetterLayout()
            case .numbers, .symbols: return pad13SymbolLayout()
            case .numpad: return padNumpadLayout()
            }
        }
        if usesPadKeyLayoutNow {
            switch page {
            case .letters: return padLetterLayout()
            case .numbers: return padNumberLayout()
            case .symbols: return padSymbolLayout()
            case .numpad: return padNumpadLayout()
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

    private func letterLayout() -> [[KeySpec]] {
        // 中文：键面始终大写；点 shift 后粗体。英文：随 shift/caps 变换大小写
        let upperDisplay = isEnglishMode ? (isShifted || isCapsLocked) : true
        let letterWeight: UIFont.Weight = (!isEnglishMode && (isShifted || isCapsLocked)) ? .bold : .regular
        func chars(_ s: String) -> [KeySpec] {
            s.map { c in
                let raw = String(c)
                let text = upperDisplay ? raw.uppercased() : raw.lowercased()
                let payload = isEnglishMode ? text : raw.lowercased()
                return KeySpec(title: text, action: .character(payload), titleWeight: letterWeight)
            }
        }
        let shiftImage = (isShifted || isCapsLocked) ? "shift.fill" : "shift"
        return [
            chars("qwertyuiop"),
            chars("asdfghjkl"),
            [KeySpec(
                title: "⇧",
                action: .shift,
                widthFactor: 1.5,
                isSpecial: true,
                showsPopup: false,
                systemImage: shiftImage,
                showsCornerDot: isCapsLocked,
                symbolPointSize: 17
            )]
                + chars("zxcvbnm")
                + [KeySpec(
                    title: "⌫",
                    action: .delete,
                    widthFactor: 1.5,
                    isSpecial: true,
                    showsPopup: false,
                    systemImage: "delete.left",
                    symbolPointSize: 22
                )],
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
        return [
            chars(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]),
            chars(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""]),
            [KeySpec(title: "#+=", action: .switchToSymbols, widthFactor: 1.5, isSpecial: true, showsPopup: false)]
                + chars([".", ",", "?", "!", "'"])
                + [KeySpec(
                    title: "⌫",
                    action: .delete,
                    widthFactor: 1.5,
                    isSpecial: true,
                    showsPopup: false,
                    systemImage: "delete.left",
                    symbolPointSize: 22
                )],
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
        return [
            chars(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="]),
            chars(["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"]),
            [KeySpec(title: "123", action: .switchToNumbers, widthFactor: 1.5, isSpecial: true, showsPopup: false)]
                + chars([".", ",", "?", "!", "'"])
                + [KeySpec(
                    title: "⌫",
                    action: .delete,
                    widthFactor: 1.5,
                    isSpecial: true,
                    showsPopup: false,
                    systemImage: "delete.left",
                    symbolPointSize: 22
                )],
            phoneBottomRow(leadingSwitch: KeySpec(
                title: "ABC",
                action: .switchToLetters,
                widthFactor: 1.4,
                isSpecial: true,
                showsPopup: false
            ))
        ]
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
        let ret = KeySpec(
            title: returnTitle,
            action: .returnKey,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false
        )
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
                KeySpec(title: returnTitle, action: .returnKey, widthFactor: 2.1, isSpecial: true, showsPopup: false)
            ]
        }
        return [
            leadingSwitch,
            KeySpec(title: langTitle, action: .toggleLanguage, widthFactor: 1.1, isSpecial: true, showsPopup: false),
            KeySpec(title: "", action: .space, widthFactor: 5.2, isSpecial: false, showsPopup: false),
            KeySpec(title: returnTitle, action: .returnKey, widthFactor: 2.1, isSpecial: true, showsPopup: false)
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

    // MARK: - iPad 13 寸：五排，字母正方形，顶排数字更矮

    private func pad13LetterLayout() -> [[KeySpec]] {
        let upperDisplay = isEnglishMode ? (isShifted || isCapsLocked) : true
        let letterWeight: UIFont.Weight = (!isEnglishMode && (isShifted || isCapsLocked)) ? .bold : .regular
        let shiftImage = (isShifted || isCapsLocked) ? "shift.fill" : "shift"

        // 字母主键不加次要字符，数字和标点在独立键上
        func letter(_ raw: String) -> KeySpec {
            let text = upperDisplay ? raw.uppercased() : raw.lowercased()
            let payload = isEnglishMode ? text : raw.lowercased()
            return KeySpec(
                title: text,
                action: .character(payload),
                widthFactor: 1,
                showsPopup: false,
                titleWeight: letterWeight
            )
        }
        func shiftKey() -> KeySpec {
            KeySpec(
                title: "",
                action: .shift,
                widthFactor: Self.pad13ShiftUnits,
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
        // 已处于 Shift 时直接摆上符，避免重建后还要再刷一次
        func stacked(_ pair: (String, String)) -> KeySpec {
            pad13Stacked(
                showShifted ? pair.1 : pair.0,
                showShifted ? pair.0 : pair.1
            )
        }

        return [
            numberPairs.map(stacked) + [pad13ForwardDeleteKey(), pad13DeleteKey()],
            [pad13TabKey()]
                + Array("qwertyuiop").map { letter(String($0)) }
                + qRight.map(stacked),
            [pad13LanguageKey()]
                + Array("asdfghjkl").map { letter(String($0)) }
                + aRight.map(stacked)
                + [padReturnKey(widthFactor: Self.pad13SideUnits)],
            [shiftKey()]
                + Array("zxcvbnm").map { letter(String($0)) }
                + zRight.map(stacked)
                + [shiftKey()],
            pad13BottomRow(switchTitle: ".?123", switchAction: .switchToNumbers)
        ]
    }

    // 对齐系统 .?123 页：顶排仍是矮键，底栏回到字母
    private func pad13SymbolLayout() -> [[KeySpec]] {
        func key(_ title: String, _ width: CGFloat = 1) -> KeySpec {
            KeySpec(title: title, action: .character(title), widthFactor: width, showsPopup: false)
        }
        let flex = (Self.pad13Columns - Self.pad13ShiftUnits) / 12
        let back = pad13BackKey(widthFactor: Self.pad13SideUnits)
        let wideBack = pad13BackKey(widthFactor: Self.pad13ShiftUnits)
        return [
            [".", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "<", ">"].map { key($0) }
                + [pad13ForwardDeleteKey(), pad13DeleteKey()],
            [pad13TabKey()]
                + ["[", "]", "{", "}", "#", "%", "^", "*", "+", "=", "\\", "|", "-"].map { key($0) },
            [back]
                + ["-", "/", ":", ";", "(", ")", "¥", "&", "@", "'", "$"].map { key($0) }
                + [padReturnKey(widthFactor: Self.pad13SideUnits)],
            [wideBack]
                + ["^^", "…", "。", ",", "、", "?", "!", "~", "“", "”", "「", "」"].map { key($0, flex) },
            pad13BottomRow(
                switchTitle: isEnglishMode ? "ABC" : "五笔",
                switchAction: .switchToLetters
            )
        ]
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
            widthFactor: Self.pad13TabUnits,
            isSpecial: true,
            showsPopup: false,
            systemImage: "arrow.right.to.line",
            symbolPointSize: 16
        )
    }

    private func pad13ForwardDeleteKey() -> KeySpec {
        KeySpec(
            title: "del",
            action: .deleteForward,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false,
            locksTitleAnchor: true
        )
    }

    private func pad13DeleteKey() -> KeySpec {
        KeySpec(
            title: "",
            action: .delete,
            widthFactor: 1,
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
            widthFactor: Self.pad13SideUnits,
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

    // 底栏：左右功能区分组等宽（各 6 份），空格居中占 6 份
    private func pad13BottomRow(switchTitle: String, switchAction: KeyAction) -> [KeySpec] {
        let spaceBadge = isEnglishMode ? nil : "五"
        let sideUnit: CGFloat = 3
        let leftUnit: CGFloat = needsInputModeSwitchKey ? 2 : sideUnit
        var keys: [KeySpec] = []
        if needsInputModeSwitchKey {
            keys.append(KeySpec(
                title: "",
                action: .nextInputMode,
                widthFactor: leftUnit,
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
            widthFactor: leftUnit,
            isSpecial: true,
            showsPopup: false,
            locksTitleAnchor: true
        ))
        keys.append(KeySpec(
            title: "⌘",
            action: .command,
            widthFactor: leftUnit,
            isSpecial: true,
            showsPopup: false,
            locksTitleAnchor: true
        ))
        keys.append(KeySpec(
            title: "",
            action: .space,
            widthFactor: 6,
            showsPopup: false,
            badgeTitle: spaceBadge
        ))
        keys.append(KeySpec(
            title: switchTitle,
            action: switchAction,
            widthFactor: sideUnit,
            isSpecial: true,
            showsPopup: false,
            locksTitleAnchor: true
        ))
        keys.append(KeySpec(
            title: "",
            action: .dismiss,
            widthFactor: sideUnit,
            isSpecial: true,
            showsPopup: false,
            systemImage: "keyboard.chevron.compact.down",
            symbolPointSize: 18,
            locksTitleAnchor: true
        ))
        return keys
    }

    // MARK: - iPad 系统式展开布局（保留上方候选 toolbar）

    private func padLetterLayout() -> [[KeySpec]] {
        let upperDisplay = isEnglishMode ? (isShifted || isCapsLocked) : true
        let letterWeight: UIFont.Weight = (!isEnglishMode && (isShifted || isCapsLocked)) ? .bold : .regular
        let shiftImage = (isShifted || isCapsLocked) ? "shift.fill" : "shift"

        // 字母 + 次要字符；iPad 不弹气泡
        func letter(_ raw: String, secondary: String) -> KeySpec {
            let text = upperDisplay ? raw.uppercased() : raw.lowercased()
            let payload = isEnglishMode ? text : raw.lowercased()
            return KeySpec(
                title: text,
                action: .character(payload),
                widthFactor: 1,
                showsPopup: false,
                titleWeight: letterWeight,
                secondaryTitle: secondary
            )
        }
        func shiftKey() -> KeySpec {
            // 只用图标；布局时按左右侧自动贴左下/右下
            KeySpec(
                title: "",
                action: .shift,
                widthFactor: 1,
                isSpecial: true,
                showsPopup: false,
                systemImage: shiftImage,
                showsCornerDot: isCapsLocked,
                symbolPointSize: 17
            )
        }

        let row1 = [padTabKey()]
            + zip(Array("qwertyuiop").map(String.init), ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])
            .map { letter($0, secondary: $1) }
            + [padDeleteKey()]

        let row2Mids: [KeySpec]
        let row3Mids: [KeySpec]
        if isEnglishMode {
            row2Mids = [
                letter("a", secondary: "@"), letter("s", secondary: "#"), letter("d", secondary: "$"),
                letter("f", secondary: "&"), letter("g", secondary: "*"), letter("h", secondary: "("),
                letter("j", secondary: ")"), letter("k", secondary: "'"), letter("l", secondary: "\"")
            ]
            row3Mids = [
                letter("z", secondary: "%"), letter("x", secondary: "-"), letter("c", secondary: "+"),
                letter("v", secondary: "="), letter("b", secondary: "/"), letter("n", secondary: ";"),
                letter("m", secondary: ":"),
                KeySpec(title: ",", action: .character(","), showsPopup: false, secondaryTitle: "!"),
                KeySpec(title: ".", action: .character("."), showsPopup: false, secondaryTitle: "?")
            ]
        } else {
            // 中文：货币/引号与顿号等贴近系统中文 iPad 键位
            row2Mids = [
                letter("a", secondary: "@"), letter("s", secondary: "#"), letter("d", secondary: "¥"),
                letter("f", secondary: "/"), letter("g", secondary: "("), letter("h", secondary: ")"),
                letter("j", secondary: "“"), letter("k", secondary: "”"), letter("l", secondary: "'")
            ]
            let shifted = isShifted || isCapsLocked
            row3Mids = [
                letter("z", secondary: "%"), letter("x", secondary: "-"), letter("c", secondary: "~"),
                letter("v", secondary: "…"), letter("b", secondary: "、"), letter("n", secondary: ";"),
                letter("m", secondary: ":"),
                KeySpec(
                    title: shifted ? "!" : "，",
                    action: .character(shifted ? "!" : "，"),
                    showsPopup: false,
                    secondaryTitle: shifted ? "，" : "!"
                ),
                KeySpec(
                    title: shifted ? "?" : "。",
                    action: .character(shifted ? "?" : "。"),
                    showsPopup: false,
                    secondaryTitle: shifted ? "。" : "?"
                )
            ]
        }

        return [
            row1,
            [padLanguageKey()] + row2Mids + [padReturnKey()],
            [shiftKey()] + row3Mids + [shiftKey()],
            padBottomRow(
                leadingSwitch: padSwitchToNumbers(),
                trailingSwitch: padSwitchToNumbers()
            )
        ]
    }

    private func padNumberLayout() -> [[KeySpec]] {
        func key(_ primary: String, _ secondary: String?) -> KeySpec {
            KeySpec(
                title: primary,
                action: .character(primary),
                widthFactor: 1,
                showsPopup: false,
                secondaryTitle: secondary
            )
        }
        let sideLeft = padSwitchToSymbols(anchor: .bottomLeading)
        let sideRight = padSwitchToSymbols(anchor: .bottomTrailing)
        let row1: [KeySpec] = [padTabKey()] + [
            key("1", "^"), key("2", "-"), key("3", "|"), key("4", "\\"), key("5", "<"),
            key("6", ">"), key("7", "{"), key("8", "}"), key("9", ","), key("0", ".")
        ] + [padDeleteKey()]

        let row2Mids: [KeySpec]
        let row3Mids: [KeySpec]
        if isEnglishMode {
            row2Mids = [
                key("@", "&"), key("#", "$"), key("$", "€"), key("/", "*"), key("(", "["),
                key(")", "]"), key("'", "\""), key("\"", "'"), key(".", ":")
            ]
            row3Mids = [
                key("%", "`"), key("-", "—"), key("~", "+"), key("…", "="), key(":", ";"),
                key(";", "_"), key("!", "?"), key("?", "!"), key(",", ".")
            ]
        } else {
            row2Mids = [
                key("@", "&"), key("#", "$"), key("¥", "€"), key("/", "*"), key("(", "["),
                key(")", "]"), key("“", "「"), key("”", "」"), key("'", "·")
            ]
            row3Mids = [
                key("%", "^^"), key("-", "—"), key("~", "+"), key("…", "="), key("、", "_"),
                key(";", "«"), key(":", "»"), key("，", "!"), key("。", "?")
            ]
        }

        return [
            row1,
            [padBlankSideKey()] + row2Mids + [padReturnKey()],
            [sideLeft] + row3Mids + [sideRight],
            padBottomRow(
                leadingSwitch: padSwitchToLetters(),
                trailingSwitch: padSwitchToLetters()
            )
        ]
    }

    private func padSymbolLayout() -> [[KeySpec]] {
        func key(_ primary: String) -> KeySpec {
            KeySpec(title: primary, action: .character(primary), widthFactor: 1, showsPopup: false)
        }
        // 符号页两侧是「123」，不是字母页的「.?123」
        let sideLeft = KeySpec(
            title: "123",
            action: .switchToNumbers,
            widthFactor: 1.5,
            isSpecial: true,
            showsPopup: false,
            titleAnchor: .bottomLeading
        )
        let sideRight = KeySpec(
            title: "123",
            action: .switchToNumbers,
            widthFactor: 1.5,
            isSpecial: true,
            showsPopup: false,
            titleAnchor: .bottomTrailing
        )
        return [
            [padTabKey()]
                + ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"].map(key)
                + [padDeleteKey()],
            [padBlankSideKey()]
                + ["€", "£", "¥", "_", "^", "[", "]", "{", "}"].map(key)
                + [padReturnKey()],
            [sideLeft]
                + ["§", "|", "~", "…", "\\", "<", ">", "!", "?"].map(key)
                + [sideRight],
            padBottomRow(
                leadingSwitch: padSwitchToLetters(),
                trailingSwitch: padSwitchToLetters()
            )
        ]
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

    private func padTabKey() -> KeySpec {
        KeySpec(
            title: "",
            action: .tab,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false,
            systemImage: "arrow.right.to.line",
            symbolPointSize: 16
        )
    }

    private func padBlankSideKey() -> KeySpec {
        KeySpec(
            title: "",
            action: .noop,
            widthFactor: 1.5,
            isSpecial: true,
            showsPopup: false
        )
    }

    private func padLanguageKey() -> KeySpec {
        // 中文页显示 abc；英文页显示五笔，贴左下
        let title = isEnglishMode ? "五笔" : "abc"
        return KeySpec(
            title: title,
            action: .toggleLanguage,
            widthFactor: 1.5,
            isSpecial: true,
            showsPopup: false,
            titleAnchor: .bottomLeading
        )
    }

    private func padDeleteKey() -> KeySpec {
        KeySpec(
            title: "⌫",
            action: .delete,
            widthFactor: 1,
            isSpecial: true,
            showsPopup: false,
            systemImage: "delete.left",
            symbolPointSize: 22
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
            titleAnchor: .bottomTrailing
        )
    }

    private func padSwitchToNumbers() -> KeySpec {
        KeySpec(
            title: ".?123",
            action: .switchToNumbers,
            widthFactor: 1.15,
            isSpecial: true,
            showsPopup: false,
            titleAnchor: .center
        )
    }

    private func padSwitchToSymbols(anchor: KeyTitleAnchor = .bottomLeading) -> KeySpec {
        KeySpec(
            title: "#+=",
            action: .switchToSymbols,
            widthFactor: 1.5,
            isSpecial: true,
            showsPopup: false,
            titleAnchor: anchor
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

    private func padDismissKey() -> KeySpec {
        KeySpec(
            title: "",
            action: .dismiss,
            widthFactor: 1.4,
            isSpecial: true,
            showsPopup: false,
            systemImage: "keyboard.chevron.compact.down",
            symbolPointSize: 18
        )
    }

    // 底栏：地球 · .?123 · 空格(C…M) · 预留空键 · 对称切换 · 收起
    private func padBottomRow(leadingSwitch: KeySpec, trailingSwitch: KeySpec) -> [KeySpec] {
        let spaceBadge = isEnglishMode ? nil : "五"
        // 功能未定，先占 Magic Keyboard 话筒位
        let reservedKey = KeySpec(
            title: "",
            action: .noop,
            widthFactor: 1.4,
            isSpecial: true,
            showsPopup: false
        )
        var keys: [KeySpec] = []
        if needsInputModeSwitchKey {
            keys.append(nextInputModeKey(widthFactor: 1.4))
        }
        keys.append(contentsOf: [
            KeySpec(
                title: leadingSwitch.title,
                action: leadingSwitch.action,
                widthFactor: 1.4,
                isSpecial: true,
                showsPopup: false,
                titleAnchor: leadingSwitch.titleAnchor
            ),
            KeySpec(
                title: "",
                action: .space,
                widthFactor: 5,
                isSpecial: false,
                showsPopup: false,
                badgeTitle: spaceBadge
            ),
            reservedKey,
            KeySpec(
                title: trailingSwitch.title,
                action: trailingSwitch.action,
                widthFactor: 1.4,
                isSpecial: true,
                showsPopup: false,
                titleAnchor: trailingSwitch.titleAnchor
            ),
            padDismissKey()
        ])
        return keys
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
