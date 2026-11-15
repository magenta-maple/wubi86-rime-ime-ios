import UIKit

/// 按键语义（与显示文案解耦）
enum KeyAction: Equatable {
    case character(String)
    /// 上划/下滑次要字符等：直出，不走 Rime（避免数字被当成选词）；无候选时先顶英文
    case literal(String)
    case space
    case returnKey
    case delete
    /// 向前删除（Magic Keyboard 顶排 delete.right）
    case deleteForward
    /// 选当前页第 n 个候选（0 起）。实体错位主键盘回删左侧用 1 选第二位
    case selectCandidate(Int)
    case shift
    /// Q10 布局：下一记输入键面左/右上角符号
    case alt
    case switchToLetters
    case switchToNumbers
    /// 长按 123 进入的拨号/计算器风数字页
    case switchToNumpad
    case switchToSymbols
    /// 中英文切换
    case toggleLanguage
    /// 切换系统输入法（地球键；仅 needsInputModeSwitchKey 为 true 时显示）
    case nextInputMode
    case dismiss
    /// Tab（iPad 展开布局）
    case tab
    /// Command 修饰键（⌘），不直接上屏
    case command
    /// 听写占位（扩展无系统听写 API，仅视觉对齐）
    case dictation
    /// 占位空键（数字/符号页左侧宽键）
    case noop
}

enum KeyboardPage: Int {
    case letters
    case numbers
    case symbols
    /// 拨号盘式 3×3 数字页（长按 123 进入）
    case numpad
}

/// 键面主标题锚点（iPad 功能键贴近系统贴边）
enum KeyTitleAnchor {
    case center
    case bottomLeading
    case bottomTrailing
}

/// 键面次要符号贴哪一角（Q10 奇偶键左右交错）
enum KeySecondaryCorner {
    case leading
    case trailing
}

/// 键面填色：普通灰/白、系统蓝主操作、未就绪灰显
enum KeyFillStyle: Equatable {
    case standard
    case primary
    case disabled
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
    /// 次要字符：手机字母上划 / iPad 叠字下滑 / Q10 alt
    let secondaryTitle: String?
    /// 次要符号在键面左上或右上
    let secondaryCorner: KeySecondaryCorner
    /// 空格等角标（如中文「五」）
    let badgeTitle: String?
    let titleAnchor: KeyTitleAnchor
    /// 上符下主字，贴近 iPad 13 寸系统键（数字行、标点）
    let stacksGlyphs: Bool
    /// 为 true 时不按左右侧自动改锚点
    let locksTitleAnchor: Bool
    /// 换行等主操作键用系统蓝
    let fillStyle: KeyFillStyle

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
        titleWeight: UIFont.Weight = .regular,
        secondaryTitle: String? = nil,
        secondaryCorner: KeySecondaryCorner = .trailing,
        badgeTitle: String? = nil,
        titleAnchor: KeyTitleAnchor = .center,
        stacksGlyphs: Bool = false,
        locksTitleAnchor: Bool = false,
        fillStyle: KeyFillStyle = .standard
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
        self.secondaryTitle = secondaryTitle
        self.secondaryCorner = secondaryCorner
        self.badgeTitle = badgeTitle
        self.titleAnchor = titleAnchor
        self.stacksGlyphs = stacksGlyphs
        self.locksTitleAnchor = locksTitleAnchor
        self.fillStyle = fillStyle
    }

    // 仅改标题锚点，其它字段保持不变
    func with(titleAnchor: KeyTitleAnchor) -> KeySpec {
        KeySpec(
            title: title,
            action: action,
            widthFactor: widthFactor,
            isSpecial: isSpecial,
            showsPopup: showsPopup,
            systemImage: systemImage,
            imageTint: imageTint,
            showsCornerDot: showsCornerDot,
            symbolPointSize: symbolPointSize,
            titleWeight: titleWeight,
            secondaryTitle: secondaryTitle,
            secondaryCorner: secondaryCorner,
            badgeTitle: badgeTitle,
            titleAnchor: titleAnchor,
            stacksGlyphs: stacksGlyphs,
            locksTitleAnchor: locksTitleAnchor,
            fillStyle: fillStyle
        )
    }
}
