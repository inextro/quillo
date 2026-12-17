import AppKit

/// 메뉴 단축키 하나. key는 NSMenuItem.keyEquivalent에 그대로 넣는 문자다.
public struct Shortcut: Codable, Hashable {
    public let key: String
    public let modifierBits: UInt

    public var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierBits) }

    static let relevant: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    public init(key: String, modifiers: NSEvent.ModifierFlags) {
        self.key = key
        modifierBits = modifiers.intersection(Self.relevant).rawValue
    }

    /// 눌린 키를 메뉴 단축키 형태로 바꾼다. 글자는 소문자 + Shift 표시,
    /// 기호는 Shift가 반영된 문자(⇧= → +)에서 Shift를 뺀다. 메뉴가 같은 키로 알아보게 하려는 것이다.
    public static func normalized(characters: String, modifiers: NSEvent.ModifierFlags) -> Shortcut? {
        guard characters.unicodeScalars.count == 1, let scalar = characters.unicodeScalars.first else { return nil }
        var mods = modifiers.intersection(relevant)
        var key = characters
        if scalar.value == 0x7F { key = "\u{8}" }   // Delete 키는 메뉴에서 백스페이스 문자로 쓴다.
        if CharacterSet.letters.contains(scalar), scalar.isASCII {
            key = key.lowercased()
        } else if !isFunctionKey(scalar) {
            mods.remove(.shift)
        }
        return Shortcut(key: key, modifiers: mods)
    }

    public static func from(_ event: NSEvent) -> Shortcut? {
        var characters = event.charactersIgnoringModifiers ?? ""
        // 한글 입력 중에는 ⌃⌘L의 L이 "ㅣ"로 온다. 메뉴 단축키는 영문 글자라야 하므로 키 위치의 US 자판 글자로 바꾼다.
        if let scalar = characters.unicodeScalars.first, !scalar.isASCII, !isFunctionKey(scalar),
           let latin = KeyName.latinCharacter(event.keyCode) {
            characters = latin
        }
        return normalized(characters: characters, modifiers: event.modifierFlags)
    }

    /// 다른 키와 부딪히지 않게 ⌘·⌃·⌥ 중 하나는 있어야 한다. F1~F20만 단독으로 허용한다.
    public var isValid: Bool {
        if !modifiers.intersection([.command, .control, .option]).isEmpty { return true }
        guard let scalar = key.unicodeScalars.first else { return false }
        return (0xF704...0xF717).contains(scalar.value)
    }

    public var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + Self.keyName(key)
    }

    static func isFunctionKey(_ scalar: Unicode.Scalar) -> Bool { (0xF700...0xF8FF).contains(scalar.value) }

    static func keyName(_ key: String) -> String {
        guard let v = key.unicodeScalars.first?.value else { return key }
        switch v {
        case 0xF700: return "↑"
        case 0xF701: return "↓"
        case 0xF702: return "←"
        case 0xF703: return "→"
        case 0xF704...0xF726: return "F\(v - 0xF704 + 1)"
        case 0xF728: return "⌦"
        case 0xF729: return "↖"
        case 0xF72B: return "↘"
        case 0xF72C: return "⇞"
        case 0xF72D: return "⇟"
        case 0x08: return "⌫"
        case 0x09: return "⇥"
        case 0x0D: return "↩"
        case 0x1B: return "⎋"
        case 0x20: return "Space"
        default: return key.uppercased()
        }
    }
}

/// 누르고 있는 동안만 켜지는 키(⌘ 없이 한 키)의 이름. 키 위치(keyCode)로 저장하므로
/// 한글 입력 중에 T가 "ㅅ"으로 들어와도 같은 키다. 이름은 US 자판 기준으로 보인다.
public enum KeyName {
    private static let names: [UInt16: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M",
        45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        49: "Space", 48: "Tab", 36: "Return", 50: "`", 27: "-", 24: "=", 33: "[", 30: "]", 42: "\\",
        41: ";", 39: "'", 43: ",", 47: ".", 44: "/",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12",
    ]

    public static func name(_ keyCode: UInt16) -> String { names[keyCode] ?? "Key \(keyCode)" }

    /// 키 위치의 US 자판 글자(소문자). 글자·숫자·기호 키만, 나머지는 nil.
    public static func latinCharacter(_ keyCode: UInt16) -> String? {
        guard let name = names[keyCode], name.count == 1 else { return nil }
        return name.lowercased()
    }

    /// 누르는 키로 쓸 수 없는 키: Esc(녹음 취소), Delete(비우기), Return(검색 다음 결과).
    public static func isUsableHoldKey(_ keyCode: UInt16) -> Bool { ![53, 51, 117, 36, 76].contains(keyCode) }
}
