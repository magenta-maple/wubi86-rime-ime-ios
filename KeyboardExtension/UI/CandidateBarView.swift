import UIKit

/// 候选栏内候选/工具栏统一下移，减小底边留白（视觉上略偏顶）
private let candidateBarContentShift: CGFloat = 4

/// 候选项横向间距与内边距（iPad 展开键盘更疏一些）
private enum CandidateBarLayout {
    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    static var horizontalPadding: CGFloat { isPad ? 18 : 10 }
    static var itemSpacing: CGFloat { isPad ? 8 : 4 }
    /// 单字候选在 iPad 上仍要有足够点按宽度
    static var minimumChipWidth: CGFloat { isPad ? 56 : 0 }

    // 造词状态（编码 → 词条）：iPad 与候选同字号，iPhone 保持原字号
    static var addWordCodeFont: UIFont {
        .systemFont(ofSize: isPad ? KeyboardMetrics.candidatePointSize : 20, weight: .medium)
    }
    static var addWordArrowFont: UIFont {
        .systemFont(ofSize: isPad ? KeyboardMetrics.candidatePointSize : 16, weight: .regular)
    }
    static var addWordTextFont: UIFont {
        .systemFont(ofSize: isPad ? KeyboardMetrics.candidatePointSize : 18, weight: .semibold)
    }

    /// 造词词条最大展示宽度：iPad 占屏幕一半，超出才折中间；0 表示不按宽度截断
    static var addWordTextMaxWidth: CGFloat {
        guard isPad else { return 0 }
        return (UIScreen.main.bounds.width / 2).rounded()
    }

    /// 约束用的词条宽度上限：手机不限制（沿用按字数折叠）
    static var addWordTextWidthCap: CGFloat {
        let width = addWordTextMaxWidth
        return width > 0 ? width : 10_000
    }

    /// 造词状态整体宽度上限：编码 + 箭头 + 半个屏幕的词条
    static var addWordStatusWidthCap: CGFloat {
        isPad ? addWordTextWidthCap + 140 : 148
    }
}

protocol CandidateBarViewDelegate: AnyObject {
    func candidateBar(_ bar: CandidateBarView, didSelect index: Int)
    func candidateBarDidTapExpand(_ bar: CandidateBarView)
    func candidateBarDidTapCode(_ bar: CandidateBarView)
    func candidateBarDidTapAddWord(_ bar: CandidateBarView)
    // 多个候选时打开排序。再点一次表示完成。
    func candidateBarDidTapRank(_ bar: CandidateBarView)
    func candidateBarDidCancelAddWord(_ bar: CandidateBarView)
    func candidateBarDidSaveAddWord(_ bar: CandidateBarView)
    /// 造词焦点在编码/词条间切换
    func candidateBar(_ bar: CandidateBarView, didChangeAddWordEditingCode editingCode: Bool)
    // 从最近汉字里滑选结束：text 为空表示未选字，直接退出
    func candidateBarDidFinishPickingHanzi(_ bar: CandidateBarView, text: String)
}

/// 首行候选格：外层满高热区；词条统一纵向居中；编码在文字对齐基础上左贴紧定位
private final class CandidateBarCell: UICollectionViewCell {
    static let reuseId = "CandidateBarCell"
    /// iPad 使用更大的候选字号，iPhone 保持原字号
    static var candidateFont: UIFont { KeyboardMetrics.candidateFont }
    static let codeFont = UIFont.monospacedSystemFont(ofSize: 8, weight: .regular)
    static let commentFont = KeyboardMetrics.candidateCommentFont
    static var horizontalPadding: CGFloat { CandidateBarLayout.horizontalPadding }
    /// 调试：画出整格热区（装真机看完后关掉）
    static var showHitAreaDebug = false

    private let textLabel = UILabel()
    private let commentLabel = UILabel()
    private let codeLabel = UILabel()
    private let codeHitButton = UIButton(type: .custom)
    private let hitAreaDebugView = UIView()
    /// 造词滑选的底色，盖在满高热区上，但不贴候选栏上下边
    private let pickFillView = UIView()
    private var theme = KeyboardTheme.current(style: .light)
    private var debugIndex = 0
    private var pickSelected = false
    private var pickMode = false
    private var textLeadingConstraint: NSLayoutConstraint!
    private var textCenterXConstraint: NSLayoutConstraint!
    /// 注释不越过格子右缘；滑选居中单字时关掉，避免反压词条宽度
    private var commentTrailingConstraint: NSLayoutConstraint!
    var onCodeTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        isOpaque = false
        contentView.clipsToBounds = false
        contentView.isOpaque = false
        layer.cornerRadius = 0
        contentView.layer.cornerRadius = 0
        // 整格铺满高热区底色；只涂 contentView，避免和 cell 叠两层把暗色衬得更亮
        contentView.backgroundColor = hitFill()
        backgroundColor = .clear

