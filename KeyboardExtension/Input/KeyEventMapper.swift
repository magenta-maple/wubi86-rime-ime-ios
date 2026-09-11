import UIKit

/// 按键语义（与显示文案解耦）
enum KeyAction: Equatable {
    case character(String)
    case space
    case returnKey
    case delete
    case shift
    case switchToLetters
    case switchToNumbers
    case switchToSymbols
    /// 中英文切换（原地球键位置）
    case toggleLanguage
    case dismiss
}

enum KeyboardPage: Int {
    case letters
    case numbers
    case symbols
}

struct KeySpec {
    let title: String
    let action: KeyAction
    let widthFactor: CGFloat
    let isSpecial: Bool
    let showsPopup: Bool
    /// SF Symbol 名称（优先于 title 显示）
    let systemImage: String?
    /// 图标着色；nil 则跟随主题文字色
    let imageTint: UIColor?
    /// 右上角圆点（Caps Lock 标记）
    let showsCornerDot: Bool
    /// SF Symbol 字号（回删等需要更大图标）
    let symbolPointSize: CGFloat
    /// 键面字重（中文粗体）
    let titleWeight: UIFont.Weight

    init(
        title: String,
        action: KeyAction,
        widthFactor: CGFloat = 1,
        isSpecial: Bool = false,
        showsPopup: Bool = true,
        systemImage: String? = nil,
        imageTint: UIColor? = nil,
        showsCornerDot: Bool = false,
        symbolPointSize: CGFloat = 18,
        titleWeight: UIFont.Weight = .regular
    ) {
        self.title = title
        self.action = action
        self.widthFactor = widthFactor
        self.isSpecial = isSpecial
        self.showsPopup = showsPopup
        self.systemImage = systemImage
        self.imageTint = imageTint
        self.showsCornerDot = showsCornerDot
        self.symbolPointSize = symbolPointSize
        self.titleWeight = titleWeight
    }
}
