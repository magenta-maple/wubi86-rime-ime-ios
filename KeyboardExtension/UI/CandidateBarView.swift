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

/// 首行候选格：外层满高热区；词条统一纵向居中；编码在文字对齐基础上左贴紧定位
private final class CandidateBarCell: UICollectionViewCell {
    static let reuseId = "CandidateBarCell"
    static let candidateFont = UIFont.systemFont(ofSize: 20, weight: .medium)
    static let codeFont = UIFont.monospacedSystemFont(ofSize: 8, weight: .regular)
    static let horizontalPadding: CGFloat = 10
    /// 调试：画出整格热区（装真机看完后关掉）
    static var showHitAreaDebug = false

    private let textLabel = UILabel()
    private let codeLabel = UILabel()
    private let codeHitButton = UIButton(type: .custom)
    private let hitAreaDebugView = UIView()
    private var theme = KeyboardTheme.current(style: .light)
    private var debugIndex = 0
    var onCodeTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        contentView.clipsToBounds = true

        // 外层整格 = 点击热区（铺满候选栏高度）
        hitAreaDebugView.isUserInteractionEnabled = false
        hitAreaDebugView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hitAreaDebugView)

        // 词条： intrinsic 最小包裹；所有格共用同一纵向中线
        textLabel.font = Self.candidateFont
        textLabel.textAlignment = .left
        textLabel.setContentHuggingPriority(.required, for: .horizontal)
        textLabel.setContentHuggingPriority(.required, for: .vertical)
        textLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(textLabel)

        // 编码：同样最小包裹，相对词条左对齐、贴在文字上方
        codeLabel.font = Self.codeFont
        codeLabel.textAlignment = .left
        codeLabel.isHidden = true
        codeLabel.lineBreakMode = .byClipping
        codeLabel.setContentHuggingPriority(.required, for: .horizontal)
        codeLabel.setContentHuggingPriority(.required, for: .vertical)
        codeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        codeLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(codeLabel)

        codeHitButton.isHidden = true
        codeHitButton.translatesAutoresizingMaskIntoConstraints = false
        codeHitButton.addTarget(self, action: #selector(codeHit), for: .touchUpInside)
        contentView.addSubview(codeHitButton)

        NSLayoutConstraint.activate([
            hitAreaDebugView.topAnchor.constraint(equalTo: contentView.topAnchor),
            hitAreaDebugView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            hitAreaDebugView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            hitAreaDebugView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            // 词条纵向居中（首行所有候选共用此中线，保证文字齐平）；宽度随字 intrinsic
            textLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            textLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalPadding),
            textLabel.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -Self.horizontalPadding),

            // 编码在文字对齐基础上再定位：左缘对齐词条，底边贴词条顶
            codeLabel.leadingAnchor.constraint(equalTo: textLabel.leadingAnchor),
            codeLabel.trailingAnchor.constraint(lessThanOrEqualTo: textLabel.trailingAnchor),
            codeLabel.bottomAnchor.constraint(equalTo: textLabel.topAnchor, constant: -1),

            codeHitButton.leadingAnchor.constraint(equalTo: codeLabel.leadingAnchor, constant: -2),
            codeHitButton.trailingAnchor.constraint(equalTo: codeLabel.trailingAnchor, constant: 2),
            codeHitButton.topAnchor.constraint(equalTo: codeLabel.topAnchor, constant: -2),
            codeHitButton.bottomAnchor.constraint(equalTo: codeLabel.bottomAnchor, constant: 2)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func preferredWidth(for text: String) -> CGFloat {
        let textWidth = (text as NSString).size(withAttributes: [.font: candidateFont]).width
        return ceil(textWidth) + horizontalPadding * 2
    }

    /// 编码最大宽度：不超过词条文字宽度，避免画出首个候选格
    static func preferredCodeMaxWidth(forCandidate text: String) -> CGFloat {
        max(12, ceil((text as NSString).size(withAttributes: [.font: candidateFont]).width))
    }

    func configure(text: String, preeditCode: String?, theme: KeyboardTheme, index: Int, onCodeTap: (() -> Void)?) {
        self.theme = theme
        self.debugIndex = index
        self.onCodeTap = onCodeTap
        textLabel.text = text
        textLabel.textColor = theme.keyTitle
        codeLabel.textColor = theme.keyTitle.withAlphaComponent(0.5)

        let show = !(preeditCode ?? "").isEmpty
        codeLabel.text = preeditCode
        codeLabel.isHidden = !show
        codeHitButton.isHidden = !show
        applyHighlight(false)
        refreshHitAreaDebug()
    }

    private func refreshHitAreaDebug() {
        guard Self.showHitAreaDebug else {
            hitAreaDebugView.isHidden = true
            return
        }
        hitAreaDebugView.isHidden = false
        // 奇偶交替：橙 / 青，描边便于看清格边界
        let fill = debugIndex % 2 == 0
            ? UIColor.systemOrange.withAlphaComponent(0.28)
            : UIColor.systemTeal.withAlphaComponent(0.28)
        hitAreaDebugView.backgroundColor = fill
        hitAreaDebugView.layer.borderColor = UIColor.systemRed.withAlphaComponent(0.85).cgColor
        hitAreaDebugView.layer.borderWidth = 1
        hitAreaDebugView.layer.cornerRadius = 4
    }

    private func applyHighlight(_ on: Bool) {
        if Self.showHitAreaDebug {
            // 调试态保留热区底色，高亮时加深描边
            hitAreaDebugView.layer.borderWidth = on ? 2.5 : 1
            hitAreaDebugView.layer.borderColor = (on ? UIColor.systemRed : UIColor.systemRed.withAlphaComponent(0.85)).cgColor
            contentView.backgroundColor = .clear
        } else {
            contentView.backgroundColor = on
                ? theme.specialKeyFill.withAlphaComponent(0.35)
                : .clear
        }
        contentView.layer.cornerRadius = 6
    }

    override var isHighlighted: Bool {
        didSet { applyHighlight(isHighlighted || isSelected) }
    }

    override var isSelected: Bool {
        didSet { applyHighlight(isHighlighted || isSelected) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onCodeTap = nil
        codeLabel.text = nil
        codeLabel.isHidden = true
        codeHitButton.isHidden = true
        applyHighlight(false)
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

/// 候选栏：收起时左侧可横滑满高候选；展开时首行固定一屏 + 下方面板；编码紧贴首词
final class CandidateBarView: UIView {
    /// 与 CandidateBarCell.showHitAreaDebug 同步，画出候选区外框
    static var showHitAreaDebug = false

    weak var delegate: CandidateBarViewDelegate?

    private let addWordStatusStack = UIStackView()
    private let addWordCodeLabel = UILabel()
    private let addWordArrowLabel = UILabel()
    private let addWordTextLabel = UILabel()
    private let candidatesContainer = UIView()
    private let collectionView: UICollectionView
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
    private var displayedPreeditCode: String?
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
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 4
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        clipsToBounds = false
        setupViews()
        setupConstraints()
        refreshLanguageBadge()
        applyToolCapsuleChrome()
        CandidateBarCell.showHitAreaDebug = Self.showHitAreaDebug
        refreshContainerHitAreaDebug()
        bringSubviewToFront(toolCapsule)
        bringSubviewToFront(separator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // 候选区 / 工具栏外框，方便对照热区是否铺满键上区域
    private func refreshContainerHitAreaDebug() {
        if Self.showHitAreaDebug {
            candidatesContainer.layer.borderWidth = 1.5
            candidatesContainer.layer.borderColor = UIColor.systemPurple.withAlphaComponent(0.9).cgColor
            toolCapsule.layer.borderWidth = 1.5
            toolCapsule.layer.borderColor = UIColor.systemBlue.withAlphaComponent(0.9).cgColor
        } else {
            candidatesContainer.layer.borderWidth = 0
            toolCapsule.layer.borderWidth = 0
        }
    }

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

        // 横向列表：cell 高度 = 候选区全高，整格可点
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.delaysContentTouches = false
        collectionView.isDirectionalLockEnabled = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(CandidateBarCell.self, forCellWithReuseIdentifier: CandidateBarCell.reuseId)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        candidatesContainer.addSubview(collectionView)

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
            // 候选区铺满键上整块区域（顶到底）
            candidatesContainer.topAnchor.constraint(equalTo: topAnchor),
            candidatesContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            collectionView.leadingAnchor.constraint(equalTo: candidatesContainer.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: candidatesContainer.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: candidatesContainer.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: candidatesContainer.bottomAnchor),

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
        // 高度变化时刷新 cell 尺寸，保证撑满候选区
        if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            layout.invalidateLayout()
        }
        refreshFittingCount()
        if lastCandidates.isEmpty, !lastPreedit.isEmpty, !loneCodeLabel.isHidden {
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
        let changed = isExpanded != expanded
        isExpanded = expanded
        updateExpandIcon()
        // 展开：首行改为固定一屏（不横滑）；收起：恢复全部候选可横滑
        if changed {
            reloadCandidates(resetOffset: true)
            refreshCodeDisplay()
        }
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
        updateDisplayedPreeditCode()
        reloadCandidates(resetOffset: true)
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

            if candidatesChanged || preeditChanged {
                // 先算好首格编码，再刷新列表，避免闪一下无编码
                updateDisplayedPreeditCode()
            }
            if candidatesChanged {
                reloadCandidates(resetOffset: true)
            }
            if candidatesChanged || preeditChanged {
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

    private func updateDisplayedPreeditCode() {
        guard !lastCandidates.isEmpty, !lastPreedit.isEmpty else {
            displayedPreeditCode = nil
            return
        }
        // 编码宽度不超过首词文字，紧贴词条不画出格外
        let font = CandidateBarCell.codeFont
        let maxW = CandidateBarCell.preferredCodeMaxWidth(forCandidate: lastCandidates[0])
        displayedPreeditCode = Self.middleTruncated(lastPreedit, font: font, maxWidth: maxW)
    }

    /// 栏内实际展示的候选：展开时仅一屏能放下的，收起时全部（可横滑）
    private var barDisplayedCandidates: [String] {
        let available = candidatesContainer.bounds.width
        if isExpanded, available > 1 {
            return Self.fittingCandidates(lastCandidates, inWidth: available)
        }
        return lastCandidates
    }

    private func refreshCodeDisplay() {
        if lastCandidates.isEmpty {
            collectionView.isHidden = true
            displayedPreeditCode = nil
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
        collectionView.isHidden = false
        updateDisplayedPreeditCode()
        // 只刷首格编码展示
        if collectionView.numberOfSections > 0, collectionView.numberOfItems(inSection: 0) > 0 {
            collectionView.reloadItems(at: [IndexPath(item: 0, section: 0)])
        }
    }

    private func reloadCandidates(resetOffset: Bool) {
        collectionView.reloadData()
        if resetOffset {
            collectionView.setContentOffset(.zero, animated: false)
        }
        refreshFittingCount()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func refreshFittingCount() {
        let available = candidatesContainer.bounds.width
        guard available > 1 else { return }
        if lastCandidates.isEmpty {
            visibleCount = 0
            collectionView.isScrollEnabled = false
            collectionView.alwaysBounceHorizontal = false
            updateExpandAvailability(overflow: false)
            return
        }
        let fittingCount = Self.fittingCandidates(lastCandidates, inWidth: available).count
        let displayedCount = barDisplayedCandidates.count
        let needsReload = isExpanded && collectionView.numberOfSections > 0
            && collectionView.numberOfItems(inSection: 0) != displayedCount
        visibleCount = fittingCount
        // 展开后首行固定，禁止横滑；收起才允许滚选更多
        let canScroll = !isExpanded && fittingCount < lastCandidates.count
        collectionView.isScrollEnabled = canScroll
        collectionView.alwaysBounceHorizontal = canScroll
        updateExpandAvailability(overflow: fittingCount < lastCandidates.count)
        if needsReload {
            collectionView.reloadData()
        }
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
            let chipWidth = CandidateBarCell.preferredWidth(for: text)
            let extra = result.isEmpty ? chipWidth : spacing + chipWidth
            if used + extra > width { break }
            used += extra
            result.append(text)
        }
        return result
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

extension CandidateBarView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        barDisplayedCandidates.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CandidateBarCell.reuseId,
            for: indexPath
        ) as! CandidateBarCell
        let items = barDisplayedCandidates
        let text = items[indexPath.item]
        let code = indexPath.item == 0 ? displayedPreeditCode : nil
        cell.configure(
            text: text,
            preeditCode: code,
            theme: theme,
            index: indexPath.item,
            onCodeTap: code == nil ? nil : { [weak self] in
                guard let self else { return }
                self.delegate?.candidateBarDidTapCode(self)
            }
        )
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        // 栏内下标与全局下标一致（展开时仅为前缀一屏）
        delegate?.candidateBar(self, didSelect: indexPath.item)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let text = barDisplayedCandidates[indexPath.item]
        // 高度必须等于候选区全高，整格都是点击热区
        let height = max(collectionView.bounds.height, 52)
        return CGSize(width: CandidateBarCell.preferredWidth(for: text), height: height)
    }
}
