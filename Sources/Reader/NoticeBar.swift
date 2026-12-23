import AppKit

/// PDF 위에 잠깐 떴다 사라지는 안내. 작업을 막지 않으려고 경고 창 대신 쓴다.
final class NoticeBar: NSVisualEffectView {
    private var hiding: DispatchWorkItem?
    private let label: NSTextField

    init(text: String, symbol: String) {
        label = NSTextField(wrappingLabelWithString: text)
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.cgColor

        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.font = .systemFont(ofSize: 15)
        label.isSelectable = false

        for view in [icon, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // 안내가 떠 있어도 그 아래 글을 고르고 링크를 누를 수 있게 한다.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// view 아래쪽 가운데에 띄운다. 링크를 누른 뒤 뜨는 돌아가기 막대보다 위에 놓는다. 이미 떠 있으면 시간만 늘린다.
    func show(in view: NSView, seconds: TimeInterval = 6) {
        // 아이콘과 여백(약 65pt), 양옆 16pt씩을 뺀 너비에서 줄을 바꾼다. PDF 칸이 좁아도 글이 잘리지 않는다.
        label.preferredMaxLayoutWidth = max(120, min(560, view.bounds.width - 100))
        if superview !== view {
            removeFromSuperview()
            translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(self)
            NSLayoutConstraint.activate([
                centerXAnchor.constraint(equalTo: view.centerXAnchor),
                bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -64),
                leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            ])
        }
        hiding?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.removeFromSuperview() }
        hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
