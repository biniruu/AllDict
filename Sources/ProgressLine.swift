import Cocoa

/// 툴바 바로 아래의 얇은 로딩 진행 막대.
final class ProgressLine: NSView {
    private let bar = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        bar.backgroundColor = NSColor.controlAccentColor.cgColor
        layer?.addSublayer(bar)
        alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var progress: Double = 0

    func set(progress: Double, visible: Bool) {
        self.progress = progress
        needsLayout = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = visible ? 0.1 : 0.4
            animator().alphaValue = visible ? 1 : 0
        }
    }

    override func layout() {
        super.layout()
        bar.frame = NSRect(x: 0, y: 0, width: bounds.width * progress, height: bounds.height)
    }

    override func updateLayer() {
        bar.backgroundColor = NSColor.controlAccentColor.cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
