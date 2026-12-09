import Cocoa

/// 메뉴바 아이콘 아래에 뜨는 말풍선 모양의 작은 검색창: [검색할 탭 ▾] [검색어] [검색]
///
/// 앱을 활성화하지 않는 패널(nonactivatingPanel)이라, 열어도 AllDict 창이 앞으로 오거나
/// 다른 앱의 포커스를 빼앗지 않는다. 앱이 숨겨져 있거나 창이 닫혀 있어도 똑같이 뜬다.
final class SearchBubbleController: NSObject {
    /// 검색 실행 (대상 탭 ID, 검색어). 말풍선은 이미 닫힌 상태로 호출된다.
    var onSubmit: ((UUID, String) -> Void)?

    private let panel: BubblePanel
    private let bar = SearchBarView()
    private let background = NSVisualEffectView()
    private weak var anchorButton: NSStatusBarButton?
    private var monitors: [Any] = []
    private var workspaceObserver: NSObjectProtocol?

    private static let arrowHeight: CGFloat = 9
    private static let arrowWidth: CGFloat = 20
    private static let cornerRadius: CGFloat = 12
    private static let size = NSSize(width: 470, height: 54)

    var isShown: Bool { panel.isVisible }

    override init() {
        panel = BubblePanel(contentRect: NSRect(origin: .zero, size: Self.size),
                            styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: true)
        super.init()

        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.canHide = false                 // 앱이 숨겨진 상태에서도 보이도록
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.onCancel = { [weak self] in self?.close() }

        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.frame = NSRect(origin: .zero, size: Self.size)
        background.autoresizingMask = [.width, .height]
        panel.contentView = background

        bar.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            // 말풍선 꼬리(위쪽)를 뺀 몸통 가운데
            bar.centerYAnchor.constraint(equalTo: background.centerYAnchor, constant: Self.arrowHeight / 2),
        ])

        bar.onCancel = { [weak self] in self?.close() }
        bar.onSubmit = { [weak self] id, query in
            guard let self else { return }
            self.close()
            self.onSubmit?(id, query)
        }
    }

    // MARK: - 열기 / 닫기

    /// button 이 nil 이면(메뉴바 아이콘을 꺼 둔 경우) 마우스가 있는 화면 위쪽 가운데에 띄운다
    func toggle(from button: NSStatusBarButton?, sites: [Site], selectedID: UUID?, query: String) {
        if isShown { close() } else { show(from: button, sites: sites, selectedID: selectedID, query: query) }
    }

    func show(from button: NSStatusBarButton?, sites: [Site], selectedID: UUID?, query: String) {
        anchorButton = button

        // 드롭다운 기본값 = 현재 탭, 검색어는 마지막 검색어(전체 선택 → 바로 덮어쓰기 가능)
        bar.reload(sites: sites, selectedID: selectedID ?? sites.first?.id)
        bar.searchField.stringValue = query

        // 위치: 아이콘 바로 아래, 화면 밖으로 나가지 않게
        let iconFrame: NSRect
        let screen: NSScreen?
        if let button, let buttonWindow = button.window {
            iconFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            screen = buttonWindow.screen ?? NSScreen.main
        } else {
            // 아이콘이 없으면 마우스가 있는 화면의 메뉴바 아래 가운데
            let mouse = NSEvent.mouseLocation
            screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
            let visibleTop = screen?.visibleFrame ?? .zero
            iconFrame = NSRect(x: visibleTop.midX - 1, y: visibleTop.maxY, width: 2, height: 0)
        }
        let visible = screen?.visibleFrame ?? iconFrame
        var x = iconFrame.midX - Self.size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - Self.size.width - 8)
        let y = iconFrame.minY - Self.size.height - 2
        panel.setFrame(NSRect(x: x, y: y, width: Self.size.width, height: Self.size.height), display: false)

        // 말풍선 모양 (꼬리는 아이콘 가운데를 가리킴)
        let arrowX = min(max(iconFrame.midX - x, Self.cornerRadius + Self.arrowWidth / 2),
                         Self.size.width - Self.cornerRadius - Self.arrowWidth / 2)
        background.maskImage = Self.bubbleMask(size: Self.size, arrowX: arrowX)

        panel.orderFrontRegardless()
        panel.makeKey()
        panel.invalidateShadow()
        bar.focus()
        button?.highlight(true)
        installMonitors()

        // 앱이 막 앞으로 나오는 중이면 메인 창이 키 창을 다시 가져갈 수 있어서, 잠시 뒤 한 번 더 확인
        for delay in [0.05, 0.25] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.panel.isVisible, !self.panel.isKeyWindow else { return }
                self.panel.makeKey()
                self.bar.focus()
            }
        }
    }

    func close() {
        guard panel.isVisible else { return }
        removeMonitors()
        panel.orderOut(nil)
        anchorButton?.highlight(false)
    }

    // MARK: - 바깥을 누르면 닫기

    private func installMonitors() {
        removeMonitors()
        // 다른 앱(바탕화면 포함)을 클릭
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
                                                          handler: { [weak self] _ in self?.close() }) {
            monitors.append(global)
        }
        // 이 앱의 다른 창(메인 창, 설정 창)을 클릭. 아이콘 클릭은 toggle 이, 드롭다운 메뉴는 그대로 둔다
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard let self, let window = event.window else { return event }
            if window !== self.panel, window !== self.anchorButton?.window, window.level == .normal {
                self.close()
            }
            return event
        }) {
            monitors.append(local)
        }
        // 다른 앱으로 전환 (⌘⇥ 등)
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier { self?.close() }
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        workspaceObserver = nil
    }

    // MARK: - 모양

    /// 둥근 사각형 + 위쪽 가운데 꼬리
    private static func bubbleMask(size: NSSize, arrowX: CGFloat) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            let body = NSRect(x: 0, y: 0, width: rect.width, height: rect.height - arrowHeight)
            let path = NSBezierPath(roundedRect: body, xRadius: cornerRadius, yRadius: cornerRadius)
            let tail = NSBezierPath()
            tail.move(to: NSPoint(x: arrowX - arrowWidth / 2, y: body.maxY - 1))
            tail.curve(to: NSPoint(x: arrowX, y: rect.height),
                       controlPoint1: NSPoint(x: arrowX - arrowWidth / 4, y: body.maxY),
                       controlPoint2: NSPoint(x: arrowX - 3, y: rect.height))
            tail.curve(to: NSPoint(x: arrowX + arrowWidth / 2, y: body.maxY - 1),
                       controlPoint1: NSPoint(x: arrowX + 3, y: rect.height),
                       controlPoint2: NSPoint(x: arrowX + arrowWidth / 4, y: body.maxY))
            tail.close()
            path.append(tail)
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.capInsets = NSEdgeInsetsZero
        return image
    }

    // MARK: - 테스트용

    var searchBar: SearchBarView { bar }
    var window: NSWindow { panel }
}

/// 앱을 활성화하지 않고도 키 입력을 받는 패널. esc 로 닫힌다.
final class BubblePanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
