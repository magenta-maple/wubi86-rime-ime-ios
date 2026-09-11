import UIKit

/// 仿系统键盘：面板不涂自定义色，露出系统键盘材质；键面用系统语义色
struct KeyboardTheme {
    let background: UIColor
    let keyFill: UIColor
    let specialKeyFill: UIColor
    let keyTitle: UIColor
    let shadow: UIColor
    let popupFill: UIColor
    let candidateBackground: UIColor
    let separator: UIColor
    let expandPanelFill: UIColor

    static func current(style: UIUserInterfaceStyle) -> KeyboardTheme {
        KeyboardTheme(
            // 不设自定义底色，交给系统键盘背景
            background: .clear,
            keyFill: .systemBackground,
            specialKeyFill: .systemGray3,
            keyTitle: .label,
            shadow: UIColor.label.withAlphaComponent(style == .dark ? 0.45 : 0.2),
            popupFill: .systemBackground,
            candidateBackground: .clear,
            separator: .separator,
            // 展开层需挡住按键
            expandPanelFill: .secondarySystemBackground
        )
    }
}
