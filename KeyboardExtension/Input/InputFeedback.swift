import UIKit

/// 点击音 + 触感（跟随 App 设置：开关 / 力度）
final class InputFeedback {
    private var medium = UIImpactFeedbackGenerator(style: .medium)
    private var rigid = UIImpactFeedbackGenerator(style: .rigid)
    private var soft = UIImpactFeedbackGenerator(style: .soft)

    init() {
        prepareAll()
    }

    private func prepareAll() {
        medium.prepare()
        rigid.prepare()
        soft.prepare()
    }

    func tap() {
        if KeyboardPrefs.hapticEnabled {
            let intensity = CGFloat(KeyboardPrefs.hapticIntensity)
            // 触感先同步发出；强档用 rigid，其余用 medium
            if KeyboardPrefs.hapticIntensityLevel >= 2 {
                rigid.impactOccurred(intensity: intensity)
                rigid.prepare()
            } else {
                medium.impactOccurred(intensity: intensity)
                medium.prepare()
            }
        }
        // 音频服务闲置后的冷启动可能阻塞首键，异步播放不挡住按键动作
        DispatchQueue.main.async {
            UIDevice.current.playInputClick()
        }
    }

    func lightTap() {
        guard KeyboardPrefs.hapticEnabled else { return }
        soft.impactOccurred(intensity: CGFloat(max(0.3, KeyboardPrefs.hapticIntensity * 0.55)))
        soft.prepare()
    }

    /// 空格滑移光标步进触感
    func cursorStep() {
        guard KeyboardPrefs.hapticEnabled else { return }
        rigid.impactOccurred(intensity: CGFloat(max(0.4, KeyboardPrefs.hapticIntensity * 0.7)))
        rigid.prepare()
    }
}
