import AppKit
import PaperMarkCore

/// 단축키를 바꿀 수 있는 명령들. 리더 명령과 서재·탭 명령(Quillo 메뉴)이 함께 있다.
/// 종료·복사·붙여넣기·실행 취소 같은 시스템 표준 단축키는 여기 넣지 않고 ShortcutStore.reserved로 막는다.
public enum Command: String, CaseIterable {
    case highlightSelection, highlightMode, eraserMode, removeCurrentColor, translate
    case color1, color2, color3, color4, color5, color6, color7, color8, color9
    case toggleSidebar, zoomIn, zoomOut, zoomToFit, goBack, goForward
    case find, findNext, findPrevious
    case toggleClaude
    // 서재·탭
    case openPDF, addByIdentifier, importFromZotero, closeTab, closeWindow
    case copyCitation, copyBibTeX, copyAbbreviatedBibTeX, deletePapers, showInspector
    case showLibrary, previousTab, nextTab

    public enum Group { case reader, library }

    var group: Group {
        switch self {
        case .openPDF, .addByIdentifier, .importFromZotero, .closeTab, .closeWindow, .copyCitation, .copyBibTeX,
             .copyAbbreviatedBibTeX, .deletePapers, .showInspector, .showLibrary, .previousTab, .nextTab: .library
        default: .reader
        }
    }

    static func color(_ index: Int) -> Command? { Command(rawValue: "color\(index + 1)") }

    var title: String {
        switch self {
        case .openPDF: "Open PDF"
        case .addByIdentifier: "Add by Identifier"
        case .importFromZotero: "Import from Zotero"
        case .closeTab: "Close Tab"
        case .closeWindow: "Close Window"
        case .copyCitation: "Copy Citation"
        case .copyBibTeX: "Copy BibTeX"
        case .copyAbbreviatedBibTeX: "Copy BibTeX (Abbreviated)"
        case .deletePapers: "Delete Papers"
        case .showInspector: "Show/Hide Inspector"
        case .showLibrary: "Library"
        case .previousTab: "Previous Tab"
        case .nextTab: "Next Tab"
        case .highlightSelection: "Highlight Selection"
        case .highlightMode: "Highlight Mode"
        case .eraserMode: "Eraser Mode"
        case .removeCurrentColor: "Remove Current Color"
        case .translate: "Translate Selection"
        case .toggleSidebar: "Show/Hide Sidebar"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .zoomToFit: "Zoom to Fit"
        case .goBack: "Back"
        case .goForward: "Forward"
        case .find: "Find"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .toggleClaude: "Show/Hide Claude"
        default: "Color \(rawValue.dropFirst("color".count))"
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .highlightSelection: Shortcut(key: "d", modifiers: .command)
        case .highlightMode: Shortcut(key: "d", modifiers: [.command, .shift])
        case .eraserMode: Shortcut(key: "e", modifiers: [.command, .shift])
        case .removeCurrentColor: nil
        case .translate: Shortcut(key: "t", modifiers: .command)
        case .toggleSidebar: Shortcut(key: "b", modifiers: .command)
        case .zoomIn: Shortcut(key: "=", modifiers: .command)
        case .zoomOut: Shortcut(key: "-", modifiers: .command)
        case .zoomToFit: Shortcut(key: "0", modifiers: .command)
        case .goBack: Shortcut(key: "[", modifiers: .command)
        case .goForward: Shortcut(key: "]", modifiers: .command)
        case .find: Shortcut(key: "f", modifiers: .command)
        case .findNext: Shortcut(key: "g", modifiers: .command)
        case .findPrevious: Shortcut(key: "g", modifiers: [.command, .shift])
        case .toggleClaude: Shortcut(key: "k", modifiers: .command)
        case .openPDF: Shortcut(key: "o", modifiers: .command)
        case .addByIdentifier: Shortcut(key: "n", modifiers: [.command, .shift])
        case .importFromZotero: Shortcut(key: "i", modifiers: [.command, .shift])
        case .closeTab: Shortcut(key: "w", modifiers: .command)
        case .closeWindow: Shortcut(key: "w", modifiers: [.command, .shift])
        case .copyCitation: Shortcut(key: "c", modifiers: [.command, .shift])
        case .copyBibTeX: Shortcut(key: "b", modifiers: [.command, .shift])
        case .copyAbbreviatedBibTeX: Shortcut(key: "b", modifiers: [.command, .shift, .option])
        case .deletePapers: Shortcut(key: "\u{8}", modifiers: .command)
        case .showInspector: Shortcut(key: "i", modifiers: [.command, .option])
        case .showLibrary: Shortcut(key: "l", modifiers: .command)
        case .previousTab: Shortcut(key: "[", modifiers: [.command, .shift])
        case .nextTab: Shortcut(key: "]", modifiers: [.command, .shift])
        default: Shortcut(key: String(rawValue.dropFirst("color".count)), modifiers: .command)
        }
    }
}

/// 누르고 있는 동안만 켜지는 동작. ⌘ 없이 키 하나로, 키 위치(keyCode)로 저장한다.
enum HoldAction: String, CaseIterable {
    case erase, translate, select

