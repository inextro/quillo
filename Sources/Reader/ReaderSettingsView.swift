import AppKit
import PaperMarkCore

/// Quillo 설정 창의 Shortcuts 탭: 리더·서재·탭 명령마다 단축키 칸을 누르고 새 키를 누르면 바뀐다.
@MainActor
public final class ReaderSettingsView: NSStackView {
    private var recorders: [ShortcutRecorder] = []
    private var holdRecorders: [HoldKeyRecorder] = []
    private let message = NSTextField(labelWithString: "")

    public init() {
        super.init(frame: .zero)
        // 왼쪽: 리더 명령. 오른쪽: 서재·탭 명령과 누르고 있는 키. 한 줄로 두면 창이 화면보다 길어진다.
        let readerGrid = makeGrid()
        addHeading("Reader", to: readerGrid)
        for command in Command.allCases where command.group == .reader { addRow(command, to: readerGrid) }
        let libraryGrid = makeGrid()
        addHeading("Library & Tabs", to: libraryGrid)
        for command in Command.allCases where command.group == .library { addRow(command, to: libraryGrid) }
        // 누르고 있는 동안만 켜지는 키(⌘ 없이 한 키).
        addHeading("While Held", to: libraryGrid)
        for action in HoldAction.allCases {
            let recorder = HoldKeyRecorder(action: action) { [weak self] text in self?.show(text) }
            holdRecorders.append(recorder)
            libraryGrid.addRow(with: [NSTextField(labelWithString: action.title), recorder])
        }
        for grid in [readerGrid, libraryGrid] {
            grid.column(at: 0).xPlacement = .trailing
            grid.column(at: 1).width = 140
            // 짧은 오른쪽 칸이 왼쪽 칸 높이만큼 늘어나 행 간격이 벌어지지 않게 한다.
            // 실제 창에서는 hugging만으로 부족해서(NSGridView에 고유 높이가 없다) 높이를 못 박는다.
            grid.setContentHuggingPriority(.required, for: .vertical)
            grid.heightAnchor.constraint(equalToConstant: grid.fittingSize.height).isActive = true
        }
        let columns = NSStackView(views: [readerGrid, libraryGrid])
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.spacing = 36
        let grid = columns

        let hint = NSTextField(wrappingLabelWithString:
            "Click a shortcut and press the new keys. Delete clears it, Esc cancels. "
            + "Keys under While Held work while you hold them down, so they are a single key without ⌘, ⌃, ⌥ or ⇧.")
        hint.textColor = .secondaryLabelColor
        message.textColor = .systemOrange
        let reset = NSButton(title: "Restore Defaults", target: self, action: #selector(restoreDefaults(_:)))

        orientation = .vertical
        alignment = .centerX
        spacing = 12
        edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        for view in [grid, hint, message, reset] { addArrangedSubview(view) }
        // fittingSize가 좌우 edgeInsets를 빼먹어 칸이 창 가장자리에 붙으므로 여백을 제약으로 못 박는다.
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
        hint.preferredMaxLayoutWidth = 640
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: ShortcutStore.didChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func makeGrid() -> NSGridView {
        let grid = NSGridView()
        grid.rowSpacing = 6
        grid.columnSpacing = 16
        return grid
    }

    private func addHeading(_ title: String, to grid: NSGridView) {
        let heading = NSTextField(labelWithString: title)
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        grid.addRow(with: [heading, NSGridCell.emptyContentView])
        if grid.numberOfRows > 1 { grid.row(at: grid.numberOfRows - 1).topPadding = 10 }
        grid.cell(for: heading)?.xPlacement = .leading
    }

    private func addRow(_ command: Command, to grid: NSGridView) {
        let recorder = ShortcutRecorder(command: command) { [weak self] text in self?.show(text) }
        recorders.append(recorder)
        grid.addRow(with: [NSTextField(labelWithString: command.title), recorder])
    }

    @objc private func refresh() {
        recorders.forEach { $0.refresh() }
        holdRecorders.forEach { $0.refresh() }
    }

    private func show(_ text: String) {
        message.stringValue = text
    }

    @objc private func restoreDefaults(_ sender: Any?) {
        ShortcutStore.shared.resetAll()
        show("")
    }
}

/// 누르면 녹음 상태가 되어 다음 키 조합을 단축키로 지정하는 버튼.
private final class ShortcutRecorder: NSButton {
    private let command: Command
    private let report: (String) -> Void
    private var recording = false { didSet { refresh() } }

    init(command: Command, report: @escaping (String) -> Void) {
        self.command = command
        self.report = report
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(startRecording)
        widthAnchor.constraint(equalToConstant: 140).isActive = true
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }

    func refresh() {
        if recording { title = "Type shortcut…"; return }
        title = ShortcutStore.shared.shortcut(for: command)?.display ?? "None"
    }

    @objc private func startRecording() {
        recording = true
        report("")
        window?.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    // ⌘가 들어간 키는 keyDown 전에 이쪽으로 온다. 녹음 중에는 메뉴가 실행되지 않게 여기서 가로챈다.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        record(event)
    }

    private func record(_ event: NSEvent) {
        let bare = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        defer { window?.makeFirstResponder(nil) }
        if bare && event.keyCode == 53 { return }                      // Esc: 취소
        if bare && (event.keyCode == 51 || event.keyCode == 117) {     // Delete: 비우기
            ShortcutStore.shared.set(nil, for: command)
            return
        }
        guard let shortcut = Shortcut.from(event), shortcut.isValid else {
            NSSound.beep()
            report("Use at least one of ⌘, ⌃, ⌥ (or an F-key).")
            return
        }
        if let owner = ShortcutStore.reserved[shortcut] {
            NSSound.beep()
            report("\(shortcut.display) is used by \(owner).")
            return
        }
        if let displaced = ShortcutStore.shared.set(shortcut, for: command) {
            report("\(shortcut.display) was moved from \(displaced.title).")
        }
    }
}

/// 누르고 있는 키를 녹음하는 버튼. ⌘·⌃·⌥·⇧ 없이 키 하나만 받는다. 키 위치(keyCode)로 저장한다.
private final class HoldKeyRecorder: NSButton {
    private let holdAction: HoldAction
    private let report: (String) -> Void
    private var recording = false { didSet { refresh() } }

    init(action: HoldAction, report: @escaping (String) -> Void) {
        self.holdAction = action
        self.report = report
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        self.action = #selector(startRecording)
        widthAnchor.constraint(equalToConstant: 140).isActive = true
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }

    func refresh() {
        if recording { title = "Press a key…"; return }
        title = ShortcutStore.shared.holdKey(for: holdAction).map(KeyName.name) ?? "None"
    }

    @objc private func startRecording() {
        recording = true
        report("")
        window?.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        record(event)
    }

    private func record(_ event: NSEvent) {
        defer { window?.makeFirstResponder(nil) }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods.isEmpty && event.keyCode == 53 { return }                          // Esc: 취소
        if mods.isEmpty && (event.keyCode == 51 || event.keyCode == 117) {         // Delete: 비우기
            ShortcutStore.shared.setHoldKey(nil, for: holdAction)
            return
        }
        guard mods.isEmpty, KeyName.isUsableHoldKey(event.keyCode) else {
            NSSound.beep()
            report("Use a single key without ⌘, ⌃, ⌥ or ⇧. Esc, Delete and Return can't be used.")
            return
        }
        if let displaced = ShortcutStore.shared.setHoldKey(event.keyCode, for: holdAction) {
            report("\(KeyName.name(event.keyCode)) was moved from \(displaced.title).")
        }
    }
}
