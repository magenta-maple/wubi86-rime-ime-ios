import UIKit

// 排序面板上一行候选。不能改权重的行不允许拖动。
struct CandidateRankDisplay {
    var text: String
    var comment: String
    var weightText: String
    var adjustable: Bool
    var edited: Bool
}

protocol CandidateRankPanelDelegate: AnyObject {
    // 松手后的目标行。面板不改权重，交给外面按幅度计算。
    func rankPanel(_ panel: CandidateRankPanelView, didDropFrom source: Int, to target: Int)
    func rankPanelDidFinish(_ panel: CandidateRankPanelView)
}

// 多个候选时盖住按键区：拖动调整顺序，只改被拖动那一条的权重。
final class CandidateRankPanelView: UIView, UITableViewDataSource, UITableViewDelegate {
    weak var delegate: CandidateRankPanelDelegate?

    private let codeLabel = UILabel()
    private let stepControl = UISegmentedControl(items: ["5", "10"])
    private let doneButton = UIButton(type: .system)
    private let hintLabel = UILabel()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let statusLabel = UILabel()
    private var theme = KeyboardTheme.current(style: .light)
    private var rows: [CandidateRankDisplay] = []
    private var dragOverlay: UIView?
    private var dragSource: Int?
    private var dragTarget: Int?
    private var dragGrabOffsetY: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        codeLabel.font = .monospacedSystemFont(ofSize: 15, weight: .medium)
        codeLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        stepControl.selectedSegmentIndex = KeyboardPrefs.candidateRankStep == 10 ? 1 : 0
        stepControl.addTarget(self, action: #selector(stepChanged), for: .valueChanged)
        stepControl.setContentHuggingPriority(.required, for: .horizontal)

        doneButton.setTitle("完成", for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        doneButton.setContentHuggingPriority(.required, for: .horizontal)

        let header = UIStackView(arrangedSubviews: [codeLabel, stepControl, doneButton])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.numberOfLines = 2
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        tableView.dataSource = self
        tableView.delegate = self
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 44
        tableView.backgroundColor = .clear
        tableView.disableScrollEdgeBlur()
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.register(RankCell.self, forCellReuseIdentifier: RankCell.reuseId)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
        press.minimumPressDuration = 0.15
        tableView.addGestureRecognizer(press)

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.numberOfLines = 2
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(header)
        addSubview(hintLabel)
        addSubview(tableView)
        addSubview(statusLabel)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            stepControl.widthAnchor.constraint(equalToConstant: 88),

            hintLabel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            hintLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            tableView.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 4),
            tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -4),

            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            statusLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = theme.expandPanelFill
        codeLabel.textColor = theme.keyTitle
        hintLabel.textColor = theme.keyTitle.withAlphaComponent(0.55)
        doneButton.tintColor = theme.keyTitle
        tableView.separatorColor = theme.separator
        if statusLabel.textColor != .systemRed && statusLabel.textColor != .systemOrange {
            statusLabel.textColor = theme.keyTitle.withAlphaComponent(0.55)
        }
        tableView.reloadData()
    }

    // 打开时先占住按键区，权重在后台读完再填表。
    func showLoading(code: String) {
        endDrag(cancelled: true)
        codeLabel.text = code.isEmpty ? "—" : code
        rows = []
        hintLabel.text = "拖动一行调整顺序。幅度是相对旁边那条候选的权重差。"
        setStatus("正在读取词库里的权重…", tone: .neutral)
        stepControl.selectedSegmentIndex = KeyboardPrefs.candidateRankStep == 10 ? 1 : 0
        tableView.reloadData()
    }

    func show(rows: [CandidateRankDisplay], status: String, tone: StatusTone) {
        endDrag(cancelled: true)
        self.rows = rows
        setStatus(status, tone: tone)
        tableView.reloadData()
    }

    enum StatusTone {
        case neutral
        case warning
        case error
    }

    func setStatus(_ text: String, tone: StatusTone) {
        statusLabel.text = text
        switch tone {
        case .neutral:
            statusLabel.textColor = theme.keyTitle.withAlphaComponent(0.55)
        case .warning:
            statusLabel.textColor = .systemOrange
        case .error:
            statusLabel.textColor = .systemRed
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: RankCell.reuseId, for: indexPath) as! RankCell
        cell.configure(rows[indexPath.row], theme: theme)
        return cell
    }

    @objc private func stepChanged() {
        KeyboardPrefs.candidateRankStep = stepControl.selectedSegmentIndex == 1 ? 10 : 5
        setStatus("接下来拖动时，权重按 \(KeyboardPrefs.candidateRankStep) 调整。", tone: .neutral)
    }

    @objc private func doneTapped() {
        endDrag(cancelled: true)
        delegate?.rankPanelDidFinish(self)
    }

    // 按下后移动超过一点才算拖动。坐标是表格坐标。
    @objc private func handleDrag(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: tableView)
        switch gesture.state {
        case .began:
            let row = tableView.indexPathForRow(at: point)?.row ?? -1
            beginDrag(row: row, at: point)
        case .changed:
            updateDrag(at: point)
        case .ended:
            endDrag(cancelled: false)
        default:
            endDrag(cancelled: true)
        }
    }

    private func beginDrag(row: Int, at point: CGPoint) {
        guard rows.indices.contains(row) else { return }
        guard rows[row].adjustable else {
            setStatus("「\(rows[row].text)」不在词库里，不能改权重。", tone: .warning)
            return
        }
        guard let cell = tableView.cellForRow(at: IndexPath(row: row, section: 0)) else { return }
        let frame = cell.frame
        let overlay = UIView(frame: frame)
        overlay.isUserInteractionEnabled = false
        overlay.backgroundColor = theme.expandPanelFill
        overlay.layer.cornerRadius = 6
        overlay.layer.borderWidth = 1
        overlay.layer.borderColor = theme.accent.withAlphaComponent(0.45).cgColor
        if let snap = cell.snapshotView(afterScreenUpdates: false) {
            snap.frame = overlay.bounds
            overlay.addSubview(snap)
        }
        tableView.addSubview(overlay)
        dragOverlay = overlay
        dragSource = row
        dragTarget = row
        dragGrabOffsetY = point.y - frame.minY
        cell.alpha = 0.25
    }

    private func updateDrag(at point: CGPoint) {
        guard let overlay = dragOverlay else { return }
        var frame = overlay.frame
        let maxY = max(0, tableView.contentSize.height - frame.height)
        frame.origin.y = min(max(0, point.y - dragGrabOffsetY), maxY)
        overlay.frame = frame
        guard !rows.isEmpty else { return }
        let hit = tableView.indexPathForRow(at: CGPoint(x: frame.midX, y: frame.midY))?.row
        let target = hit ?? (frame.midY <= 0 ? 0 : rows.count - 1)
        dragTarget = target
        let visible = tableView.indexPathsForVisibleRows ?? []
        for path in visible {
            let cell = tableView.cellForRow(at: path)
            let marked = path.row == target && path.row != dragSource
            cell?.backgroundColor = marked ? theme.accent.withAlphaComponent(0.16) : .clear
        }
    }

    private func endDrag(cancelled: Bool) {
        let source = dragSource
        let target = cancelled ? source : dragTarget
        dragOverlay?.removeFromSuperview()
        dragOverlay = nil
        dragSource = nil
        dragTarget = nil
        for cell in tableView.visibleCells {
            cell.alpha = 1
            cell.backgroundColor = .clear
        }
        guard !cancelled, let source, let target, source != target else { return }
        delegate?.rankPanel(self, didDropFrom: source, to: target)
    }
}

