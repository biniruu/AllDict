import Cocoa
import Carbon.HIToolbox

/// Carbon `RegisterEventHotKey` 로 전역 단축키를 등록한다.
/// 손쉬운 사용(Accessibility) 권한이 필요 없다. 용도(Slot)별로 하나씩 등록할 수 있다.
final class HotKeyManager: ObservableObject {
    static let shared = HotKeyManager()

    enum Slot: UInt32, CaseIterable {
        /// 앱 창 열기/숨기기
        case window = 1
        /// 빠른 검색창(스팟라이트식) 열기/닫기
        case bubble = 2

        var title: String {
            switch self {
            case .window: return "창 열기/숨기기"
            case .bubble: return "빠른 검색창"
            }
        }
    }

    /// 단축키 등록 실패 시 사용자에게 보여줄 메시지 (용도별)
    @Published private(set) var errors: [Slot: String] = [:]

    /// 창 열기/숨기기 단축키 오류 (기존 호환)
    var lastError: String? { errors[.window] }

    /// 창 열기/숨기기 단축키를 눌렀을 때 (기존 호환)
    var onTrigger: (() -> Void)? {
        get { handlers[.window] }
        set { handlers[.window] = newValue }
    }

    private var handlers: [Slot: () -> Void] = [:]
    private var refs: [Slot: EventHotKeyRef] = [:]
    private var desired: [Slot: HotKey] = [:]
    private var handlerRef: EventHandlerRef?
    private var paused = false

    private init() {}

    func setHandler(_ slot: Slot, _ handler: @escaping () -> Void) {
        handlers[slot] = handler
    }

    /// 설정이 바뀔 때 호출한다.
    func update(_ slot: Slot = .window, enabled: Bool, hotKey: HotKey) {
        desired[slot] = enabled ? hotKey : nil
        apply()
    }

    /// 단축키를 새로 입력받는 동안 기존 단축키를 잠시 해제한다.
    func pause() {
        paused = true
        apply()
    }

    func resume() {
        paused = false
        apply()
    }

    private func apply() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        var newErrors: [Slot: String] = [:]
        defer { errors = newErrors }
        guard !paused else { return }
        installHandlerIfNeeded()

        for slot in Slot.allCases {
            guard let hk = desired[slot] else { continue }
            // 같은 키를 두 용도에 쓰면 뒤의 것은 등록하지 않는다
            if let other = Slot.allCases.first(where: { $0.rawValue < slot.rawValue && desired[$0] == hk }) {
                newErrors[slot] = "‘\(hk.displayString)’ 는 \(other.title) 단축키와 같습니다. 다른 키 조합을 지정하세요."
                continue
            }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x4E44_4354) /* 'NDCT' */, id: slot.rawValue)
            let status = RegisterEventHotKey(hk.keyCode, hk.modifiers, hotKeyID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs[slot] = ref
            } else {
                newErrors[slot] = "‘\(hk.displayString)’ 단축키를 등록할 수 없습니다. 다른 앱이나 시스템이 이미 사용 중일 수 있습니다."
            }
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr, let slot = Slot(rawValue: hotKeyID.id) else { return noErr }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { manager.handlers[slot]?() }
            return noErr
        }, 1, &spec, userData, &handlerRef)
    }

    /// 테스트용: 단축키를 누른 것처럼 실행
    func simulatePress(_ slot: Slot) { handlers[slot]?() }

    /// 테스트용: 실제로 등록된 용도
    var registeredSlots: Set<Slot> { Set(refs.keys) }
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
