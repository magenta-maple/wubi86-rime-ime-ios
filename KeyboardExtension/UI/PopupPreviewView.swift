import UIKit

/// 字母键按下预览气泡（仿系统）
final class PopupPreviewView: UIView {
    private let label = UILabel()
    private var theme = KeyboardTheme.current(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        layer.cornerRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 2)
        layer.shadowRadius = 4
        layer.shadowOpacity = 0.25

        label.textAlignment = .center
        label.font = .systemFont(ofSize: 36, weight: .light)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -6),
            widthAnchor.constraint(equalToConstant: 56),
            heightAnchor.constraint(equalToConstant: 72)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = theme.popupFill
        label.textColor = theme.keyTitle
        layer.shadowColor = theme.shadow.cgColor
    }

    func show(text: String, above key: KeyCapView, in container: UIView) {
        label.text = text
        isHidden = false
        container.bringSubviewToFront(self)

        // 对齐可见键面，而非整块热区
        let keyFrame = key.faceFrame(in: container)
        let size = CGSize(width: 56, height: 72)
        var y = keyFrame.minY - size.height + 10
        y = max(0, y)
        frame = CGRect(
            x: keyFrame.midX - size.width / 2,
            y: y,
            width: size.width,
            height: size.height
        )
    }

    func hide() {
        isHidden = true
    }
}