    var title: String {
        switch self {
        case .erase: "Erase While Held"
        case .translate: "Translate While Dragging"
        case .select: "Select Without Highlighting"
        }
    }

    /// kVK_Space, kVK_ANSI_T, kVK_ANSI_C
    var defaultKeyCode: UInt16 {
        switch self {
        case .erase: 49
        case .translate: 17
        case .select: 8
        }
    }
}

/// 사용자가 바꾼 단축키를 UserDefaults에 보관하고 메뉴 항목에 적용한다.
final class ShortcutStore {
    static let shared = ShortcutStore()
    static let didChange = Notification.Name("PaperMarkShortcutStoreDidChange")

    /// 바꿀 수 없는 시스템 표준 메뉴 단축키.
    static let reserved: [Shortcut: String] = {
        let cmd: NSEvent.ModifierFlags = .command
        return [
            Shortcut(key: "q", modifiers: cmd): "Quit", Shortcut(key: "s", modifiers: cmd): "Save",
            Shortcut(key: "z", modifiers: cmd): "Undo", Shortcut(key: "z", modifiers: [.command, .shift]): "Redo",
            Shortcut(key: "x", modifiers: cmd): "Cut", Shortcut(key: "c", modifiers: cmd): "Copy",
            Shortcut(key: "v", modifiers: cmd): "Paste", Shortcut(key: "a", modifiers: cmd): "Select All",
            Shortcut(key: "h", modifiers: cmd): "Hide", Shortcut(key: "h", modifiers: [.command, .option]): "Hide Others",
            Shortcut(key: "m", modifiers: cmd): "Minimize", Shortcut(key: ",", modifiers: cmd): "Settings",
        ]
    }()

    /// hold·holdCleared는 나중에 더해서 옛 저장값에는 없다(그래서 Optional).
    private struct Stored: Codable {
        var assigned: [String: Shortcut] = [:]
        var cleared: Set<String> = []
        var hold: [String: UInt16]? = nil
        var holdCleared: Set<String>? = nil
    }

    private let defaults = UserDefaults.standard
    private var stored: Stored

    private init() {
        stored = (defaults.data(forKey: "shortcuts")).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
    }

    func shortcut(for command: Command) -> Shortcut? {
        if stored.cleared.contains(command.rawValue) { return nil }
        return stored.assigned[command.rawValue] ?? command.defaultShortcut
    }

    /// 단축키를 지정한다(nil이면 비움). 같은 키를 쓰던 다른 명령은 비우고 그 명령을 돌려준다.
    @discardableResult
    func set(_ shortcut: Shortcut?, for command: Command) -> Command? {
        var displaced: Command?
        if let shortcut {
            for other in Command.allCases where other != command && self.shortcut(for: other) == shortcut {
                clear(other)
                displaced = other
            }
            stored.cleared.remove(command.rawValue)
            if shortcut == command.defaultShortcut { stored.assigned[command.rawValue] = nil }
            else { stored.assigned[command.rawValue] = shortcut }
        } else {
            clear(command)
        }
        save()
        return displaced
    }

    /// 누르고 있는 키. nil이면 비워 둔 것.
    func holdKey(for action: HoldAction) -> UInt16? {
        if stored.holdCleared?.contains(action.rawValue) == true { return nil }
        return stored.hold?[action.rawValue] ?? action.defaultKeyCode
    }

    /// 이 키를 누르고 있는 동안 켜지는 동작.
    func holdAction(for keyCode: UInt16) -> HoldAction? {
        HoldAction.allCases.first { holdKey(for: $0) == keyCode }
    }

    /// 누르는 키를 지정한다(nil이면 비움). 같은 키를 쓰던 다른 동작은 비우고 그 동작을 돌려준다.
    @discardableResult
    func setHoldKey(_ keyCode: UInt16?, for action: HoldAction) -> HoldAction? {
        var displaced: HoldAction?
        var hold = stored.hold ?? [:], cleared = stored.holdCleared ?? []
        if let keyCode {
            for other in HoldAction.allCases where other != action && holdKey(for: other) == keyCode {
                hold[other.rawValue] = nil
                cleared.insert(other.rawValue)
                displaced = other
            }
            cleared.remove(action.rawValue)
            hold[action.rawValue] = keyCode == action.defaultKeyCode ? nil : keyCode
        } else {
            hold[action.rawValue] = nil
            cleared.insert(action.rawValue)
        }
        stored.hold = hold.isEmpty ? nil : hold
        stored.holdCleared = cleared.isEmpty ? nil : cleared
        save()
        return displaced
    }

    func resetAll() {
        stored = Stored()
        save()
    }

    func apply(_ command: Command, to item: NSMenuItem) {
        let shortcut = shortcut(for: command)
        item.keyEquivalent = shortcut?.key ?? ""
        item.keyEquivalentModifierMask = shortcut?.modifiers ?? []
    }

    private func clear(_ command: Command) {
        stored.assigned[command.rawValue] = nil
        stored.cleared.insert(command.rawValue)
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(stored), forKey: "shortcuts")
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
