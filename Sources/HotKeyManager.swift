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
    /// 단축키를 새로 입력받는 중
    private(set) var isPaused = false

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
        isPaused = true
        apply()
    }

    func resume() {
        isPaused = false
        apply()
    }

    private func apply() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        var newErrors: [Slot: String] = [:]
        defer { errors = newErrors }
        guard !isPaused else { return }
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
