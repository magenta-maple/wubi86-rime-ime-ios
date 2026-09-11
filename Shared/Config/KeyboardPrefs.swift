import Foundation

/// 键盘偏好（App Group 共享，设置页写、扩展读）
enum KeyboardPrefs {
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroupPaths.appGroupId) ?? .standard
    }

    private static let hapticEnabledKey = "keyboard.haptic.enabled"
    private static let hapticIntensityKey = "keyboard.haptic.intensity"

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
}
