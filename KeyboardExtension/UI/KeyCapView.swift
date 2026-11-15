import CoreText
import UIKit

/// 单个键帽：外层为无盲区热区方块，内层 face 才是可见键面（间隙均分进相邻热区）
/// 整个外层 UIControl 都响应按键；空格支持长按滑移光标；
/// iPad 叠字键下滑取次要字符，字母上符 / 123 上划
final class KeyCapView: UIControl {
    /// 默认把原 6pt 行内缝、约 11pt 行缝各分一半进上下左右 inset
    static let defaultFaceInsets = UIEdgeInsets(top: 5.5, left: 3, bottom: 5.5, right: 3)

    private let faceView = UIView()
    private let titleLabel = UILabel()
    private let iconView = UIImageView()
    private let capsDotLabel = UILabel()
    private let flickLabel = UILabel()
    /// 手机字母上划符：按墨迹紧框绘制，不占字行高
    private let flickSymbolView = UIImageView()
    private let badgeLabel = UILabel()
    private var theme = KeyboardTheme.current(style: .light)
    private(set) var spec: KeySpec
    private var faceInsets: UIEdgeInsets
    // 手机默认字号；iPad 展开键盘会按键面放大
    private var letterPointSize: CGFloat = 20
    private var widePointSize: CGFloat = 15
    private var iconWidthConstraint: NSLayoutConstraint!
    private var iconHeightConstraint: NSLayoutConstraint!
    private var faceTop: NSLayoutConstraint!
    private var faceLeading: NSLayoutConstraint!
    private var faceBottom: NSLayoutConstraint!
    private var faceTrailing: NSLayoutConstraint!
    private var titleCenterX: NSLayoutConstraint!
    private var titleCenterY: NSLayoutConstraint!
    private var flickTop: NSLayoutConstraint!
    private var flickSymbolTop: NSLayoutConstraint!
    private var flickSymbolLeading: NSLayoutConstraint!
    private var flickSymbolTrailing: NSLayoutConstraint!
    private var flickSymbolWidth: NSLayoutConstraint!
    private var flickSymbolHeight: NSLayoutConstraint!
    private var titleLeading: NSLayoutConstraint!
    private var titleBottom: NSLayoutConstraint!
    private var titleTrailing: NSLayoutConstraint!
    private var iconCenterX: NSLayoutConstraint!
    private var iconCenterY: NSLayoutConstraint!
    private var iconLeading: NSLayoutConstraint!
    private var iconBottom: NSLayoutConstraint!
    private var iconTrailing: NSLayoutConstraint!
    private var flickSymbolSource: String?

    var onTouchDown: ((KeyCapView) -> Void)?
    var onTouchUp: ((KeyCapView) -> Void)?
    var onLongPressBegan: ((KeyCapView) -> Void)?
    var onLongPressEnded: ((KeyCapView) -> Void)?
    /// 123 等功能键长按（与回删连按分开）
    var onActionLongPress: ((KeyCapView) -> Void)?
    var onSpaceCursorStep: ((Int) -> Void)?
    var onSpaceCursorBegan: (() -> Void)?
    var onSpaceCursorEnded: (() -> Void)?
    /// 本次抬起是否应提交次要字符（上划 / iPad 叠字下滑）
    private(set) var shouldCommitSecondary = false

    private var deleteRepeatTimer: Timer?
    private var deleteArmed = false
    private var deleteRepeatActive = false

    private var spaceLongPressTimer: Timer?
    private var actionLongPressTimer: Timer?
    private var actionLongPressFired = false
    private var isSpaceCursorMode = false
    private var lastTouchScreenX: CGFloat = 0
    private var touchStartY: CGFloat = 0
    private var spaceDragAccumulated: CGFloat = 0
    private let spaceCursorStepWidth: CGFloat = 10
    /// 按下后多久进入连删
    private let deleteRepeatDelay: TimeInterval = 0.2
    /// 123 长按进拨号盘
    private let actionLongPressDelay: TimeInterval = 0.4
    private let flickDistance: CGFloat = 14

    init(spec: KeySpec, faceInsets: UIEdgeInsets = KeyCapView.defaultFaceInsets) {
        self.spec = spec
        self.faceInsets = faceInsets
        super.init(frame: .zero)
        setup()
        apply(spec: spec)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // 整个外层格子都是本键，内层 faceView 只负责绘制
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, bounds.contains(point) else {
            return nil
        }
        return self
    }

