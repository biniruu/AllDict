import Cocoa
import SwiftUI
import Carbon.HIToolbox

/// 클릭한 뒤 원하는 키 조합을 누르면 단축키로 기록하는 버튼.
final class HotKeyRecorderButton: NSButton {
    var hotKey: HotKey { didSet { updateTitle() } }
    /// 키 조합을 입력받으면 호출. 쓸 수 없는 조합이면 이유를 돌려주고, 그러면 원래 단축키가 유지된다
    var onRecord: ((HotKey) -> String?)?
    var allowsShiftSpace = true

    private var isRecording = false {
        didSet {
            guard oldValue != isRecording else { return }
            updateTitle()
            if isRecording { HotKeyManager.shared.pause() } else { HotKeyManager.shared.resume() }
        }
    }

    init(hotKey: HotKey) {
        self.hotKey = hotKey
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(toggleRecording)
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }

    override var isEnabled: Bool {
        didSet { if !isEnabled { isRecording = false } }
    }

    @objc private func toggleRecording() {
        if isRecording {
            isRecording = false
        } else {
            // 먼저 포커스를 옮겨야 입력 중이던 다른 버튼이 끝난 뒤에 이 버튼의 입력이 시작된다
            window?.makeFirstResponder(self)
            isRecording = true
        }
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { isRecording = false }
        super.viewWillMove(toWindow: newWindow)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isRecording {
            record(event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if isRecording { record(event) } else { super.keyDown(with: event) }
    }

    private func record(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode

        if Int(keyCode) == kVK_Escape && flags.intersection([.command, .control, .option, .shift]).isEmpty {
            isRecording = false
            return
        }

        let hasPrimaryModifier = flags.contains(.command) || flags.contains(.control) || flags.contains(.option)
        // ⇧Space 는 허용 (⇧+글자는 대문자 입력을 막으므로 허용하지 않음)
        let isShiftSpace = allowsShiftSpace && flags.contains(.shift) && Int(keyCode) == kVK_Space
        guard hasPrimaryModifier || isShiftSpace || KeyLabel.isFunctionKey(keyCode) else {
            NSSound.beep()   // ⌘, ⌃, ⌥ 중 하나 이상 필요
            return
        }

        isRecording = false
        if let message = onRecord?(HotKey(event: event)) {
            ShortcutAlert.show(message, in: window)
        }
    }

    private func updateTitle() {
        title = isRecording ? "키 조합을 누르세요…" : hotKey.displayString
        setAccessibilityValue(title)
    }
}

/// 단축키를 지정할 수 없을 때의 안내 창
enum ShortcutAlert {
    static func show(_ message: String, in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "단축키를 지정할 수 없습니다"
        alert.informativeText = message
        alert.addButton(withTitle: "확인")
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    /// 기본 단축키로 되돌리고, 되돌릴 수 없으면 이유를 알린다
    static func reset(_ id: ShortcutID) {
        if let message = AppSettings.shared.resetHotKey(id) { show(message, in: NSApp.keyWindow) }
    }
}

/// SwiftUI 래퍼: 설정의 단축키 하나를 보여주고 바꾼다
struct HotKeyRecorderView: NSViewRepresentable {
    let id: ShortcutID
    /// 현재 단축키 (바뀌면 버튼을 다시 그린다)
    let hotKey: HotKey

    func makeNSView(context: Context) -> HotKeyRecorderButton {
        let button = HotKeyRecorderButton(hotKey: hotKey)
        button.allowsShiftSpace = id.allowsShiftSpace
        button.onRecord = { [id] in AppSettings.shared.changeHotKey($0, for: id) }
        button.setAccessibilityLabel("\(id.title) 단축키")
        return button
    }

    func updateNSView(_ nsView: HotKeyRecorderButton, context: Context) {
        if nsView.hotKey != hotKey { nsView.hotKey = hotKey }
        nsView.isEnabled = context.environment.isEnabled
    }
}
