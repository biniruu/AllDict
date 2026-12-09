import Cocoa
import WebKit
import Combine

private extension NSToolbarItem.Identifier {
    static let back = NSToolbarItem.Identifier("back")
    static let forward = NSToolbarItem.Identifier("forward")
    static let reload = NSToolbarItem.Identifier("reload")
    static let home = NSToolbarItem.Identifier("home")
    static let tabs = NSToolbarItem.Identifier("tabs")
    static let settings = NSToolbarItem.Identifier("settings")
}

/// 사이트별 WKWebView 를 탭(세그먼트 컨트롤)으로 전환하며 보여주는 메인 창.
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate,
    NSToolbarItemValidation, NSMenuItemValidation, WKNavigationDelegate, WKUIDelegate {

    var onOpenSettings: (() -> Void)?

    private let settings = AppSettings.shared
    private var webViews: [UUID: WKWebView] = [:]
    private var loadedURLs: [UUID: String] = [:]
    private(set) var currentSiteID: UUID?

    private let container = NSView()
    private let progressBar = ProgressLine()
    private let tabControl = NSSegmentedControl()
    private var observations: [NSKeyValueObservation] = []
    private var cancellables = Set<AnyCancellable>()

    private var currentWebView: WKWebView? {
        currentSiteID.flatMap { webViews[$0] }
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.minSize = NSSize(width: 480, height: 360)
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.moveToActiveSpace)
        super.init(window: window)

        window.delegate = self
        setupContent(in: window)
        setupToolbar(in: window)

        window.center()
        window.setFrameAutosaveName("MainWindow")

        rebuildTabs(settings.sites)
        let initial = settings.lastSelectedSiteID.flatMap { id in settings.sites.first { $0.id == id } }
            ?? settings.sites.first
        if let initial { select(siteID: initial.id) }

        settings.$sites
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] sites in self?.sitesDidChange(sites) }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Layout

    private func setupContent(in window: NSWindow) {
        let content = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(container)
        content.addSubview(progressBar)
        window.contentView = content

        // 웹 콘텐츠는 툴바 아래(안전 영역)부터 배치
        let guide = content.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: guide.topAnchor),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            progressBar.topAnchor.constraint(equalTo: guide.topAnchor),
            progressBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 2),
        ])
    }

    private func setupToolbar(in window: NSWindow) {
        tabControl.segmentStyle = .automatic
        tabControl.trackingMode = .selectOne
        tabControl.target = self
        tabControl.action = #selector(tabControlChanged(_:))
        tabControl.setContentHuggingPriority(.required, for: .horizontal)

        let toolbar = NSToolbar(identifier: "MainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifier = .tabs
        window.toolbar = toolbar
        window.toolbarStyle = .unified
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.back, .forward, .reload, .home, .flexibleSpace, .tabs, .flexibleSpace, .settings]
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
        case .reload: return button("새로 고침", "arrow.clockwise", #selector(reloadPage(_:)))
        case .home: return button("처음 페이지", "house", #selector(goHome(_:)))
        case .settings: return button("설정", "gearshape", #selector(openSettings(_:)))
        case .tabs:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "사이트"
            item.view = tabControl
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

    // MARK: - Tabs

    private func rebuildTabs(_ sites: [Site]) {
        tabControl.segmentCount = sites.count
        for (i, site) in sites.enumerated() {
            tabControl.setLabel(site.name, forSegment: i)
            tabControl.setWidth(0, forSegment: i)
            tabControl.setToolTip(site.url, forSegment: i)
        }
        if let id = currentSiteID, let index = sites.firstIndex(where: { $0.id == id }) {
            tabControl.selectedSegment = index
        }
        tabControl.sizeToFit()
        tabControl.invalidateIntrinsicContentSize()
    }

    private func sitesDidChange(_ sites: [Site]) {
        let ids = Set(sites.map(\.id))
        // 삭제된 사이트의 웹뷰 정리
        for (id, webView) in webViews where !ids.contains(id) {
            webView.stopLoading()
            webView.removeFromSuperview()
            webViews[id] = nil
            loadedURLs[id] = nil
        }
        // 주소가 바뀐 사이트는 새 주소로 이동
        for site in sites {
            if let webView = webViews[site.id], loadedURLs[site.id] != site.url, let url = site.resolvedURL {
                loadedURLs[site.id] = site.url
                webView.load(URLRequest(url: url))
            }
        }
        rebuildTabs(sites)
        if let id = currentSiteID, ids.contains(id) {
            select(siteID: id)
        } else if let first = sites.first {
            select(siteID: first.id)
        }
    }

    @objc private func tabControlChanged(_ sender: NSSegmentedControl) {
        let index = sender.selectedSegment
        guard settings.sites.indices.contains(index) else { return }
        select(siteID: settings.sites[index].id)
    }

    func select(siteID: UUID) {
        guard let site = settings.sites.first(where: { $0.id == siteID }) else { return }
        currentSiteID = siteID
        settings.lastSelectedSiteID = siteID

        let webView = webView(for: site)
        for (id, view) in webViews { view.isHidden = (id != siteID) }

        if let index = settings.sites.firstIndex(where: { $0.id == siteID }) {
            tabControl.selectedSegment = index
        }
        window?.title = site.name
        observe(webView)
        window?.makeFirstResponder(webView)
        window?.toolbar?.validateVisibleItems()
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

    private func webView(for site: Site) -> WKWebView {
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
        if #available(macOS 13.3, *) { webView.isInspectable = true }

        container.addSubview(webView)
        webViews[site.id] = webView
        loadedURLs[site.id] = site.url
        if let url = site.resolvedURL {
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
        guard let id = currentSiteID, let site = settings.sites.first(where: { $0.id == id }),
              let url = site.resolvedURL else { return }
        currentWebView?.load(URLRequest(url: url))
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

        // mailto:, tel:, 앱 전용 스킴 등은 시스템에 맡긴다
        if !["http", "https", "about", "blob", "data", "file"].contains(scheme) {
            NSWorkspace.shared.open(url)
            return decisionHandler(.cancel)
        }

        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if navigationAction.navigationType == .linkActivated && isMainFrame {
            // ⌘+클릭은 항상 기본 브라우저로
            if navigationAction.modifierFlags.contains(.command) {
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

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        showError(error, in: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showError(error, in: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    private func showError(_ error: Error, in webView: WKWebView) {
        let nsError = error as NSError
        // 사용자가 취소했거나 정책으로 중단된 경우는 무시
        if nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && (nsError.code == 102 || nsError.code == 204) { return }

        let failing = (nsError.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
            ?? site(for: webView)?.url ?? ""
        let message = nsError.localizedDescription
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
        let safeURL = failing.replacingOccurrences(of: "\"", with: "%22")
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
        <a href="\(safeURL)">다시 시도</a></div></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: - WKUIDelegate

    /// target="_blank" / window.open 링크 처리
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url, url.absoluteString != "about:blank" else { return nil }
        if settings.openExternalLinksInBrowser && !isInternal(url, for: webView) {
            NSWorkspace.shared.open(url)
        } else {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "확인")
        presentAlert(alert) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "확인")
        alert.addButton(withTitle: "취소")
        presentAlert(alert) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "확인")
        alert.addButton(withTitle: "취소")
        presentAlert(alert) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        guard let window else { return completionHandler(nil) }
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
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
        let allBases = Set(settings.sites.compactMap { $0.resolvedURL?.host?.lowercased() }.map(Self.baseDomain))
        let base = Self.baseDomain(host)
        return base == Self.baseDomain(siteHost) || allBases.contains(base)
    }

    static func baseDomain(_ host: String) -> String {
        let parts = host.split(separator: ".")
        guard parts.count > 2 else { return host }
        let secondLevel: Set<String> = ["co", "or", "go", "ac", "ne", "re", "com", "net", "org", "gov", "edu"]
        let tld = parts[parts.count - 1]
        let sld = String(parts[parts.count - 2])
        if tld.count == 2 && secondLevel.contains(sld) && parts.count >= 3 {
            return parts.suffix(3).joined(separator: ".")
        }
        return parts.suffix(2).joined(separator: ".")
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
