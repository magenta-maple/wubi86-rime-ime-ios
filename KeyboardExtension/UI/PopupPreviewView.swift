import UIKit

/// 按键按下标识：键面上方下三角，尖端指向被按键（替代系统式字母气泡）
final class PopupPreviewView: UIView {
    private let triangleLayer = CAShapeLayer()
    private var theme = KeyboardTheme.current(style: .light)

    // 三角尺寸：小而不挡邻键，又足够醒目
    private let markerSize = CGSize(width: 14, height: 9)
    // 尖端与键面顶边的间距
    private let tipGap: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        backgroundColor = .clear

        triangleLayer.contentsScale = UIScreen.main.scale
        layer.addSublayer(triangleLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        triangleLayer.frame = bounds
        triangleLayer.path = downwardTrianglePath(in: bounds).cgPath
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        // 用强调色，亮/暗都比键面文字更显眼
        triangleLayer.fillColor = UIColor.systemBlue.cgColor
    }

    // 在键面正上方显示下三角，尖端指向该键
    func show(above key: KeyCapView, in container: UIView) {
        let keyFrame = key.faceFrame(in: container)
        let size = markerSize
        var y = keyFrame.minY - size.height - tipGap
        // 顶行可略伸入候选区，仍保证尖端对准键顶
        y = max(-4, y)
        frame = CGRect(
            x: keyFrame.midX - size.width / 2,
            y: y,
            width: size.width,
            height: size.height
        )
        setNeedsLayout()
        isHidden = false
        alpha = 1
        container.bringSubviewToFront(self)
    }

    func hide() {
        isHidden = true
    }

    // 顶点朝下的实心三角
    private func downwardTrianglePath(in rect: CGRect) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.close()
        return path
    }
}
