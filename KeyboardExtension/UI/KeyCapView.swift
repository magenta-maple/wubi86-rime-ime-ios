import UIKit

/// 单个键帽：外层为无盲区热区方块，内层 face 才是可见键面（间隙均分进相邻热区）
/// 整个外层 UIControl 都响应按键；空格支持长按滑移光标
final class KeyCapView: UIControl {
    /// 默认把原 6pt 行内缝、约 11pt 行缝各分一半进上下左右 inset
    static let defaultFaceInsets = UIEdgeInsets(top: 5.5, left: 3, bottom: 5.5, right: 3)

    private let faceView = UIView()
    private let titleLabel = UILabel()
    private let iconView = UIImageView()
    private let secondaryLabel = UILabel()
    private var theme = KeyboardTheme.current(style: .light)
    private(set) var spec: KeySpec
    private var faceInsets: UIEdgeInsets
    private var iconWidthConstraint: NSLayoutConstraint!
    private var iconHeightConstraint: NSLayoutConstraint!
    private var faceTop: NSLayoutConstraint!
    private var faceLeading: NSLayoutConstraint!
    private var faceBottom: NSLayoutConstraint!
    private var faceTrailing: NSLayoutConstraint!

    var onTouchDown: ((KeyCapView) -> Void)?
    var onTouchUp: ((KeyCapView) -> Void)?
    var onLongPressBegan: ((KeyCapView) -> Void)?
    var onLongPressEnded: ((KeyCapView) -> Void)?
    var onSpaceCursorStep: ((Int) -> Void)?
    var onSpaceCursorBegan: (() -> Void)?
    var onSpaceCursorEnded: (() -> Void)?

    private var deleteRepeatTimer: Timer?
    private var deleteArmed = false
    private var deleteRepeatActive = false

    private var spaceLongPressTimer: Timer?
    private var isSpaceCursorMode = false
    private var lastTouchScreenX: CGFloat = 0
    private var spaceDragAccumulated: CGFloat = 0
    private let spaceCursorStepWidth: CGFloat = 10
    /// 按下后多久进入连删
    private let deleteRepeatDelay: TimeInterval = 0.2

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

