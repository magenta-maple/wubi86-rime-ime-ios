import UIKit

protocol CandidateBarViewDelegate: AnyObject {
    func candidateBar(_ bar: CandidateBarView, didSelect index: Int)
    func candidateBarDidTapExpand(_ bar: CandidateBarView)
    func candidateBarDidTapCode(_ bar: CandidateBarView)
    func candidateBarDidTapAddWord(_ bar: CandidateBarView)
    func candidateBarDidCancelAddWord(_ bar: CandidateBarView)
    func candidateBarDidSaveAddWord(_ bar: CandidateBarView)
    func candidateBarDidTapLanguage(_ bar: CandidateBarView)
}

/// 候选词 chip（无序号，大字）；首个 chip 可挂编码，左缘与词条对齐
private final class CandidateChipView: UIControl {
    private let textLabel = UILabel()
    private let codeLabel = UILabel()
    private let codeHitButton = UIButton(type: .custom)
    private var theme = KeyboardTheme.current(style: .light)
    var onCodeTap: (() -> Void)?

    init(text: String) {
        super.init(frame: .zero)
        clipsToBounds = false

        textLabel.text = text
        textLabel.font = .systemFont(ofSize: 20, weight: .medium)
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textLabel)

        // 编码贴在词条上方，leading 与词条约束对齐，不占 chip 高度
        codeLabel.font = .monospacedSystemFont(ofSize: 8, weight: .regular)
        codeLabel.textAlignment = .left
        codeLabel.isHidden = true
        codeLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(codeLabel)

        codeHitButton.isHidden = true
        codeHitButton.translatesAutoresizingMaskIntoConstraints = false
        codeHitButton.addTarget(self, action: #selector(codeHit), for: .touchUpInside)
        addSubview(codeHitButton)

        NSLayoutConstraint.activate([
            textLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            textLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            textLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 28),

            // 左缘与词条对齐；底边下压贴紧词条顶；宽度随文字（可越过 chip，由候选区裁切）
            codeLabel.leadingAnchor.constraint(equalTo: textLabel.leadingAnchor),
            codeLabel.bottomAnchor.constraint(equalTo: textLabel.topAnchor, constant: 10),

            codeHitButton.leadingAnchor.constraint(equalTo: codeLabel.leadingAnchor, constant: -4),
            codeHitButton.trailingAnchor.constraint(equalTo: codeLabel.trailingAnchor, constant: 4),
            codeHitButton.topAnchor.constraint(equalTo: codeLabel.topAnchor, constant: -2),
            codeHitButton.bottomAnchor.constraint(equalTo: codeLabel.bottomAnchor, constant: 2)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var candidateText: String { textLabel.text ?? "" }

    // 显示/隐藏挂在词条上方的编码
    func setPreeditCode(_ code: String?) {
        let show = !(code ?? "").isEmpty
        if codeLabel.text != code {
            codeLabel.text = code
        }
        codeLabel.isHidden = !show
        codeHitButton.isHidden = !show
    }

    static func preferredWidth(for text: String) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 20, weight: .medium)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        return ceil(textWidth) + 20
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        textLabel.textColor = theme.keyTitle
        codeLabel.textColor = theme.keyTitle.withAlphaComponent(0.5)
        backgroundColor = isHighlighted ? theme.specialKeyFill.withAlphaComponent(0.35) : .clear
        layer.cornerRadius = 6
    }

    override var isHighlighted: Bool {
        didSet { apply(theme: theme) }
    }

    // 编码过长时裁切，不向右顶开工具栏
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if !codeHitButton.isHidden, codeHitButton.frame.contains(point) {
            return true
        }
        return super.point(inside: point, with: event)
    }

    @objc private func codeHit() {
        onCodeTap?()
    }
}

/// 右侧工具条内的竖向细分隔
private final class ToolDividerView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
            heightAnchor.constraint(equalToConstant: 14)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 候选栏：候选纵向居中；编码挂在首个候选上与词条左对齐；右侧胶囊工具条
final class CandidateBarView: UIView {
    weak var delegate: CandidateBarViewDelegate?

