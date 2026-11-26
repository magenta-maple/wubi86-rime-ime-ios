import AudioToolbox
import Foundation
import os
import UIKit

/// 键盘偏好（App Group 共享，设置页写、扩展读）
enum KeyboardPrefs {
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
    }

    private static let hapticEnabledKey = "keyboard.haptic.enabled"
    /// 按键音（系统键盘点击音）
    private static let keySoundEnabledKey = "keyboard.sound.enabled"
    /// 旧版 3 档（0 轻 / 1 中 / 2 强），仅用于迁移
    private static let hapticIntensityLegacyKey = "keyboard.haptic.intensity"
    /// 震动力度档位（schema 2：6 档 0...5）
    private static let hapticIntensityLevelKey = "keyboard.haptic.intensity.level"
    /// 档位 schema：1=五档，2=六档（插入「系统」）
    private static let hapticIntensitySchemaKey = "keyboard.haptic.intensity.schema"
    private static let hapticIntensitySchemaCurrent = 2
    private static let accentHexKey = "keyboard.accent.hex"
    private static let dismissSymbolPageKey = "keyboard.symbolPage.dismissAfterInput"
    private static let candidateRankStepKey = "keyboard.candidateRank.step"
    private static let clearEmptyCodeKey = "keyboard.emptyCode.clear"
    private static let enterClearsCodeKey = "keyboard.enter.clearsCode"
    private static let autoSelectUniqueFourCodeKey = "keyboard.fourCode.autoSelectUnique"
    private static let showCandidateCommentKey = "keyboard.candidate.showComment"
    /// iPad 候选少于栏宽时是否居中（默认关，左对齐）
    private static let centerCandidatesOnPadKey = "keyboard.candidate.centerOnPad"
    /// 抬起后键面保留按下色的时长（毫秒）
    private static let keyPressHoldMillisKey = "keyboard.keyPress.holdMillis"
    /// 长按回删的连删速度档位（0 慢 … 4 极快）
    private static let deleteRepeatLevelKey = "keyboard.delete.repeatLevel"
    /// 按下键面时是否用 HDR（EDR）高亮
    private static let hdrKeyPressKey = "keyboard.keyPress.hdr"
    /// HDR 按下亮度档位（0 弱 … 4 最亮）
    private static let hdrBrightnessLevelKey = "keyboard.keyPress.hdr.brightness"
    /// iPhone：是否用真实键盘错位（默认关，沿用系统式半格错位）
    private static let phonePhysicalStaggerKey = "keyboard.phone.physicalStagger"
    /// iPhone 键面方案：系统式 / 实体错位 / 黑莓 Q10
    private static let phoneLayoutKey = "keyboard.phone.layout"

    /// 震动力度最大档位（极轻…极重，含系统）
    static let hapticIntensityMaxLevel = 5

    /// 默认按键箭头色 #F95353
    static let defaultAccentHex = "F95353"

    /// 设置页预置强调色（6 位 hex，无 #）
    static let accentPresets: [String] = [
        "F95353", // 玫红（默认）
        "FF3B30", // 红
        "FF9500", // 橙
        "FFCC00", // 黄
        "34C759", // 绿
        "00C7BE", // 青
        "007AFF", // 蓝
        "5856D6", // 靛
        "AF52DE", // 紫
        "FF2D55"  // 粉
    ]

    /// 是否震动（默认开）
    static var hapticEnabled: Bool {
        get {
            if defaults.object(forKey: hapticEnabledKey) == nil { return true }
            return defaults.bool(forKey: hapticEnabledKey)
        }
        set {
            defaults.set(newValue, forKey: hapticEnabledKey)
            noteHapticPrefsChanged()
        }
    }

    /// 是否播放按键音（默认开，与系统键盘一致；静音模式下由系统自动静音）
    static var keySoundEnabled: Bool {
        get {
            if defaults.object(forKey: keySoundEnabledKey) == nil { return true }
            return defaults.bool(forKey: keySoundEnabledKey)
        }
        set {
            defaults.set(newValue, forKey: keySoundEnabledKey)
            noteHapticPrefsChanged()
        }
    }

    /// 设置页打开按键音时试听一下
    static func playKeySoundPreview() {
        KeyClickSound.standard.playAsync()
    }

    /// 震动力度档位：0 极轻 / 1 系统 / 2 轻 / 3 中 / 4 重 / 5 极重（默认系统）
    static var hapticIntensityLevel: Int {
        get {
            migrateHapticSchemaIfNeeded()
            if defaults.object(forKey: hapticIntensityLevelKey) != nil {
                return min(hapticIntensityMaxLevel, max(0, defaults.integer(forKey: hapticIntensityLevelKey)))
            }
            // 旧 3 档迁移：轻→极轻、中→中、强→极重
            if defaults.object(forKey: hapticIntensityLegacyKey) != nil {
                switch defaults.integer(forKey: hapticIntensityLegacyKey) {
                case 0: return 0
                case 2: return 5
                default: return 3
                }
            }
            return 1
        }
        set {
            defaults.set(min(hapticIntensityMaxLevel, max(0, newValue)), forKey: hapticIntensityLevelKey)
            defaults.set(hapticIntensitySchemaCurrent, forKey: hapticIntensitySchemaKey)
            noteHapticPrefsChanged()
        }
    }

    // 五档 → 六档：在「轻」前插入「系统」，原 1…4 整体右移
    private static func migrateHapticSchemaIfNeeded() {
        let schema = defaults.integer(forKey: hapticIntensitySchemaKey)
        guard schema < hapticIntensitySchemaCurrent else { return }
        if defaults.object(forKey: hapticIntensityLevelKey) != nil {
            let old = defaults.integer(forKey: hapticIntensityLevelKey)
            let mapped = old >= 1 ? min(hapticIntensityMaxLevel, old + 1) : 0
            defaults.set(mapped, forKey: hapticIntensityLevelKey)
        }
        defaults.set(hapticIntensitySchemaCurrent, forKey: hapticIntensitySchemaKey)
    }

    /// 设置页改震动后通知键盘扩展重新读缓存（跨进程）
    private static func noteHapticPrefsChanged() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("cn.kylebing.wubi86rime.hapticPrefs" as CFString),
            nil,
            nil,
            true
        )
    }

    /// 供 UIImpactFeedback 使用的强度 0...1
    static var hapticIntensity: Double {
        intensity(for: hapticIntensityLevel)
    }

    static func intensity(for level: Int) -> Double {
        switch min(hapticIntensityMaxLevel, max(0, level)) {
        case 0: return 0.22
        case 1: return 0.52
        case 2: return 0.40
        case 4: return 0.88
        case 5: return 1.0
        default: return 0.68
        }
    }

    static var hapticIntensityTitle: String {
        title(for: hapticIntensityLevel)
    }

    static func title(for level: Int) -> String {
        switch min(hapticIntensityMaxLevel, max(0, level)) {
        case 0: return "极轻"
        case 1: return "系统"
        case 2: return "轻"
        case 4: return "重"
        case 5: return "极重"
        default: return "中"
        }
    }

    /// 「系统」档：light 瞬态，贴近系统输入法按键震感
    static var hapticUsesSystemStyle: Bool {
        hapticIntensityLevel == 1
    }

    /// 极轻用 soft，比 medium 更绵
    static var hapticUsesSoftStyle: Bool {
        hapticIntensityLevel == 0
    }

    /// 「中」走 medium 系统预置瞬态（不带自定义 intensity）
    static var hapticUsesMediumPreset: Bool {
        hapticIntensityLevel == 3
    }

    /// 高档位用 rigid 触感，手感更「实」
    static var hapticUsesRigidStyle: Bool {
        hapticIntensityLevel >= 4
    }

    /// 设置页拖动档位时即时预览，手感与键盘扩展 `InputFeedback.tap` 一致
    private static let previewLight = UIImpactFeedbackGenerator(style: .light)
    private static let previewMedium = UIImpactFeedbackGenerator(style: .medium)
    private static let previewRigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let previewSoft = UIImpactFeedbackGenerator(style: .soft)

    static func playHapticPreview(for level: Int) {
        let clamped = min(hapticIntensityMaxLevel, max(0, level))
        let intensity = CGFloat(intensity(for: clamped))
        // 与键盘扩展一致：先震，再 prepare 下一档，避免首下发闷
        switch clamped {
        case 0:
            previewSoft.impactOccurred(intensity: intensity)
            previewSoft.prepare()
        case 1:
            previewLight.impactOccurred(intensity: intensity)
            previewLight.prepare()
        case 3:
            previewMedium.impactOccurred()
            previewMedium.prepare()
        case 4, 5:
            previewRigid.impactOccurred(intensity: intensity)
            previewRigid.prepare()
        default:
            previewMedium.impactOccurred(intensity: intensity)
            previewMedium.prepare()
        }
    }

    /// iPhone 字母页键位：系统式、实体错位、黑莓 Q10。默认系统式。
    static var phoneLayout: PhoneKeyboardLayout {
        get {
            if let raw = defaults.string(forKey: phoneLayoutKey),
               let layout = PhoneKeyboardLayout(rawValue: raw) {
                return layout
            }
            return defaults.bool(forKey: phonePhysicalStaggerKey) ? .physical : .system
        }
        set {
            defaults.set(newValue.rawValue, forKey: phoneLayoutKey)
        }
    }

    /// iPhone 字母/符号页是否按真实键盘相对第一排错位。默认关，仍用系统键盘那种半格错位。
    static var phonePhysicalStagger: Bool {
        get { phoneLayout == .physical }
        set { phoneLayout = newValue ? .physical : .system }
    }

    /// 数字或符号页上点下数字、标点、符号后，是否回到字母页。默认关。
    /// 数字页上的「.」「:」仍留在当前页，方便接着输入小数和时间。
    static var closesSymbolPageAfterInput: Bool {
        get {
            if defaults.object(forKey: dismissSymbolPageKey) == nil { return false }
            return defaults.bool(forKey: dismissSymbolPageKey)
        }
        set { defaults.set(newValue, forKey: dismissSymbolPageKey) }
    }

    /// 候选排序时，被拖动词条相对旁边那条增减的权重。只允许 5 或 10。
    static var candidateRankStep: Int {
        get { defaults.integer(forKey: candidateRankStepKey) == 10 ? 10 : 5 }
        set { defaults.set(newValue == 10 ? 10 : 5, forKey: candidateRankStepKey) }
    }

    /// 四码唯一：打满四码且只有一个候选时自动上屏。默认开
    static var autoSelectUniqueFourCode: Bool {
        get {
            if defaults.object(forKey: autoSelectUniqueFourCodeKey) == nil { return true }
            return defaults.bool(forKey: autoSelectUniqueFourCodeKey)
        }
        set { defaults.set(newValue, forKey: autoSelectUniqueFourCodeKey) }
    }

    /// 空码清空：打满四码仍没有候选时清空编码。默认关，与方案里的 auto_clear 注释状态一致
    static var clearEmptyCode: Bool {
        get {
            if defaults.object(forKey: clearEmptyCodeKey) == nil { return false }
            return defaults.bool(forKey: clearEmptyCodeKey)
        }
        set { defaults.set(newValue, forKey: clearEmptyCodeKey) }
    }

    /// 是否在候选词后显示备注（Rime comment；缺失时用码表第四列）。默认开
    static var showCommentInPanel: Bool {
        get {
            if defaults.object(forKey: showCandidateCommentKey) == nil { return true }
            return defaults.bool(forKey: showCandidateCommentKey)
        }
        set { defaults.set(newValue, forKey: showCandidateCommentKey) }
    }

    /// 大宽屏（iPad 等）候选少于栏宽时是否居中。默认关，左对齐
    static var centerCandidatesOnWideScreen: Bool {
        get {
            if defaults.object(forKey: centerCandidatesOnPadKey) == nil { return false }
            return defaults.bool(forKey: centerCandidatesOnPadKey)
        }
        set { defaults.set(newValue, forKey: centerCandidatesOnPadKey) }
    }

    /// 回车清码：编码中按回车只清空编码，不把编码字母上屏。默认关，与 Rime 的默认回车行为一致
    static var enterClearsCode: Bool {
        get {
            if defaults.object(forKey: enterClearsCodeKey) == nil { return false }
            return defaults.bool(forKey: enterClearsCodeKey)
        }
        set { defaults.set(newValue, forKey: enterClearsCodeKey) }
    }

    /// 按下态保留时长上限（毫秒），设置页滑杆按 20ms 一档
    static let keyPressHoldMaxMillis = 400
    /// 默认保留 40ms，抬手后按下态更快收回
    static let keyPressHoldDefaultMillis = 40

    /// 抬起后键面保留按下色的时长。0 表示抬手立即恢复
    static var keyPressHoldMillis: Int {
        get {
            guard defaults.object(forKey: keyPressHoldMillisKey) != nil else {
                return keyPressHoldDefaultMillis
            }
            let raw = defaults.integer(forKey: keyPressHoldMillisKey)
            return min(keyPressHoldMaxMillis, max(0, raw))
        }
        set {
            let clamped = min(keyPressHoldMaxMillis, max(0, newValue))
            defaults.set(clamped, forKey: keyPressHoldMillisKey)
        }
    }

    /// 供按键抬手后延时使用
    static var keyPressHoldDuration: TimeInterval {
        TimeInterval(keyPressHoldMillis) / 1000
    }

    /// 回删连删速度的最高档位（0 慢 … 4 极快）
    static let deleteRepeatMaxLevel = 4
    /// 默认档位：快（约 60 毫秒一拍）
    static let deleteRepeatDefaultLevel = 3
    /// 各档位连删间隔（毫秒），档位越高越快
    private static let deleteRepeatIntervalsMillis = [150, 115, 85, 60, 40]

    /// 长按删除键的连删速度档位，默认 3（快，约每 60 毫秒删一个字）
    static var deleteRepeatLevel: Int {
        get {
            guard defaults.object(forKey: deleteRepeatLevelKey) != nil else {
                return deleteRepeatDefaultLevel
            }
            return min(deleteRepeatMaxLevel, max(0, defaults.integer(forKey: deleteRepeatLevelKey)))
        }
        set {
            defaults.set(min(deleteRepeatMaxLevel, max(0, newValue)), forKey: deleteRepeatLevelKey)
        }
    }

    /// 按档位换算连删间隔（秒），供键盘扩展的连删定时器使用
    static func deleteRepeatInterval(for level: Int) -> TimeInterval {
        let index = min(deleteRepeatMaxLevel, max(0, level))
        return TimeInterval(deleteRepeatIntervalsMillis[index]) / 1000
    }

    /// 当前设置下的连删间隔（秒）
    static var deleteRepeatInterval: TimeInterval {
        deleteRepeatInterval(for: deleteRepeatLevel)
    }

    /// 档位展示名
    static func deleteRepeatTitle(for level: Int) -> String {
        switch min(deleteRepeatMaxLevel, max(0, level)) {
        case 0: return "慢"
        case 1: return "稍慢"
        case 3: return "快"
        case 4: return "极快"
        default: return "默认"
        }
    }

    /// 当前档位展示名
    static var deleteRepeatTitle: String {
        deleteRepeatTitle(for: deleteRepeatLevel)
    }

    /// 按下时用 HDR 高亮，键面亮度超过普通白色。默认开，只有 HDR 屏才看得出差别
    static var hdrKeyPressEnabled: Bool {
        get {
            if defaults.object(forKey: hdrKeyPressKey) == nil { return true }
            return defaults.bool(forKey: hdrKeyPressKey)
        }
        set { defaults.set(newValue, forKey: hdrKeyPressKey) }
    }

    /// HDR 亮度最高档位（弱…最亮）
    static let hdrBrightnessMaxLevel = 4
    /// 默认档位「稍弱」，约 1.35 倍 SDR 白
    static let hdrBrightnessDefaultLevel = 1
    /// 各档相对 SDR 白的 EDR 倍率
    private static let hdrBrightnessMultipliers: [CGFloat] = [1.15, 1.35, 1.5, 1.7, 1.9]

    /// HDR 按下亮度档位：0 弱 / 1 稍弱 / 2 默认 / 3 亮 / 4 最亮
    static var hdrBrightnessLevel: Int {
        get {
            guard defaults.object(forKey: hdrBrightnessLevelKey) != nil else {
                return hdrBrightnessDefaultLevel
            }
            return min(hdrBrightnessMaxLevel, max(0, defaults.integer(forKey: hdrBrightnessLevelKey)))
        }
        set {
            defaults.set(min(hdrBrightnessMaxLevel, max(0, newValue)), forKey: hdrBrightnessLevelKey)
        }
    }

    /// 按档位换算 EDR 亮度倍率，供按下高亮色计算
    static func hdrBrightnessMultiplier(for level: Int) -> CGFloat {
        let index = min(hdrBrightnessMaxLevel, max(0, level))
        return hdrBrightnessMultipliers[index]
    }

    /// 当前设置下的 EDR 亮度倍率
    static var hdrBrightnessMultiplier: CGFloat {
        hdrBrightnessMultiplier(for: hdrBrightnessLevel)
    }

    /// 档位展示名
    static func hdrBrightnessTitle(for level: Int) -> String {
        switch min(hdrBrightnessMaxLevel, max(0, level)) {
        case 0: return "弱"
        case 1: return "稍弱"
        case 3: return "亮"
        case 4: return "最亮"
        default: return "默认"
        }
    }

    /// 当前档位展示名
    static var hdrBrightnessTitle: String {
        hdrBrightnessTitle(for: hdrBrightnessLevel)
    }

    /// 按键按下三角颜色（6 位 RGB hex，无 #）
    static var accentColorHex: String {
        get {
            let raw = defaults.string(forKey: accentHexKey) ?? defaultAccentHex
            return Self.normalizedHex(raw) ?? defaultAccentHex
        }
        set {
            defaults.set(Self.normalizedHex(newValue) ?? defaultAccentHex, forKey: accentHexKey)
        }
    }

    /// 解析当前强调色；非法时回落默认红
    static var accentColor: UIColor {
        UIColor(rgbHex: accentColorHex) ?? UIColor(rgbHex: defaultAccentHex)!
    }

    // 去掉 #、空白，校验 6 位 hex
    private static func normalizedHex(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, s.allSatisfy({ $0.isHexDigit }) else { return nil }
        return s
    }
}

