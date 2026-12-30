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
    private let menuShortcuts = MenuShortcuts()
    /// 이번 실행에서 창을 띄울지
    private var opensWindowOnLaunch = true

    private var mainWindow: NSWindow? { mainWindowController?.window }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 로그인(부팅)하면서 자동으로 실행됐으면 설정과 관계없이 창을 띄우지 않는다
        opensWindowOnLaunch = !LoginItem.wasLaunchedAtLogin() && settings.showWindowOnLaunch
        // 창 없이 실행하면 처음부터 메뉴바에만 있는 상태 (⌘Q 로 창을 끈 것과 같음).
        // 메뉴바 아이콘을 꺼 두었으면 앱을 열 방법이 없어지므로 Dock 아이콘은 남긴다
        isInMenuBarOnlyState = !opensWindowOnLaunch && settings.showMenuBarIcon
        NSApp.setActivationPolicy(settings.showDockIcon && !isInMenuBarOnlyState ? .regular : .accessory)
        buildMainMenu()
        menuShortcuts.startMonitoring()

        // 저장해 둔 로그인(세션 쿠키)을 먼저 복원한 뒤 페이지를 불러온다
        SessionCookieKeeper.shared.restore { [weak self] in self?.finishLaunching() }
    }

    private func finishLaunching() {
        mainWindowController = MainWindowController()
        mainWindowController.onOpenSettings = { [weak self] in self?.openSettings(nil) }

        // 메뉴바 아이콘 메뉴: 열기/닫기 · 설정 · 종료
        statusBar.onToggleWindow = { [weak self] in self?.toggleMainWindow(focusSearch: false) }
        statusBar.isWindowInFront = { [weak self] in self?.isMainWindowInFront ?? false }
        searchBubble.onSubmit = { [weak self] id, query in
            // 검색하면 앱을 화면 맨 앞에 띄우고 결과를 보여준다
            self?.showMainWindow()
            self?.mainWindowController?.search(query, in: id)
        }
        statusBar.onOpenSettings = { [weak self] in self?.openSettings(nil) }
        statusBar.setVisible(settings.showMenuBarIcon)

        HotKeyManager.shared.setHandler(.window) { [weak self] in self?.toggleMainWindow() }
        HotKeyManager.shared.setHandler(.bubble) { [weak self] in self?.toggleSearchBubble() }
        HotKeyManager.shared.update(.window, enabled: settings.hotKeyEnabled, hotKey: settings.hotKey)
        HotKeyManager.shared.update(.bubble, enabled: settings.bubbleHotKeyEnabled, hotKey: settings.bubbleHotKey)

        bindSettings()
        UpdateChecker.shared.start()
        menuShortcuts.apply()   // 실행을 마치면서 macOS 가 메뉴에 자동으로 넣은 항목까지 반영

        if opensWindowOnLaunch {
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
            .sinkChanges { [weak self] visible in
                if !visible { self?.searchBubble.close() }
                self?.statusBar.setVisible(visible)
            }
            .store(in: &cancellables)

        settings.$showDockIcon
            .sinkChanges { [weak self] show in
                // 창을 꺼 둔 상태(메뉴바에만 있음)면 Dock 은 다음에 창을 열 때 반영
                guard let self, !self.isInMenuBarOnlyState else { return }
                self.applyDockIcon(show)
            }
            .store(in: &cancellables)

        settings.$sites
            .sinkChanges { [weak self] _ in self?.rebuildSitesMenu() }
            .store(in: &cancellables)

        settings.$updateInterval
            .sinkChanges { _ in UpdateChecker.shared.checkIfDue() }
            .store(in: &cancellables)

        settings.$customShortcuts
            .sinkChanges { [weak self] _ in self?.menuShortcuts.apply() }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$hotKeyEnabled, settings.$hotKey)
            .sinkChanges { enabled, hotKey in HotKeyManager.shared.update(.window, enabled: enabled, hotKey: hotKey) }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$bubbleHotKeyEnabled, settings.$bubbleHotKey)
            .sinkChanges { enabled, hotKey in HotKeyManager.shared.update(.bubble, enabled: enabled, hotKey: hotKey) }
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

    /// ⌘Q 로 창을 끈 상태: Dock·⌘Tab 에 없고 메뉴바 아이콘만 남아 있음
    private(set) var isInMenuBarOnlyState = false

    /// 창을 다시 열 때: Dock·⌘Tab 에 다시 나타나게 (설정에서 Dock 아이콘을 끈 경우는 그대로 메뉴바 앱)
    private func leaveMenuBarOnlyState() {
        isInMenuBarOnlyState = false
        let policy: NSApplication.ActivationPolicy = settings.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    /// 창을 보이기 전에: 메뉴바 전용 상태를 끝내고, 숨긴(⌘H·⌘Q) 앱을 다시 보이게
    private func prepareToShowWindow() {
        leaveMenuBarOnlyState()
        if NSApp.isHidden { NSApp.unhide(nil) }
    }

    func showMainWindow() {
        guard let window = mainWindow else { return }
        prepareToShowWindow()
        if window.isMiniaturized { window.deminiaturize(nil) }
        activateApp()
        window.makeKeyAndOrderFront(nil)
    }

    /// 창이 지금 화면 맨 앞에 보이는지
    var isMainWindowInFront: Bool {
        guard let window = mainWindow else { return false }
        return NSApp.isActive && window.isVisible && !NSApp.isHidden
            && (window.isKeyWindow || window.isMainWindow)
    }

    /// 창 열기/닫기 전환 (메뉴바 아이콘 메뉴, 창 열기/숨기기 단축키)
    /// - focusSearch: 열 때 툴바 검색창에 커서를 둘지 (단축키는 예, 메뉴바 메뉴는 아니오)
    func toggleMainWindow(focusSearch: Bool = true) {
        if isMainWindowInFront {
            hideAppWindows()
        } else if focusSearch {
            revealMainWindow()
        } else {
            showMainWindow()
        }
    }

    /// ⌘Q: 앱을 종료하지 않고 창만 끈다. 앱은 메뉴바에서 계속 실행되지만, 종료한 것처럼
    /// Dock 과 ⌘Tab 앱 전환기에서는 사라진다. (메뉴바 아이콘·빠른 검색창·단축키는 그대로 동작)
    @objc func hideAppWindows(_ sender: Any? = nil) {
        searchBubble.close()
        settingsWindowController?.window?.orderOut(nil)
        mainWindow?.orderOut(nil)
        // 이전에 쓰던 앱으로 포커스를 돌려준다
        NSApp.hide(nil)
        isInMenuBarOnlyState = true
        if NSApp.activationPolicy() != .accessory { NSApp.setActivationPolicy(.accessory) }
    }

    /// 검색창 단축키: 스팟라이트처럼 화면 위쪽 가운데에 뜨는 검색창 (앱·창 상태와 관계없이 같은 동작, 창은 건드리지 않음)
    func toggleSearchBubble() {
        guard let wc = mainWindowController else { return }
        searchBubble.toggle(sites: settings.sites, selectedID: wc.currentSiteID,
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
        prepareToShowWindow()
        activateApp()
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    /// 'AllDict에 관하여': 설정창의 '정보' 탭을 연다
    @objc func showAbout(_ sender: Any?) {
        openSettings(sender)
        settingsWindowController?.select(.about)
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
                        action: #selector(showAbout(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        addItem(.openSettings, title: "설정…", action: #selector(openSettings(_:)), to: appMenu)
        appMenu.addItem(.separator())
        addItem(.hideApp, title: "\(appName) 가리기", action: #selector(NSApplication.hide(_:)), to: appMenu)
        addItem(.hideOthers, title: "기타 가리기", action: #selector(NSApplication.hideOtherApplications(_:)), to: appMenu)
        appMenu.addItem(withTitle: "모두 보기", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        // ⌘Q 는 종료가 아니라 창 끄기 (앱은 메뉴바에 남음). 진짜 종료는 단축키 없이
        addItem(.hideWindow, title: "\(appName) 창 끄기", action: #selector(hideAppWindows(_:)), to: appMenu)
        appMenu.addItem(withTitle: "\(appName) 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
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
        addItem(.reload, title: "새로 고침", action: #selector(MainWindowController.reloadPage(_:)), to: viewMenu)
        addItem(.back, title: "뒤로", action: #selector(MainWindowController.goBackPage(_:)), to: viewMenu)
        addItem(.forward, title: "앞으로", action: #selector(MainWindowController.goForwardPage(_:)), to: viewMenu)
        addItem(.home, title: "처음 페이지로", action: #selector(MainWindowController.goHome(_:)), to: viewMenu)
        viewMenu.addItem(.separator())
        addItem(.zoomIn, title: "확대", action: #selector(MainWindowController.zoomIn(_:)), to: viewMenu)
        let zoomInAlt = viewMenu.addItem(withTitle: "확대", action: #selector(MainWindowController.zoomIn(_:)), keyEquivalent: "=")
        zoomInAlt.isAlternate = false
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true
        addItem(.zoomOut, title: "축소", action: #selector(MainWindowController.zoomOut(_:)), to: viewMenu)
        addItem(.actualSize, title: "실제 크기", action: #selector(MainWindowController.actualSize(_:)), to: viewMenu)
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "초기화", action: #selector(MainWindowController.resetAll(_:)), keyEquivalent: "")
        addItem(.focusSearch, title: "검색창으로 이동", action: #selector(MainWindowController.focusSearchField(_:)), to: viewMenu)
        addItem(.toggleSidebar, title: "사이드바 보기/가리기",
                action: #selector(NSSplitViewController.toggleSidebar(_:)), to: viewMenu)
        addItem(.fullScreen, title: "전체 화면", action: #selector(NSWindow.toggleFullScreen(_:)), to: viewMenu)
        addSubmenu(viewMenu, to: mainMenu)

        // 사이트 (탭)
        sitesMenu.delegate = self
        addSubmenu(sitesMenu, to: mainMenu)
        rebuildSitesMenu()

        // 윈도우
        let windowMenu = NSMenu(title: "윈도우")
        addItem(.showWindow, title: "\(appName) 창 보기", action: #selector(showMainWindowAction(_:)), to: windowMenu)
        addItem(.minimize, title: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), to: windowMenu)
        windowMenu.addItem(withTitle: "확대/축소", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        // ⌘W 는 아무 동작도 하지 않는다 (창 끄기는 ⌘Q)
        windowMenu.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
        addSubmenu(windowMenu, to: mainMenu)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
        menuShortcuts.apply()
    }

    /// 설정에서 단축키를 바꿀 수 있는 메뉴 항목 추가
    @discardableResult
    private func addItem(_ command: MenuCommand, title: String, action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        menuShortcuts.bind(item, to: command)
        return item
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
        addItem(.nextTab, title: "다음 탭", action: #selector(selectNextTabAction(_:)), to: sitesMenu).target = self
        addItem(.previousTab, title: "이전 탭", action: #selector(selectPreviousTabAction(_:)), to: sitesMenu).target = self
        menuShortcuts.apply([.nextTab, .previousTab])
        sitesMenu.addItem(.separator())
        let manage = sitesMenu.addItem(withTitle: "웹사이트 관리…", action: #selector(openSettings(_:)), keyEquivalent: "")
        manage.target = self
    }
}
