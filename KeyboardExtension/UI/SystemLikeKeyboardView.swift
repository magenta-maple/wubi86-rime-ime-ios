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
    // 候选栏 52 + 键区；每行键高相对原先 +1
    static let preferredHeight: CGFloat = 264

    /// 按键区保持 preferredHeight，同码列表多出来的高度加在上面
    var contentHeight: CGFloat {
        Self.preferredHeight + max(0, sameCodeHeightConstraint?.constant ?? 0)
    }

    // 开启系统按键音（配合 UIDevice.playInputClick）
    var enableInputClicksWhenVisible: Bool { true }

    weak var delegate: SystemLikeKeyboardViewDelegate?
    weak var candidateDelegate: SystemLikeKeyboardCandidateDelegate?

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
    private var isShifted = false
    private var isCapsLocked = false
    /// 中文下 Shift/Caps：按键应直接上屏大写（贴近 Rime Caps 行为）
    var isUppercaseChordActive: Bool { isShifted || isCapsLocked }
    /// 用于判定双击 shift
    private var lastShiftTapAt: CFTimeInterval = 0
    private var returnTitle = "换行"
    private var keyViews: [KeyCapView] = []
    private var keyGridRows: [[(minX: CGFloat, maxX: CGFloat, key: KeyCapView)]] = []
    private var activeTouches: [ObjectIdentifier: KeyCapView] = [:]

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
        // 四行均分；横向按建表时的固定比例查格子，与视图颜色/frame 无关
        let rowHeight = rowsStack.bounds.height / CGFloat(keyGridRows.count)
        let rowIndex = min(Int(stackPoint.y / rowHeight), keyGridRows.count - 1)
        let x = stackPoint.x / rowsStack.bounds.width
        return keyGridRows[rowIndex]
            .first(where: { x >= $0.minX && x < $0.maxX })?
            .key
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let key = keyForTouch(at: touch.location(in: self)) else { continue }
            activeTouches[ObjectIdentifier(touch)] = key
            key.beginRoutedTouch(atScreenX: touch.location(in: nil).x)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            activeTouches[ObjectIdentifier(touch)]?
                .moveRoutedTouch(toScreenX: touch.location(in: nil).x)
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

        NSLayoutConstraint.activate([
            // 顶边贴齐，避免圆角区域内露出另一截色带
            candidateBar.topAnchor.constraint(equalTo: topAnchor),
            candidateBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            candidateBar.trailingAnchor.constraint(equalTo: trailingAnchor),

            sameCodePanel.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            sameCodePanel.leadingAnchor.constraint(equalTo: leadingAnchor),
            sameCodePanel.trailingAnchor.constraint(equalTo: trailingAnchor),
            sameCodeHeightConstraint,

            rowsStack.topAnchor.constraint(equalTo: sameCodePanel.bottomAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor),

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

    func updateCandidates(preedit: String, texts: [String]) {
        candidateBar.update(preedit: preedit, candidates: texts)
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

    func showExpandPanel(candidates: [String]) {
        // 先切到「首行固定」再取可见数，面板跳过首行已显示项
        candidateBar.setExpanded(true)
        layoutIfNeeded()
        let skip = candidateBar.visibleCount
        guard candidates.count > skip else {
            hideExpandPanel()
            return
        }
        expandPanel.apply(theme: theme)
        expandPanel.reload(candidates: candidates, skipCount: skip)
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
        reloadKeys()
    }

    /// 切换中英文
    func toggleLanguage() {
        isEnglishMode.toggle()
        isShifted = false
        isCapsLocked = false
        lastShiftTapAt = 0
        // 英文直出时候选工具栏会收起，一并关掉展开/排序面板
        if isEnglishMode {
            hideExpandPanel()
            hideRankPanel()
        }
        reloadKeys()
        candidateBar.setEnglishMode(isEnglishMode)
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
                    showsPopup: true,
                    titleWeight: letterWeight
                ))
            case .shift:
                key.apply(spec: KeySpec(
                    title: "⇧",
                    action: .shift,
                    widthFactor: key.spec.widthFactor,
                    isSpecial: true,
                    showsPopup: false,
                    systemImage: shiftImage,
                    showsCornerDot: isCapsLocked,
                    symbolPointSize: 17
                ))
            default:
                break
            }
        }
    }

    func updateReturnKey(_ title: String) {
        returnTitle = title
        if page == .letters || page == .numbers || page == .symbols {
            for key in keyViews where key.spec.action == .returnKey {
                key.apply(spec: KeySpec(title: title, action: .returnKey, widthFactor: 2.1, isSpecial: true, showsPopup: false))
            }
        }
    }

    private func reloadKeys() {
        cancelActiveTouches()
        keyGridRows.removeAll()
        rowsStack.arrangedSubviews.forEach {
            rowsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        keyViews.removeAll()

        let layout = layoutForCurrentPage()
        for (rowIndex, row) in layout.enumerated() {
            let keyStart = keyViews.count
            let rowView = makeRow(row, rowIndex: rowIndex, totalRows: layout.count)
            rowsStack.addArrangedSubview(rowView)
            let rowKeys = Array(keyViews[keyStart..<keyViews.count])
            keyGridRows.append(makeHitGridRow(specs: row, rowIndex: rowIndex, keys: rowKeys))
        }
        applyTraitCollection(traitCollection)
    }

    private func makeRow(_ specs: [KeySpec], rowIndex: Int, totalRows: Int) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = true
        // 字母页前三行：字母键统一为宽度 1/10（与系统 QWERTY 一致）
        if page == .letters, rowIndex <= 2 {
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

        if page == .letters, rowIndex <= 2 {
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
        key.onTouchDown = { [weak self] keyView in
            guard let self else { return }
            // 触点已落到键帽：先触感与按下态，再处理键值
            self.delegate?.keyboardViewDidTouchKey(self)
            // 字符键：键上方下三角指向被按键，替代字母气泡
            if keyView.spec.showsPopup, case .character = keyView.spec.action {
                self.popup.show(above: keyView, in: self)
            }
            switch keyView.spec.action {
            case .character:
                self.handleTap(keyView.spec, fromTouchDown: true)
            case .delete:
                self.handleTap(keyView.spec, fromTouchDown: true)
            default:
                break
            }
        }
        key.onTouchUp = { [weak self] keyView in
            guard let self else { return }
            self.popup.hide()
            switch keyView.spec.action {
            case .character, .delete:
                // 已在 touchDown 处理
                return
            default:
                self.handleTap(keyView.spec, fromTouchDown: false)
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
        switch page {
        case .letters:
            return letterLayout()
        case .numbers:
            return numberLayout()
        case .symbols:
            return symbolLayout()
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
        let langTitle = isEnglishMode ? "英" : "中"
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
            [
                KeySpec(title: "123", action: .switchToNumbers, widthFactor: 1.4, isSpecial: true, showsPopup: false),
                KeySpec(title: langTitle, action: .toggleLanguage, widthFactor: 1.1, isSpecial: true, showsPopup: false),
                KeySpec(title: "", action: .space, widthFactor: 5.2, isSpecial: false, showsPopup: false),
                KeySpec(title: returnTitle, action: .returnKey, widthFactor: 2.1, isSpecial: true, showsPopup: false)
            ]
        ]
    }

    private func numberLayout() -> [[KeySpec]] {
        func chars(_ items: [String]) -> [KeySpec] {
            items.map { KeySpec(title: $0, action: .character($0)) }
        }
        let langTitle = isEnglishMode ? "英" : "中"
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
            [
                KeySpec(title: "ABC", action: .switchToLetters, widthFactor: 1.4, isSpecial: true, showsPopup: false),
                KeySpec(title: langTitle, action: .toggleLanguage, widthFactor: 1.1, isSpecial: true, showsPopup: false),
                KeySpec(title: "", action: .space, widthFactor: 5.2, isSpecial: false, showsPopup: false),
                KeySpec(title: returnTitle, action: .returnKey, widthFactor: 2.1, isSpecial: true, showsPopup: false)
            ]
        ]
    }

    private func symbolLayout() -> [[KeySpec]] {
        func chars(_ items: [String]) -> [KeySpec] {
            items.map { KeySpec(title: $0, action: .character($0)) }
        }
        let langTitle = isEnglishMode ? "英" : "中"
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
            [
                KeySpec(title: "ABC", action: .switchToLetters, widthFactor: 1.4, isSpecial: true, showsPopup: false),
                KeySpec(title: langTitle, action: .toggleLanguage, widthFactor: 1.1, isSpecial: true, showsPopup: false),
                KeySpec(title: "", action: .space, widthFactor: 5.2, isSpecial: false, showsPopup: false),
                KeySpec(title: returnTitle, action: .returnKey, widthFactor: 2.1, isSpecial: true, showsPopup: false)
            ]
        ]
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
