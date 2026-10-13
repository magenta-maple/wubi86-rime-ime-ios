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
    private var indexOffset = 0

    private static let candidateFont = UIFont.systemFont(ofSize: 20, weight: .medium)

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

    func reload(candidates: [String], skipCount: Int) {
        indexOffset = max(0, min(skipCount, candidates.count))
        items = Array(candidates.dropFirst(indexOffset))
        collectionView.reloadData()
        collectionView.setContentOffset(.zero, animated: false)
        collectionView.collectionViewLayout.invalidateLayout()
    }
}

extension CandidateExpandPanelView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ExpandCell.reuseId, for: indexPath) as! ExpandCell
        cell.configure(text: items[indexPath.item], theme: theme)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        delegate?.expandPanel(self, didSelect: indexOffset + indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let text = items[indexPath.item]
        let textWidth = (text as NSString).size(withAttributes: [.font: Self.candidateFont]).width
        // 左右加宽留白，单格更好点；右侧 1px 分隔线占位
        let hairline = 1 / UIScreen.main.scale
        let width = ceil(textWidth) + 40 + hairline
        return CGSize(width: max(width, 48 + hairline), height: 44)
    }
}

private final class ExpandCell: UICollectionViewCell {
    static let reuseId = "ExpandCell"
    private let label = UILabel()
    private let rightBorder = UIView()
    private let bottomBorder = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        backgroundColor = .clear
        label.font = .systemFont(ofSize: 20, weight: .medium)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)

        let hairline = 1 / UIScreen.main.scale
        rightBorder.translatesAutoresizingMaskIntoConstraints = false
        bottomBorder.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rightBorder)
        contentView.addSubview(bottomBorder)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: rightBorder.leadingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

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

    func configure(text: String, theme: KeyboardTheme) {
        label.text = text
        label.textColor = theme.keyTitle
        contentView.backgroundColor = .clear
        rightBorder.backgroundColor = theme.separator
        bottomBorder.backgroundColor = theme.separator
    }
}