    func faceFrame(in view: UIView) -> CGRect {
        faceView.convert(faceView.bounds, to: view)
    }

    func setFaceInsets(_ insets: UIEdgeInsets) {
        faceInsets = insets
        faceTop.constant = insets.top
        faceLeading.constant = insets.left
        faceBottom.constant = -insets.bottom
        faceTrailing.constant = -insets.right
    }

    // 按当前键面大小更新字号和圆角，避免 iPad 大键仍用手机字号
    func applyFaceMetrics(letterPointSize: CGFloat, widePointSize: CGFloat, cornerRadius: CGFloat) {
        let changed = self.letterPointSize != letterPointSize
            || self.widePointSize != widePointSize
            || faceView.layer.cornerRadius != cornerRadius
        self.letterPointSize = letterPointSize
        self.widePointSize = widePointSize
        faceView.layer.cornerRadius = cornerRadius
        if changed {
            apply(spec: spec)
        }
    }

    private func setup() {
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        faceView.isUserInteractionEnabled = false
        faceView.layer.cornerRadius = 5.5
        faceView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(faceView)

        titleLabel.textAlignment = .center
        titleLabel.font = .systemFont(ofSize: 20, weight: .regular)
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.6
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        faceView.addSubview(titleLabel)

        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.isHidden = true
        faceView.addSubview(iconView)

        capsDotLabel.textAlignment = .center
        capsDotLabel.font = .systemFont(ofSize: 8, weight: .bold)
        capsDotLabel.translatesAutoresizingMaskIntoConstraints = false
        capsDotLabel.isHidden = true
        capsDotLabel.text = "●"
        faceView.addSubview(capsDotLabel)

        flickLabel.textAlignment = .center
        flickLabel.font = .systemFont(ofSize: 11, weight: .regular)
        flickLabel.translatesAutoresizingMaskIntoConstraints = false
        flickLabel.isHidden = true
        faceView.addSubview(flickLabel)

        flickSymbolView.contentMode = .scaleAspectFit
        flickSymbolView.translatesAutoresizingMaskIntoConstraints = false
        flickSymbolView.isHidden = true
        flickSymbolView.isUserInteractionEnabled = false
        faceView.addSubview(flickSymbolView)

        badgeLabel.textAlignment = .center
        badgeLabel.font = .systemFont(ofSize: 11, weight: .regular)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.isHidden = true
        faceView.addSubview(badgeLabel)

        iconWidthConstraint = iconView.widthAnchor.constraint(equalToConstant: 22)
        iconHeightConstraint = iconView.heightAnchor.constraint(equalToConstant: 22)
        faceTop = faceView.topAnchor.constraint(equalTo: topAnchor, constant: faceInsets.top)
        faceLeading = faceView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: faceInsets.left)
        faceBottom = faceView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -faceInsets.bottom)
        faceTrailing = faceView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -faceInsets.right)

        titleCenterX = titleLabel.centerXAnchor.constraint(equalTo: faceView.centerXAnchor)
        titleCenterY = titleLabel.centerYAnchor.constraint(equalTo: faceView.centerYAnchor)
        titleLeading = titleLabel.leadingAnchor.constraint(equalTo: faceView.leadingAnchor, constant: 8)
        titleBottom = titleLabel.bottomAnchor.constraint(equalTo: faceView.bottomAnchor, constant: -6)
        titleTrailing = titleLabel.trailingAnchor.constraint(equalTo: faceView.trailingAnchor, constant: -8)
        titleLeading.isActive = false
        titleBottom.isActive = false
        titleTrailing.isActive = false
        flickTop = flickLabel.topAnchor.constraint(equalTo: faceView.topAnchor, constant: 3)
        flickSymbolTop = flickSymbolView.topAnchor.constraint(equalTo: faceView.topAnchor, constant: 2)
        flickSymbolLeading = flickSymbolView.leadingAnchor.constraint(equalTo: faceView.leadingAnchor, constant: 3)
        flickSymbolTrailing = flickSymbolView.trailingAnchor.constraint(equalTo: faceView.trailingAnchor, constant: -3)
        flickSymbolLeading.isActive = false
        flickSymbolWidth = flickSymbolView.widthAnchor.constraint(equalToConstant: 8)
        flickSymbolHeight = flickSymbolView.heightAnchor.constraint(equalToConstant: 8)

        iconCenterX = iconView.centerXAnchor.constraint(equalTo: faceView.centerXAnchor)
        iconCenterY = iconView.centerYAnchor.constraint(equalTo: faceView.centerYAnchor)
        iconLeading = iconView.leadingAnchor.constraint(equalTo: faceView.leadingAnchor, constant: 8)
        iconBottom = iconView.bottomAnchor.constraint(equalTo: faceView.bottomAnchor, constant: -6)
        iconTrailing = iconView.trailingAnchor.constraint(equalTo: faceView.trailingAnchor, constant: -8)
        iconLeading.isActive = false
        iconBottom.isActive = false
        iconTrailing.isActive = false

        NSLayoutConstraint.activate([
            faceTop, faceLeading, faceBottom, faceTrailing,
            titleCenterX, titleCenterY,
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: faceView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: faceView.trailingAnchor, constant: -2),
            iconCenterX, iconCenterY,
            iconWidthConstraint,
            iconHeightConstraint,
            capsDotLabel.topAnchor.constraint(equalTo: faceView.topAnchor, constant: 2),
            capsDotLabel.trailingAnchor.constraint(equalTo: faceView.trailingAnchor, constant: -3),
            flickTop,
            flickLabel.centerXAnchor.constraint(equalTo: faceView.centerXAnchor),
            flickSymbolTop,
            flickSymbolTrailing,
            flickSymbolWidth,
            flickSymbolHeight,
            badgeLabel.bottomAnchor.constraint(equalTo: faceView.bottomAnchor, constant: -4),
            badgeLabel.trailingAnchor.constraint(equalTo: faceView.trailingAnchor, constant: -8)
        ])
    }

    /// 手机字母上划小标点：紧框符号，不用 UILabel 字行高
    private var usesTightFlickSymbol: Bool {
        !KeyboardMetrics.isPad && !spec.stacksGlyphs
    }

    func apply(spec: KeySpec) {
        self.spec = spec
        // 特殊键（123 / 换行 / 中英 等）统一用较小字号，不按键宽判断
        let useSpecialTitleSize = spec.isSpecial
        // 叠字时主键略小，给上符留出位置
        let size: CGFloat = {
            if useSpecialTitleSize { return widePointSize }
            if spec.stacksGlyphs { return letterPointSize * 0.86 }
            // 英文小写字形视觉偏小，iPhone 键面字号 +3
            if !KeyboardMetrics.isPad,
               spec.title.count == 1,
               let ch = spec.title.first,
               ch.isLetter, ch.isLowercase {
                return letterPointSize + 3
            }
            return letterPointSize
        }()
        let weight: UIFont.Weight = useSpecialTitleSize ? .medium : spec.titleWeight
        titleLabel.font = .systemFont(ofSize: size, weight: weight)
        // 次要字符随键面缩放；叠字键上符更大，接近系统数字行
        let flickScale: CGFloat = spec.stacksGlyphs ? 0.62 : 0.48
        let flickSize = max(9, (letterPointSize * flickScale).rounded())
        flickLabel.font = .systemFont(ofSize: flickSize, weight: .regular)
        flickTop.constant = spec.stacksGlyphs ? 2 : 3
        badgeLabel.font = .systemFont(ofSize: max(10, flickSize), weight: .regular)

        if let name = spec.systemImage {
            // 图标跟字母字号一起放大，手机上 letterPointSize 为 20，比例是 1
            let symbolScale = letterPointSize / 20
            let symbolSize = spec.symbolPointSize * symbolScale
            let config = UIImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
            iconView.image = UIImage(systemName: name, withConfiguration: config)
            iconView.isHidden = false
            titleLabel.isHidden = true
            titleLabel.text = nil
            let box = max(22, symbolSize + 4)
            iconWidthConstraint.constant = box
            iconHeightConstraint.constant = box
        } else {
            iconView.image = nil
            iconView.isHidden = true
            titleLabel.isHidden = false
            titleLabel.text = spec.title
        }

        if let secondary = spec.secondaryTitle, !secondary.isEmpty {
            if usesTightFlickSymbol {
                flickLabel.text = nil
                flickLabel.isHidden = true
                flickSymbolSource = secondary
                flickSymbolTop.constant = 2
                applySecondaryCorner(spec.secondaryCorner)
                applyTightFlickSymbolImage()
                flickSymbolView.isHidden = false
            } else {
                flickSymbolSource = nil
                flickSymbolView.image = nil
                flickSymbolView.isHidden = true
                flickLabel.text = secondary
                flickLabel.isHidden = false
            }
        } else {
            flickSymbolSource = nil
            flickSymbolView.image = nil
            flickSymbolView.isHidden = true
            flickLabel.text = nil
            flickLabel.isHidden = true
        }

        if let badge = spec.badgeTitle, !badge.isEmpty {
            badgeLabel.text = badge
            badgeLabel.isHidden = false
        } else {
            badgeLabel.text = nil
            badgeLabel.isHidden = true
        }

        capsDotLabel.isHidden = !spec.showsCornerDot
        applyTitleAnchor(spec.titleAnchor)
        refreshColors()
        setNeedsLayout()
    }

    private func applySecondaryCorner(_ corner: KeySecondaryCorner) {
        let leading = corner == .leading
        flickSymbolLeading.isActive = leading
        flickSymbolTrailing.isActive = !leading
        flickSymbolLeading.constant = 3
        flickSymbolTrailing.constant = -3
    }

    /// 按字形墨迹紧框栅格化，高度仅为符号内容高度
    private func applyTightFlickSymbolImage() {
        guard let text = flickSymbolSource, !text.isEmpty else {
            flickSymbolView.image = nil
            return
        }
        // 比原先紧框符号大 2 号
        let pointSize = max(6, (letterPointSize * 0.32).rounded()) + 2
        let font = UIFont.systemFont(ofSize: pointSize, weight: .regular)
        guard let image = Self.tightSymbolTemplateImage(text, font: font) else {
            flickSymbolView.image = nil
            return
        }
        flickSymbolWidth.constant = image.size.width
        flickSymbolHeight.constant = image.size.height
        flickSymbolView.image = image
    }

    private static func tightSymbolTemplateImage(_ string: String, font: UIFont) -> UIImage? {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.black
        ]
        let attributed = NSAttributedString(string: string, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attributed)
        var ink = CTLineGetImageBounds(line, nil)
        guard ink.width > 0.5, ink.height > 0.5 else { return nil }
        ink = ink.insetBy(dx: -0.5, dy: -0.5)
        let size = CGSize(width: ceil(ink.width), height: ceil(ink.height))
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        format.scale = UIScreen.main.scale
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: -ink.origin.x, y: ink.origin.y + ink.height)
            cg.scaleBy(x: 1, y: -1)
            CTLineDraw(line, cg)
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    // 叠字键：主键下移，上符留在顶部。先改约束再布局，避免晚一帧
    override func layoutSubviews() {
        let faceHeight = bounds.height - faceInsets.top - faceInsets.bottom
        let target: CGFloat = (spec.stacksGlyphs && faceHeight > 1) ? faceHeight * 0.16 : 0
        if abs(titleCenterY.constant - target) > 0.5 {
            titleCenterY.constant = target
        }
        super.layoutSubviews()
    }

    private func applyTitleAnchor(_ anchor: KeyTitleAnchor) {
        titleCenterX.isActive = false
        titleCenterY.isActive = false
        titleLeading.isActive = false
        titleBottom.isActive = false
        titleTrailing.isActive = false
        iconCenterX.isActive = false
        iconCenterY.isActive = false
        iconLeading.isActive = false
        iconBottom.isActive = false
        iconTrailing.isActive = false

        switch anchor {
        case .center:
            titleCenterX.isActive = true
            titleCenterY.isActive = true
            iconCenterX.isActive = true
            iconCenterY.isActive = true
            titleLabel.textAlignment = .center
        case .bottomLeading:
            titleLeading.isActive = true
            titleBottom.isActive = true
            iconLeading.isActive = true
            iconBottom.isActive = true
            titleLabel.textAlignment = .left
        case .bottomTrailing:
            titleTrailing.isActive = true
            titleBottom.isActive = true
            iconTrailing.isActive = true
            iconBottom.isActive = true
            titleLabel.textAlignment = .right
        }
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        refreshColors()
    }

    private func refreshColors() {
        let pressed = isHighlighted || isSelected || isSpaceCursorMode || deleteArmed
        let primary = spec.fillStyle == .primary
        let disabled = spec.fillStyle == .disabled
        let base: UIColor = {
            if primary { return theme.primaryActionFill }
            return spec.isSpecial ? theme.specialKeyFill : theme.keyFill
        }()
        let pressedFill: UIColor = {
            if primary { return theme.primaryActionPressedFill }
            return spec.isSpecial ? theme.specialKeyPressedFill : theme.keyPressedFill
        }()
        if pressed {
            // 真正按下的瞬间才用 HDR 高亮；闩住的修饰键保持普通按下色
            // 蓝底主操作键保持系统蓝，不走强调色 HDR
            let hdrEligible = !primary && (isHighlighted || isSpaceCursorMode || deleteArmed)
            if hdrEligible,
               KeyboardPrefs.hdrKeyPressEnabled,
               let hdr = KeyPressEDR.highlightColor(accent: theme.accent, screen: window?.windowScene?.screen) {
                // 扩展亮度色要配合 EDR 标记才会被显示出来
                KeyPressEDR.setExtendedRange(true, on: faceView.layer)
                faceView.layer.backgroundColor = hdr
            } else {
                KeyPressEDR.setExtendedRange(false, on: faceView.layer)
                faceView.backgroundColor = pressedFill
            }
        } else {
            KeyPressEDR.setExtendedRange(false, on: faceView.layer)
            faceView.backgroundColor = base
        }
        let titleColor: UIColor = {
            if primary { return theme.primaryActionTitle }
            if disabled { return theme.keyTitle.withAlphaComponent(0.35) }
            return theme.keyTitle
        }()
        // 划选次要字符时主字号显示该字符，颜色用主色
        if shouldCommitSecondary, let secondary = spec.secondaryTitle, !secondary.isEmpty {
            titleLabel.text = secondary
            titleLabel.textColor = titleColor
            flickLabel.alpha = 0.2
            flickSymbolView.alpha = 0.2
        } else {
            if spec.systemImage == nil {
                titleLabel.text = spec.title
            }
            titleLabel.textColor = titleColor
            flickLabel.alpha = 1
            flickSymbolView.alpha = 1
        }
        capsDotLabel.textColor = titleColor.withAlphaComponent(0.55)
        // iPad 附加字符更浅，避免盖住主键字母；手机紧框符号略淡
        let flickAlpha: CGFloat = {
            if KeyboardMetrics.isPad {
                return spec.stacksGlyphs ? 0.5 : 0.28
            }
            return spec.stacksGlyphs ? 0.9 : 0.4
        }()
        let flickColor = titleColor.withAlphaComponent(flickAlpha)
        flickLabel.textColor = flickColor
        flickSymbolView.tintColor = flickColor
        badgeLabel.textColor = titleColor.withAlphaComponent(0.4)
        iconView.tintColor = primary ? theme.primaryActionTitle : (spec.imageTint ?? titleColor)
    }

    override var isHighlighted: Bool {
        didSet { refreshColors() }
    }

    // MARK: - 按下态保留

    /// 抬手后延时恢复的计时；连按时先取消上一轮，避免旧计时把新的按下态提前清掉
    private var highlightHoldWork: DispatchWorkItem?

    /// 抬手后按设置保留一段按下色，再恢复原键面
    private func holdHighlightAfterRelease() {
        highlightHoldWork?.cancel()
        let duration = KeyboardPrefs.keyPressHoldDuration
        guard duration > 0 else {
            highlightHoldWork = nil
            isHighlighted = false
            refreshColors()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.highlightHoldWork = nil
            self.isHighlighted = false
        }
        highlightHoldWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    /// 新的按下开始时取消还没到期的保留
    private func cancelHighlightHold() {
        highlightHoldWork?.cancel()
        highlightHoldWork = nil
    }

    // Command 等修饰键闩住时保持按下外观
    func setLatched(_ latched: Bool) {
        guard isSelected != latched else { return }
        isSelected = latched
        refreshColors()
    }

    // MARK: - 回删

    private func beginDeletePress() {
        cancelHighlightHold()
        deleteArmed = true
        deleteRepeatActive = false
        // 先触感，再改按下色和连删计时。首删在回调里排队，不挡这一下震动
        onTouchDown?(self)
        isHighlighted = true
        deleteRepeatTimer?.invalidate()
        let timer = Timer(timeInterval: deleteRepeatDelay, repeats: false) { [weak self] _ in
            guard let self, self.deleteArmed else { return }
            self.deleteRepeatActive = true
            self.onLongPressBegan?(self)
        }
        RunLoop.main.add(timer, forMode: .common)
        deleteRepeatTimer = timer
    }

    // holdHighlight 为 false 表示触摸被取消，直接恢复键面
    private func finishDeletePress(holdHighlight: Bool = true) {
        deleteRepeatTimer?.invalidate()
        deleteRepeatTimer = nil
        if deleteRepeatActive {
            onLongPressEnded?(self)
            deleteRepeatActive = false
        }
        deleteArmed = false
        if holdHighlight {
            // 抬起后仍按设置保留按下色
            holdHighlightAfterRelease()
        } else {
            cancelHighlightHold()
            isHighlighted = false
            refreshColors()
        }
    }

    // MARK: - 其它键（UIControl）

    /// 由键盘统一触摸面调用，效果与直接点到本键完全一致
    func beginRoutedTouch(at point: CGPoint) {
        lastTouchScreenX = point.x
        touchStartY = point.y
        shouldCommitSecondary = false
        if case .delete = spec.action {
            beginDeletePress()
        } else {
            handleTouchDown()
        }
    }

    func moveRoutedTouch(to point: CGPoint) {
        updateFlick(with: point.y)
        guard case .space = spec.action, isSpaceCursorMode else { return }
        updateSpaceCursor(toScreenX: point.x)
    }

    func endRoutedTouch() {
        if case .delete = spec.action {
            finishDeletePress()
        } else {
            handleTouchUpInside()
        }
    }

    func cancelRoutedTouch() {
        if case .delete = spec.action {
            // 触摸被系统取消，不做保留高亮
            finishDeletePress(holdHighlight: false)
        } else {
            handleTouchCancel()
        }
    }

    private func handleTouchDown() {
        cancelHighlightHold()
        // 触感在换色之前。换色会同步改多个 label，会把震动往后推
        onTouchDown?(self)
        shouldCommitSecondary = false
        actionLongPressFired = false
        isHighlighted = true
        if case .space = spec.action {
            spaceLongPressTimer?.invalidate()
            let timer = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.beginSpaceCursorMode()
            }
            RunLoop.main.add(timer, forMode: .common)
            spaceLongPressTimer = timer
        } else if supportsActionLongPress {
            beginActionLongPressTimer()
        }
    }

    // 123 / .?123：长按进拨号数字页；alt 长按锁定
    private var supportsActionLongPress: Bool {
        switch spec.action {
        case .switchToNumbers, .alt:
            return onActionLongPress != nil
        default:
            return false
        }
    }

    private func beginActionLongPressTimer() {
        actionLongPressTimer?.invalidate()
        let timer = Timer(timeInterval: actionLongPressDelay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.actionLongPressFired = true
            self.actionLongPressTimer = nil
            self.onActionLongPress?(self)
        }
        RunLoop.main.add(timer, forMode: .common)
        actionLongPressTimer = timer
    }

    private func cancelActionLongPressTimer() {
        actionLongPressTimer?.invalidate()
        actionLongPressTimer = nil
    }

    private func handleTouchUpInside() {
        spaceLongPressTimer?.invalidate()
        spaceLongPressTimer = nil
        cancelActionLongPressTimer()
        if isSpaceCursorMode {
            endSpaceCursorMode()
            shouldCommitSecondary = false
            // 仍是按下态，先把键面文字恢复成主字符再保留高亮
            refreshColors()
            holdHighlightAfterRelease()
            return
        }
        // 长按已切到拨号盘，抬起不再走单击进 123 页
        if actionLongPressFired {
            actionLongPressFired = false
            shouldCommitSecondary = false
            refreshColors()
            holdHighlightAfterRelease()
            return
        }
        onTouchUp?(self)
        shouldCommitSecondary = false
        refreshColors()
        // 抬手不立刻恢复键面，按设置保留一段按下态
        holdHighlightAfterRelease()
    }

    private func handleTouchCancel() {
        cancelHighlightHold()
        spaceLongPressTimer?.invalidate()
        spaceLongPressTimer = nil
        cancelActionLongPressTimer()
        actionLongPressFired = false
        if isSpaceCursorMode {
            endSpaceCursorMode()
        }
        shouldCommitSecondary = false
        isHighlighted = false
        refreshColors()
    }

    private func updateFlick(with screenY: CGFloat) {
        let dy = screenY - touchStartY
        // 123：上划等同长按，进拨号数字页
        if supportsActionLongPress {
            if dy <= -flickDistance, !actionLongPressFired {
                actionLongPressFired = true
                cancelActionLongPressTimer()
                onActionLongPress?(self)
            }
            return
        }
        guard let secondary = spec.secondaryTitle, !secondary.isEmpty else { return }
        // 叠字键（iPad）下滑；字母上符上划朝向顶部小字
        let flicked = spec.stacksGlyphs ? (dy >= flickDistance) : (dy <= -flickDistance)
        guard flicked != shouldCommitSecondary else { return }
        shouldCommitSecondary = flicked
        refreshColors()
    }

    // MARK: - 空格光标

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        // 地球键必须走 UIControl，系统才能收到 allTouchEvents
        if case .nextInputMode = spec.action {
            super.touchesMoved(touches, with: event)
            return
        }
        guard let touch = touches.first else { return }
        let point = touch.location(in: nil)
        updateFlick(with: point.y)
        guard case .space = spec.action, isSpaceCursorMode else { return }
        updateSpaceCursor(toScreenX: point.x)
    }

    private func updateSpaceCursor(toScreenX screenX: CGFloat) {
        let dx = screenX - lastTouchScreenX
        lastTouchScreenX = screenX
        spaceDragAccumulated += dx
        while spaceDragAccumulated >= spaceCursorStepWidth {
            spaceDragAccumulated -= spaceCursorStepWidth
            onSpaceCursorStep?(1)
        }
        while spaceDragAccumulated <= -spaceCursorStepWidth {
            spaceDragAccumulated += spaceCursorStepWidth
            onSpaceCursorStep?(-1)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // 地球键：先交给 UIControl 再做按下态/触感，否则 handleInputModeList 无事件
        if case .nextInputMode = spec.action {
            super.touchesBegan(touches, with: event)
            handleTouchDown()
            return
        }
        if let touch = touches.first {
            let point = touch.location(in: nil)
            lastTouchScreenX = point.x
            touchStartY = point.y
        }
        shouldCommitSecondary = false
        // 不走 UIControl tracking：触点落在格子任意位置都直接按下本键
        if case .delete = spec.action {
            beginDeletePress()
        } else {
            handleTouchDown()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if case .nextInputMode = spec.action {
            super.touchesEnded(touches, with: event)
            handleTouchUpInside()
            return
        }
        if case .delete = spec.action {
            finishDeletePress()
            return
        }
        guard let touch = touches.first, bounds.contains(touch.location(in: self)) else {
            handleTouchCancel()
            return
        }
        handleTouchUpInside()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if case .nextInputMode = spec.action {
            super.touchesCancelled(touches, with: event)
            handleTouchCancel()
            return
        }
        if case .delete = spec.action {
            // 触摸被系统取消，不做保留高亮
            finishDeletePress(holdHighlight: false)
        } else {
            handleTouchCancel()
        }
    }

    private func beginSpaceCursorMode() {
        guard !isSpaceCursorMode else { return }
        isSpaceCursorMode = true
        spaceDragAccumulated = 0
        isHighlighted = true
        refreshColors()
        onSpaceCursorBegan?()
    }

    private func endSpaceCursorMode() {
        guard isSpaceCursorMode else { return }
        isSpaceCursorMode = false
        spaceDragAccumulated = 0
        spaceLongPressTimer?.invalidate()
        spaceLongPressTimer = nil
        onSpaceCursorEnded?()
        refreshColors()
    }
}