/// 系统键盘自带的三种点击音（与原生键盘同一套音效，受静音开关控制）
enum KeyClickSound {
    /// 字符键
    case standard
    /// 删除键
    case delete
    /// 空格、回车、切换页等功能键
    case modifier

    private var soundID: SystemSoundID {
        switch self {
        case .standard: return 1104
        case .delete: return 1155
        case .modifier: return 1156
        }
    }

    // 独立串行队列播放：音频服务冷启动时的 IPC 不会卡住主线程按键处理
    private static let queue = DispatchQueue(label: "cn.kylebing.wubi86rime.keySound", qos: .userInteractive)
    // 排队未播的数量；连打时音频若一时跟不上，直接丢掉多余的，不让声音越拖越晚
    private static let pending = OSAllocatedUnfairLock(initialState: 0)
    private static let maxPending = 2

    /// 异步播放，调用方立即返回
    func playAsync() {
        let accepted = Self.pending.withLock { count -> Bool in
            guard count < Self.maxPending else { return false }
            count += 1
            return true
        }
        guard accepted else { return }
        let id = soundID
        Self.queue.async {
            Self.pending.withLock { $0 -= 1 }
            AudioServicesPlaySystemSound(id)
        }
    }
}

/// iPhone 键面方案
enum PhoneKeyboardLayout: String, CaseIterable {
    case system
    case physical
    case blackberryQ10
}

extension UIColor {
    /// 从 6 位 RGB hex（可带 #）创建颜色
    convenience init?(rgbHex: String) {
        var s = rgbHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255
        let g = CGFloat((value >> 8) & 0xFF) / 255
        let b = CGFloat(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }

    /// 导出为 6 位大写 RGB hex（无 #）
    var rgbHexString: String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        // 转 sRGB 再取分量，避免显示色空间差异
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let comps = converted.components else {
            guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
            return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        }
        if comps.count >= 3 {
            return String(
                format: "%02X%02X%02X",
                Int((comps[0] * 255).rounded()),
                Int((comps[1] * 255).rounded()),
                Int((comps[2] * 255).rounded())
            )
        }
        return nil
    }
}
