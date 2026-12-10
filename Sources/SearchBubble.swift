import Cocoa

/// 스팟라이트처럼 화면 위쪽 가운데에 떠오르는 검색창: [검색할 탭 ▾] [검색어 ……] [🔍]
///
/// 앱을 활성화하지 않는 패널(nonactivatingPanel)이라, 열어도 AllDict 창이 앞으로 오거나
/// 다른 앱의 포커스를 빼앗지 않는다. 앱이 숨겨져 있거나 창이 닫혀 있어도 똑같이 뜬다.
/// 검색하면 닫히고 onSubmit 이 불린다(앱 창을 띄우는 것은 AppDelegate 가 한다). esc 로 닫힌다.
final class SearchBubbleController: NSObject {
    /// 검색 실행 (대상 탭 ID, 검색어). 검색창은 이미 닫힌 상태로 호출된다.
    var onSubmit: ((UUID, String) -> Void)?

    private let panel: BubblePanel
    private let bar = QuickSearchView()
    private let background = NSVisualEffectView()
    private var monitors: [Any] = []
    private var workspaceObserver: NSObjectProtocol?

    /// 스팟라이트 검색 막대와 비슷한 크기
    static let size = NSSize(width: 680, height: 58)
    private static let cornerRadius: CGFloat = 16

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
        background.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        panel.contentView = background

        bar.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -10),
            bar.centerYAnchor.constraint(equalTo: background.centerYAnchor),
        ])

        bar.onCancel = { [weak self] in self?.close() }
        bar.onSubmit = { [weak self] id, query in
            guard let self else { return }
            self.close()
            self.onSubmit?(id, query)
        }
    }

    // MARK: - 열기 / 닫기

    func toggle(sites: [Site], selectedID: UUID?, query: String) {
        if isShown { close() } else { show(sites: sites, selectedID: selectedID, query: query) }
    }

    func show(sites: [Site], selectedID: UUID?, query: String) {
        // 드롭다운 기본값 = 현재 탭, 검색어는 마지막 검색어(전체 선택 → 바로 덮어쓰기 가능)
        bar.reload(sites: sites, selectedID: selectedID ?? sites.first?.id)
        bar.field.stringValue = query

        panel.setFrame(Self.frame(on: Self.activeScreen()), display: false)
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.invalidateShadow()
        bar.focus()
        installMonitors()

        // 다른 앱이 막 앞으로 나오는 중이거나 메인 창이 키 창을 다시 가져가면 키 입력이 검색창으로 오지 않는다.
        // 약 1초 동안 몇 번 더 확인해서 검색창이 키 입력을 받게 한다 (앱 창은 앞으로 가져오지 않음)
        for delay in [0.05, 0.15, 0.3, 0.5, 0.8, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.panel.isVisible, !self.panel.isKeyWindow else { return }
                self.panel.orderFrontRegardless()
                self.panel.makeKey()
                self.bar.focus()
            }
        }
    }

    func close() {
        bar.history.hide()
        guard panel.isVisible else { return }
        removeMonitors()
        panel.orderOut(nil)
    }

    // MARK: - 위치 (스팟라이트 자리)

    /// 마우스가 있는 화면
    static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    /// 화면 가운데, 위에서 약 1/4 지점 (스팟라이트가 뜨는 높이)
    static func frame(on screen: NSScreen?) -> NSRect {
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = min(size.width, visible.width - 40)
        let x = visible.midX - width / 2
        let top = visible.maxY - visible.height * 0.22
        return NSRect(x: x, y: top - size.height, width: width, height: size.height)
    }

    // MARK: - 바깥을 누르면 닫기

    private func installMonitors() {
        removeMonitors()
        // 다른 앱(바탕화면 포함)을 클릭
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
                                                          handler: { [weak self] _ in self?.close() }) {
            monitors.append(global)
        }
        // ⌘1~⌘9: 앱 탭 전환 대신 검색창의 드롭다운(검색할 탭)만 바꾼다
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, self.panel.isKeyWindow,
                  let number = Self.commandDigit(event) else { return event }
            if !self.bar.selectTab(number: number) { NSSound.beep() }
            return nil   // 앱 메뉴(⌘숫자 = 탭 전환)로 넘기지 않음
        }) {
            monitors.append(keys)
        }
        // 이 앱의 다른 창(메인 창, 설정 창)을 클릭. 드롭다운 메뉴는 그대로 둔다
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard let self, let window = event.window else { return event }
            if window !== self.panel, window.level == .normal {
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

    /// ⌘ 만 누른 채 숫자 1~9 를 눌렀으면 그 숫자 (키보드 입력 언어와 관계없이 키 위치로 판단)
    static func commandDigit(_ event: NSEvent) -> Int? {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags == .command else { return nil }
        let digitKeys: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,     // 숫자 줄
                                        83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]     // 숫자 키패드
        return digitKeys[event.keyCode]
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        workspaceObserver = nil
    }

    // MARK: - 모양

    /// 모서리가 둥근 사각형 (크기에 맞게 늘어나는 마스크)
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: - 테스트용

    var searchBar: QuickSearchView { bar }
    var window: NSWindow { panel }
}

