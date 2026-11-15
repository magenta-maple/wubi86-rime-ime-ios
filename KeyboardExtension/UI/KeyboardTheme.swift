import UIKit

extension UIScrollView {
    // iOS 26 起滚动边缘默认是柔化模糊。候选栏只有一行高，上下两层会叠在字上，看起来整段发糊。
    func disableScrollEdgeBlur() {
        if #available(iOS 26.0, *) {
            topEdgeEffect.isHidden = true
            bottomEdgeEffect.isHidden = true
            leftEdgeEffect.isHidden = true
            rightEdgeEffect.isHidden = true
        }
    }
}

/// 仿系统键盘：面板不涂自定义色，露出系统键盘材质；键面用系统语义色
struct KeyboardTheme {
    /// 品牌默认强调色 #F95353（按键按下三角等）
    static let accentRed = UIColor(rgbHex: KeyboardPrefs.defaultAccentHex)!

    let background: UIColor
    let keyFill: UIColor
    let specialKeyFill: UIColor
    /// 字母键按下色（iPad 上键面统一后仍要能看出按下）
    let keyPressedFill: UIColor
    /// 功能键按下色
    let specialKeyPressedFill: UIColor
    let keyTitle: UIColor
    /// 搜索/发送/完成等主操作换行键，对齐系统蓝
    let primaryActionFill: UIColor
    let primaryActionPressedFill: UIColor
    let primaryActionTitle: UIColor
    let accent: UIColor
    let candidateBackground: UIColor
    let separator: UIColor
    let expandPanelFill: UIColor
    /// 造词选字 / 同码芯片底：刻意不用键面色，避免字糊进按键
    let chipFill: UIColor

    static func current(style: UIUserInterfaceStyle) -> KeyboardTheme {
        let dark = style == .dark
        // 暗色键面整体偏亮：字母键 systemGray2，功能键只比它深一档
        let letterFill: UIColor = dark ? .systemGray2 : .systemBackground
        let functionFill: UIColor = dark ? .systemGray3 : .systemGray3
        // iPad 键面统一：亮色全白、暗色全 systemGray2；按下统一变灰保证反馈可见
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let padFill: UIColor = dark ? .systemGray2 : .systemBackground
        let padPressed: UIColor = .systemGray3
        return KeyboardTheme(
            // 不设自定义底色，交给系统键盘背景
            background: .clear,
            keyFill: isPad ? padFill : letterFill,
            specialKeyFill: isPad ? padFill : functionFill,
            // 手机沿用原互换逻辑：字母键按深、功能键按白
            keyPressedFill: isPad ? padPressed : functionFill,
            specialKeyPressedFill: isPad ? padPressed : letterFill,
            keyTitle: .label,
            primaryActionFill: .systemBlue,
            // 按下略加深，避免蓝键看不出反馈
            primaryActionPressedFill: dark
                ? UIColor(red: 0.02, green: 0.38, blue: 0.85, alpha: 1)
                : UIColor(red: 0.0, green: 0.38, blue: 0.85, alpha: 1),
            primaryActionTitle: .white,
            // 从 App Group 读取可配置强调色
            accent: KeyboardPrefs.accentColor,
            candidateBackground: .clear,
            separator: .separator,
            // 展开层需挡住按键
            expandPanelFill: .secondarySystemBackground,
            // 亮色灰底对照白键；暗色深底对照 systemGray2 键面
            chipFill: .systemGray5
        )
    }

    // 选中芯片上的字色：浅底用黑、深底用白，避免强调色接近键面时看不见字
    func contrastingTitle(on fill: UIColor) -> UIColor {
        let resolved = fill.resolvedColor(with: .current)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return keyTitle }
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        return luminance > 0.62 ? .black : .white
    }
}

/// 按下时的 HDR（EDR）高亮：用扩展色域的 CGColor，让键面亮过 SDR 白。
/// 只有 HDR 屏（iPhone 的 OLED 机型）且系统还有 EDR 余量时才看得出差别，其余情况退回普通白色。
enum KeyPressEDR {
    /// 屏幕是否能显示扩展亮度。EDR 图层标记从 iOS 17 起才有，之前一律返回 false
    static func isSupported(_ screen: UIScreen?) -> Bool {
        guard #available(iOS 17.0, *) else { return false }
        return (screen?.potentialEDRHeadroom ?? 1) > 1.01
    }

    /// 给图层打开/关闭扩展亮度渲染（iOS 17 起可用）
    static func setExtendedRange(_ enabled: Bool, on layer: CALayer) {
        guard #available(iOS 17.0, *) else { return }
        layer.wantsExtendedDynamicRangeContent = enabled
    }

    /// 当前设置下按下是否真的会走 HDR 高亮（开关打开且屏幕支持）。
    /// 走 HDR 时键面本身已经足够醒目，按下三角就省掉
    static func isActive(on screen: UIScreen?) -> Bool {
        KeyboardPrefs.hdrKeyPressEnabled && isSupported(screen)
    }

    /// 生成按下高亮色；屏幕不支持时返回 nil，交给普通按下色。
    /// brightnessLevel 为空时用当前设置档位（设置页预览可传入滑动中的档）
    static func highlightColor(accent: UIColor, screen: UIScreen?, brightnessLevel: Int? = nil) -> CGColor? {
        guard let screen, isSupported(screen) else { return nil }
        // 用屏幕潜力而不是当前余量：刚打开 EDR 图层时余量还没抬起来，算出来的亮度会偏低。
        // 超出实际余量的部分由系统压回，不会过曝
        let level = brightnessLevel ?? KeyboardPrefs.hdrBrightnessLevel
        let intensity = KeyboardPrefs.hdrBrightnessMultiplier(for: level)
        let cap = min(intensity, max(1.0, screen.potentialEDRHeadroom))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard accent.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        // 只留一点强调色调、整体偏白，按下像「闪一下」而不是整块键面变红
        let tint: CGFloat = 0.35
        let components: [CGFloat] = [r, g, b].map { channel in
            let mixed = channel * tint + (1 - tint)
            return min(cap, mixed * intensity)
        }
        // 必须用扩展色域，分量才能超过 1.0
        guard let space = CGColorSpace(name: CGColorSpace.extendedSRGB) else { return nil }
        return CGColor(colorSpace: space, components: components + [1])
    }
}

/// 键盘尺寸相关度量：候选字号等按设备区分
enum KeyboardMetrics {
    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// 候选字号点数：iPad 比 iPhone 大一档，接近系统候选栏；iPhone 保持原大小
    static var candidatePointSize: CGFloat { isPad ? 24 : 20 }

    /// 候选字号
    static var candidateFont: UIFont {
        .systemFont(ofSize: candidatePointSize, weight: .medium)
    }

    /// 候选备注字号（与候选同栏，保持较小）
    static let candidateCommentFont = UIFont.systemFont(ofSize: 11, weight: .regular)
}
