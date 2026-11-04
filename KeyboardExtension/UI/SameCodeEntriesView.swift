import UIKit

/// 造词时的同编码词条。高度加在按键上方，不压缩键面
final class SameCodeEntriesView: UIView {
    private let captionLabel = UILabel()
    private let emptyLabel = UILabel()
    private let collectionView: UICollectionView
    private var entries: [String] = []
    private var highlight = ""
    private var theme = KeyboardTheme.current(style: .light)
    private var showing = false

    /// 无词时只留一行提示；有词时两行，多的往下滚
    var preferredHeight: CGFloat {
        guard showing else { return 0 }
        return entries.isEmpty ? 34 : 92
    }

    override init(frame: CGRect) {
        let layout = SameCodeFlowLayout()
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 4
        layout.sectionInset = UIEdgeInsets(top: 2, left: 8, bottom: 6, right: 8)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        clipsToBounds = true

        captionLabel.text = "同码"
        captionLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(captionLabel)

        emptyLabel.text = "暂无同码词条"
        emptyLabel.font = .systemFont(ofSize: 15, weight: .regular)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        collectionView.backgroundColor = .clear
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.showsVerticalScrollIndicator = false
        collectionView.disableScrollEdgeBlur()
        collectionView.register(SameCodeCell.self, forCellWithReuseIdentifier: SameCodeCell.reuseId)
        addSubview(collectionView)

        NSLayoutConstraint.activate([
            captionLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),

            emptyLabel.leadingAnchor.constraint(equalTo: captionLabel.trailingAnchor, constant: 8),
            emptyLabel.centerYAnchor.constraint(equalTo: captionLabel.centerYAnchor),

            collectionView.topAnchor.constraint(equalTo: captionLabel.bottomAnchor, constant: 2),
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
        captionLabel.textColor = theme.keyTitle.withAlphaComponent(0.55)
        emptyLabel.textColor = theme.keyTitle.withAlphaComponent(0.4)
        collectionView.reloadData()
    }

    // 造词编码变化时刷新；visible 为 false 时收起，把高度还给按键
    func update(entries: [String], highlight: String, visible: Bool) {
        self.entries = entries
        self.highlight = highlight
        showing = visible
        let hasEntries = visible && !entries.isEmpty
        captionLabel.isHidden = !visible
        emptyLabel.isHidden = !visible || hasEntries
        collectionView.isHidden = !hasEntries
        collectionView.reloadData()
        if hasEntries {
            collectionView.setContentOffset(.zero, animated: false)
        }
    }

    func updateHighlight(_ text: String) {
        guard highlight != text else { return }
        highlight = text
        collectionView.reloadData()
    }
}

extension SameCodeEntriesView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        entries.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: SameCodeCell.reuseId, for: indexPath) as! SameCodeCell
        let text = entries[indexPath.item]
        cell.configure(text: text, highlighted: text == highlight, theme: theme)
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let text = entries[indexPath.item]
        let font = UIFont.systemFont(ofSize: 16, weight: .medium)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 16
        let maxWidth = max(48, collectionView.bounds.width - 16)
        return CGSize(width: min(max(width, 36), maxWidth), height: 28)
    }
}

/// 左对齐换行，避免系统流式布局把短词甩到行尾
private final class SameCodeFlowLayout: UICollectionViewFlowLayout {
    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let attrs = super.layoutAttributesForElements(in: rect) else { return nil }
        var left = sectionInset.left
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

private final class SameCodeCell: UICollectionViewCell {
    static let reuseId = "SameCodeCell"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 6
        contentView.layer.cornerCurve = .continuous
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, highlighted: Bool, theme: KeyboardTheme) {
        label.text = text
        if highlighted {
            contentView.backgroundColor = theme.accent
            label.textColor = theme.contrastingTitle(on: theme.accent)
        } else {
            // 不用键面色，避免同码词和底下按键糊在一起看不见字
            contentView.backgroundColor = theme.chipFill
            label.textColor = theme.contrastingTitle(on: theme.chipFill)
        }
    }
}
