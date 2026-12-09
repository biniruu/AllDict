import Cocoa

/// 화면 상단 메뉴바 아이콘. 왼쪽 클릭: 말풍선 검색창, 오른쪽 클릭: 메뉴.
final class StatusBarController: NSObject, NSMenuDelegate {
    /// 아이콘 왼쪽 클릭 (말풍선 검색창 열기/닫기)
    var onClick: ((NSStatusBarButton) -> Void)?
    /// 메뉴의 "열기": 창을 보이고 앞으로
    var onShowWindow: (() -> Void)?
    var onSelectSite: ((UUID) -> Void)?
    var onOpenSettings: (() -> Void)?

    private var statusItem: NSStatusItem?
    var button: NSStatusBarButton? { statusItem?.button }

    func setVisible(_ visible: Bool) {
        if visible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                let image = NSImage(systemSymbolName: "character.book.closed", accessibilityDescription: "사전")
                    ?? NSImage(systemSymbolName: "book.closed", accessibilityDescription: "사전")
                image?.isTemplate = true
                button.image = image
                button.toolTip = AppInfo.displayName
                button.target = self
                button.action = #selector(statusItemClicked(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
            || event?.modifierFlags.contains(.option) == true
        if isRightClick {
            showMenu()
        } else {
            onClick?(sender)
        }
    }

    private func showMenu() {
        guard let item = statusItem else { return }
        let menu = NSMenu()
        menu.delegate = self

        let open = NSMenuItem(title: "\(AppInfo.displayName) 열기", action: #selector(showWindow), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())

        for site in AppSettings.shared.sites {
            let siteItem = NSMenuItem(title: site.name, action: #selector(selectSite(_:)), keyEquivalent: "")
            siteItem.target = self
            siteItem.representedObject = site.id
            menu.addItem(siteItem)
        }
        menu.addItem(.separator())

        let settings = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "\(AppInfo.displayName) 종료",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        item.menu = menu
        item.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        // 메뉴를 붙여 두면 왼쪽 클릭도 메뉴가 열리므로 닫힌 후 해제
        statusItem?.menu = nil
    }

    @objc private func showWindow() { onShowWindow?() }
    @objc private func openSettings() { onOpenSettings?() }

    @objc private func selectSite(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { onSelectSite?(id) }
    }
}

enum AppInfo {
    static var displayName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "AllDict"
    }
}
