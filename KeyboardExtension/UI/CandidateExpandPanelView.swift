import UIKit

protocol CandidateExpandPanelDelegate: AnyObject {
    func expandPanel(_ panel: CandidateExpandPanelView, didSelect index: Int)
    func expandPanelDidClose(_ panel: CandidateExpandPanelView)
}

/// 左对齐、按字宽紧密排布的流式布局
private final class LeftAlignedFlowLayout: UICollectionViewFlowLayout {
    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let attrs = super.layoutAttributesForElements(in: rect) else { return nil }
        var left: CGFloat = sectionInset.left
        var y: CGFloat = -1
        for attr in attrs where attr.representedElementCategory == .cell {
            if abs(attr.frame.origin.y - y) > 0.5 {
                left = sectionInset.left
                y = attr.frame.origin.y
            }
            var frame = attr.frame
            frame.origin.x = left
            attr.frame = frame
            left = frame.maxX + minimumInteritemSpacing
        }
        return attrs
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool { true }
}

/// 展开候选：不透明底；字号与栏内一致；仅溢出项；词条间 1px 分隔线
final class CandidateExpandPanelView: UIView {
    weak var delegate: CandidateExpandPanelDelegate?

    private let collectionView: UICollectionView
    private var theme = KeyboardTheme.current(style: .light)
    private var items: [String] = []
    private var comments: [String] = []
    private var indexOffset = 0

    /// 展开面板字号跟栏内候选一致（iPad 更大）
    private static var candidateFont: UIFont { KeyboardMetrics.candidateFont }
    private static let commentFont = KeyboardMetrics.candidateCommentFont

    override init(frame: CGRect) {
        let layout = LeftAlignedFlowLayout()
        layout.minimumInteritemSpacing = 0
        layout.minimumLineSpacing = 0
        layout.sectionInset = UIEdgeInsets(top: 4, left: 8, bottom: 8, right: 8)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)

        clipsToBounds = true
        collectionView.backgroundColor = .clear
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.disableScrollEdgeBlur()
        collectionView.register(ExpandCell.self, forCellWithReuseIdentifier: ExpandCell.reuseId)
        addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = theme.expandPanelFill
        collectionView.backgroundColor = .clear
        collectionView.reloadData()
    }

    func reload(candidates: [String], comments: [String] = [], skipCount: Int) {
        indexOffset = max(0, min(skipCount, candidates.count))
        items = Array(candidates.dropFirst(indexOffset))
        if comments.isEmpty {
            self.comments = Array(repeating: "", count: items.count)
        } else {
            self.comments = Array(comments.dropFirst(indexOffset))
            if self.comments.count < items.count {
                self.comments += Array(repeating: "", count: items.count - self.comments.count)
            }
        }
        collectionView.reloadData()
        collectionView.setContentOffset(.zero, animated: false)
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private static func preferredWidth(for text: String, comment: String) -> CGFloat {
        let textWidth = (text as NSString).size(withAttributes: [.font: candidateFont]).width
        var pairWidth = textWidth
        if KeyboardPrefs.showCommentInPanel, !comment.isEmpty {
            pairWidth += 4 + (comment as NSString).size(withAttributes: [.font: commentFont]).width
        }
        let hairline = 1 / UIScreen.main.scale
        return max(ceil(pairWidth) + 40 + hairline, 48 + hairline)
    }
}

extension CandidateExpandPanelView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ExpandCell.reuseId, for: indexPath) as! ExpandCell
        let comment = indexPath.item < comments.count ? comments[indexPath.item] : ""
        cell.configure(text: items[indexPath.item], comment: comment, theme: theme)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        delegate?.expandPanel(self, didSelect: indexOffset + indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let text = items[indexPath.item]
        let comment = indexPath.item < comments.count ? comments[indexPath.item] : ""
        return CGSize(width: Self.preferredWidth(for: text, comment: comment), height: 44)
    }
}

private final class ExpandCell: UICollectionViewCell {
    static let reuseId = "ExpandCell"
    private let textLabel = UILabel()
    private let commentLabel = UILabel()
    private let rightBorder = UIView()
    private let bottomBorder = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        backgroundColor = .clear

        textLabel.font = KeyboardMetrics.candidateFont
        textLabel.textAlignment = .left
        textLabel.setContentHuggingPriority(.required, for: .horizontal)
        textLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(textLabel)

        commentLabel.font = .systemFont(ofSize: 11, weight: .regular)
        commentLabel.textAlignment = .left
        commentLabel.isHidden = true
        commentLabel.lineBreakMode = .byClipping
        commentLabel.setContentHuggingPriority(.required, for: .horizontal)
        commentLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        commentLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(commentLabel)

        let hairline = 1 / UIScreen.main.scale
        rightBorder.translatesAutoresizingMaskIntoConstraints = false
        bottomBorder.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rightBorder)
        contentView.addSubview(bottomBorder)

        NSLayoutConstraint.activate([
            textLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            textLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            commentLabel.leadingAnchor.constraint(equalTo: textLabel.trailingAnchor, constant: 4),
            commentLabel.centerYAnchor.constraint(equalTo: textLabel.centerYAnchor),
            commentLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightBorder.leadingAnchor, constant: -12),

            rightBorder.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rightBorder.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            rightBorder.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            rightBorder.widthAnchor.constraint(equalToConstant: hairline),

            bottomBorder.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            bottomBorder.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            bottomBorder.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bottomBorder.heightAnchor.constraint(equalToConstant: hairline)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, comment: String, theme: KeyboardTheme) {
        textLabel.text = text
        textLabel.textColor = theme.keyTitle
        let showComment = KeyboardPrefs.showCommentInPanel && !comment.isEmpty
        commentLabel.text = showComment ? comment : nil
        commentLabel.textColor = theme.keyTitle.withAlphaComponent(0.55)
        commentLabel.isHidden = !showComment
        contentView.backgroundColor = .clear
        rightBorder.backgroundColor = theme.separator
        bottomBorder.backgroundColor = theme.separator
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        commentLabel.text = nil
        commentLabel.isHidden = true
    }
}
