import Foundation
import UIKit

/// 键盘偏好（App Group 共享，设置页写、扩展读）
enum KeyboardPrefs {
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
    }

    private static let hapticEnabledKey = "keyboard.haptic.enabled"
    private static let hapticIntensityKey = "keyboard.haptic.intensity"
    private static let accentHexKey = "keyboard.accent.hex"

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
        set { defaults.set(newValue, forKey: hapticEnabledKey) }
    }

    /// 震动力度档位：0 轻 / 1 中 / 2 强（默认中）
    static var hapticIntensityLevel: Int {
        get {
            if defaults.object(forKey: hapticIntensityKey) == nil { return 1 }
            return min(2, max(0, defaults.integer(forKey: hapticIntensityKey)))
        }
        set { defaults.set(min(2, max(0, newValue)), forKey: hapticIntensityKey) }
    }

    /// 供 UIImpactFeedback 使用的强度 0...1
    static var hapticIntensity: Double {
        switch hapticIntensityLevel {
        case 0: return 0.45
        case 2: return 1.0
        default: return 0.75
        }
    }

    static var hapticIntensityTitle: String {
        switch hapticIntensityLevel {
        case 0: return "轻"
        case 2: return "强"
        default: return "中"
        }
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