private final class RankCell: UITableViewCell {
    static let reuseId = "RankCell"
    private let grip = UIImageView()
    private let wordLabel = UILabel()
    private let commentLabel = UILabel()
    private let weightLabel = UILabel()
    private let textStack = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        grip.image = UIImage(systemName: "line.3.horizontal")
        grip.contentMode = .scaleAspectFit
        grip.setContentHuggingPriority(.required, for: .horizontal)
        grip.translatesAutoresizingMaskIntoConstraints = false

        wordLabel.font = .systemFont(ofSize: 17, weight: .medium)
        wordLabel.numberOfLines = 1
        wordLabel.lineBreakMode = .byTruncatingTail

        commentLabel.font = .systemFont(ofSize: 12, weight: .regular)
        commentLabel.numberOfLines = 0
        commentLabel.lineBreakMode = .byWordWrapping
        commentLabel.isHidden = true

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.addArrangedSubview(wordLabel)
        textStack.addArrangedSubview(commentLabel)
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        weightLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        weightLabel.textAlignment = .right
        weightLabel.setContentHuggingPriority(.required, for: .horizontal)
        weightLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        weightLabel.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(grip)
        contentView.addSubview(textStack)
        contentView.addSubview(weightLabel)
        NSLayoutConstraint.activate([
            grip.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            grip.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            grip.widthAnchor.constraint(equalToConstant: 18),
            grip.heightAnchor.constraint(equalToConstant: 18),

            textStack.leadingAnchor.constraint(equalTo: grip.trailingAnchor, constant: 8),
            textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),

            weightLabel.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.trailingAnchor, constant: 8),
            weightLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            weightLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            weightLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 36)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ row: CandidateRankDisplay, theme: KeyboardTheme) {
        wordLabel.text = row.text
        weightLabel.text = row.weightText
        let color = row.adjustable ? theme.keyTitle : theme.keyTitle.withAlphaComponent(0.35)
        wordLabel.textColor = color
        grip.tintColor = color.withAlphaComponent(0.7)
        weightLabel.textColor = row.edited ? theme.accent : color.withAlphaComponent(0.7)
        weightLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: row.edited ? .semibold : .regular)

        let showComment = KeyboardPrefs.showCommentInPanel && !row.comment.isEmpty
        commentLabel.text = showComment ? row.comment : nil
        commentLabel.textColor = color.withAlphaComponent(0.55)
        commentLabel.isHidden = !showComment
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        commentLabel.text = nil
        commentLabel.isHidden = true
    }
}
