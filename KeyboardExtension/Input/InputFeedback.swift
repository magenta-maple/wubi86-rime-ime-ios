import UIKit

/// 点击音 + 触感。力度缓存在内存里，按键热路径不再读 App Group。
final class InputFeedback {
    private var light = UIImpactFeedbackGenerator(style: .light)
    private var medium = UIImpactFeedbackGenerator(style: .medium)
    private var rigid = UIImpactFeedbackGenerator(style: .rigid)
    private var soft = UIImpactFeedbackGenerator(style: .soft)
    private var cache = HapticCache()
    private var warmTimer: Timer?
    private var observingPrefs = false

    init() {
        reloadFromPrefs()
        prepareAll()
        observePrefsChanges()
    }

    deinit {
        warmTimer?.invalidate()
    }

    /// 键盘可见期间反复 prepare，避免停几秒后第一下要重新唤醒马达
    func startKeepingWarm() {
        prepareAll()
        warmTimer?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.prepareAll()
        }
        RunLoop.main.add(timer, forMode: .common)
        warmTimer = timer
    }

    func stopKeepingWarm() {
        warmTimer?.invalidate()
        warmTimer = nil
    }

    func reloadFromPrefs() {
        let level = KeyboardPrefs.hapticIntensityLevel
        cache.enabled = KeyboardPrefs.hapticEnabled
        cache.soundEnabled = KeyboardPrefs.keySoundEnabled
        cache.intensity = CGFloat(KeyboardPrefs.intensity(for: level))
        // 按档位选 generator：系统→light，极轻→soft，中→medium 预置，重/极重→rigid
        cache.system = KeyboardPrefs.hapticUsesSystemStyle
        cache.softOnly = KeyboardPrefs.hapticUsesSoftStyle
        cache.preset = KeyboardPrefs.hapticUsesMediumPreset
        cache.rigid = KeyboardPrefs.hapticUsesRigidStyle
    }

    private func prepareAll() {
        light.prepare()
        medium.prepare()
        rigid.prepare()
        soft.prepare()
    }

    func tap(sound: KeyClickSound = .standard) {
        if cache.enabled {
            if cache.system {
                // 贴近系统输入法：短、轻的 light 瞬态
                light.impactOccurred(intensity: cache.intensity)
                light.prepare()
            } else if cache.softOnly {
                soft.impactOccurred(intensity: cache.intensity)
                soft.prepare()
            } else if cache.preset {
                medium.impactOccurred()
                medium.prepare()
            } else if cache.rigid {
                rigid.impactOccurred(intensity: cache.intensity)
                rigid.prepare()
            } else {
                medium.impactOccurred(intensity: cache.intensity)
                medium.prepare()
            }
        }
        // 声音在后台队列播放，不占主线程
        if cache.soundEnabled {
            sound.playAsync()
        }
    }

    /// 长按连删每一拍
    func lightTap() {
        if cache.soundEnabled {
            KeyClickSound.delete.playAsync()
        }
        guard cache.enabled else { return }
        soft.impactOccurred(intensity: max(0.3, cache.intensity * 0.55))
        soft.prepare()
    }

    /// 空格滑移光标步进触感
    func cursorStep() {
        guard cache.enabled else { return }
        rigid.impactOccurred(intensity: max(0.4, cache.intensity * 0.7))
        rigid.prepare()
    }

    private func observePrefsChanges() {
        guard !observingPrefs else { return }
        observingPrefs = true
        Self.ensureDarwinObserver()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(prefsChanged),
            name: .meifengHapticPrefsChanged,
            object: nil
        )
    }

    @objc private func prefsChanged() {
        reloadFromPrefs()
        prepareAll()
    }

    private static let darwinName = "cn.kylebing.wubi86rime.hapticPrefs"

    private static let darwinCallback: CFNotificationCallback = { _, _, _, _, _ in
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .meifengHapticPrefsChanged, object: nil)
        }
    }

    private static var darwinInstalled = false

    private static func ensureDarwinObserver() {
        guard !darwinInstalled else { return }
        darwinInstalled = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            darwinCallback,
            darwinName as CFString,
            nil,
            .deliverImmediately
        )
    }
}

private struct HapticCache {
    var enabled = true
    var soundEnabled = true
    var intensity: CGFloat = 0.52
    var system = false
    var softOnly = false
    var rigid = false
    var preset = false
}

extension Notification.Name {
    static let meifengHapticPrefsChanged = Notification.Name("cn.kylebing.wubi86rime.hapticPrefs")
}