    private let addWordStatusStack = UIStackView()
    private let addWordCodeLabel = UILabel()
    private let addWordArrowLabel = UILabel()
    private let addWordTextLabel = UILabel()
    private let candidatesContainer = UIView()
    private let stack = UIStackView()
    private let loneCodeLabel = UILabel()

    /// 右侧一体胶囊：展开 | 造词 | 中/En
    private let toolCapsule = UIView()
    private let toolStack = UIStackView()
    private let expandButton = UIButton(type: .system)
    private let addButton = UIButton(type: .system)
    private let languageButton = UIButton(type: .system)
    private let cancelAddButton = UIButton(type: .system)
    private let saveAddButton = UIButton(type: .system)
    private let dividerExpandAdd = ToolDividerView()
    private let dividerAddLang = ToolDividerView()
    private let dividerCancelSave = ToolDividerView()
    private let separator = UIView()

    private var theme = KeyboardTheme.current(style: .light)
    private var lastCandidates: [String] = []
    private var lastPreedit = ""
    private var isExpanded = false
    private var isEnglishMode = false
    private(set) var visibleCount = 0

    private(set) var isAddWordMode = false
    private(set) var addWordCode = ""
    private(set) var addWordText = ""

    private var containerLeadingNormal: NSLayoutConstraint!
    private var containerLeadingAddWord: NSLayoutConstraint!
    private var loneCodeWidth: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        setupViews()
        setupConstraints()
        refreshLanguageBadge()
        applyToolCapsuleChrome()
        // 始终叠在候选/编码之上，避免长编码盖住按钮
        bringSubviewToFront(toolCapsule)
        bringSubviewToFront(separator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupViews() {
        // 造词状态：编码最多 4 位且与候选同字号；词条过长保留首尾两字
        addWordCodeLabel.font = .systemFont(ofSize: 20, weight: .medium)
        addWordCodeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        addWordCodeLabel.setContentHuggingPriority(.required, for: .horizontal)

        addWordArrowLabel.text = "→"
        addWordArrowLabel.font = .systemFont(ofSize: 16, weight: .regular)
        addWordArrowLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        addWordArrowLabel.setContentHuggingPriority(.required, for: .horizontal)

        addWordTextLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        addWordTextLabel.lineBreakMode = .byClipping
        addWordTextLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addWordTextLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        addWordStatusStack.axis = .horizontal
        addWordStatusStack.alignment = .center
        addWordStatusStack.spacing = 2
        addWordStatusStack.translatesAutoresizingMaskIntoConstraints = false
        addWordStatusStack.isHidden = true
        addWordStatusStack.addArrangedSubview(addWordCodeLabel)
        addWordStatusStack.addArrangedSubview(addWordArrowLabel)
        addWordStatusStack.addArrangedSubview(addWordTextLabel)
        addSubview(addWordStatusStack)

        toolCapsule.translatesAutoresizingMaskIntoConstraints = false
        toolCapsule.layer.cornerRadius = 15
        toolCapsule.layer.cornerCurve = .continuous
        toolCapsule.clipsToBounds = true
        // 工具栏宽度不可被左侧编码/候选挤扁
        toolCapsule.setContentCompressionResistancePriority(.required, for: .horizontal)
        toolCapsule.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(toolCapsule)

        toolStack.axis = .horizontal
        toolStack.alignment = .center
        toolStack.spacing = 0
        toolStack.translatesAutoresizingMaskIntoConstraints = false
        toolCapsule.addSubview(toolStack)

        configureToolButton(expandButton)
        updateExpandIcon()
        expandButton.accessibilityLabel = "展开候选"

        configureToolButton(addButton)
        addButton.setTitle("造词", for: .normal)
        addButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)

        // 中/En：点击切换输入语言
        configureToolButton(languageButton)
        languageButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        languageButton.titleLabel?.font = .systemFont(ofSize: 12, weight: .bold)
        languageButton.accessibilityLabel = "切换中英文"

        configureToolButton(cancelAddButton)
        cancelAddButton.setTitle("取消", for: .normal)
        cancelAddButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        cancelAddButton.isHidden = true

        configureToolButton(saveAddButton)
        saveAddButton.setTitle("保存", for: .normal)
        saveAddButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .bold)
        saveAddButton.isHidden = true

