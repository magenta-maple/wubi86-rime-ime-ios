import UIKit

protocol AddWordPanelViewDelegate: AnyObject {
    func addWordPanelDidCancel(_ panel: AddWordPanelView)
    func addWordPanelDidSave(_ panel: AddWordPanelView, code: String, text: String)
}

/// 键盘内嵌造词面板（毛玻璃底，不 present）
final class AddWordPanelView: UIView {
    weak var delegate: AddWordPanelViewDelegate?

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let contentView = UIView()
    private let titleLabel = UILabel()
    private let codeTitle = UILabel()
    private let codeValue = UILabel()
    private let textTitle = UILabel()
    private let textValue = UILabel()
    private let hintLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private var theme = KeyboardTheme.current(style: .light)

    private(set) var code: String = ""
    private(set) var word: String = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 12
        clipsToBounds = true

        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentView.backgroundColor = .clear
        addSubview(contentView)

        titleLabel.text = "造词"
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        codeTitle.text = "编码"
        textTitle.text = "词条"
        for label in [codeTitle, textTitle] {
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(label)
        }

        codeValue.font = .monospacedSystemFont(ofSize: 18, weight: .medium)
        textValue.font = .systemFont(ofSize: 20, weight: .regular)
        textValue.numberOfLines = 2
        for label in [codeValue, textValue] {
            label.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(label)
        }

        hintLabel.text = "继续打字写入词条，⌫ 删除，完成后点保存"
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hintLabel)

        cancelButton.setTitle("取消", for: .normal)
        saveButton.setTitle("保存", for: .normal)
        clearButton.setTitle("清空词条", for: .normal)
        saveButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        for button in [cancelButton, saveButton, clearButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(button)
        }
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        saveButton.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            contentView.topAnchor.constraint(equalTo: topAnchor),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor),

            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),

            cancelButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),

            codeTitle.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 14),
            codeTitle.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            codeValue.centerYAnchor.constraint(equalTo: codeTitle.centerYAnchor),
            codeValue.leadingAnchor.constraint(equalTo: codeTitle.trailingAnchor, constant: 10),

            textTitle.topAnchor.constraint(equalTo: codeTitle.bottomAnchor, constant: 14),
            textTitle.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            textValue.topAnchor.constraint(equalTo: textTitle.topAnchor, constant: -2),
            textValue.leadingAnchor.constraint(equalTo: textTitle.trailingAnchor, constant: 10),
            textValue.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            hintLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            hintLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            hintLabel.bottomAnchor.constraint(equalTo: saveButton.topAnchor, constant: -10),

            clearButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            clearButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),

            saveButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            saveButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        ])
        refreshLabels()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = .clear
        // 深浅色使用对应材质毛玻璃
        let style: UIBlurEffect.Style = theme.keyTitle == .white ? .systemThickMaterialDark : .systemThickMaterialLight
        blurView.effect = UIBlurEffect(style: style)
        titleLabel.textColor = theme.keyTitle
        codeTitle.textColor = theme.keyTitle.withAlphaComponent(0.55)
        textTitle.textColor = theme.keyTitle.withAlphaComponent(0.55)
        codeValue.textColor = theme.keyTitle
        textValue.textColor = theme.keyTitle
        hintLabel.textColor = theme.keyTitle.withAlphaComponent(0.45)
        cancelButton.tintColor = theme.keyTitle
        clearButton.tintColor = theme.keyTitle
        saveButton.tintColor = theme.keyTitle
    }

    func configure(code: String, word: String = "") {
        self.code = code.lowercased()
        self.word = word
        refreshLabels()
    }

    func appendWord(_ text: String) {
        word += text
        refreshLabels()
    }

    func deleteWordBackward() {
        guard !word.isEmpty else { return }
        word.removeLast()
        refreshLabels()
    }

    private func refreshLabels() {
        codeValue.text = code.isEmpty ? "（无编码）" : code
        textValue.text = word.isEmpty ? "（打字输入词条）" : word
        saveButton.isEnabled = !code.isEmpty && !word.isEmpty
        saveButton.alpha = saveButton.isEnabled ? 1 : 0.4
    }

    @objc private func cancelTapped() {
        delegate?.addWordPanelDidCancel(self)
    }

    @objc private func saveTapped() {
        guard !code.isEmpty, !word.isEmpty else { return }
        delegate?.addWordPanelDidSave(self, code: code, text: word)
    }

    @objc private func clearTapped() {
        word = ""
        refreshLabels()
    }
}