    private func setup() {
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        faceView.isUserInteractionEnabled = false
        faceView.layer.cornerRadius = 5.5
        faceView.layer.shadowOffset = CGSize(width: 0, height: 1)
        faceView.layer.shadowRadius = 0
        faceView.layer.shadowOpacity = 1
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

        secondaryLabel.textAlignment = .center
        secondaryLabel.font = .systemFont(ofSize: 8, weight: .bold)
        secondaryLabel.translatesAutoresizingMaskIntoConstraints = false
        secondaryLabel.isHidden = true
        secondaryLabel.text = "●"
        faceView.addSubview(secondaryLabel)

        iconWidthConstraint = iconView.widthAnchor.constraint(equalToConstant: 22)
        iconHeightConstraint = iconView.heightAnchor.constraint(equalToConstant: 22)
        faceTop = faceView.topAnchor.constraint(equalTo: topAnchor, constant: faceInsets.top)
        faceLeading = faceView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: faceInsets.left)
        faceBottom = faceView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -faceInsets.bottom)
        faceTrailing = faceView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -faceInsets.right)

        NSLayoutConstraint.activate([
            faceTop, faceLeading, faceBottom, faceTrailing,
            titleLabel.centerXAnchor.constraint(equalTo: faceView.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: faceView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: faceView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: faceView.trailingAnchor, constant: -2),
            iconView.centerXAnchor.constraint(equalTo: faceView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: faceView.centerYAnchor),
            iconWidthConstraint,
            iconHeightConstraint,
            secondaryLabel.topAnchor.constraint(equalTo: faceView.topAnchor, constant: 2),
            secondaryLabel.trailingAnchor.constraint(equalTo: faceView.trailingAnchor, constant: -3)
        ])
    }

    func apply(spec: KeySpec) {
        self.spec = spec
        let isWideSpecial = spec.widthFactor >= 1.4
        let size: CGFloat = isWideSpecial ? 15 : 20
        let weight: UIFont.Weight = isWideSpecial ? .medium : spec.titleWeight
        titleLabel.font = .systemFont(ofSize: size, weight: weight)

        if let name = spec.systemImage {
            let config = UIImage.SymbolConfiguration(pointSize: spec.symbolPointSize, weight: .medium)
            iconView.image = UIImage(systemName: name, withConfiguration: config)
            iconView.isHidden = false
            titleLabel.isHidden = true
            titleLabel.text = nil
            let box = max(22, spec.symbolPointSize + 4)
            iconWidthConstraint.constant = box
            iconHeightConstraint.constant = box
        } else {
            iconView.image = nil
            iconView.isHidden = true
            titleLabel.isHidden = false
            titleLabel.text = spec.title
        }
        secondaryLabel.isHidden = !spec.showsCornerDot
        refreshColors()
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        refreshColors()
    }

    private func refreshColors() {
        let pressed = isHighlighted || isSelected || isSpaceCursorMode || deleteArmed
        let base = spec.isSpecial ? theme.specialKeyFill : theme.keyFill
        if pressed {
            faceView.backgroundColor = spec.isSpecial ? theme.keyFill : theme.specialKeyFill
        } else {
            faceView.backgroundColor = base
        }
        titleLabel.textColor = theme.keyTitle
        secondaryLabel.textColor = theme.keyTitle.withAlphaComponent(0.55)
        iconView.tintColor = spec.imageTint ?? theme.keyTitle
        faceView.layer.shadowColor = theme.shadow.cgColor
    }

    override var isHighlighted: Bool {
        didSet { refreshColors() }
    }

    // MARK: - 回删

    private func beginDeletePress() {
        // 先启动连删倒计时，再执行首次删除，避免 Rime 耗时叠加到等待时间
        deleteArmed = true
        deleteRepeatActive = false
        isHighlighted = true
        refreshColors()
        deleteRepeatTimer?.invalidate()
        let timer = Timer(timeInterval: deleteRepeatDelay, repeats: false) { [weak self] _ in
            guard let self, self.deleteArmed else { return }
            self.deleteRepeatActive = true
            self.onLongPressBegan?(self)
        }
        RunLoop.main.add(timer, forMode: .common)
        deleteRepeatTimer = timer
        // 整个删除格子的 touchDown 都会立即首删
        onTouchDown?(self)
    }

    private func finishDeletePress() {
        deleteRepeatTimer?.invalidate()
        deleteRepeatTimer = nil
        if deleteRepeatActive {
            onLongPressEnded?(self)
            deleteRepeatActive = false
        }
        deleteArmed = false
        isHighlighted = false
        refreshColors()
    }

    // MARK: - 其它键（UIControl）

    /// 由键盘统一触摸面调用，效果与直接点到本键完全一致
    func beginRoutedTouch(atScreenX screenX: CGFloat) {
        lastTouchScreenX = screenX
        if case .delete = spec.action {
            beginDeletePress()
        } else {
            handleTouchDown()
        }
    }

    func moveRoutedTouch(toScreenX screenX: CGFloat) {
        guard case .space = spec.action, isSpaceCursorMode else { return }
        updateSpaceCursor(toScreenX: screenX)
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
            finishDeletePress()
        } else {
            handleTouchCancel()
        }
    }

    private func handleTouchDown() {
        isHighlighted = true
        onTouchDown?(self)
        if case .space = spec.action {
            spaceLongPressTimer?.invalidate()
            let timer = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.beginSpaceCursorMode()
            }
            RunLoop.main.add(timer, forMode: .common)
            spaceLongPressTimer = timer
        }
    }

    private func handleTouchUpInside() {
        spaceLongPressTimer?.invalidate()
        spaceLongPressTimer = nil
        defer { isHighlighted = false }
        if isSpaceCursorMode {
            endSpaceCursorMode()
            return
        }
        onTouchUp?(self)
    }

    private func handleTouchCancel() {
        spaceLongPressTimer?.invalidate()
        spaceLongPressTimer = nil
        if isSpaceCursorMode {
            endSpaceCursorMode()
        }
        isHighlighted = false
    }

    // MARK: - 空格光标

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard case .space = spec.action, isSpaceCursorMode, let touch = touches.first else { return }
        updateSpaceCursor(toScreenX: touch.location(in: nil).x)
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
        if let touch = touches.first {
            lastTouchScreenX = touch.location(in: nil).x
        }
        // 不走 UIControl tracking：触点落在格子任意位置都直接按下本键
        if case .delete = spec.action {
            beginDeletePress()
        } else {
            handleTouchDown()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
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
        if case .delete = spec.action {
            finishDeletePress()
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