        for b in [expandButton, addButton, languageButton, cancelAddButton, saveAddButton] {
            b.addTarget(self, action: #selector(buttonTapped(_:)), for: .touchUpInside)
        }

        // 默认工具：展开 | 造词 | 中/En
        toolStack.addArrangedSubview(expandButton)
        toolStack.addArrangedSubview(dividerExpandAdd)
        toolStack.addArrangedSubview(addButton)
        toolStack.addArrangedSubview(dividerAddLang)
        toolStack.addArrangedSubview(languageButton)
        // 造词工具（默认隐藏）
        toolStack.addArrangedSubview(cancelAddButton)
        toolStack.addArrangedSubview(dividerCancelSave)
        toolStack.addArrangedSubview(saveAddButton)
        dividerCancelSave.isHidden = true

        candidatesContainer.clipsToBounds = true
        candidatesContainer.translatesAutoresizingMaskIntoConstraints = false
        // 空间不足时压缩候选区，保住右侧工具栏
        candidatesContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        candidatesContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(candidatesContainer)

        stack.axis = .horizontal
        stack.spacing = 4
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        candidatesContainer.addSubview(stack)

        loneCodeLabel.font = .systemFont(ofSize: 20, weight: .medium)
        loneCodeLabel.textAlignment = .left
        loneCodeLabel.lineBreakMode = .byClipping
        loneCodeLabel.translatesAutoresizingMaskIntoConstraints = false
        loneCodeLabel.isHidden = true
        loneCodeLabel.isUserInteractionEnabled = true
        loneCodeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        loneCodeLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(codeTapped)))
        candidatesContainer.addSubview(loneCodeLabel)
        // 宽度随文字，但可被候选区宽度压破，避免挤工具栏
        loneCodeWidth = loneCodeLabel.widthAnchor.constraint(equalToConstant: 40)
        loneCodeWidth.priority = .defaultHigh

        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
    }

    private func configureToolButton(_ button: UIButton) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
    }

    private func setupConstraints() {
        containerLeadingNormal = candidatesContainer.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: 6
        )
        containerLeadingAddWord = candidatesContainer.leadingAnchor.constraint(
            equalTo: addWordStatusStack.trailingAnchor, constant: 6
        )
        containerLeadingAddWord.isActive = false

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),

            toolCapsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            toolCapsule.centerYAnchor.constraint(equalTo: centerYAnchor),
            toolCapsule.heightAnchor.constraint(equalToConstant: 30),

            toolStack.topAnchor.constraint(equalTo: toolCapsule.topAnchor),
            toolStack.bottomAnchor.constraint(equalTo: toolCapsule.bottomAnchor),
            toolStack.leadingAnchor.constraint(equalTo: toolCapsule.leadingAnchor, constant: 2),
            toolStack.trailingAnchor.constraint(equalTo: toolCapsule.trailingAnchor, constant: -2),

            expandButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            expandButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            addButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            cancelAddButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            saveAddButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            languageButton.widthAnchor.constraint(equalToConstant: 30),
            languageButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),

            addWordStatusStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            addWordStatusStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            addWordStatusStack.widthAnchor.constraint(lessThanOrEqualToConstant: 148),

            containerLeadingNormal,
            candidatesContainer.trailingAnchor.constraint(equalTo: toolCapsule.leadingAnchor, constant: -8),
            candidatesContainer.topAnchor.constraint(equalTo: topAnchor),
            candidatesContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 候选条纵向居中，编码不挤占其竖直空间
            stack.leadingAnchor.constraint(equalTo: candidatesContainer.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: candidatesContainer.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: candidatesContainer.centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 28),

            loneCodeLabel.leadingAnchor.constraint(equalTo: candidatesContainer.leadingAnchor, constant: 4),
            loneCodeLabel.trailingAnchor.constraint(lessThanOrEqualTo: candidatesContainer.trailingAnchor, constant: -4),
            loneCodeLabel.centerYAnchor.constraint(equalTo: candidatesContainer.centerYAnchor),
            loneCodeLabel.heightAnchor.constraint(equalToConstant: 32),
            loneCodeWidth,

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let available = candidatesContainer.bounds.width
        guard available > 1 else { return }
        if !lastCandidates.isEmpty, stack.arrangedSubviews.isEmpty {
            rebuildVisibleChipsIfNeeded(force: true)
            refreshCodeDisplay()
        } else if lastCandidates.isEmpty, !lastPreedit.isEmpty, !loneCodeLabel.isHidden {
            // 布局完成后按候选区实宽裁切编码，防止顶开工具栏
            refreshCodeDisplay()
        }
    }

    func setEnglishMode(_ english: Bool) {
        isEnglishMode = english
        refreshLanguageBadge()
    }

    private func refreshLanguageBadge() {
        languageButton.setTitle(isEnglishMode ? "En" : "中", for: .normal)
    }

    private func applyToolCapsuleChrome() {
        toolCapsule.backgroundColor = theme.specialKeyFill.withAlphaComponent(0.55)
        let hairline = theme.keyTitle.withAlphaComponent(0.18)
        [dividerExpandAdd, dividerAddLang, dividerCancelSave].forEach { $0.backgroundColor = hairline }
        let tint = theme.keyTitle
        [expandButton, addButton, languageButton, cancelAddButton, saveAddButton].forEach { $0.tintColor = tint }
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = theme.candidateBackground
        applyToolCapsuleChrome()
        addWordCodeLabel.textColor = theme.keyTitle
        addWordArrowLabel.textColor = theme.keyTitle.withAlphaComponent(0.7)
        addWordTextLabel.textColor = theme.keyTitle
        separator.backgroundColor = theme.separator
        loneCodeLabel.textColor = theme.keyTitle
        update(preedit: lastPreedit, candidates: lastCandidates)
    }

    func setExpanded(_ expanded: Bool) {
        isExpanded = expanded
        updateExpandIcon()
        // 收起后按是否仍有溢出候选刷新可用性
        updateExpandAvailability(overflow: visibleCount > 0 && visibleCount < lastCandidates.count)
    }

    private func updateExpandIcon() {
        let name = isExpanded
            ? "arrow.up.right.and.arrow.down.left"
            : "arrow.down.left.and.arrow.up.right"
        let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        expandButton.setImage(image, for: .normal)
        expandButton.accessibilityLabel = isExpanded ? "收起候选" : "展开候选"
    }

    /// 进入造词：左侧显示锁定码与词条，中间仍可看编码/候选继续组词
    func beginAddWord(code: String, text: String) {
        isAddWordMode = true
        addWordCode = String(code.lowercased().prefix(4))
        addWordText = text
        refreshAddWordStatus()
        updateSaveEnabled()
        candidatesContainer.isHidden = false

        addWordStatusStack.alpha = 0
        addWordStatusStack.isHidden = false
        containerLeadingNormal.isActive = false
        containerLeadingAddWord.isActive = true
        setNeedsLayout()
        layoutIfNeeded()
        rebuildVisibleChipsIfNeeded(force: true)
        refreshCodeDisplay()

        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut]) {
            self.setToolMode(addWord: true, animated: false)
            self.addWordStatusStack.alpha = 1
            self.layoutIfNeeded()
        }
    }

    func endAddWord() {
        isAddWordMode = false
        addWordCode = ""
        addWordText = ""

        containerLeadingAddWord.isActive = false
        containerLeadingNormal.isActive = true

        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut]) {
            self.addWordStatusStack.alpha = 0
            self.setToolMode(addWord: false, animated: false)
            self.layoutIfNeeded()
        } completion: { _ in
            self.addWordStatusStack.isHidden = true
            self.addWordStatusStack.alpha = 1
            self.update(preedit: self.lastPreedit, candidates: self.lastCandidates)
        }
    }

    private func setToolMode(addWord: Bool, animated: Bool) {
        let showNormal = !addWord
        expandButton.isHidden = !showNormal
        dividerExpandAdd.isHidden = !showNormal
        addButton.isHidden = !showNormal
        dividerAddLang.isHidden = !showNormal
        languageButton.isHidden = !showNormal

        cancelAddButton.isHidden = showNormal
        dividerCancelSave.isHidden = showNormal
        saveAddButton.isHidden = showNormal
        if !animated { return }
    }

    func appendAddWordText(_ text: String) {
        guard isAddWordMode else { return }
        addWordText += text
        refreshAddWordStatus()
        updateSaveEnabled()
    }

    func deleteAddWordBackward() {
        guard isAddWordMode, !addWordText.isEmpty else { return }
        addWordText.removeLast()
        refreshAddWordStatus()
        updateSaveEnabled()
    }

    private func refreshAddWordStatus() {
        addWordCodeLabel.text = addWordCode.isEmpty ? "?" : addWordCode
        addWordTextLabel.text = Self.displayTruncatedWord(addWordText)
    }

    private static func displayTruncatedWord(_ text: String) -> String {
        guard !text.isEmpty else { return "…" }
        let chars = Array(text)
        guard chars.count > 4 else { return text }
        return String(chars.prefix(2)) + "..." + String(chars.suffix(2))
    }

    /// 编码过长时中间折成 ...，按字号与最大宽度尽量多留首尾
    private static func middleTruncated(_ text: String, font: UIFont, maxWidth: CGFloat) -> String {
        guard !text.isEmpty, maxWidth > 1 else { return text }
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let fullWidth = ceil((text as NSString).size(withAttributes: attrs).width)
        if fullWidth <= maxWidth { return text }

        let ellipsis = "..."
        let ellipsisWidth = ceil((ellipsis as NSString).size(withAttributes: attrs).width)
        guard maxWidth > ellipsisWidth + 2 else { return ellipsis }

        let chars = Array(text)
        guard chars.count > 2 else { return ellipsis }

        // 二分：尽量多保留首尾字符
        var best = ellipsis
        var low = 2
        var high = chars.count
        while low <= high {
            let keep = (low + high) / 2
            let head = keep / 2
            let tail = keep - head
            guard head >= 1, tail >= 1, head + tail < chars.count else {
                high = keep - 1
                continue
            }
            let candidate = String(chars.prefix(head)) + ellipsis + String(chars.suffix(tail))
            let width = ceil((candidate as NSString).size(withAttributes: attrs).width)
            if width <= maxWidth {
                best = candidate
                low = keep + 1
            } else {
                high = keep - 1
            }
        }
        return best
    }

    private func updateSaveEnabled() {
        let ok = !addWordCode.isEmpty && !addWordText.isEmpty
        saveAddButton.isEnabled = ok
        saveAddButton.alpha = ok ? 1 : 0.4
    }

    func update(preedit: String, candidates: [String]) {
        let preeditChanged = preedit != lastPreedit
        let candidatesChanged = candidates != lastCandidates
        guard preeditChanged || candidatesChanged || isAddWordMode else { return }
        lastPreedit = preedit
        lastCandidates = candidates

        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)

            let idle = !isAddWordMode && candidates.isEmpty && preedit.isEmpty
            candidatesContainer.isHidden = idle

            if candidatesChanged {
                rebuildVisibleChipsIfNeeded(force: true)
            }
            if preeditChanged || candidatesChanged {
                refreshCodeDisplay()
            }

            if !isAddWordMode {
                // 展开按钮仅在有溢出候选时激活（见 updateExpandAvailability）
                if candidates.isEmpty {
                    updateExpandAvailability(overflow: false)
                }
                addButton.alpha = !preedit.isEmpty ? 1 : 0.45
            }

            layoutIfNeeded()
            CATransaction.commit()
        }
    }

    private func refreshCodeDisplay() {
        // 先清掉所有 chip 上的编码
        for case let chip as CandidateChipView in stack.arrangedSubviews {
            chip.setPreeditCode(nil)
            chip.onCodeTap = nil
        }

        if lastCandidates.isEmpty {
            stack.isHidden = true
            if !lastPreedit.isEmpty {
                loneCodeLabel.isHidden = false
                let font = UIFont.systemFont(ofSize: 20, weight: .medium)
                let maxW = max(24, candidatesContainer.bounds.width - 8)
                let textMax = max(1, maxW - 20)
                let display = candidatesContainer.bounds.width > 1
                    ? Self.middleTruncated(lastPreedit, font: font, maxWidth: textMax)
                    : lastPreedit
                if loneCodeLabel.text != display {
                    loneCodeLabel.text = display
                }
                let w = ceil((display as NSString).size(withAttributes: [.font: font]).width) + 20
                let capped = candidatesContainer.bounds.width > 1 ? min(w, maxW) : w
                if abs(loneCodeWidth.constant - capped) > 0.5 {
                    loneCodeWidth.constant = capped
                }
            } else {
                loneCodeLabel.isHidden = true
            }
            return
        }

        loneCodeLabel.isHidden = true
        stack.isHidden = false
        // 编码挂在首个候选上；过长则中间折叠，横向可伸到候选区右缘
        if !lastPreedit.isEmpty, let first = stack.arrangedSubviews.first as? CandidateChipView {
            let font = UIFont.monospacedSystemFont(ofSize: 8, weight: .regular)
            let maxW = max(24, candidatesContainer.bounds.width - 14)
            let display = candidatesContainer.bounds.width > 1
                ? Self.middleTruncated(lastPreedit, font: font, maxWidth: maxW)
                : lastPreedit
            first.setPreeditCode(display)
            first.onCodeTap = { [weak self] in
                guard let self else { return }
                self.delegate?.candidateBarDidTapCode(self)
            }
        }
    }

    private func rebuildVisibleChipsIfNeeded(force: Bool = false) {
        let available = candidatesContainer.bounds.width
        guard available > 1 else { return }

        if lastCandidates.isEmpty {
            if !stack.arrangedSubviews.isEmpty {
                stack.arrangedSubviews.forEach {
                    stack.removeArrangedSubview($0)
                    $0.removeFromSuperview()
                }
            }
            visibleCount = 0
            updateExpandAvailability(overflow: false)
            return
        }

        let visible = Self.fittingCandidates(lastCandidates, inWidth: available)
        let current = stack.arrangedSubviews.compactMap { ($0 as? CandidateChipView)?.candidateText }
        if current == visible {
            visibleCount = visible.count
            updateExpandAvailability(overflow: visible.count < lastCandidates.count)
            return
        }

        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for (idx, text) in visible.enumerated() {
            let chip = CandidateChipView(text: text)
            chip.apply(theme: theme)
            chip.tag = idx
            chip.addTarget(self, action: #selector(candidateTapped(_:)), for: .touchUpInside)
            stack.addArrangedSubview(chip)
        }
        visibleCount = visible.count
        updateExpandAvailability(overflow: visible.count < lastCandidates.count)
    }

    // 仅当栏内放不下全部候选（或已展开可收起）时激活展开按钮
    private func updateExpandAvailability(overflow: Bool) {
        guard !isAddWordMode else { return }
        let enabled = isExpanded || overflow
        expandButton.isEnabled = enabled
        expandButton.alpha = enabled ? 1 : 0.35
    }

    private static func fittingCandidates(_ candidates: [String], inWidth width: CGFloat) -> [String] {
        var used: CGFloat = 0
        var result: [String] = []
        let spacing: CGFloat = 4
        for text in candidates {
            let chipWidth = CandidateChipView.preferredWidth(for: text)
            let extra = result.isEmpty ? chipWidth : spacing + chipWidth
            if used + extra > width { break }
            used += extra
            result.append(text)
        }
        return result
    }

    @objc private func candidateTapped(_ sender: UIControl) {
        delegate?.candidateBar(self, didSelect: sender.tag)
    }

    @objc private func codeTapped() {
        guard !isAddWordMode else { return }
        delegate?.candidateBarDidTapCode(self)
    }

    @objc private func buttonTapped(_ sender: UIButton) {
        if sender === expandButton {
            delegate?.candidateBarDidTapExpand(self)
        } else if sender === addButton {
            delegate?.candidateBarDidTapAddWord(self)
        } else if sender === languageButton {
            delegate?.candidateBarDidTapLanguage(self)
        } else if sender === cancelAddButton {
            delegate?.candidateBarDidCancelAddWord(self)
        } else if sender === saveAddButton {
            delegate?.candidateBarDidSaveAddWord(self)
        }
    }
}
