import Cocoa
import WebKit
import Combine
import SwiftUI

private extension NSToolbarItem.Identifier {
    static let back = NSToolbarItem.Identifier("back")
    static let forward = NSToolbarItem.Identifier("forward")
    static let reset = NSToolbarItem.Identifier("reset")
    static let search = NSToolbarItem.Identifier("search")
}

/// 세로 탭 브라우저 레이아웃의 메인 창.
/// 왼쪽: 탭 목록 사이드바(접기 가능) / 오른쪽: 툴바 + 선택한 사이트의 WKWebView.
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate,
    NSToolbarItemValidation, NSMenuItemValidation, WKNavigationDelegate, WKUIDelegate {

    var onOpenSettings: (() -> Void)?

    private let settings = AppSettings.shared
    private var webViews: [UUID: WKWebView] = [:]
    private var loadedURLs: [UUID: String] = [:]
    private var loadingObservations: [UUID: NSKeyValueObservation] = [:]
    private(set) var currentSiteID: UUID?

    private let splitViewController = NSSplitViewController()
    private let sidebar = SidebarViewController()
    private let container = NSView()
    private let progressBar = ProgressLine()
    let searchBar = SearchBarView()

    // 검색 상태
    /// 한 번이라도 검색했으면 true → 이후 탭을 바꾸면 검색창의 검색어로 그 탭에서도 검색
    private var hasSearched = false
    /// 탭별로 마지막에 검색한 검색어 (같은 검색어로 다시 불러오지 않기 위해)
    private var lastSearchedQuery: [UUID: String] = [:]
    /// 페이지가 다 열린 뒤 페이지 검색창으로 검색할 검색어 (검색 주소가 없는 사이트)
    private var pendingFormSearch: [UUID: String] = [:]
    private var observations: [NSKeyValueObservation] = []
    private var cancellables = Set<AnyCancellable>()

    private var currentWebView: WKWebView? {
        currentSiteID.flatMap { webViews[$0] }
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.moveToActiveSpace)
        super.init(window: window)

        window.delegate = self
        setupLayout(in: window)
        setupToolbar(in: window)

        window.minSize = NSSize(width: 640, height: 400)
        window.setContentSize(NSSize(width: 1180, height: 820))
        window.center()
        window.setFrameAutosaveName("MainWindow")

        bindSidebar()
        let initial = settings.lastSelectedSiteID.flatMap { id in settings.sites.first { $0.id == id } }
            ?? settings.sites.first
        sidebar.reload(sites: settings.sites, selectedID: initial?.id)
        if let initial { select(siteID: initial.id) }

        settings.$sites
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] sites in self?.sitesDidChange(sites) }
            .store(in: &cancellables)

        FaviconStore.shared.onUpdate = { [weak self] id in
            guard let self else { return }
            self.sidebar.refreshFavicon(for: id)
            self.searchBar.reload(sites: self.settings.sites, selectedID: self.searchBar.selectedSiteID)
        }
        searchBar.reload(sites: settings.sites, selectedID: currentSiteID)
        searchBar.onSubmit = { [weak self] id, query in self?.submitSearch(query, in: id) }
        FaviconStore.shared.prefetch(settings.sites)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Layout

    private func setupLayout(in window: NSWindow) {
        // 웹 콘텐츠 영역
        let contentVC = NSViewController()
        let content = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(container)
        content.addSubview(progressBar)
        let guide = content.safeAreaLayoutGuide   // 툴바 아래부터
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: guide.topAnchor),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            progressBar.topAnchor.constraint(equalTo: guide.topAnchor),
            progressBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 2),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 420),
        ])
        contentVC.view = content

        // 왼쪽 사이드바 (창 높이 전체, 반투명 재질)
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 170
        sidebarItem.maximumThickness = 340
        sidebarItem.canCollapse = true
        sidebarItem.allowsFullHeightLayout = true
        sidebarItem.titlebarSeparatorStyle = .none

        let contentItem = NSSplitViewItem(viewController: contentVC)
        contentItem.titlebarSeparatorStyle = .line

        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(contentItem)
        splitViewController.splitView.autosaveName = "MainSplit"
        window.contentViewController = splitViewController
    }

    private func setupToolbar(in window: NSWindow) {
        let toolbar = NSToolbar(identifier: "MainToolbar.v3")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator,
         .back, .forward, .flexibleSpace, .search, .flexibleSpace, .reset]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func button(_ label: String, _ symbol: String, _ action: Selector) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = label
            item.toolTip = label
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.isBordered = true
            item.target = self
            item.action = action
            return item
        }
        switch id {
        case .back: return button("뒤로", "chevron.left", #selector(goBackPage(_:)))
        case .forward: return button("앞으로", "chevron.right", #selector(goForwardPage(_:)))
        case .reset:
            let item = button("초기화", "arrow.counterclockwise.circle", #selector(resetAll(_:)))
            item.toolTip = "초기화 — 검색어를 지우고 모든 탭을 처음 페이지로"
            return item
        case .search:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "검색"
            item.view = searchBar
            item.visibilityPriority = .high
            return item
        default: return nil
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        validate(action: item.action)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        validate(action: menuItem.action)
    }

    private func validate(action: Selector?) -> Bool {
        switch action {
        case #selector(goBackPage(_:)): return currentWebView?.canGoBack ?? false
        case #selector(goForwardPage(_:)): return currentWebView?.canGoForward ?? false
        case #selector(reloadPage(_:)), #selector(goHome(_:)),
             #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(actualSize(_:)):
            return currentWebView != nil
        default: return true
        }
    }

    @objc func toggleTabSidebar(_ sender: Any?) {
        splitViewController.toggleSidebar(sender)
    }

    // MARK: - Tabs (sidebar)

    private func bindSidebar() {
        sidebar.onSelect = { [weak self] id in self?.select(siteID: id) }
        sidebar.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        sidebar.onAddSite = { [weak self] in self?.presentSiteEditor(siteID: nil) }
        sidebar.onEditSite = { [weak self] id in self?.presentSiteEditor(siteID: id) }
        sidebar.onReloadSite = { [weak self] id in self?.webViews[id]?.reload() }
        sidebar.onHomeSite = { [weak self] id in self?.loadHome(of: id) }
    }

    /// 사이드바의 + 버튼 / 편집 메뉴 → 시트로 이름·주소 입력
    private func presentSiteEditor(siteID: UUID?) {
        guard let window else { return }
        let existing = siteID.flatMap { id in settings.sites.first { $0.id == id } }
        let draft = SiteDraft(siteID: existing?.id, name: existing?.name ?? "", url: existing?.url ?? "",
                              searchURL: existing?.searchURL ?? "")
        weak var hostingRef: NSViewController?   // 강한 참조면 시트 ↔ 닫기 클로저가 서로 붙잡아 해제되지 않음
        let editor = SiteEditorView(draft: draft, onSave: { [weak self] name, url, searchURL in
            guard let self else { return }
            if let id = draft.siteID, let index = self.settings.sites.firstIndex(where: { $0.id == id }) {
                // 한 번에 바꿔야 변경 알림(탭·메뉴 다시 그리기, 저장)이 한 번만 나간다
                var site = self.settings.sites[index]
                site.name = name
                site.url = url
                site.searchURL = searchURL
                self.settings.sites[index] = site
            } else {
                let site = Site(name: name, url: url, searchURL: searchURL)
                guard self.settings.addSite(site) else { return }
                DispatchQueue.main.async { self.select(siteID: site.id) }
            }
        }, onClose: {
            if let vc = hostingRef { window.contentViewController?.dismiss(vc) }
        })
        let hosting = NSHostingController(rootView: editor)
        hostingRef = hosting
        window.contentViewController?.presentAsSheet(hosting)
    }

    private func sitesDidChange(_ sites: [Site]) {
        let ids = Set(sites.map(\.id))
        // 삭제된 사이트의 웹뷰 정리
        for (id, webView) in webViews where !ids.contains(id) {
            webView.stopLoading()
            webView.removeFromSuperview()
            webViews[id] = nil
            loadedURLs[id] = nil
            loadingObservations[id] = nil
            dialogCounts[id] = nil
            dialogsSuppressed.remove(id)
            FaviconStore.shared.invalidate(siteID: id)
        }
        // 주소가 바뀐 사이트는 새 주소로 이동하고 아이콘을 다시 받는다
        for site in sites {
            if let webView = webViews[site.id], loadedURLs[site.id] != site.url, let url = site.resolvedURL {
                loadedURLs[site.id] = site.url
                FaviconStore.shared.invalidate(siteID: site.id)
                webView.load(URLRequest(url: url))
            }
        }
        let selected = currentSiteID.flatMap { ids.contains($0) ? $0 : nil } ?? sites.first?.id
        sidebar.reload(sites: sites, selectedID: selected)
        for id in lastSearchedQuery.keys where !ids.contains(id) { lastSearchedQuery[id] = nil }
        let popupSelection = searchBar.selectedSiteID.flatMap { ids.contains($0) ? $0 : nil } ?? selected
        searchBar.reload(sites: sites, selectedID: popupSelection)
        FaviconStore.shared.prefetch(sites)
        if let selected { select(siteID: selected) }
    }

    func select(siteID: UUID) {
        guard let site = settings.sites.first(where: { $0.id == siteID }) else { return }
        currentSiteID = siteID
        settings.lastSelectedSiteID = siteID

        let webView = webView(for: site)
        for (id, view) in webViews { view.isHidden = (id != siteID) }

        sidebar.setSelected(siteID)
        searchBar.select(siteID: siteID)          // 드롭다운 = 현재 탭
        window?.title = site.name
        observe(webView)
        if !(window?.firstResponder is NSText) {    // 검색창에 입력 중이면 포커스 유지
            window?.makeFirstResponder(webView)
        }
        window?.toolbar?.validateVisibleItems()

        // 검색한 뒤 탭을 바꾸면 그 탭에서도 같은 검색어로 검색
        let query = searchBar.query
        if hasSearched, !query.isEmpty, lastSearchedQuery[siteID] != query {
            performSearch(query, in: siteID)
        }
    }

    // MARK: - Search

    /// 검색 버튼 / 엔터: 드롭다운에서 고른 탭으로 이동해 그 사이트에서 검색하고,
    /// 나머지 모든 탭도 같은 검색어로 뒤에서 미리 검색해 둔다 (탭을 바꾸면 결과가 바로 보이도록)
    private func submitSearch(_ query: String, in siteID: UUID) {
        SearchHistory.shared.add(query, retention: settings.historyRetention)
        hasSearched = true
        lastSearchedQuery.removeAll()     // 같은 검색어라도 직접 누르면 다시 검색

        // 1) 보여줄 탭 먼저
        if currentSiteID == siteID {
            performSearch(query, in: siteID)
        } else {
            select(siteID: siteID)        // select 가 그 탭의 검색까지 수행
        }

        // 2) 나머지 탭은 화면 뒤에서
        for site in settings.sites where site.id != siteID {
            performSearch(query, in: site.id)
        }
    }

    private func performSearch(_ query: String, in siteID: UUID) {
        guard let site = settings.sites.first(where: { $0.id == siteID }) else { return }
        lastSearchedQuery[siteID] = query

        if let template = SiteSearch.template(for: site), let url = SiteSearch.url(template: template, query: query) {
            pendingFormSearch[siteID] = nil
            if let existing = webViews[siteID] {
                existing.load(URLRequest(url: url))
            } else {
                _ = webView(for: site, initialURL: url)   // 처음 페이지를 거치지 않고 바로 검색 결과로
            }
            return
        }

        let webView = webView(for: site)
        if webView.isLoading || webView.url == nil {
            pendingFormSearch[siteID] = query     // 페이지가 다 열리면 검색
        } else {
            runFormSearch(query, in: webView, siteID: siteID, retry: true)
        }
    }

    /// 검색 주소가 없는 사이트: 페이지 안의 검색창을 찾아 검색어를 넣고 제출한다
    private func runFormSearch(_ query: String, in webView: WKWebView, siteID: UUID, retry: Bool) {
        guard let site = settings.sites.first(where: { $0.id == siteID }), let home = site.resolvedURL else { return }
        // 탭이 다른 사이트(로그인·외부 페이지, 오류 페이지 등)를 보고 있으면 그 페이지에 검색어를 넣거나
        // 폼을 제출하지 않는다 → 처음 페이지를 연 뒤 다시 시도
        guard Self.isSameSite(webView.url, as: home) else {
            if retry {
                pendingFormSearch[siteID] = query
                webView.load(URLRequest(url: home))
            }
            return
        }
        let script = """
        const selectors = [
          'input[type=search]', 'input[role=searchbox]', 'input[role=combobox]',
          'input[name=q]', 'input[name=query]', 'input[name=keyword]', 'input[name=search]', 'input[name=s]',
          'input[aria-label*="검색"]', 'input[placeholder*="검색"]',
          'input[aria-label*="earch"]', 'input[placeholder*="earch"]'
        ];
        const usable = el => !el.disabled && el.type !== 'hidden';
        const visible = el => usable(el) && el.getClientRects().length > 0;
        const find = test => {
          for (const sel of selectors) {
            const el = Array.from(document.querySelectorAll(sel)).find(test);
            if (el) return el;
          }
          return null;
        };
        // 보이는 검색창 우선, 없으면 (좁은 창에서 접힌) 폼 안의 검색창
        const input = find(visible) || find(el => usable(el) && el.form);
        if (!input) return false;
        input.focus();
        const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
        setter.call(input, q);
        input.dispatchEvent(new Event('input', { bubbles: true }));
        input.dispatchEvent(new Event('change', { bubbles: true }));
        if (input.form) {
          if (input.form.requestSubmit) { input.form.requestSubmit(); } else { input.form.submit(); }
          return true;
        }
        for (const type of ['keydown', 'keypress', 'keyup']) {
          input.dispatchEvent(new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true }));
        }
        return true;
        """
        webView.callAsyncJavaScript(script, arguments: ["q": query], in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            let found = (try? result.get()) as? Bool ?? false
            if !found && retry {
                // 현재 페이지에 검색창이 없으면 처음 페이지를 연 뒤 다시 시도
                self.pendingFormSearch[siteID] = query
                webView.load(URLRequest(url: home))
            }
        }
    }

    /// 같은 사이트(같은 기본 도메인, 예: *.naver.com)의 http(s) 페이지인지
    private static func isSameSite(_ url: URL?, as home: URL) -> Bool {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased(), let homeHost = home.host?.lowercased() else { return false }
        return Domain.base(host) == Domain.base(homeHost)
    }

    /// 해당 탭이 현재 보여주는 주소 (테스트·디버그용)
    func pageURL(of siteID: UUID) -> URL? { webViews[siteID]?.url }

        /// 초기화: 검색어 삭제 → 모든 탭을 처음 페이지로 → 드롭다운을 현재 탭으로
    @objc func resetAll(_ sender: Any?) {
        // 1) 검색어와 검색 상태 지우기 (이후 탭을 바꿔도 검색하지 않음)
        searchBar.searchField.stringValue = ""
        hasSearched = false
        lastSearchedQuery.removeAll()
        pendingFormSearch.removeAll()

        // 2) 열려 있는 모든 탭을 처음 페이지로 (아직 열지 않은 탭은 열 때 처음 페이지가 나옴)
        for id in webViews.keys { loadHome(of: id) }

        // 3) 드롭다운을 현재 탭으로 (이미 같으면 그대로)
        if let current = currentSiteID, searchBar.selectedSiteID != current {
            searchBar.select(siteID: current)
        }
    }

    /// 빠른 검색창(스팟라이트식)에서 검색: 툴바 검색창도 같은 검색어·탭으로 맞추고 검색한다
    func search(_ query: String, in siteID: UUID) {
        searchBar.searchField.stringValue = query
        searchBar.select(siteID: siteID)
        submitSearch(query, in: siteID)
        // 결과 화면에 포커스 (툴바 검색창이 아니라)
        if let webView = currentWebView { window?.makeFirstResponder(webView) }
    }

    /// ⌘L: 검색창으로 이동
    @objc func focusSearchField(_ sender: Any?) {
        searchBar.focus()
    }

    func selectTab(at index: Int) {
        guard settings.sites.indices.contains(index) else { return }
        select(siteID: settings.sites[index].id)
    }

    @objc func selectNextTab(_ sender: Any?) { cycleTab(by: 1) }
    @objc func selectPreviousTab(_ sender: Any?) { cycleTab(by: -1) }

    private func cycleTab(by delta: Int) {
        let sites = settings.sites
        guard !sites.isEmpty else { return }
        let current = sites.firstIndex { $0.id == currentSiteID } ?? 0
        selectTab(at: (current + delta + sites.count) % sites.count)
    }

    // MARK: - Web views

    /// 탭의 웹뷰 (없으면 만든다). 새로 만들 때는 initialURL(없으면 사이트 처음 페이지)을 연다
    private func webView(for site: Site, initialURL: URL? = nil) -> WKWebView {
        if let existing = webViews[site.id] { return existing }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // 로그인 등 쿠키 유지
        // Safari 토큰은 사이트가 데스크톱 페이지를 주도록 유지하고, 앱 이름을 함께 밝힌다
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        config.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15 AllDict/\(version)"
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true

        let webView = WKWebView(frame: container.bounds, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.autoresizingMask = [.width, .height]

        // 화면 뒤에서 미리 만드는 탭은 숨긴 채로 (현재 탭을 가리지 않게)
        webView.isHidden = (site.id != currentSiteID)
        container.addSubview(webView)
        webViews[site.id] = webView
        let siteID = site.id
        loadingObservations[siteID] = webView.observe(\.isLoading) { [weak self] wv, _ in
            let loading = wv.isLoading
            DispatchQueue.main.async { self?.sidebar.setLoading(loading, for: siteID) }
        }
        loadedURLs[site.id] = site.url
        if let url = initialURL ?? site.resolvedURL {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    private func observe(_ webView: WKWebView) {
        observations = [
            webView.observe(\.canGoBack) { [weak self] _, _ in self?.refreshToolbar() },
            webView.observe(\.canGoForward) { [weak self] _, _ in self?.refreshToolbar() },
            webView.observe(\.estimatedProgress, options: [.initial]) { [weak self] wv, _ in
                self?.updateProgress(wv)
            },
            webView.observe(\.isLoading, options: [.initial]) { [weak self] wv, _ in
                self?.updateProgress(wv)
            },
        ]
    }

    private func refreshToolbar() {
        DispatchQueue.main.async { [weak self] in self?.window?.toolbar?.validateVisibleItems() }
    }

    private func updateProgress(_ webView: WKWebView) {
        DispatchQueue.main.async { [weak self] in
            guard let self, webView === self.currentWebView else { return }
            self.progressBar.set(progress: webView.estimatedProgress, visible: webView.isLoading)
        }
    }

    private func site(for webView: WKWebView) -> Site? {
        guard let id = webViews.first(where: { $0.value === webView })?.key else { return nil }
        return settings.sites.first { $0.id == id }
    }

    // MARK: - Actions

    @objc func goBackPage(_ sender: Any?) { currentWebView?.goBack() }
    @objc func goForwardPage(_ sender: Any?) { currentWebView?.goForward() }
    @objc func reloadPage(_ sender: Any?) { currentWebView?.reload() }

    @objc func goHome(_ sender: Any?) {
        if let id = currentSiteID { loadHome(of: id) }
    }

    private func loadHome(of id: UUID) {
        guard let site = settings.sites.first(where: { $0.id == id }), let url = site.resolvedURL else { return }
        webViews[id]?.load(URLRequest(url: url))
    }

    @objc func zoomIn(_ sender: Any?) { adjustZoom { min($0 + 0.1, 3.0) } }
    @objc func zoomOut(_ sender: Any?) { adjustZoom { max($0 - 0.1, 0.5) } }
    @objc func actualSize(_ sender: Any?) { adjustZoom { _ in 1.0 } }

    private func adjustZoom(_ transform: (CGFloat) -> CGFloat) {
        guard let webView = currentWebView else { return }
        webView.pageZoom = (transform(webView.pageZoom) * 10).rounded() / 10
    }

    @objc func openSettings(_ sender: Any?) { onOpenSettings?() }

    // MARK: - NSWindowDelegate

    /// 창을 닫아도 앱은 종료하지 않고 창만 숨긴다 (메뉴바/Dock 에서 다시 열 수 있음).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.allow) }
        let scheme = url.scheme?.lowercased() ?? ""
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true

        // 웹 페이지가 로컬 파일을 열거나 스크립트 주소로 이동하는 것은 막는다 (등록 사이트는 모두 http(s))
        if scheme == "file" || scheme == "javascript" {
            return decisionHandler(.cancel)
        }

        // mailto:, tel:, 앱 전용 스킴 등은 시스템에 맡기되, 페이지가 마음대로 다른 앱을 실행하지 못하게 한다
        if !["http", "https", "about", "blob", "data"].contains(scheme) {
            openExternalApp(url, userClicked: navigationAction.navigationType == .linkActivated,
                            isMainFrame: isMainFrame, from: webView)
            return decisionHandler(.cancel)
        }

        if navigationAction.navigationType == .linkActivated && isMainFrame {
            // ⌘+클릭은 항상 기본 브라우저로
            if navigationAction.modifierFlags.contains(.command) && (scheme == "http" || scheme == "https") {
                NSWorkspace.shared.open(url)
                return decisionHandler(.cancel)
            }
            if settings.openExternalLinksInBrowser && !isInternal(url, for: webView) {
                NSWorkspace.shared.open(url)
                return decisionHandler(.cancel)
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // 새 페이지: 알림 창 수와 '더 보지 않기'를 초기화
        if let id = site(for: webView)?.id {
            dialogCounts[id] = nil
            dialogsSuppressed.remove(id)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let site = site(for: webView), webView.url?.scheme?.hasPrefix("http") == true else { return }
        FaviconStore.shared.fetchIfNeeded(for: site, from: webView)
        if let query = pendingFormSearch.removeValue(forKey: site.id) {
            // 페이지 스크립트가 검색창을 그릴 시간을 조금 준다
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.runFormSearch(query, in: webView, siteID: site.id, retry: false)
            }
        }
    }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        showError(error, in: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showError(error, in: webView)
    }

    /// 웹뷰별 마지막 자동 새로고침 시각
    private var lastCrashReload: [ObjectIdentifier: Date] = [:]

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // 다시 불러온 직후 또 죽는 페이지는 무한히 새로 고치며 CPU 를 쓰지 않도록 자동 새로고침을 멈춘다
        // (⌘R·탭 메뉴·검색으로 다시 불러올 수 있음)
        let key = ObjectIdentifier(webView)
        if let last = lastCrashReload[key], Date().timeIntervalSince(last) < 10 { return }
        lastCrashReload[key] = Date()
        webView.reload()
    }

    private func showError(_ error: Error, in webView: WKWebView) {
        let nsError = error as NSError
        // 사용자가 취소했거나 정책으로 중단된 경우는 무시
        if nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && (nsError.code == 102 || nsError.code == 204) { return }

        // '다시 시도' 링크는 http(s) 주소만 (실패한 주소는 페이지가 정할 수 있으므로 그대로 믿지 않는다)
        let failing = (nsError.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap(URL.init(string:))
        let retryURL = [failing, site(for: webView)?.resolvedURL]
            .compactMap { $0 }
            .first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
        let message = Self.escapeHTML(nsError.localizedDescription)
        let retryLink = retryURL.map { "<a href=\"\(Self.escapeHTML($0.absoluteString))\">다시 시도</a>" } ?? ""
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><style>
        :root { color-scheme: light dark; }
        body { font: -apple-system-body; font-family: -apple-system; display:flex; height:100vh; margin:0;
               align-items:center; justify-content:center; text-align:center; color: #888; }
        h2 { color: CanvasText; font-weight:600; margin-bottom:6px; }
        a { display:inline-block; margin-top:16px; padding:6px 16px; border-radius:8px;
            background:#0a84ff; color:white; text-decoration:none; }
        </style></head><body><div>
        <h2>페이지를 불러올 수 없습니다</h2><div>\(message)</div>
        \(retryLink)</div></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    // MARK: - External apps

    /// 사용자가 링크를 눌렀을 때 바로 열어도 되는 스킴 (메일·전화는 열린 앱에서 다시 확인한다)
    private static let trustedExternalSchemes: Set<String> = ["mailto", "tel", "sms"]

    /// 웹 페이지가 다른 앱(zoommtg:, x-apple.systempreferences: 등)을 열려고 할 때.
    /// 사용자가 누르지 않았는데 광고 같은 하위 프레임이나 화면 뒤 탭에서 여는 것은 무시하고,
    /// 메일·전화 링크를 직접 누른 경우가 아니면 어느 앱을 여는지 묻는다.
    private func openExternalApp(_ url: URL, userClicked: Bool, isMainFrame: Bool, from webView: WKWebView) {
        guard let window, window.isVisible, webView === currentWebView,
              NSApp.isActive, window.isKeyWindow,                // 다른 앱을 쓰는 동안 페이지가 몰래 열지 못하게
              userClicked || isMainFrame,
              window.attachedSheet == nil,                       // 확인 창을 연달아 띄우지 못하게
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) else { return }

        let scheme = url.scheme?.lowercased() ?? ""
        if userClicked && Self.trustedExternalSchemes.contains(scheme) {
            NSWorkspace.shared.open(url)
            return
        }

        let appName = FileManager.default.displayName(atPath: appURL.path)
        let alert = NSAlert()
        alert.messageText = "‘\(appName)’ 앱을 여시겠습니까?"
        let source = webView.url?.host ?? "이 페이지"
        alert.informativeText = "\(source) 에서 다른 앱을 열려고 합니다.\n\(scheme):"
        alert.addButton(withTitle: "열기")
        alert.addButton(withTitle: "취소")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: - WKUIDelegate

    /// target="_blank" / window.open 링크 처리
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url, url.absoluteString != "about:blank" else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https":
            if settings.openExternalLinksInBrowser && !isInternal(url, for: webView) {
                NSWorkspace.shared.open(url)
            } else {
                webView.load(URLRequest(url: url))
            }
        case "about", "blob", "data":
            webView.load(URLRequest(url: url))
        case "file", "javascript", nil:
            break                                   // 로컬 파일·스크립트 주소는 열지 않는다
        default:
            // 앱 전용 스킴은 페이지 안 링크와 같은 규칙으로
            openExternalApp(url, userClicked: navigationAction.navigationType == .linkActivated,
                            isMainFrame: true, from: webView)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let alert = makeDialog(for: webView, frame: frame) else { return completionHandler() }
        alert.messageText = message
        alert.addButton(withTitle: "확인")
        presentDialog(alert, for: webView) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let alert = makeDialog(for: webView, frame: frame) else { return completionHandler(false) }
        alert.messageText = message
        alert.addButton(withTitle: "확인")
        alert.addButton(withTitle: "취소")
        presentDialog(alert, for: webView) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        guard let alert = makeDialog(for: webView, frame: frame) else { return completionHandler(nil) }
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "확인")
        alert.addButton(withTitle: "취소")
        presentDialog(alert, for: webView) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        // 화면 뒤 탭이 띄운 파일 선택 창에 지금 보고 있는 사이트의 것인 줄 알고 파일을 고르지 않게
        guard let window, window.isVisible, webView === currentWebView else { return completionHandler(nil) }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        let host = frame.securityOrigin.host
        if !host.isEmpty { panel.message = "\(host) 에 올릴 파일을 고르세요" }
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    // MARK: - JavaScript 알림 창

    /// 탭별로 지금 페이지에서 띄운 알림 창 수 / '더 보지 않기'를 고른 탭 (페이지를 새로 열면 초기화)
    private var dialogCounts: [UUID: Int] = [:]
    private var dialogsSuppressed = Set<UUID>()

    /// 페이지가 띄우려는 알림 창. 띄우지 않을 때는 nil:
    /// 화면 뒤 탭·숨긴 창에서 띄운 것(현재 사이트의 창으로 착각할 수 있음), '더 보지 않기'를 고른 페이지
    private func makeDialog(for webView: WKWebView, frame: WKFrameInfo) -> NSAlert? {
        guard let window, window.isVisible, webView === currentWebView,
              let id = site(for: webView)?.id, !dialogsSuppressed.contains(id) else { return nil }
        let count = (dialogCounts[id] ?? 0) + 1
        dialogCounts[id] = count
        let alert = NSAlert()
        alert.informativeText = Self.dialogSource(frame)
        if count > 1 {
            // 같은 페이지가 알림 창을 계속 띄워 앱을 못 쓰게 하는 것을 막는다
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "이 페이지의 알림 창 더 보지 않기"
        }
        return alert
    }

    private func presentDialog(_ alert: NSAlert, for webView: WKWebView,
                               completion: @escaping (NSApplication.ModalResponse) -> Void) {
        let id = site(for: webView)?.id
        presentAlert(alert) { [weak self] response in
            if alert.showsSuppressionButton, alert.suppressionButton?.state == .on, let id {
                self?.dialogsSuppressed.insert(id)
            }
            completion(response)
        }
    }

    /// 페이지가 띄운 알림 창에 보낸 사이트를 밝힌다 (화면 뒤 탭의 창을 현재 사이트의 것으로 착각하지 않게)
    private static func dialogSource(_ frame: WKFrameInfo) -> String {
        let host = frame.securityOrigin.host
        return host.isEmpty ? "" : "\(host) 페이지의 메시지"
    }

    private func presentAlert(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    // MARK: - Domain helpers

    /// 링크가 현재 탭 사이트와 같은 도메인(예: *.naver.com)인지 판단.
    private func isInternal(_ url: URL, for webView: WKWebView) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        guard let siteHost = site(for: webView)?.resolvedURL?.host?.lowercased() else { return true }
        // 다른 탭에 등록된 사이트도 내부로 취급
        let allBases = Set(settings.sites.compactMap { $0.resolvedURL?.host?.lowercased() }.map(Domain.base))
        let base = Domain.base(host)
        return base == Domain.base(siteHost) || allBases.contains(base)
    }

}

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
