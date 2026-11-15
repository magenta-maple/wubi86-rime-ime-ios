import UIKit

/// 对 textDocumentProxy 的薄封装，方便后续接 Rime 提交链路
final class TextProxyAdapter {
    private weak var controller: UIInputViewController?

    init(controller: UIInputViewController) {
        self.controller = controller
    }

    private var proxy: UITextDocumentProxy? {
        controller?.textDocumentProxy
    }

    var returnKeyTitle: String {
        switch proxy?.returnKeyType {
        case .go: return "前往"
        case .google, .search, .yahoo: return "搜索"
        case .join: return "加入"
        case .next: return "下一项"
        case .route: return "路线"
        case .send: return "发送"
        case .done: return "完成"
        case .continue: return "继续"
        case .emergencyCall: return "呼叫"
        default: return "换行"
        }
    }

    /// 系统键盘：默认换行灰键；前往/搜索/发送等为蓝键；自动启用且无内容时灰显
    func returnKeyPresentation(hasComposition: Bool) -> (title: String, fillStyle: KeyFillStyle) {
        let title = returnKeyTitle
        guard isActionReturnKey else {
            return (title, .standard)
        }
        if proxy?.enablesReturnKeyAutomatically == true {
            let ready = (proxy?.hasText == true) || hasComposition
            return (title, ready ? .primary : .disabled)
        }
        return (title, .primary)
    }

    private var isActionReturnKey: Bool {
        switch proxy?.returnKeyType {
        case .go, .google, .join, .next, .route, .search, .send, .yahoo, .done, .emergencyCall, .continue:
            return true
        default:
            return false
        }
    }

    func insertText(_ text: String) {
        proxy?.insertText(text)
    }

    func deleteBackward(times: Int = 1) {
        guard let proxy else { return }
        for _ in 0..<max(times, 1) {
            proxy.deleteBackward()
        }
    }

    func deleteForward(times: Int = 1) {
        guard let proxy else { return }
        for _ in 0..<max(times, 1) {
            guard let after = proxy.documentContextAfterInput, !after.isEmpty else { continue }
            proxy.adjustTextPosition(byCharacterOffset: 1)
            proxy.deleteBackward()
        }
    }

    /// 按字符偏移移动光标（空格长按左右滑）
    func adjustTextPosition(by offset: Int) {
        guard offset != 0 else { return }
        proxy?.adjustTextPosition(byCharacterOffset: offset)
    }
}