        // 外层整格 = 点击热区（铺满候选栏高度）
        hitAreaDebugView.isUserInteractionEnabled = false
        hitAreaDebugView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hitAreaDebugView)

        // 滑选底色：热区仍是整格，这层只负责选中外观，上下至少留 5pt
        pickFillView.isUserInteractionEnabled = false
        pickFillView.isHidden = true
        pickFillView.layer.cornerRadius = 8
        pickFillView.layer.cornerCurve = .continuous
        pickFillView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(pickFillView)

        // 词条： intrinsic 最小包裹；所有格共用同一纵向中线
        textLabel.font = Self.candidateFont
        textLabel.textAlignment = .left
        textLabel.setContentHuggingPriority(.required, for: .horizontal)
        textLabel.setContentHuggingPriority(.required, for: .vertical)
        textLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(textLabel)

        commentLabel.font = Self.commentFont
        commentLabel.textAlignment = .left
        commentLabel.isHidden = true
        commentLabel.lineBreakMode = .byClipping
        commentLabel.setContentHuggingPriority(.required, for: .horizontal)
        commentLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        commentLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(commentLabel)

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

            pickFillView.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 5),
            pickFillView.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -5),
            pickFillView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            pickFillView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),

            // 词条略偏下，与工具栏/编码区纵向对齐
            textLabel.centerYAnchor.constraint(
                equalTo: contentView.centerYAnchor,
                constant: candidateBarContentShift
            ),
            commentLabel.leadingAnchor.constraint(equalTo: textLabel.trailingAnchor, constant: 4),
            commentLabel.centerYAnchor.constraint(equalTo: textLabel.centerYAnchor),

            // 编码在文字对齐基础上再定位：左缘对齐词条，底边贴词条顶
            codeLabel.leadingAnchor.constraint(equalTo: textLabel.leadingAnchor),
            codeLabel.trailingAnchor.constraint(lessThanOrEqualTo: textLabel.trailingAnchor),
            codeLabel.bottomAnchor.constraint(equalTo: textLabel.topAnchor, constant: -1),

            codeHitButton.leadingAnchor.constraint(equalTo: codeLabel.leadingAnchor, constant: -2),
            codeHitButton.trailingAnchor.constraint(equalTo: codeLabel.trailingAnchor, constant: 2),
            codeHitButton.topAnchor.constraint(equalTo: codeLabel.topAnchor, constant: -2),
            codeHitButton.bottomAnchor.constraint(equalTo: codeLabel.bottomAnchor, constant: 2)
        ])
        textLeadingConstraint = textLabel.leadingAnchor.constraint(
            equalTo: contentView.leadingAnchor,
            constant: Self.horizontalPadding
        )
        textCenterXConstraint = textLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor)
        textLeadingConstraint.isActive = true
        // 注释尾边限制单列使用；滑选居中的单字不带注释，启用它反而会把字挤窄裁掉
        commentTrailingConstraint = commentLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: contentView.trailingAnchor,
            constant: -4
        )
        commentTrailingConstraint.isActive = true
        // 底色跟字走，高度让给上下 5pt，避免贴住候选栏
        let pickCenterY = pickFillView.centerYAnchor.constraint(equalTo: textLabel.centerYAnchor)
        let pickHeight = pickFillView.heightAnchor.constraint(equalToConstant: 32)
        pickCenterY.priority = .defaultHigh
        pickHeight.priority = .defaultHigh
        pickCenterY.isActive = true
        pickHeight.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // 整格命中（与键帽外层热区同理），不因透明子视图漏点
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, bounds.contains(point) else {
            return nil
        }
        if !codeHitButton.isHidden {
            let codePoint = convert(point, to: codeHitButton)
            if codeHitButton.bounds.contains(codePoint) {
                return codeHitButton
            }
        }
        return self
    }

    // 滑选单字格宽：按这个字自己的字形宽度 + 左右内边距，保证字完整不裁
    // iPad 与 iPhone 用同一套宽度，不再把单字拉伸铺满
    static func pickWidth(for text: String) -> CGFloat {
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: candidateFont]).width)
        // 多留 1pt 兜住字形抗锯齿的溢出，避免边缘被切
        return textWidth + 1 + 6 * 2
    }

    static func preferredWidth(for text: String, comment: String? = nil) -> CGFloat {
        let textWidth = (text as NSString).size(withAttributes: [.font: candidateFont]).width
        var pairWidth = textWidth
        if KeyboardPrefs.showCommentInPanel, let comment, !comment.isEmpty {
            pairWidth += 4 + (comment as NSString).size(withAttributes: [.font: commentFont]).width
        }
        let width = ceil(pairWidth) + horizontalPadding * 2
        let floor = CandidateBarLayout.minimumChipWidth
        return floor > 0 ? max(width, floor) : width
    }

    /// 编码最大宽度：不超过词条文字宽度，避免画出首个候选格
    static func preferredCodeMaxWidth(forCandidate text: String) -> CGFloat {
        max(12, ceil((text as NSString).size(withAttributes: [.font: candidateFont]).width))
    }

    func configure(
        text: String,
        comment: String?,
        preeditCode: String?,
        theme: KeyboardTheme,
        index: Int,
        pickSelected: Bool = false,
        centered: Bool = false,
        onCodeTap: (() -> Void)?
    ) {
        self.theme = theme
        self.debugIndex = index
        self.pickSelected = pickSelected
        self.onCodeTap = onCodeTap
        textLabel.text = text
        textLabel.textColor = theme.keyTitle
        codeLabel.textColor = theme.keyTitle
        setPickCentered(centered)

        let showComment = KeyboardPrefs.showCommentInPanel && !(comment ?? "").isEmpty && !centered
        commentLabel.text = showComment ? comment : nil
        commentLabel.textColor = theme.keyTitle.withAlphaComponent(0.55)
        commentLabel.isHidden = !showComment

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

    // 真机键盘宿主会丢掉 alpha 为 0 的像素，整格 .clear 时点词旁边等于没点到。
    // 亮色用白、暗色用黑，各 1% 透明度，直角铺满，避免暗色下发白的圆角色块。
    private func hitFill() -> UIColor {
        if traitCollection.userInterfaceStyle == .dark {
            return UIColor.black.withAlphaComponent(0.01)
        }
        return UIColor.white.withAlphaComponent(0.01)
    }

    // 滑选中的字：强调色底，和未选字区分开
    func setPickSelected(_ on: Bool) {
        guard pickSelected != on else { return }
        pickSelected = on
        applyHighlight(isHighlighted || isSelected)
    }

    // 选字条里单字居中，方便手指滑过
    func setPickCentered(_ on: Bool) {
        pickMode = on
        textLabel.textAlignment = on ? .center : .left
        textCenterXConstraint.isActive = on
        textLeadingConstraint.isActive = !on
        // 居中单字没有注释，松掉右侧限制，让字完整画在自己的格子里
        commentTrailingConstraint.isActive = !on
        if !on {
            pickFillView.isHidden = true
        }
    }

    private func applyHighlight(_ on: Bool) {
        layer.cornerRadius = 0
        backgroundColor = .clear
        contentView.layer.cornerRadius = 0
        // 滑选时热区仍铺满整格；未选字用芯片底；选中固定眉峰红，不跟可配置强调色
        if pickMode {
            contentView.backgroundColor = hitFill()
            pickFillView.isHidden = false
            pickFillView.isOpaque = true
            let fill = pickSelected ? KeyboardTheme.accentRed : theme.chipFill
            pickFillView.backgroundColor = fill
            textLabel.textColor = theme.contrastingTitle(on: fill)
            codeLabel.textColor = theme.contrastingTitle(on: fill)
            return
        }
        pickFillView.isHidden = true
        textLabel.textColor = theme.keyTitle
        codeLabel.textColor = theme.keyTitle
        if Self.showHitAreaDebug {
            // 调试态保留热区底色，高亮时加深描边
            hitAreaDebugView.layer.borderWidth = on ? 2.5 : 1
            hitAreaDebugView.layer.borderColor = (on ? UIColor.systemRed : UIColor.systemRed.withAlphaComponent(0.85)).cgColor
            contentView.backgroundColor = hitFill()
        } else {
            // iPad 键面统一后 specialKeyFill 不再变暗，按下色改用专门的高亮色
            contentView.backgroundColor = on ? theme.keyPressedFill.withAlphaComponent(0.35) : hitFill()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle else { return }
        applyHighlight(isHighlighted || isSelected)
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
        pickSelected = false
        pickMode = false
        pickFillView.isHidden = true
        setPickCentered(false)
        codeLabel.text = nil
        codeLabel.isHidden = true
        codeHitButton.isHidden = true
        commentLabel.text = nil
        commentLabel.isHidden = true
        textLabel.textColor = theme.keyTitle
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
final class CandidateBarView: UIView, UIGestureRecognizerDelegate {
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
    private let englishHintLabel = UILabel()

    /// 右侧一体胶囊：展开 | 造词
    private let toolCapsule = UIView()
    private let toolStack = UIStackView()
    private let expandButton = UIButton(type: .system)
    private let rankButton = UIButton(type: .system)
    private let addButton = UIButton(type: .system)
    private let cancelAddButton = UIButton(type: .system)
    private let saveAddButton = UIButton(type: .system)
    private let finishPickButton = UIButton(type: .system)
    private let dividerExpandAdd = ToolDividerView()
    private let dividerRankAdd = ToolDividerView()
    private let dividerCancelSave = ToolDividerView()
    private let separator = UIView()

    private var theme = KeyboardTheme.current(style: .light)
    private var lastCandidates: [String] = []
    private var lastComments: [String] = []
    private var lastPreedit = ""
    private var displayedPreeditCode: String?
    private var isExpanded = false
    private var isEnglishMode = false
    private(set) var visibleCount = 0

    private(set) var isAddWordMode = false
    private(set) var addWordCode = ""
    private(set) var addWordText = ""
    /// 造词时焦点：点选编码可改码，点选词条继续组词
    private(set) var isEditingAddWordCode = false
    /// 从最近汉字滑选造词，还没进入编码/词条编辑
    private(set) var isPickingRecentHanzi = false
    /// 没有编码时，记录里是否已有汉字（决定造词是否可点）
    private var recentHanziAvailable = false
    /// 当前这组候选可以拖动排序时才露出「排序」
    private var rankAvailable = false
    /// 滑选字池（全部最近字）；栏上只显示能排满的后缀
    private var allRecentPickChars: [String] = []
    private var recentPickChars: [String] = []
    /// 滑选顺序；组词时按从左到右排
    private var pickedIndices: [Int] = []

    private var pickTouchStart: CGPoint = .zero
    private var pickAnchorIndex: Int?
    private var lastDragIndex: Int?
    private var pickDragMoved = false
    private var pickGesture: UILongPressGestureRecognizer!
    private var pickEdgeDelta: CGFloat = 0
    private var pickEdgeTimer: Timer?
    /// 避免 layoutSubviews 每帧 invalidate，减少打字时布局抖动
    private var lastLaidOutCandidateSize: CGSize = .zero

    private var containerLeadingNormal: NSLayoutConstraint!
    private var containerLeadingAddWord: NSLayoutConstraint!
    // 有工具栏时贴胶囊左侧；英文隐藏工具栏时贴栏右缘
    private var containerTrailingToTools: NSLayoutConstraint!
    private var containerTrailingFull: NSLayoutConstraint!
    private var loneCodeWidth: NSLayoutConstraint!
    // 工具胶囊用固定宽度，避免被左侧候选字挤成 0
    private var toolCapsuleWidth: NSLayoutConstraint!
    // 造词状态整体宽度上限：iPad 放宽到半屏，避免词条被过早压缩
    private var addWordStatusMaxWidth: NSLayoutConstraint!
    // 造词词条自身宽度上限：iPad 为屏幕一半，超出折中间
    private var addWordTextMaxWidth: NSLayoutConstraint!

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = CandidateBarLayout.itemSpacing
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        clipsToBounds = false
        setupViews()
        setupConstraints()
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
        // 造词状态：编码最多 4 位；iPad 与候选同字号，iPhone 保持原字号
        addWordCodeLabel.font = CandidateBarLayout.addWordCodeFont
        addWordCodeLabel.isUserInteractionEnabled = true
        addWordCodeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        addWordCodeLabel.setContentHuggingPriority(.required, for: .horizontal)
        addWordCodeLabel.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(addWordCodeTapped))
        )

        addWordArrowLabel.text = "→"
        addWordArrowLabel.font = CandidateBarLayout.addWordArrowFont
        addWordArrowLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        addWordArrowLabel.setContentHuggingPriority(.required, for: .horizontal)

        addWordTextLabel.font = CandidateBarLayout.addWordTextFont
        addWordTextLabel.lineBreakMode = .byClipping
        addWordTextLabel.isUserInteractionEnabled = true
        addWordTextLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addWordTextLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addWordTextLabel.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(addWordTextTapped))
        )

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

        configureToolButton(rankButton, titleFont: .systemFont(ofSize: 13, weight: .semibold))
        rankButton.setTitle("排序", for: .normal)
        rankButton.isHidden = true

        configureToolButton(addButton, titleFont: .systemFont(ofSize: 13, weight: .semibold))
        addButton.setTitle("造词", for: .normal)

        configureToolButton(cancelAddButton, titleFont: .systemFont(ofSize: 13, weight: .medium))
        cancelAddButton.setTitle("取消", for: .normal)
        cancelAddButton.isHidden = true

        configureToolButton(saveAddButton, titleFont: .systemFont(ofSize: 13, weight: .bold))
        saveAddButton.setTitle("保存", for: .normal)
        saveAddButton.isHidden = true

        configureToolButton(finishPickButton, titleFont: .systemFont(ofSize: 13, weight: .semibold))
        finishPickButton.setTitle("完成选字", for: .normal)
        finishPickButton.isHidden = true

        for b in [expandButton, rankButton, addButton, cancelAddButton, saveAddButton, finishPickButton] {
            b.addTarget(self, action: #selector(buttonTapped(_:)), for: .touchUpInside)
        }

        // 默认工具：展开 | 排序 | 造词。排序只在有多个可排候选时出现。
        toolStack.addArrangedSubview(expandButton)
        toolStack.addArrangedSubview(dividerExpandAdd)
        toolStack.addArrangedSubview(rankButton)
        toolStack.addArrangedSubview(dividerRankAdd)
        toolStack.addArrangedSubview(addButton)
        dividerRankAdd.isHidden = true
        // 造词工具（默认隐藏）
        toolStack.addArrangedSubview(cancelAddButton)
        toolStack.addArrangedSubview(dividerCancelSave)
        toolStack.addArrangedSubview(saveAddButton)
        toolStack.addArrangedSubview(finishPickButton)
        dividerCancelSave.isHidden = true

        // 选字：按下后滑动经过的字都算选中；轻点切换单个字
        pickGesture = UILongPressGestureRecognizer(target: self, action: #selector(pickPanned(_:)))
        pickGesture.minimumPressDuration = 0
        // 允许手指立刻滑走，不要因为移动超过默认 10pt 而失败
        pickGesture.allowableMovement = 1000
        pickGesture.cancelsTouchesInView = true
        pickGesture.delegate = self
        collectionView.addGestureRecognizer(pickGesture)

        candidatesContainer.clipsToBounds = true
        candidatesContainer.translatesAutoresizingMaskIntoConstraints = false
        // 空间不足时压缩候选区，保住右侧工具栏
        candidatesContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        candidatesContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(candidatesContainer)

        // 横向列表：cell 高度 = 候选区全高，整格可点
        collectionView.backgroundColor = .clear
        collectionView.clipsToBounds = true
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.delaysContentTouches = false
        collectionView.isDirectionalLockEnabled = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.disableScrollEdgeBlur()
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

        // 英文模式提示：淡色 English，字号与候选一致
        englishHintLabel.text = "English"
        englishHintLabel.font = CandidateBarCell.candidateFont
        englishHintLabel.textAlignment = .left
        englishHintLabel.isUserInteractionEnabled = false
        englishHintLabel.isHidden = true
        englishHintLabel.translatesAutoresizingMaskIntoConstraints = false
        candidatesContainer.addSubview(englishHintLabel)

        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
    }

    private func configureToolButton(_ button: UIButton, titleFont: UIFont? = nil) {
        button.translatesAutoresizingMaskIntoConstraints = false
        var config = UIButton.Configuration.plain()
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        config.titleLineBreakMode = .byClipping
        if let titleFont {
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = titleFont
                return outgoing
            }
        }
        button.configuration = config
        button.titleLabel?.numberOfLines = 1
        // 标题本身也不许被压没
        button.titleLabel?.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
    }

    private func setupConstraints() {
        containerLeadingNormal = candidatesContainer.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: 6
        )
        containerLeadingAddWord = candidatesContainer.leadingAnchor.constraint(
            equalTo: addWordStatusStack.trailingAnchor, constant: 6
        )
        containerLeadingAddWord.isActive = false
        // 按当前可见按钮量宽，切换模式时再改
        toolCapsuleWidth = toolCapsule.widthAnchor.constraint(equalToConstant: measuredToolCapsuleWidth())
        toolCapsuleWidth.priority = .required
        containerTrailingToTools = candidatesContainer.trailingAnchor.constraint(
            equalTo: toolCapsule.leadingAnchor, constant: -8
        )
        containerTrailingFull = candidatesContainer.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -8
        )
        containerTrailingFull.isActive = false

        // 造词状态宽度：iPad 词条最多半个屏幕，超出才折中间；iPhone 保持 148 的紧凑栏
        addWordStatusMaxWidth = addWordStatusStack.widthAnchor.constraint(
            lessThanOrEqualToConstant: CandidateBarLayout.addWordStatusWidthCap
        )
        addWordTextMaxWidth = addWordTextLabel.widthAnchor.constraint(
            lessThanOrEqualToConstant: CandidateBarLayout.addWordTextWidthCap
        )

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),

            toolCapsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            toolCapsule.centerYAnchor.constraint(equalTo: centerYAnchor, constant: candidateBarContentShift),
            toolCapsule.heightAnchor.constraint(equalToConstant: 30),
            toolCapsuleWidth,

            toolStack.topAnchor.constraint(equalTo: toolCapsule.topAnchor),
            toolStack.bottomAnchor.constraint(equalTo: toolCapsule.bottomAnchor),
            toolStack.leadingAnchor.constraint(equalTo: toolCapsule.leadingAnchor, constant: 2),
            toolStack.trailingAnchor.constraint(equalTo: toolCapsule.trailingAnchor, constant: -2),

            // 优先级低于隐藏时 stack 的折叠约束，避免和「完成选字」抢宽度
            {
                let expandMin = expandButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32)
                // 低于 stack 隐藏子视图时的折叠约束，避免把「完成选字」挤没
                expandMin.priority = UILayoutPriority(999)
                return expandMin
            }(),
            expandButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            rankButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            addButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            cancelAddButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            saveAddButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),
            finishPickButton.heightAnchor.constraint(equalTo: toolStack.heightAnchor),

            addWordStatusStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            addWordStatusStack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: candidateBarContentShift),
            addWordStatusMaxWidth,
            addWordTextMaxWidth,

            containerLeadingNormal,
            containerTrailingToTools,
            // 候选区铺满键上整块区域（顶到底）
            candidatesContainer.topAnchor.constraint(equalTo: topAnchor),
            candidatesContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            collectionView.leadingAnchor.constraint(equalTo: candidatesContainer.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: candidatesContainer.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: candidatesContainer.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: candidatesContainer.bottomAnchor),

            loneCodeLabel.leadingAnchor.constraint(equalTo: candidatesContainer.leadingAnchor, constant: 4),
            loneCodeLabel.trailingAnchor.constraint(lessThanOrEqualTo: candidatesContainer.trailingAnchor, constant: -4),
            loneCodeLabel.centerYAnchor.constraint(
                equalTo: candidatesContainer.centerYAnchor,
                constant: candidateBarContentShift
            ),
            loneCodeLabel.heightAnchor.constraint(equalToConstant: 32),
            loneCodeWidth,

            englishHintLabel.leadingAnchor.constraint(equalTo: candidatesContainer.leadingAnchor, constant: 10),
            englishHintLabel.centerYAnchor.constraint(
                equalTo: candidatesContainer.centerYAnchor,
                constant: candidateBarContentShift
            ),
            englishHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: candidatesContainer.trailingAnchor, constant: -8),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 候选列表后加入，滑选时字可能画到按钮上，每帧把工具栏抬到最前
        bringSubviewToFront(toolCapsule)
        bringSubviewToFront(separator)
        let size = candidatesContainer.bounds.size
        guard size.width > 1 else { return }
        let sizeChanged = abs(size.width - lastLaidOutCandidateSize.width) > 0.5
            || abs(size.height - lastLaidOutCandidateSize.height) > 0.5
        guard sizeChanged else { return }
        lastLaidOutCandidateSize = size
        // 尺寸变化时刷新 cell，保证撑满候选区
        if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            layout.invalidateLayout()
        }
        refreshFittingCount()
        updateCandidatesCentering()
        refreshPickLayout()
        if lastCandidates.isEmpty, !lastPreedit.isEmpty, !loneCodeLabel.isHidden {
            refreshCodeDisplay()
        }
    }

    func setEnglishMode(_ english: Bool) {
        isEnglishMode = english
        refreshCandidatesAreaVisibility()
        refreshToolCapsuleVisibility()
    }

    // 英文模式在候选区显示淡色 English；中文按编码/候选显隐
    private func refreshCandidatesAreaVisibility() {
        englishHintLabel.textColor = theme.keyTitle.withAlphaComponent(0.32)

        if isAddWordMode || isPickingRecentHanzi {
            englishHintLabel.isHidden = true
            candidatesContainer.isHidden = false
            return
        }
        if isEnglishMode {
            candidatesContainer.isHidden = false
            englishHintLabel.isHidden = false
            collectionView.isHidden = true
            loneCodeLabel.isHidden = true
            return
        }

        englishHintLabel.isHidden = true
        let idle = lastCandidates.isEmpty && lastPreedit.isEmpty
        candidatesContainer.isHidden = idle
        if !idle {
            refreshCodeDisplay()
        }
    }

    // 英文直出时收起展开/造词/排序；造词或滑选中仍保留操作按钮
    private func refreshToolCapsuleVisibility() {
        let hideTools = isEnglishMode && !isAddWordMode && !isPickingRecentHanzi
        toolCapsule.isHidden = hideTools
        toolCapsule.alpha = hideTools ? 0 : 1
        toolCapsule.isUserInteractionEnabled = !hideTools
        // 藏掉后宽度归零，避免仍占右侧空白
        toolCapsuleWidth.constant = hideTools ? 0 : measuredToolCapsuleWidth()
        containerTrailingToTools.isActive = !hideTools
        containerTrailingFull.isActive = hideTools
        setNeedsLayout()
    }

    private func applyToolCapsuleChrome() {
        toolCapsule.backgroundColor = theme.specialKeyFill.withAlphaComponent(0.55)
        let hairline = theme.keyTitle.withAlphaComponent(0.18)
        [dividerExpandAdd, dividerRankAdd, dividerCancelSave].forEach { $0.backgroundColor = hairline }
        let tint = theme.keyTitle
        [expandButton, rankButton, addButton, cancelAddButton, saveAddButton, finishPickButton].forEach { $0.tintColor = tint }
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = theme.candidateBackground
        applyToolCapsuleChrome()
        addWordCodeLabel.textColor = theme.keyTitle
        addWordArrowLabel.textColor = theme.keyTitle.withAlphaComponent(0.7)
        addWordTextLabel.textColor = theme.keyTitle
        if isAddWordMode {
            refreshAddWordStatus()
        }
        if isPickingRecentHanzi {
            collectionView.reloadData()
        }
        separator.backgroundColor = theme.separator
        loneCodeLabel.textColor = theme.keyTitle
        englishHintLabel.textColor = theme.keyTitle.withAlphaComponent(0.32)
        update(preedit: lastPreedit, candidates: lastCandidates)
        refreshCandidatesAreaVisibility()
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

    /// 进入造词：左侧显示编码与词条（可点选切换编辑目标），中间仍可看编码/候选继续组词
    func beginAddWord(code: String, text: String) {
        isAddWordMode = true
        isEditingAddWordCode = false
        addWordCode = String(code.lowercased().prefix(4))
        addWordText = text
        refreshAddWordStatus()
        updateSaveEnabled()
        candidatesContainer.isHidden = false
        englishHintLabel.isHidden = true

        addWordStatusStack.alpha = 0
        addWordStatusStack.isHidden = false
        containerLeadingNormal.isActive = false
        containerLeadingAddWord.isActive = true
        setNeedsLayout()
        layoutIfNeeded()
        updateDisplayedPreeditCode()
        reloadCandidates(resetOffset: true)
        refreshCodeDisplay()
        refreshCandidatesAreaVisibility()

        // 先切工具栏再做透明度动画，避免 isHidden 动画把按钮宽度收成 0
        applyToolMode(.addWord)
        refreshToolCapsuleVisibility()
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut]) {
            self.addWordStatusStack.alpha = 1
            self.layoutIfNeeded()
        }
    }

    func endAddWord() {
        isAddWordMode = false
        isEditingAddWordCode = false
        addWordCode = ""
        addWordText = ""

        containerLeadingAddWord.isActive = false
        containerLeadingNormal.isActive = true

        applyToolMode(.normal)
        refreshToolCapsuleVisibility()
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut]) {
            self.addWordStatusStack.alpha = 0
            self.layoutIfNeeded()
        } completion: { _ in
            self.addWordStatusStack.isHidden = true
            self.addWordStatusStack.alpha = 1
            self.update(preedit: self.lastPreedit, candidates: self.lastCandidates)
            self.refreshCandidatesAreaVisibility()
        }
    }

    /// 切换造词编辑目标：编码 / 词条
    func setEditingAddWordCode(_ editingCode: Bool) {
        guard isAddWordMode, isEditingAddWordCode != editingCode else { return }
        isEditingAddWordCode = editingCode
        refreshAddWordStatus()
        delegate?.candidateBar(self, didChangeAddWordEditingCode: editingCode)
    }

    private enum CandidateToolMode {
        case normal
        case addWord
        case pickHanzi
    }

    // 右侧工具：平时是展开|造词，造词中是取消|保存，滑选时只留完成选字
    private func applyToolMode(_ mode: CandidateToolMode) {
        expandButton.isHidden = mode != .normal
        dividerExpandAdd.isHidden = mode != .normal
        let showRank = mode == .normal && rankAvailable
        rankButton.isHidden = !showRank
        dividerRankAdd.isHidden = !showRank
        addButton.isHidden = mode != .normal

        cancelAddButton.isHidden = mode != .addWord
        dividerCancelSave.isHidden = mode != .addWord
        saveAddButton.isHidden = mode != .addWord
        finishPickButton.isHidden = mode != .pickHanzi
        // 英文直出时宽度由 refreshToolCapsuleVisibility 归零，这里别又撑开
        if !(isEnglishMode && !isAddWordMode && !isPickingRecentHanzi) {
            toolCapsuleWidth.constant = measuredToolCapsuleWidth()
            toolCapsule.invalidateIntrinsicContentSize()
        }
    }

    // 可见按钮标题宽度 + 内边距；隐藏按钮不计入
    private func measuredToolCapsuleWidth() -> CGFloat {
        let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        func titleWidth(_ button: UIButton, fallback: CGFloat) -> CGFloat {
            let title = button.title(for: .normal) ?? ""
            if title.isEmpty {
                return fallback
            }
            let textW = ceil((title as NSString).size(withAttributes: [.font: font]).width)
            // 左右内边距 10+10，再留 4pt，避免和按钮固有宽度打架后被裁掉
            return textW + 24
        }
        var width: CGFloat = 4
        if !expandButton.isHidden { width += 36 }
        if !dividerExpandAdd.isHidden { width += 1 }
        if !rankButton.isHidden { width += titleWidth(rankButton, fallback: 48) }
        if !dividerRankAdd.isHidden { width += 1 }
        if !addButton.isHidden { width += titleWidth(addButton, fallback: 48) }
        if !cancelAddButton.isHidden { width += titleWidth(cancelAddButton, fallback: 48) }
        if !dividerCancelSave.isHidden { width += 1 }
        if !saveAddButton.isHidden { width += titleWidth(saveAddButton, fallback: 48) }
        if !finishPickButton.isHidden { width += titleWidth(finishPickButton, fallback: 76) }
        return max(width, 44)
    }

    func appendAddWordText(_ text: String) {
        guard isAddWordMode, !isEditingAddWordCode else { return }
        addWordText += text
        refreshAddWordStatus()
        updateSaveEnabled()
    }

    /// 编辑编码：只收 a–z，最多 4 位
    func appendAddWordCode(_ text: String) {
        guard isAddWordMode, isEditingAddWordCode else { return }
        let filtered = text.lowercased().filter { $0 >= "a" && $0 <= "z" }
        guard !filtered.isEmpty else { return }
        let room = max(0, 4 - addWordCode.count)
        guard room > 0 else { return }
        addWordCode += String(filtered.prefix(room))
        refreshAddWordStatus()
        updateSaveEnabled()
    }

    func deleteAddWordBackward() {
        guard isAddWordMode else { return }
        if isEditingAddWordCode {
            guard !addWordCode.isEmpty else { return }
            addWordCode.removeLast()
        } else {
            guard !addWordText.isEmpty else { return }
            addWordText.removeLast()
        }
        refreshAddWordStatus()
        updateSaveEnabled()
    }

    private func refreshAddWordStatus() {
        let codeDisplay = addWordCode.isEmpty ? "?" : addWordCode
        let textDisplay = addWordTextDisplay()
        let active = theme.keyTitle
        let inactive = theme.keyTitle.withAlphaComponent(0.45)
        // 当前编辑目标加下划线，另一项略淡
        if isEditingAddWordCode {
            addWordCodeLabel.attributedText = underlined(codeDisplay, color: active, font: addWordCodeLabel.font)
            addWordTextLabel.attributedText = plain(textDisplay, color: inactive, font: addWordTextLabel.font)
        } else {
            addWordCodeLabel.attributedText = plain(codeDisplay, color: inactive, font: addWordCodeLabel.font)
            addWordTextLabel.attributedText = underlined(textDisplay, color: active, font: addWordTextLabel.font)
        }
    }

    private func plain(_ text: String, color: UIColor, font: UIFont?) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: font ?? CandidateBarLayout.addWordTextFont,
            .foregroundColor: color
        ])
    }

    private func underlined(_ text: String, color: UIColor, font: UIFont?) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: font ?? CandidateBarLayout.addWordTextFont,
            .foregroundColor: color,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: color.withAlphaComponent(0.85)
        ])
    }

    @objc private func addWordCodeTapped() {
        guard isAddWordMode else { return }
        setEditingAddWordCode(true)
    }

    @objc private func addWordTextTapped() {
        guard isAddWordMode else { return }
        setEditingAddWordCode(false)
    }

    // 造词词条展示：iPad 只在超过半个屏幕宽时折中间；iPhone 沿用 4 字以上折中间
    private func addWordTextDisplay() -> String {
        guard !addWordText.isEmpty else { return "…" }
        let maxWidth = CandidateBarLayout.addWordTextMaxWidth
        guard maxWidth > 1 else { return Self.displayTruncatedWord(addWordText) }
        return Self.middleTruncated(addWordText, font: CandidateBarLayout.addWordTextFont, maxWidth: maxWidth)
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

    // 有两个及以上可排序候选时露出按钮；造词和滑选里先藏起来。
    func setCandidateRankAvailable(_ available: Bool) {
        guard rankAvailable != available else { return }
        rankAvailable = available
        guard !isAddWordMode, !isPickingRecentHanzi else { return }
        // 英文直出不显示右侧工具栏
        if isEnglishMode {
            refreshToolCapsuleVisibility()
            return
        }
        rankButton.isHidden = !available
        dividerRankAdd.isHidden = !available
        toolCapsuleWidth.constant = measuredToolCapsuleWidth()
        toolCapsule.invalidateIntrinsicContentSize()
    }

    // 无编码时，最近汉字记录非空也可以点造词
    func setRecentHanziAvailable(_ available: Bool) {
        recentHanziAvailable = available
        refreshAddButtonAvailability()
    }

    func update(preedit: String, candidates: [String], comments: [String] = []) {
        let preeditChanged = preedit != lastPreedit
        let candidatesChanged = candidates != lastCandidates
        let commentsChanged = comments != lastComments
        guard preeditChanged || candidatesChanged || commentsChanged || isAddWordMode else {
            refreshAddButtonAvailability()
            return
        }
        lastPreedit = preedit
        lastCandidates = candidates
        lastComments = comments
        // 滑选界面自己画最近汉字，不让编码候选盖掉
        if isPickingRecentHanzi {
            refreshAddButtonAvailability()
            return
        }

        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)

            let idle = !isAddWordMode && !isEnglishMode && candidates.isEmpty && preedit.isEmpty
            candidatesContainer.isHidden = idle

            if candidatesChanged || preeditChanged {
                // 先算好首格编码，再刷新列表，避免闪一下无编码
                updateDisplayedPreeditCode()
            }
            if candidatesChanged || commentsChanged {
                reloadCandidates(resetOffset: true)
            }
            if candidatesChanged || commentsChanged || preeditChanged {
                refreshCodeDisplay()
            }
            refreshCandidatesAreaVisibility()

            if !isAddWordMode {
                // 展开按钮仅在有溢出候选时激活（见 updateExpandAvailability）
                if candidates.isEmpty {
                    updateExpandAvailability(overflow: false)
                }
                refreshAddButtonAvailability()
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
        if isPickingRecentHanzi {
            return recentPickChars
        }
        let available = candidatesContainer.bounds.width
        if isExpanded, available > 1 {
            return Self.fittingCandidates(lastCandidates, comments: lastComments, inWidth: available)
        }
        return lastCandidates
    }

    // 有编码，或已经记下汉字时，造词可点
    private func refreshAddButtonAvailability() {
        guard !isAddWordMode, !isPickingRecentHanzi else { return }
        let can = !lastPreedit.isEmpty || recentHanziAvailable
        addButton.isEnabled = can
        addButton.alpha = can ? 1 : 0.45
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
        updateCandidatesCentering()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func refreshFittingCount() {
        let available = candidatesContainer.bounds.width
        guard available > 1 else { return }
        if isPickingRecentHanzi {
            // 滑选自己处理贴边滚动，不用列表的横滑抢走手势
            collectionView.isScrollEnabled = false
            collectionView.alwaysBounceHorizontal = false
            return
        }
        if lastCandidates.isEmpty {
            visibleCount = 0
            collectionView.isScrollEnabled = false
            collectionView.alwaysBounceHorizontal = false
            updateExpandAvailability(overflow: false)
            applyCandidateContentInset(0)
            return
        }
        let fittingCount = Self.fittingCandidates(lastCandidates, comments: lastComments, inWidth: available).count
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

    // 候选铺不满栏宽时居中，方便点选；可横滑或滑选时仍左对齐
    private func updateCandidatesCentering() {
        guard !isPickingRecentHanzi, !lastCandidates.isEmpty else {
            applyCandidateContentInset(0)
            return
        }
        let available = candidatesContainer.bounds.width
        guard available > 1 else { return }

        // 手机等窄屏不居中，只有 iPad / 折叠屏展开这类大宽屏才居中
        guard Self.prefersCenteredCandidates(width: available) else {
            applyCandidateContentInset(0)
            return
        }

        let displayed = barDisplayedCandidates
        let spacing = CandidateBarLayout.itemSpacing
        var total: CGFloat = 0
        for (index, text) in displayed.enumerated() {
            let comment = index < lastComments.count ? lastComments[index] : nil
            let chip = CandidateBarCell.preferredWidth(for: text, comment: comment)
            total += index == 0 ? chip : spacing + chip
        }

        let inset = (!collectionView.isScrollEnabled && total < available - 0.5)
            ? max(0, (available - total) / 2)
            : 0
        applyCandidateContentInset(inset)
    }

    // 大宽屏判定：iPad 一律算；折叠屏（Duo 这类）要展开后短边明显大于直板手机
    // 传入选区宽度，浮动键盘、分屏变窄时仍按左对齐处理
    private static func prefersCenteredCandidates(width: CGFloat) -> Bool {
        // 居中由设置项控制，默认关（左对齐）
        guard KeyboardPrefs.centerCandidatesOnWideScreen else { return false }
        let screen = UIScreen.main.bounds
        let shortSide = min(screen.width, screen.height)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        // 直板手机短边最大约 440pt；折叠屏合上时也是手机宽度，不居中
        guard isPad || shortSide >= 480 else { return false }
        // 窄键盘（浮动、分屏）即使大屏也不居中
        return width >= max(480, shortSide * 0.55)
    }

    private func applyCandidateContentInset(_ leading: CGFloat) {
        let inset = UIEdgeInsets(top: 0, left: leading, bottom: 0, right: leading)
        guard collectionView.contentInset != inset else { return }
        collectionView.contentInset = inset
        if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            layout.sectionInset = .zero
        }
        // 居中后把偏移归零，避免仍停在旧左对齐位置
        if collectionView.contentOffset.x != 0, !collectionView.isDragging, !collectionView.isDecelerating {
            collectionView.setContentOffset(.zero, animated: false)
        }
    }

    // 仅当栏内放不下全部候选（或已展开可收起）时激活展开按钮
    private func updateExpandAvailability(overflow: Bool) {
        guard !isAddWordMode, !isPickingRecentHanzi else { return }
        let enabled = isExpanded || overflow
        expandButton.isEnabled = enabled
        expandButton.alpha = enabled ? 1 : 0.35
    }

    private static func fittingCandidates(_ candidates: [String], comments: [String], inWidth width: CGFloat) -> [String] {
        var used: CGFloat = 0
        var result: [String] = []
        let spacing = CandidateBarLayout.itemSpacing
        for (index, text) in candidates.enumerated() {
            let comment = index < comments.count ? comments[index] : nil
            let chipWidth = CandidateBarCell.preferredWidth(for: text, comment: comment)
            let extra = result.isEmpty ? chipWidth : spacing + chipWidth
            if used + extra > width { break }
            used += extra
            result.append(text)
        }
        return result
    }

    @objc private func codeTapped() {
        guard !isAddWordMode, !isPickingRecentHanzi else { return }
        delegate?.candidateBarDidTapCode(self)
    }

    @objc private func buttonTapped(_ sender: UIButton) {
        if sender === expandButton {
            delegate?.candidateBarDidTapExpand(self)
        } else if sender === rankButton {
            delegate?.candidateBarDidTapRank(self)
        } else if sender === addButton {
            delegate?.candidateBarDidTapAddWord(self)
        } else if sender === cancelAddButton {
            delegate?.candidateBarDidCancelAddWord(self)
        } else if sender === saveAddButton {
            delegate?.candidateBarDidSaveAddWord(self)
        } else if sender === finishPickButton {
            delegate?.candidateBarDidFinishPickingHanzi(self, text: pickedRecentHanziText)
        }
    }

    // 进入滑选：按宽度铺最近汉字，右侧只留「完成选字」
    func beginPickingRecentHanzi(_ characters: [String]) {
        let chars = characters.filter { !$0.isEmpty }
        guard !chars.isEmpty else { return }
        isPickingRecentHanzi = true
        allRecentPickChars = chars
        recentPickChars = chars
        pickedIndices = []
        pickAnchorIndex = nil
        lastDragIndex = nil
        pickDragMoved = false
        displayedPreeditCode = nil
        candidatesContainer.isHidden = false
        englishHintLabel.isHidden = true
        loneCodeLabel.isHidden = true
        collectionView.isHidden = false
        applyToolMode(.pickHanzi)
        refreshToolCapsuleVisibility()
        if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            layout.minimumLineSpacing = 0
        }
        setNeedsLayout()
        layoutIfNeeded()
        refreshPickLayout()
        // 宽度未就绪时 refreshPickLayout 可能早退，这里保证至少刷一次字池
        reloadCandidates(resetOffset: true)
        refreshPickSelectionAppearance()
    }

    // 退出滑选。resetTools 为 false 时留给紧接着的普通造词界面切换工具栏
    func endPickingRecentHanzi(resetTools: Bool = true) {
        guard isPickingRecentHanzi else { return }
        isPickingRecentHanzi = false
        allRecentPickChars = []
        recentPickChars = []
        pickedIndices = []
        pickAnchorIndex = nil
        lastDragIndex = nil
        pickDragMoved = false
        stopPickEdgeScroll()
        if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            layout.minimumLineSpacing = CandidateBarLayout.itemSpacing
        }
        if resetTools {
            applyToolMode(.normal)
        }
        refreshToolCapsuleVisibility()
        reloadCandidates(resetOffset: true)
        refreshCodeDisplay()
        refreshCandidatesAreaVisibility()
        refreshAddButtonAvailability()
    }

    // 回车或点「完成选字」都走这里
    func commitPickedHanzi() {
        delegate?.candidateBarDidFinishPickingHanzi(self, text: pickedRecentHanziText)
    }

    // 回删：撤销最后滑到的那个字
    func undoRecentHanziPick() {
        guard isPickingRecentHanzi, !pickedIndices.isEmpty else { return }
        pickedIndices.removeLast()
        refreshPickSelectionAppearance()
    }

    private var pickedRecentHanziText: String {
        pickedIndices.sorted().compactMap { index in
            recentPickChars.indices.contains(index) ? recentPickChars[index] : nil
        }.joined()
    }

    // 从最近的字往前取：每格按该字自身宽度 + 内边距累加；iPad 同样用 iPhone 的宽度，不再均分铺满
    private func refreshPickLayout() {
        guard isPickingRecentHanzi, !allRecentPickChars.isEmpty else { return }
        let available = candidatesContainer.bounds.width
        guard available > 1 else { return }

        // 逐字累加实际字宽，放不下就停，格子跟着字走
        var used: CGFloat = 0
        var tail: [String] = []
        for char in allRecentPickChars.reversed() {
            let width = CandidateBarCell.pickWidth(for: char)
            // 至少留一个字，哪怕窄屏
            if !tail.isEmpty, used + width > available { break }
            used += width
            tail.append(char)
        }
        let visible = Array(tail.reversed())

        let oldCount = recentPickChars.count
        guard recentPickChars != visible else { return }

        remapPickedIndices(fromOldCount: oldCount, toNewCount: visible.count)
        recentPickChars = visible
        collectionView.collectionViewLayout.invalidateLayout()
        reloadCandidates(resetOffset: true)
        collectionView.setContentOffset(.zero, animated: false)
        refreshPickSelectionAppearance()
    }

    // recentPickChars 始终是字池后缀，宽度变化时把已选下标映射过去
    private func remapPickedIndices(fromOldCount oldCount: Int, toNewCount newCount: Int) {
        guard !pickedIndices.isEmpty, oldCount > 0 else { return }
        let pool = allRecentPickChars.count
        let oldStart = pool - oldCount
        let newStart = pool - newCount
        pickedIndices = pickedIndices.compactMap { oldIndex in
            let absolute = oldStart + oldIndex
            let newIndex = absolute - newStart
            return (newIndex >= 0 && newIndex < newCount) ? newIndex : nil
        }
    }

    private func refreshPickSelectionAppearance() {
        let selected = Set(pickedIndices)
        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell),
                  let candidate = cell as? CandidateBarCell else { continue }
            candidate.setPickSelected(selected.contains(indexPath.item))
        }
        let hasSelection = !pickedIndices.isEmpty
        finishPickButton.alpha = hasSelection ? 1 : 0.45
    }

    private func addPickedIndex(_ index: Int) {
        guard recentPickChars.indices.contains(index), !pickedIndices.contains(index) else { return }
        pickedIndices.append(index)
        refreshPickSelectionAppearance()
    }

    // 手指快速滑过时补上中间跳过的字，一次滑动得到连续一段
    private func extendPickedDrag(to index: Int) {
        guard recentPickChars.indices.contains(index) else { return }
        let start = lastDragIndex ?? index
        if start == index {
            addPickedIndex(index)
            lastDragIndex = index
            return
        }
        let step = index > start ? 1 : -1
        var cursor = start
        while true {
            addPickedIndex(cursor)
            if cursor == index { break }
            cursor += step
        }
        lastDragIndex = index
    }

    private func togglePickedIndex(_ index: Int) {
        guard recentPickChars.indices.contains(index) else { return }
        if let pos = pickedIndices.firstIndex(of: index) {
            pickedIndices.remove(at: pos)
        } else {
            pickedIndices.append(index)
        }
        refreshPickSelectionAppearance()
    }

    private func indexForPick(at point: CGPoint) -> Int? {
        if let indexPath = collectionView.indexPathForItem(at: point) {
            return indexPath.item
        }
        var best: (index: Int, distance: CGFloat)?
        let contentX = point.x + collectionView.contentOffset.x
        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell) else { continue }
            // cell.center 在内容坐标系里，手指点是可视区域坐标
            let distance = abs(cell.center.x - contentX)
            if best == nil || distance < best!.distance {
                best = (indexPath.item, distance)
            }
        }
        return best?.index
    }

    // 只有滑选时才吃掉候选区的触摸，平时仍要点候选上屏
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pickGesture {
            return isPickingRecentHanzi
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func pickPanned(_ gesture: UILongPressGestureRecognizer) {
        guard isPickingRecentHanzi else { return }
        let point = gesture.location(in: collectionView)
        switch gesture.state {
        case .began:
            pickTouchStart = point
            pickAnchorIndex = indexForPick(at: point)
            lastDragIndex = nil
            pickDragMoved = false
        case .changed:
            let moved = hypot(point.x - pickTouchStart.x, point.y - pickTouchStart.y) > 8
            guard moved, pickAnchorIndex != nil else { return }
            if !pickDragMoved {
                pickDragMoved = true
                if let anchor = pickAnchorIndex {
                    lastDragIndex = anchor
                    addPickedIndex(anchor)
                }
            }
            updatePickEdgeScroll(at: point)
            if let index = indexForPick(at: point) {
                extendPickedDrag(to: index)
            }
        case .ended:
            if !pickDragMoved, let index = indexForPick(at: point) ?? pickAnchorIndex {
                togglePickedIndex(index)
            }
            finishPickGesture()
        case .cancelled, .failed:
            finishPickGesture()
        default:
            break
        }
    }

    private func finishPickGesture() {
        pickAnchorIndex = nil
        lastDragIndex = nil
        pickDragMoved = false
        stopPickEdgeScroll()
    }

    private func updatePickEdgeScroll(at point: CGPoint) {
        let edge: CGFloat = 28
        let width = collectionView.bounds.width
        var delta: CGFloat = 0
        if point.x < edge {
            delta = -5
        } else if point.x > width - edge {
            delta = 5
        }
        guard delta != 0 else {
            stopPickEdgeScroll()
            return
        }
        pickEdgeDelta = delta
        guard pickEdgeTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            self.stepPickEdgeScroll()
        }
        RunLoop.main.add(timer, forMode: .common)
        pickEdgeTimer = timer
    }

    private func stepPickEdgeScroll() {
        guard isPickingRecentHanzi, pickEdgeDelta != 0, pickGesture.state == .changed else {
            stopPickEdgeScroll()
            return
        }
        let maxOffset = max(0, collectionView.contentSize.width - collectionView.bounds.width)
        guard maxOffset > 1 else { return }
        let next = min(max(0, collectionView.contentOffset.x + pickEdgeDelta), maxOffset)
        collectionView.contentOffset.x = next
        let point = pickGesture.location(in: collectionView)
        if let index = indexForPick(at: point) {
            extendPickedDrag(to: index)
        }
    }

    private func stopPickEdgeScroll() {
        pickEdgeDelta = 0
        pickEdgeTimer?.invalidate()
        pickEdgeTimer = nil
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
        let picking = isPickingRecentHanzi
        let code = (!picking && indexPath.item == 0) ? displayedPreeditCode : nil
        let comment = indexPath.item < lastComments.count ? lastComments[indexPath.item] : ""
        cell.configure(
            text: text,
            comment: comment,
            preeditCode: code,
            theme: theme,
            index: indexPath.item,
            pickSelected: picking && pickedIndices.contains(indexPath.item),
            centered: picking,
            onCodeTap: code == nil ? nil : { [weak self] in
                guard let self, !self.isPickingRecentHanzi else { return }
                self.delegate?.candidateBarDidTapCode(self)
            }
        )
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        // 滑选的点按在长按手势里处理，避免和滑动结束叠成两次
        if isPickingRecentHanzi { return }
        // 栏内下标与全局下标一致（展开时仅为前缀一屏）
        delegate?.candidateBar(self, didSelect: indexPath.item)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let text = barDisplayedCandidates[indexPath.item]
        let comment = indexPath.item < lastComments.count ? lastComments[indexPath.item] : nil
        // 高度必须等于候选区全高，整格都是点击热区
        let height = max(collectionView.bounds.height, 52)
        // 滑选单字：iPad 与 iPhone 同宽，都跟随该字自身字形
        let width: CGFloat
        if isPickingRecentHanzi {
            width = CandidateBarCell.pickWidth(for: text)
        } else {
            width = CandidateBarCell.preferredWidth(for: text, comment: comment)
        }
        return CGSize(width: width, height: height)
    }
}
