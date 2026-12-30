import Cocoa

/// 화면 상단 메뉴바 아이콘. 클릭(왼쪽·오른쪽 모두)하면 메뉴가 열린다.
///
///   AllDict 열기 / AllDict 닫기   ← 창 토글
///   AllDict 1.7.0 (13)            ← 버전 (선택 불가)
///   새 버전 받기 (1.8.0)…          ← 새 버전이 있을 때만
///   ─────────
///   설정…                ⌘,       ← 설정에서 바꾼 단축키로 표시
///   ─────────
///   AllDict 종료
final class StatusBarController: NSObject, NSMenuDelegate {
    /// "열기/닫기" 메뉴: 창 토글
    var onToggleWindow: (() -> Void)?
    /// 지금 창이 화면 맨 앞에 보이는지 (메뉴 제목을 "열기"/"닫기" 로 바꾸는 데 사용)
    var isWindowInFront: (() -> Bool)?
    var onOpenSettings: (() -> Void)?

    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private let toggleItem = NSMenuItem(title: "", action: #selector(toggleWindow), keyEquivalent: "")
    private let settingsItem = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: "")
    private let versionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let updateItem = NSMenuItem(title: "", action: #selector(openDownloadPage), keyEquivalent: "")

    var button: NSStatusBarButton? { statusItem?.button }
    static var iconPointSize: CGFloat = 16
    /// 테스트용
    var statusMenu: NSMenu { menu }

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false

        toggleItem.target = self
        menu.addItem(toggleItem)
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        updateItem.target = self
        updateItem.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        menu.addItem(updateItem)
        menu.addItem(.separator())

        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)
        menu.addItem(.separator())

        // 진짜 종료 (⌘Q 는 창 닫기로 바뀌었으므로 단축키 없음)
        let quit = NSMenuItem(title: "\(AppInfo.displayName) 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
        refreshItems()
    }

    func setVisible(_ visible: Bool) {
        if visible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = item.button {
                // 기본 크기는 다른 앱 아이콘보다 작아 보여서 키운다
                let size = NSImage.SymbolConfiguration(pointSize: Self.iconPointSize, weight: .regular)
                let image = (NSImage(systemSymbolName: "character.book.closed", accessibilityDescription: "사전")
                    ?? NSImage(systemSymbolName: "book.closed", accessibilityDescription: "사전"))?
                    .withSymbolConfiguration(size)
                image?.isTemplate = true
                button.image = image
                button.toolTip = AppInfo.displayName
            }
            item.menu = menu          // 클릭하면 메뉴
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { refreshItems() }

    private func refreshItems() {
        let name = AppInfo.displayName
        toggleItem.title = (isWindowInFront?() ?? false) ? "\(name) 닫기" : "\(name) 열기"
        settingsItem.setShortcut(AppSettings.shared.hotKey(for: .command(.openSettings)))
        versionItem.title = "\(name) \(AppInfo.version ?? "?") (\(AppInfo.build ?? "?"))"
        let newVersion = UpdateChecker.shared.availableVersion
        updateItem.title = "새 버전 받기 (\(newVersion ?? ""))…"
        updateItem.isHidden = newVersion == nil
    }

    @objc private func toggleWindow() { onToggleWindow?() }
    @objc private func openSettings() { onOpenSettings?() }
    @objc private func openDownloadPage() { UpdateChecker.shared.openDownloadPage() }
}
