import Foundation
import UIKit

/// 键盘偏好（App Group 共享，设置页写、扩展读）
enum KeyboardPrefs {
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
    }

    private static let hapticEnabledKey = "keyboard.haptic.enabled"
    /// 旧版 3 档（0 轻 / 1 中 / 2 强），仅用于迁移
    private static let hapticIntensityLegacyKey = "keyboard.haptic.intensity"
    /// 新版 5 档 0...4
    private static let hapticIntensityLevelKey = "keyboard.haptic.intensity.level"
    private static let accentHexKey = "keyboard.accent.hex"
    private static let dismissSymbolPageKey = "keyboard.symbolPage.dismissAfterInput"
    private static let candidateRankStepKey = "keyboard.candidateRank.step"
    private static let clearEmptyCodeKey = "keyboard.emptyCode.clear"
    private static let enterClearsCodeKey = "keyboard.enter.clearsCode"
    private static let showCandidateCommentKey = "keyboard.candidate.showComment"

    /// 震动力度最大档位（极轻…极重）
    static let hapticIntensityMaxLevel = 4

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

    /// 震动力度档位：0 极轻 / 1 轻 / 2 中 / 3 重 / 4 极重（默认中）
    static var hapticIntensityLevel: Int {
        get {
            if defaults.object(forKey: hapticIntensityLevelKey) != nil {
                return min(hapticIntensityMaxLevel, max(0, defaults.integer(forKey: hapticIntensityLevelKey)))
            }
            // 旧 3 档迁移：轻→极轻、中→中、强→极重
            if defaults.object(forKey: hapticIntensityLegacyKey) != nil {
                switch defaults.integer(forKey: hapticIntensityLegacyKey) {
                case 0: return 0
                case 2: return 4
                default: return 2
                }
            }
            return 2
        }
        set {
            defaults.set(min(hapticIntensityMaxLevel, max(0, newValue)), forKey: hapticIntensityLevelKey)
            noteHapticPrefsChanged()
        }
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
        case 0: return 0.28
        case 1: return 0.45
        case 3: return 0.88
        case 4: return 1.0
        default: return 0.68
        }
    }

    static var hapticIntensityTitle: String {
        title(for: hapticIntensityLevel)
    }

    static func title(for level: Int) -> String {
        switch min(hapticIntensityMaxLevel, max(0, level)) {
        case 0: return "极轻"
        case 1: return "轻"
        case 3: return "重"
        case 4: return "极重"
        default: return "中"
        }
    }

    /// 高档位用 rigid 触感，手感更「实」
    static var hapticUsesRigidStyle: Bool {
        hapticIntensityLevel >= 3
    }

    /// 数字或符号页上点下数字、标点、符号后，是否回到字母页。默认开。
    /// 数字页上的「.」「:」仍留在当前页，方便接着输入小数和时间。
    static var closesSymbolPageAfterInput: Bool {
        get {
            if defaults.object(forKey: dismissSymbolPageKey) == nil { return true }
            return defaults.bool(forKey: dismissSymbolPageKey)
        }
        set { defaults.set(newValue, forKey: dismissSymbolPageKey) }
    }

    /// 候选排序时，被拖动词条相对旁边那条增减的权重。只允许 5 或 10。
    static var candidateRankStep: Int {
        get { defaults.integer(forKey: candidateRankStepKey) == 10 ? 10 : 5 }
        set { defaults.set(newValue == 10 ? 10 : 5, forKey: candidateRankStepKey) }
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

    /// 回车清码：编码中按回车只清空编码，不把编码字母上屏。默认关，与 Rime 的默认回车行为一致
    static var enterClearsCode: Bool {
        get {
            if defaults.object(forKey: enterClearsCodeKey) == nil { return false }
            return defaults.bool(forKey: enterClearsCodeKey)
        }
        set { defaults.set(newValue, forKey: enterClearsCodeKey) }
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
