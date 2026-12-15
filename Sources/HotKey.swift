import Cocoa
import Carbon.HIToolbox

/// 단축키 (Carbon 키 코드 + Carbon 수정자 키). 전역 단축키와 메뉴 단축키에 함께 쓴다.
struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var keyLabel: String

    static let `default` = HotKey(
        keyCode: UInt32(kVK_ANSI_D),
        modifiers: UInt32(controlKey | optionKey),
        keyLabel: "D"
    )

    /// 빠른 검색창 기본 단축키: ⌃⇧Space
    static let bubbleDefault = HotKey(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey | shiftKey),
        keyLabel: "Space"
    )

    /// 1.6.x 의 기본값 (⇧Space). 저장돼 있으면 새 기본값으로 옮긴다
    static let legacyBubbleDefault = HotKey(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(shiftKey),
        keyLabel: "Space"
    )

    /// 표시 순서대로의 Carbon 수정자 키와 기호
    private static let modifierSymbolTable: [(modifier: Int, symbol: String)] = [
        (controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘"),
    ]

    /// 수정자 키 기호 (예: ⌃⌥D → ["⌃", "⌥"])
    var modifierSymbols: [String] {
        Self.modifierSymbolTable.filter { modifiers & UInt32($0.modifier) != 0 }.map(\.symbol)
    }

    var displayString: String {
        modifierSymbols.joined() + keyLabel
    }

    /// 같은 키 조합인지 (표시용 라벨은 비교하지 않음)
    func matches(_ other: HotKey) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }
}

extension HotKey {
    /// label 을 생략하면 키 코드에 맞는 라벨
    init(_ keyCode: Int, _ modifiers: Int, label: String? = nil) {
        self.init(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers),
                  keyLabel: label ?? KeyLabel.label(for: UInt16(keyCode)) ?? "?")
    }

    /// 누른 키 조합
    init(event: NSEvent) {
        self.init(keyCode: UInt32(event.keyCode),
                  modifiers: KeyLabel.carbonModifiers(from: event.modifierFlags),
                  keyLabel: KeyLabel.label(for: event.keyCode)
                      ?? event.charactersIgnoringModifiers?.uppercased() ?? "?")
    }

    /// 메뉴 항목의 수정자 키
    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        return flags
    }

    /// 메뉴 항목의 keyEquivalent 글자
    var menuKeyEquivalent: String {
        if KeyLabel.isFunctionKey(UInt16(truncatingIfNeeded: keyCode)), let number = Int(keyLabel.dropFirst()),
           let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) {
            return String(Character(scalar))
        }
        return Self.specialKeyEquivalents[Int(keyCode)] ?? keyLabel.lowercased()
    }

    private static let specialKeyEquivalents: [Int: String] = {
        func functionKey(_ code: Int) -> String { UnicodeScalar(code).map { String(Character($0)) } ?? "" }
        return [
            kVK_Space: " ", kVK_Return: "\r", kVK_Tab: "\t", kVK_Delete: "\u{8}", kVK_Escape: "\u{1B}",
            kVK_ForwardDelete: functionKey(NSDeleteFunctionKey),
            kVK_LeftArrow: functionKey(NSLeftArrowFunctionKey), kVK_RightArrow: functionKey(NSRightArrowFunctionKey),
            kVK_UpArrow: functionKey(NSUpArrowFunctionKey), kVK_DownArrow: functionKey(NSDownArrowFunctionKey),
            kVK_Home: functionKey(NSHomeFunctionKey), kVK_End: functionKey(NSEndFunctionKey),
            kVK_PageUp: functionKey(NSPageUpFunctionKey), kVK_PageDown: functionKey(NSPageDownFunctionKey),
        ]
    }()
}

/// 가상 키 코드 → 화면 표시용 라벨. (한글 입력 상태에서도 영문 라벨을 얻기 위해 직접 매핑)
enum KeyLabel {
    static func label(for keyCode: UInt16) -> String? {
        table[Int(keyCode)]
    }

    static func isFunctionKey(_ keyCode: UInt16) -> Bool {
        functionKeys.contains(Int(keyCode))
    }

    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static let table: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[",
        kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";",
        kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Grave: "`",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11",
        kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16",
        kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    /// NSEvent 수정자 → Carbon 수정자
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }
}