/// 검색창 내용: [검색할 탭 ▾] | [검색어 ……] [🔍]
final class QuickSearchView: NSView, NSTextFieldDelegate {
    var onSubmit: ((UUID, String) -> Void)?
    var onCancel: (() -> Void)?

    let tabPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let field = HistoryTextField()
    /// 목록은 빠른 검색창 전체의 아래에, 같은 너비로
    private(set) lazy var history: SearchHistoryDropdown = {
        let dropdown = SearchHistoryDropdown(field: field, anchor: window?.contentView ?? self)
        dropdown.onPick = { [weak self] query in
            self?.field.stringValue = query
            self?.submit()
        }
        return dropdown
    }()
    private let searchButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        tabPopup.controlSize = .large
        tabPopup.font = .systemFont(ofSize: 15)
        tabPopup.bezelStyle = .rounded
        tabPopup.toolTip = "검색할 탭"
        tabPopup.setAccessibilityLabel("검색할 탭")
        tabPopup.setContentHuggingPriority(.required, for: .horizontal)
        tabPopup.setContentCompressionResistancePriority(.required, for: .horizontal)

        // 스팟라이트처럼 테두리 없는 큰 입력칸
        field.placeholderString = "검색어 입력"
        field.font = .systemFont(ofSize: 22)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.target = self
        field.action = #selector(fieldAction(_:))
        field.delegate = self
        field.setAccessibilityLabel("검색어")
        field.onFocus = { [weak self] in self?.history.show() }
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 검색 버튼: 돋보기 아이콘
        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        searchButton.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "검색")?
            .withSymbolConfiguration(config)
        searchButton.imagePosition = .imageOnly
        searchButton.isBordered = false
        searchButton.bezelStyle = .regularSquare
        searchButton.contentTintColor = .secondaryLabelColor
        searchButton.toolTip = "검색"
        searchButton.setAccessibilityLabel("검색")
        searchButton.target = self
        searchButton.action = #selector(submit)
        searchButton.setContentHuggingPriority(.required, for: .horizontal)

        let divider = NSBox()
        divider.boxType = .separator

        let stack = NSStackView(views: [tabPopup, divider, field, searchButton])
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.alignment = .centerY
        stack.setCustomSpacing(12, after: divider)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 26),
            searchButton.widthAnchor.constraint(equalToConstant: 34),
            searchButton.heightAnchor.constraint(equalToConstant: 34),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var query: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    var selectedSiteID: UUID? { tabPopup.selectedItem?.representedObject as? UUID }

    func reload(sites: [Site], selectedID: UUID?) {
        tabPopup.removeAllItems()
        for site in sites {
            let item = NSMenuItem(title: site.name, action: nil, keyEquivalent: "")
            item.representedObject = site.id
            // 드롭다운 목록에 ⌘숫자 표시 (실제 처리는 SearchBubbleController 의 키 모니터)
            let number = tabPopup.numberOfItems + 1
            if number <= 9 {
                item.keyEquivalent = "\(number)"
                item.keyEquivalentModifierMask = .command
            }
            if let icon = FaviconStore.shared.image(for: site)?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
            tabPopup.menu?.addItem(item)
        }
        select(siteID: selectedID)
    }

    func select(siteID: UUID?) {
        guard let siteID,
              let index = tabPopup.itemArray.firstIndex(where: { ($0.representedObject as? UUID) == siteID }) else { return }
        tabPopup.selectItem(at: index)
    }

    /// ⌘숫자: 드롭다운에서 N번째 탭 선택 (앱의 ⌘1~⌘9 와 같은 순서). 없는 번호면 false
    @discardableResult
    func selectTab(number: Int) -> Bool {
        let index = number - 1
        guard (0..<min(9, tabPopup.numberOfItems)).contains(index) else { return false }
        tabPopup.selectItem(at: index)
        return true
    }

    func focus() {
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    /// esc → 닫기, ↑↓·엔터 → 검색 기록 목록
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel?()
            return true
        }
        return history.handle(selector)
    }

    func controlTextDidChange(_ notification: Notification) {
        history.textDidChange()
    }

    @objc private func fieldAction(_ sender: NSTextField) {
        // 입력칸에서 포커스가 빠질 때도 action 이 올 수 있으므로 엔터일 때만
        guard let event = NSApp.currentEvent, event.type == .keyDown,
              event.keyCode == 36 || event.keyCode == 76 else { return }
        submit()
    }

    @objc func submit() {
        guard !query.isEmpty, let id = selectedSiteID else {
            NSSound.beep()
            return
        }
        history.reset()
        onSubmit?(id, query)
    }
}

/// 앱을 활성화하지 않고도 키 입력을 받는 패널. esc 로 닫힌다.
final class BubblePanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
