import Cocoa

/// 포커스를 받으면 알려 주는 검색 필드 (툴바 검색창)
final class HistorySearchField: NSSearchField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        // 필드 편집기가 자리잡은 뒤에 알린다
        if accepted { DispatchQueue.main.async { [weak self] in self?.onFocus?() } }
        return accepted
    }
}

/// 포커스를 받으면 알려 주는 입력칸 (빠른 검색창)
final class HistoryTextField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { DispatchQueue.main.async { [weak self] in self?.onFocus?() } }
        return accepted
    }
}

/// 검색창 아래에 뜨는 이전 검색어 목록. 10개까지 보이고 나머지는 스크롤한다.
///
/// 검색창에 커서가 깜박이게 되면(클릭·⌘L·단축키로 열기) 뜨고, 다른 곳을 누를 때까지 남는다.
/// 검색하거나 닫은 뒤에는 검색창을 다시 누르거나, 글자를 입력하거나, ↓ 를 누르면 다시 뜬다.
/// 글자를 입력하는 동안에는 그 글자가 들어간 검색어만 보여준다. 줄의 ✕ 로 하나씩 지운다.
///
/// 키 창이 되지 않는 자식 창이라, 목록이 떠 있어도 입력은 계속 검색창으로 간다.
/// 클릭: 그 검색어로 검색 · ↑↓: 고르기 · 엔터: 고른 검색어로 검색
final class SearchHistoryDropdown: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    /// 목록에서 검색어를 골랐을 때
    var onPick: ((String) -> Void)?

    static let visibleRows = 10
    private static let rowHeight: CGFloat = 26
    private static let padding: CGFloat = 5

    private weak var field: NSTextField?
    /// 목록의 위치와 너비의 기준
    private weak var anchor: NSView?
    private let panel = DropdownPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: true)
    private let tableView = DropdownTableView()
    private let scrollView = NSScrollView()
    private(set) var items: [String] = []
    /// 사용자가 마지막으로 입력한 글자. 검색창의 내용과 같을 때만 목록을 거른다
    private var typedText: String?
    /// 목록이 뜬 채 창을 벗어났으면 돌아올 때 다시 띄운다
    private var reopenOnKey = false
    private var keyObserver: NSObjectProtocol?

    private var clickMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var responderObservation: NSKeyValueObservation?

    var isShown: Bool { panel.isVisible }
    var window: NSWindow { panel }
    var table: NSTableView { tableView }

    init(field: NSTextField, anchor: NSView) {
        self.field = field
        self.anchor = anchor
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.canHide = false      // 빠른 검색창은 앱이 숨겨진 상태에서도 뜬다
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]

        let background = NSVisualEffectView()
        background.material = .menu
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 8
        background.layer?.masksToBounds = true
        panel.contentView = background

        let column = NSTableColumn(identifier: .init("query"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = Self.rowHeight
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.refusesFirstResponder = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.setAccessibilityLabel("최근 검색어")

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: background.topAnchor, constant: Self.padding),
            scrollView.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -Self.padding),
        ])

        // 검색창을 다시 누르면 열고, 목록과 검색창 밖을 누르면 닫는다
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.handleClick(event)
            return event
        }
        // 다른 앱·창에 갔다 오면 커서가 다시 깜박이므로 목록도 다시 띄운다
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                             object: nil, queue: .main) { [weak self] note in
            guard let self, self.reopenOnKey, note.object as? NSWindow === self.field?.window else { return }
            self.show()
        }
    }

    deinit {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: - 열기 / 닫기

    private var isFieldFocused: Bool {
        guard let field, let editor = field.currentEditor() else { return false }
        return field.window?.firstResponder === editor
    }

    /// 검색창이 입력 중이면 연다
    func show() {
        guard isFieldFocused else { return }
        present()
    }

    /// 보여줄 검색어를 채우고 검색창 아래에 놓는다. 보여줄 것이 없으면 닫는다
    private func present() {
        guard let field, let anchor, let parent = field.window, parent.isVisible else { return }
        let all = SearchHistory.shared.queries(retention: AppSettings.shared.historyRetention)
        let filter = typedText == field.stringValue ? field.stringValue : ""
        items = all.filter { SearchHistory.matches($0, filter: filter) }
        // 닫을 때도 표에 바로 알린다. 표가 이전 줄 수를 기억한 채 배치되면 없는 줄을 요청해 앱이 죽는다
        tableView.reloadData()
        guard !items.isEmpty else { hide(); return }

        let anchorFrame = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let top = anchorFrame.minY - 4
        let bottomLimit = (parent.screen ?? NSScreen.main)?.visibleFrame.minY ?? 0
        let fitting = Int((top - bottomLimit - Self.padding * 2) / Self.rowHeight)
        let rows = max(1, min(items.count, Self.visibleRows, fitting))
        let height = CGFloat(rows) * Self.rowHeight + Self.padding * 2
        let width = max(anchorFrame.width, 240)
        panel.setFrame(NSRect(x: anchorFrame.minX, y: top - height, width: width, height: height), display: false)

        tableView.deselectAll(nil)
        tableView.scrollRowToVisible(0)

        if panel.parent !== parent {
            panel.parent?.removeChildWindow(panel)
            panel.level = parent.level
            parent.addChildWindow(panel, ordered: .above)
            observe(parent)
        }
        panel.orderFront(nil)
        panel.invalidateShadow()
    }

    func hide() {
        reopenOnKey = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        responderObservation = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// 검색한 뒤: 다음에 열 때는 전체 목록
    func reset() {
        typedText = nil
        hide()
    }

    private func remove(_ query: String) {
        SearchHistory.shared.remove(query)
        present()
    }

    private func observe(_ parent: NSWindow) {
        observers.forEach(NotificationCenter.default.removeObserver)
        let names: [Notification.Name] = [NSWindow.didResignKeyNotification, NSWindow.didResizeNotification,
                                          NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: parent, queue: .main) { [weak self] _ in
                guard let self else { return }
                let wasShown = self.isShown
                self.hide()
                self.reopenOnKey = wasShown && name == NSWindow.didResignKeyNotification
            }
        }
        // 검색창에 있던 포커스가 다른 곳(웹페이지 등)으로 가면 닫는다
        var hadFocus = isFieldFocused
        responderObservation = parent.observe(\.firstResponder) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.isShown else { return }
                if self.isFieldFocused { hadFocus = true } else if hadFocus { self.hide() }
            }
        }
    }

    private func handleClick(_ event: NSEvent) {
        guard event.window !== panel, let field else { return }
        if event.window === field.window, field.bounds.contains(field.convert(event.locationInWindow, from: nil)) {
            if event.type == .leftMouseDown { DispatchQueue.main.async { [weak self] in self?.show() } }
        } else {
            hide()
        }
    }

    // MARK: - 키보드

    /// 검색창의 doCommandBy 에서 부른다. 목록이 처리했으면 true
    func handle(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            if isShown { highlight(tableView.selectedRow + 1) } else { show() }
            return isShown
        case #selector(NSResponder.moveUp(_:)):
            guard isShown else { return false }
            highlight(tableView.selectedRow - 1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            let row = tableView.selectedRow
            guard isShown, items.indices.contains(row) else {
                hide()      // 입력한 검색어로 검색
                return false
            }
            pick(row)
            return true
        default:
            return false
        }
    }

    /// 글자를 입력하면 목록을 거른다. 고른 것은 해제 (엔터는 입력한 검색어로)
    func textDidChange() {
        typedText = field?.stringValue
        show()
    }

    /// -1 이면 아무것도 고르지 않은 상태(입력한 검색어)
    private func highlight(_ row: Int) {
        guard row >= 0 else { tableView.deselectAll(nil); return }
        let target = min(row, items.count - 1)
        tableView.selectRowIndexes([target], byExtendingSelection: false)
        tableView.scrollRowToVisible(target)
    }

    @objc private func rowClicked() {
        pick(tableView.clickedRow)
    }

    private func pick(_ row: Int) {
        guard items.indices.contains(row) else { return }
        let query = items[row]
        hide()
        onPick?(query)
    }

    // MARK: - Data source / delegate

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        DropdownRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("HistoryCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView)
            ?? Self.makeCell(identifier: identifier)
        let query = items[row]
        cell.textField?.stringValue = query
        cell.toolTip = query
        (cell as? HistoryCellView)?.onDelete = { [weak self] in self?.remove(query) }
        return cell
    }

    private static func makeCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = HistoryCellView()
        cell.identifier = identifier

        let icon = NSImageView(image: NSImage(systemSymbolName: "clock.arrow.circlepath",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.imageView = icon
        cell.textField = label

        let delete = cell.deleteButton
        delete.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "이 검색어 삭제")
        delete.isBordered = false
        delete.imagePosition = .imageOnly
        delete.toolTip = "기록에서 삭제"
        delete.isHidden = true
        delete.target = cell
        delete.action = #selector(HistoryCellView.deleteClicked)

        for view in [icon, label, delete] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: delete.leadingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            delete.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            delete.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            delete.widthAnchor.constraint(equalToConstant: 18),
            delete.heightAnchor.constraint(equalToConstant: 18),
        ])
        return cell
    }
}

/// 입력을 가져가지 않는 창
private final class DropdownPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 키 창이 아니어도 첫 클릭을 바로 받는 표
private final class DropdownTableView: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 검색어 한 줄. 마우스를 올리거나 고르면 삭제 버튼이 보인다
final class HistoryCellView: NSTableCellView {
    let deleteButton: NSButton = FirstMouseButton()
    var onDelete: (() -> Void)?

    @objc func deleteClicked() { onDelete?() }
}

private final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 마우스를 올리거나 키보드로 고른 줄을 강조
private final class DropdownRowView: NSTableRowView {
    private var isHovered = false { didSet { updateDeleteButton(); needsDisplay = true } }

    override var isSelected: Bool {
        didSet { updateDeleteButton() }
    }

    private func updateDeleteButton() {
        subviews.compactMap { $0 as? HistoryCellView }.forEach { $0.deleteButton.isHidden = !(isHovered || isSelected) }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        updateDeleteButton()
    }

    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isHovered, !isSelected else { return }
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 5, yRadius: 5).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 5, yRadius: 5).fill()
    }
}
