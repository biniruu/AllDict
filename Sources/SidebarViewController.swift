import Cocoa

/// 세로 탭 브라우저처럼 창 왼쪽에 사이트(탭) 목록을 보여주는 사이드바.
/// - 행: 파비콘 + 이름 + (로딩 중 스피너 / ⌘숫자 단축키)
/// - 드래그로 순서 변경, 오른쪽 클릭 메뉴(새로 고침·처음 페이지·편집·삭제)
/// - 하단: 웹사이트 추가(+) · 설정 버튼
final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var onSelect: ((UUID) -> Void)?
    var onAddSite: (() -> Void)?
    var onEditSite: ((UUID) -> Void)?
    var onReloadSite: ((UUID) -> Void)?
    var onHomeSite: ((UUID) -> Void)?
    var onOpenSettings: (() -> Void)?

    private let settings = AppSettings.shared
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private var sites: [Site] = []
    private var selectedID: UUID?
    private var loadingIDs = Set<UUID>()
    private var isUpdatingSelection = false
    private lazy var addButton = Self.footerButton(symbol: "plus", title: "웹사이트 추가", target: self,
                                                   action: #selector(addSiteClicked))

    private static let rowType = NSPasteboard.PasteboardType("local.alldict.sidebar-row")

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        // 탭 목록
        let column = NSTableColumn(identifier: .init("site"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .sourceList
        tableView.rowSizeStyle = .custom
        tableView.rowHeight = 32
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.backgroundColor = .clear
        tableView.allowsEmptySelection = false
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.registerForDraggedTypes([Self.rowType])
        tableView.draggingDestinationFeedbackStyle = .gap
        tableView.setAccessibilityLabel("탭 목록")

        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // 하단 막대: + 웹사이트 추가 / 설정
        addButton.imagePosition = .imageLeading
        addButton.title = "웹사이트 추가"
        updateAddButton()
        let settingsButton = Self.footerButton(symbol: "gearshape", title: "설정", target: self,
                                               action: #selector(settingsClicked))
        settingsButton.imagePosition = .imageOnly

        let footer = NSStackView(views: [addButton, NSView(), settingsButton])
        footer.orientation = .horizontal
        footer.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 8, right: 10)
        footer.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(scrollView)
        root.addSubview(divider)
        root.addSubview(footer)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: divider.topAnchor),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
        ])
        view = root
    }

    private static func footerButton(symbol: String, title: String, target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title)!,
                              target: target, action: action)
        button.isBordered = false
        button.bezelStyle = .recessed
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = title
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        return button
    }

    // MARK: - Public API

    func reload(sites: [Site], selectedID: UUID?) {
        self.sites = sites
        self.selectedID = selectedID
        tableView.reloadData()
        applySelection()
        updateAddButton()
    }

    /// 한도를 채우면 추가 버튼을 끄고, 도움말로 이유를 알린다
    private func updateAddButton() {
        addButton.isEnabled = sites.count < AppSettings.maxSites
        addButton.toolTip = AppSettings.siteLimitMessage
    }

    func setSelected(_ id: UUID) {
        selectedID = id
        applySelection()
    }

    func setLoading(_ loading: Bool, for id: UUID) {
        let changed = loading ? loadingIDs.insert(id).inserted : (loadingIDs.remove(id) != nil)
        guard changed else { return }
        reloadRow(for: id)
    }

    func refreshFavicon(for id: UUID) {
        reloadRow(for: id)
    }

    private func reloadRow(for id: UUID) {
        guard let row = sites.firstIndex(where: { $0.id == id }) else { return }
        tableView.reloadData(forRowIndexes: [row], columnIndexes: [0])
    }

    private func applySelection() {
        guard let id = selectedID, let row = sites.firstIndex(where: { $0.id == id }) else { return }
        isUpdatingSelection = true
        tableView.selectRowIndexes([row], byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        isUpdatingSelection = false
    }

    // MARK: - Data source / delegate

    func numberOfRows(in tableView: NSTableView) -> Int { sites.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: SidebarTabCell.identifier, owner: nil) as? SidebarTabCell)
            ?? SidebarTabCell()
        let site = sites[row]
        cell.configure(site: site,
                       icon: FaviconStore.shared.image(for: site),
                       shortcutIndex: row < 9 ? row + 1 : nil,
                       loading: loadingIDs.contains(site.id))
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingSelection, sites.indices.contains(tableView.selectedRow) else { return }
        let id = sites[tableView.selectedRow].id
        guard id != selectedID else { return }
        selectedID = id
        onSelect?(id)
    }

    // 드래그로 순서 변경
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView === tableView else { return [] }
        tableView.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let str = info.draggingPasteboard.pasteboardItems?.first?.string(forType: Self.rowType),
              let from = Int(str), settings.sites.indices.contains(from) else { return false }
        settings.sites.move(fromOffsets: IndexSet(integer: from), toOffset: row)
        return true
    }

    // 오른쪽 클릭 메뉴
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard sites.indices.contains(row) else { return }
        let id = sites[row].id
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.addItem(item)
        }
        add("새로 고침", #selector(menuReload(_:)))
        add("처음 페이지로", #selector(menuHome(_:)))
        menu.addItem(.separator())
        add("편집…", #selector(menuEdit(_:)))
        add("주소 복사", #selector(menuCopyURL(_:)))
        menu.addItem(.separator())
        let remove = NSMenuItem(title: "삭제", action: sites.count > 1 ? #selector(menuRemove(_:)) : nil,
                                keyEquivalent: "")
        remove.target = self
        remove.representedObject = id
        menu.addItem(remove)
    }

    @objc private func menuReload(_ sender: NSMenuItem) { (sender.representedObject as? UUID).map { onReloadSite?($0) } }
    @objc private func menuHome(_ sender: NSMenuItem) { (sender.representedObject as? UUID).map { onHomeSite?($0) } }
    @objc private func menuEdit(_ sender: NSMenuItem) { (sender.representedObject as? UUID).map { onEditSite?($0) } }

    @objc private func menuCopyURL(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let site = sites.first(where: { $0.id == id }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(site.url, forType: .string)
    }

    @objc private func menuRemove(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let site = sites.first(where: { $0.id == id }), settings.canRemoveSite else { return }
        let alert = NSAlert()
        alert.messageText = "‘\(site.name)’ 탭을 삭제할까요?"
        alert.informativeText = "설정 › 웹사이트에서 다시 추가할 수 있습니다."
        alert.addButton(withTitle: "삭제")
        alert.addButton(withTitle: "취소")
        alert.buttons.first?.hasDestructiveAction = true
        let apply = { (response: NSApplication.ModalResponse) in
            if response == .alertFirstButtonReturn { self.settings.removeSite(id) }
        }
        if let window = view.window { alert.beginSheetModal(for: window, completionHandler: apply) }
        else { apply(alert.runModal()) }
    }

    @objc private func addSiteClicked() { onAddSite?() }
    @objc private func settingsClicked() { onOpenSettings?() }
}

/// 사이드바의 탭 한 줄
final class SidebarTabCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("SidebarTabCell")

    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private let shortcutField = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 3
        iconView.layer?.masksToBounds = true

        titleField.font = .systemFont(ofSize: 13)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        shortcutField.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        shortcutField.textColor = .tertiaryLabelColor
        shortcutField.setContentCompressionResistancePriority(.required, for: .horizontal)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        imageView = iconView
        textField = titleField

        for v in [iconView, titleField, shortcutField, spinner] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
            titleField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor),
            shortcutField.leadingAnchor.constraint(greaterThanOrEqualTo: titleField.trailingAnchor, constant: 6),
            shortcutField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            shortcutField.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: shortcutField.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 14),
            spinner.heightAnchor.constraint(equalToConstant: 14),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(site: Site, icon: NSImage?, shortcutIndex: Int?, loading: Bool) {
        titleField.stringValue = site.name
        toolTip = "\(site.name)\n\(site.url)"
        if let icon {
            iconView.image = icon
            iconView.contentTintColor = nil
        } else {
            iconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            iconView.contentTintColor = .secondaryLabelColor
        }
        shortcutField.stringValue = shortcutIndex.map { "⌘\($0)" } ?? ""
        shortcutField.isHidden = loading
        if loading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        setAccessibilityLabel(site.name)
    }
}
