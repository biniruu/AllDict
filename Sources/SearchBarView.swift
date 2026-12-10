import Cocoa

/// 툴바 가운데의 검색 막대: [검색할 탭 ▾] [검색어 입력] [검색]
final class SearchBarView: NSView, NSSearchFieldDelegate {
    /// 검색 실행 (대상 탭 ID, 검색어)
    var onSubmit: ((UUID, String) -> Void)?
    /// esc: 지정하면 검색어를 지우는 대신 이걸 실행 (빠른 검색창 닫기 등)
    var onCancel: (() -> Void)?

    let tabPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let searchField = HistorySearchField()
    private(set) lazy var history = SearchHistoryDropdown(field: searchField, anchor: searchField)
    private let searchButton = NSButton(title: "검색", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        tabPopup.controlSize = .regular
        tabPopup.bezelStyle = .rounded
        tabPopup.toolTip = "검색할 탭"
        tabPopup.setContentHuggingPriority(.required, for: .horizontal)
        tabPopup.setContentCompressionResistancePriority(.required, for: .horizontal)
        tabPopup.setAccessibilityLabel("검색할 탭")

        searchField.placeholderString = "검색어 입력"
        searchField.sendsWholeSearchString = true      // 엔터를 눌렀을 때만 검색
        searchField.sendsSearchStringImmediately = false
        searchField.target = self
        searchField.action = #selector(searchFieldAction(_:))
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setAccessibilityLabel("검색어")
        searchField.onFocus = { [weak self] in self?.history.show() }
        history.onPick = { [weak self] query in
            self?.searchField.stringValue = query
            self?.submit()
        }

        searchButton.bezelStyle = .rounded
        searchButton.target = self
        searchButton.action = #selector(submit)
        searchButton.setContentHuggingPriority(.required, for: .horizontal)

        let stack = NSStackView(views: [tabPopup, searchField, searchButton])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let preferred = widthAnchor.constraint(equalToConstant: 560)
        preferred.priority = .defaultLow
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 300),
            widthAnchor.constraint(lessThanOrEqualToConstant: 680),
            preferred,
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var query: String {
        searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var selectedSiteID: UUID? { tabPopup.selectedSiteID }

    /// 탭 목록 갱신 (파비콘 포함)
    func reload(sites: [Site], selectedID: UUID?) {
        tabPopup.setSites(sites, selectedID: selectedID)
    }

    /// 드롭다운 선택을 바꾼다 (검색은 하지 않음)
    func select(siteID: UUID?) {
        tabPopup.selectSite(siteID)
    }

    func focus() {
        window?.makeFirstResponder(searchField)
        searchField.currentEditor()?.selectAll(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            if let onCancel {
                onCancel()
                return true
            }
            // 목록이 떠 있으면 esc 는 목록만 닫는다
            if history.isShown {
                history.hide()
                return true
            }
            return false
        }
        return history.handle(selector)
    }

    func controlTextDidChange(_ notification: Notification) {
        history.textDidChange()
    }

    @objc private func searchFieldAction(_ sender: NSSearchField) {
        // 지우기(x) 버튼으로 비운 경우에는 검색하지 않음
        guard !query.isEmpty else { return }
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

/// 검색창의 [검색할 탭 ▾] 드롭다운. 항목마다 사이트 ID 를 담는다 (툴바 검색창·빠른 검색창 공용)
extension NSPopUpButton {
    /// 사이트 목록으로 항목을 다시 채운다 (파비콘 포함). showsShortcuts 면 처음 9개에 ⌘숫자를 표시
    func setSites(_ sites: [Site], selectedID: UUID?, showsShortcuts: Bool = false) {
        removeAllItems()
        for (index, site) in sites.enumerated() {
            let item = NSMenuItem(title: site.name, action: nil, keyEquivalent: "")
            item.representedObject = site.id
            if showsShortcuts && index < 9 {
                item.keyEquivalent = "\(index + 1)"
                item.keyEquivalentModifierMask = .command
            }
            if let icon = FaviconStore.shared.image(for: site)?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
            menu?.addItem(item)
        }
        selectSite(selectedID)
    }

    var selectedSiteID: UUID? {
        selectedItem?.representedObject as? UUID
    }

    /// 그 사이트의 항목을 고른다 (목록에 없으면 그대로 둔다)
    func selectSite(_ id: UUID?) {
        guard let id, let index = itemArray.firstIndex(where: { ($0.representedObject as? UUID) == id }) else { return }
        selectItem(at: index)
    }
}
