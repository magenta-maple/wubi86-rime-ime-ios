import UIKit

/// 仿系统键盘：面板不涂自定义色，露出系统键盘材质；键面用系统语义色
struct KeyboardTheme {
    /// 品牌默认强调色 #F95353（按键按下三角等）
    static let accentRed = UIColor(rgbHex: KeyboardPrefs.defaultAccentHex)!

    let background: UIColor
    let keyFill: UIColor
    let specialKeyFill: UIColor
    let keyTitle: UIColor
    let accent: UIColor
    let candidateBackground: UIColor
    let separator: UIColor
    let expandPanelFill: UIColor

    static func current(style: UIUserInterfaceStyle) -> KeyboardTheme {
        // 暗色下字母键与功能键底色对调：字母用灰、功能键用更深的系统底色
        let letterFill: UIColor = style == .dark ? .systemGray3 : .systemBackground
        let functionFill: UIColor = style == .dark ? .systemBackground : .systemGray3
        return KeyboardTheme(
            // 不设自定义底色，交给系统键盘背景
            background: .clear,
            keyFill: letterFill,
            specialKeyFill: functionFill,
            keyTitle: .label,
            // 从 App Group 读取可配置强调色
            accent: KeyboardPrefs.accentColor,
            candidateBackground: .clear,
            separator: .separator,
            // 展开层需挡住按键
            expandPanelFill: .secondarySystemBackground
        )
    }
}
