import Cocoa
import SwiftUI
import Carbon.HIToolbox

/// 클릭한 뒤 원하는 키 조합을 누르면 단축키로 기록하는 버튼.
final class HotKeyRecorderButton: NSButton {
    var hotKey: HotKey { didSet { updateTitle() } }
    var onChange: ((HotKey) -> Void)?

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
            isRecording = true
            window?.makeFirstResponder(self)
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
        let isShiftSpace = flags.contains(.shift) && Int(keyCode) == kVK_Space
        guard hasPrimaryModifier || isShiftSpace || KeyLabel.isFunctionKey(keyCode) else {
            NSSound.beep()   // ⌘, ⌃, ⌥ 중 하나 이상 필요
            return
        }

        let label = KeyLabel.label(for: keyCode)
            ?? event.charactersIgnoringModifiers?.uppercased()
            ?? "?"
        let newHotKey = HotKey(keyCode: UInt32(keyCode),
                               modifiers: KeyLabel.carbonModifiers(from: flags),
                               keyLabel: label)
        hotKey = newHotKey
        isRecording = false
        onChange?(newHotKey)
    }

    private func updateTitle() {
        title = isRecording ? "키 조합을 누르세요…" : hotKey.displayString
    }
}

/// SwiftUI 래퍼
struct HotKeyRecorderView: NSViewRepresentable {
    @Binding var hotKey: HotKey

    func makeNSView(context: Context) -> HotKeyRecorderButton {
        let button = HotKeyRecorderButton(hotKey: hotKey)
        button.onChange = { newValue in
            DispatchQueue.main.async { hotKey = newValue }
        }
        return button
    }

    func updateNSView(_ nsView: HotKeyRecorderButton, context: Context) {
        if nsView.hotKey != hotKey { nsView.hotKey = hotKey }
        nsView.isEnabled = context.environment.isEnabled
    }
}
