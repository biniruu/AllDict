import Cocoa
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = AppSettings.shared
    private(set) var mainWindowController: MainWindowController!
    private var settingsWindowController: SettingsWindowController?
    let statusBar = StatusBarController()
    let searchBubble = SearchBubbleController()
    private var cancellables = Set<AnyCancellable>()
    private let sitesMenu = NSMenu(title: "사이트")

    private var mainWindow: NSWindow? { mainWindowController?.window }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(settings.showDockIcon ? .regular : .accessory)
        buildMainMenu()

        // 저장해 둔 로그인(세션 쿠키)을 먼저 복원한 뒤 페이지를 불러온다
        SessionCookieKeeper.shared.restore { [weak self] in self?.finishLaunching() }
    }

    private func finishLaunching() {
        mainWindowController = MainWindowController()
        mainWindowController.onOpenSettings = { [weak self] in self?.openSettings(nil) }

        statusBar.onClick = { [weak self] button in self?.toggleSearchBubble(from: button) }
        statusBar.onShowWindow = { [weak self] in self?.showMainWindow() }
        searchBubble.onSubmit = { [weak self] id, query in
            // 검색하면 앱을 화면 맨 앞에 띄우고 결과를 보여준다
            self?.showMainWindow()
            self?.mainWindowController?.search(query, in: id)
        }
        statusBar.onSelectSite = { [weak self] id in
            self?.showMainWindow()
            self?.mainWindowController?.select(siteID: id)
        }
        statusBar.onOpenSettings = { [weak self] in self?.openSettings(nil) }
        statusBar.setVisible(settings.showMenuBarIcon)

        HotKeyManager.shared.onTrigger = { [weak self] in self?.toggleMainWindow() }
        HotKeyManager.shared.setHandler(.bubble) { [weak self] in self?.toggleSearchBubble() }
        HotKeyManager.shared.update(.window, enabled: settings.hotKeyEnabled, hotKey: settings.hotKey)
        HotKeyManager.shared.update(.bubble, enabled: settings.bubbleHotKeyEnabled, hotKey: settings.bubbleHotKey)

        bindSettings()

        if settings.showWindowOnLaunch {
            showMainWindow()
        }
    }

    /// 종료 직전에 로그인 쿠키를 저장 (최대 2초 대기)
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        var replied = false
        let reply = {
            guard !replied else { return }
            replied = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        SessionCookieKeeper.shared.saveNow(completion: reply)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: reply)
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Dock 아이콘 클릭 / Finder 에서 다시 실행 시
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if mainWindowController != nil { showMainWindow() }
        return true
    }

    // MARK: - Settings binding

    private func bindSettings() {
        settings.$showMenuBarIcon
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                if !visible { self?.searchBubble.close() }
                self?.statusBar.setVisible(visible)
            }
            .store(in: &cancellables)

        settings.$showDockIcon
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] show in self?.applyDockIcon(show) }
            .store(in: &cancellables)

        settings.$sites
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildSitesMenu() }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$hotKeyEnabled, settings.$hotKey)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { enabled, hotKey in HotKeyManager.shared.update(.window, enabled: enabled, hotKey: hotKey) }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$bubbleHotKeyEnabled, settings.$bubbleHotKey)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { enabled, hotKey in HotKeyManager.shared.update(.bubble, enabled: enabled, hotKey: hotKey) }
            .store(in: &cancellables)
    }

    private func applyDockIcon(_ show: Bool) {
        let visibleWindows = NSApp.windows.filter { $0.isVisible }
        NSApp.setActivationPolicy(show ? .regular : .accessory)
        // 정책 전환 시 창이 뒤로 숨는 것을 방지
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.activateApp()
            visibleWindows.forEach { $0.makeKeyAndOrderFront(nil) }
        }
    }

    // MARK: - Window management

    /// 앱을 맨 앞으로.
    /// macOS 14 부터 `NSApp.activate()` 는 앞에 있는 앱이 양보해야만 동작해서, 메뉴바 검색창(앱을 활성화하지 않는
    /// 패널)이나 단축키에서 부르면 무시된다 → 스테이지 매니저에서 다른 스테이지에 있거나 다른 앱 창 아래에 있으면
    /// 앞으로 나오지 않았다. 다른 앱을 무시하고 활성화하고, 그래도 안 되면 앱 자신을 여는 방식으로 한 번 더 시도한다.
    private func activateApp() {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard !NSApp.isActive else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
                DispatchQueue.main.async { self?.mainWindow?.makeKeyAndOrderFront(nil) }
            }
        }
    }

    func showMainWindow() {
        guard let window = mainWindow else { return }
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        activateApp()
        window.makeKeyAndOrderFront(nil)
    }

    func toggleMainWindow() {
        guard let window = mainWindow else { return }
        if NSApp.isActive && window.isVisible && window.isKeyWindow && !NSApp.isHidden {
            // 숨기면 이전에 사용하던 앱으로 포커스가 돌아간다
            NSApp.hide(nil)
        } else {
            revealMainWindow()
        }
    }

    /// 메뉴바 아이콘·말풍선 단축키: 말풍선 검색창 (앱·창 상태와 관계없이 같은 동작, 창은 건드리지 않음)
    /// 단축키로 열 때는 메뉴바 아이콘 아래에, 아이콘을 꺼 두었으면 화면 위쪽 가운데에 뜬다
    func toggleSearchBubble(from button: NSStatusBarButton? = nil) {
        guard let wc = mainWindowController else { return }
        searchBubble.toggle(from: button ?? statusBar.button, sites: settings.sites, selectedID: wc.currentSiteID,
                            query: wc.searchBar.searchField.stringValue)
    }

    /// 단축키로 열 때: 창을 보이고 맨 앞으로, 검색창에 바로 입력
    func revealMainWindow() {
        showMainWindow()
        // 단축키·메뉴바로 열면 바로 검색어를 입력할 수 있게
        mainWindowController?.focusSearchField(nil)
    }

    @objc func openSettings(_ sender: Any?) {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController()
        }
        activateApp()
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func showMainWindowAction(_ sender: Any?) { showMainWindow() }

    @objc func selectSiteFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        showMainWindow()
        mainWindowController?.select(siteID: id)
    }

    @objc func selectNextTabAction(_ sender: Any?) {
        showMainWindow()
        mainWindowController?.selectNextTab(sender)
    }

    @objc func selectPreviousTabAction(_ sender: Any?) {
        showMainWindow()
        mainWindowController?.selectPreviousTab(sender)
    }

    // MARK: - Main menu

    private func buildMainMenu() {
        let appName = AppInfo.displayName
        let mainMenu = NSMenu()

        // 앱 메뉴
        let appMenu = NSMenu(title: appName)
        appMenu.addItem(withTitle: "\(appName)에 관하여",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "설정…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "\(appName) 가리기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "기타 가리기",
                                         action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "모두 보기", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "\(appName) 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        addSubmenu(appMenu, to: mainMenu)

        // 편집
        let editMenu = NSMenu(title: "편집")
        editMenu.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "실행 복귀", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "복사하기", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "모두 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        addSubmenu(editMenu, to: mainMenu)

        // 보기
        let viewMenu = NSMenu(title: "보기")
        viewMenu.addItem(withTitle: "새로 고침", action: #selector(MainWindowController.reloadPage(_:)), keyEquivalent: "r")
        viewMenu.addItem(withTitle: "뒤로", action: #selector(MainWindowController.goBackPage(_:)), keyEquivalent: "[")
        viewMenu.addItem(withTitle: "앞으로", action: #selector(MainWindowController.goForwardPage(_:)), keyEquivalent: "]")
        let home = viewMenu.addItem(withTitle: "처음 페이지로", action: #selector(MainWindowController.goHome(_:)), keyEquivalent: "h")
        home.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "확대", action: #selector(MainWindowController.zoomIn(_:)), keyEquivalent: "+")
        let zoomInAlt = viewMenu.addItem(withTitle: "확대", action: #selector(MainWindowController.zoomIn(_:)), keyEquivalent: "=")
        zoomInAlt.isAlternate = false
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true
        viewMenu.addItem(withTitle: "축소", action: #selector(MainWindowController.zoomOut(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "실제 크기", action: #selector(MainWindowController.actualSize(_:)), keyEquivalent: "0")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "초기화", action: #selector(MainWindowController.resetAll(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: "검색창으로 이동", action: #selector(MainWindowController.focusSearchField(_:)),
                         keyEquivalent: "l")
        let sidebarToggle = viewMenu.addItem(withTitle: "사이드바 보기/가리기",
                                             action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
        sidebarToggle.keyEquivalentModifierMask = [.command, .control]
        let full = viewMenu.addItem(withTitle: "전체 화면", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]
        addSubmenu(viewMenu, to: mainMenu)

        // 사이트 (탭)
        sitesMenu.delegate = self
        addSubmenu(sitesMenu, to: mainMenu)
        rebuildSitesMenu()

        // 윈도우
        let windowMenu = NSMenu(title: "윈도우")
        windowMenu.addItem(withTitle: "\(appName) 창 보기", action: #selector(showMainWindowAction(_:)), keyEquivalent: "0")
            .keyEquivalentModifierMask = [.command, .option]
        windowMenu.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "확대/축소", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        addSubmenu(windowMenu, to: mainMenu)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func addSubmenu(_ submenu: NSMenu, to menu: NSMenu) {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === sitesMenu { rebuildSitesMenu() }
    }

    private func rebuildSitesMenu() {
        sitesMenu.removeAllItems()
        for (index, site) in settings.sites.enumerated() {
            let item = NSMenuItem(title: site.name, action: #selector(selectSiteFromMenu(_:)),
                                  keyEquivalent: index < 9 ? "\(index + 1)" : "")
            item.target = self
            item.representedObject = site.id
            item.state = (site.id == mainWindowController?.currentSiteID) ? .on : .off
            sitesMenu.addItem(item)
        }
        sitesMenu.addItem(.separator())
        let next = sitesMenu.addItem(withTitle: "다음 탭", action: #selector(selectNextTabAction(_:)), keyEquivalent: "\t")
        next.keyEquivalentModifierMask = [.control]
        next.target = self
        let prev = sitesMenu.addItem(withTitle: "이전 탭", action: #selector(selectPreviousTabAction(_:)), keyEquivalent: "\t")
        prev.keyEquivalentModifierMask = [.control, .shift]
        prev.target = self
        sitesMenu.addItem(.separator())
        let manage = sitesMenu.addItem(withTitle: "웹사이트 관리…", action: #selector(openSettings(_:)), keyEquivalent: "")
        manage.target = self
    }
}
