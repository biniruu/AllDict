import SwiftUI
import Cocoa

enum SettingsTab {
    case general, sites, shortcuts, about
}

/// 설정창에서 보고 있는 탭 (창 밖에서 바꿀 수 있게 따로 둔다)
final class SettingsSelection: ObservableObject {
    @Published var tab: SettingsTab = .general
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let selection = SettingsSelection()

    init() {
        let hosting = NSHostingController(rootView: SettingsView(selection: selection))
        let window = NSWindow(contentViewController: hosting)
        window.title = "설정"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.moveToActiveSpace)
        super.init(window: window)
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func select(_ tab: SettingsTab) {
        selection.tab = tab
    }

    func windowWillClose(_ notification: Notification) {
        // 편집 중인 필드 내용 확정
        window?.makeFirstResponder(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var selection: SettingsSelection

    var body: some View {
        TabView(selection: $selection.tab) {
            GeneralSettingsView()
                .tabItem { Label("일반", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            SitesSettingsView()
                .tabItem { Label("웹사이트", systemImage: "globe") }
                .tag(SettingsTab.sites)
            ShortcutsSettingsView()
                .tabItem { Label("단축키", systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)
            AboutSettingsView()
                .tabItem { Label("정보", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        // '정보' 탭은 내용이 적어 창을 낮춘다
        .frame(width: 560, height: selection.tab == .about ? 360 : 500)
    }
}

// MARK: - 일반

struct GeneralSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var hotKeys = HotKeyManager.shared
    @ObservedObject private var history = SearchHistory.shared
    @State private var confirmClearHistory = false
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginMessage: String?
    private let initialPreferKorean = AppRelauncher.launchPreferKorean

    var body: some View {
        Form {
            Section("시작") {
                Toggle("로그인 시 자동 실행", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }))
                if let loginMessage {
                    HStack {
                        Text(loginMessage).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("시스템 설정 열기") { LoginItem.openSystemSettings() }
                            .controlSize(.small)
                    }
                }
                Toggle("앱을 실행할 때 창 열기", isOn: $settings.showWindowOnLaunch)
                Text("직접 실행할 때만 적용됩니다. 로그인 시 자동 실행되면 이 설정과 관계없이 창을 열지 않고 메뉴바 아이콘만 표시합니다.")
                    .settingsNote()
            }

            Section("표시") {
                Toggle("메뉴바에 아이콘 표시", isOn: $settings.showMenuBarIcon)
                    .disabled(settings.showMenuBarIcon && !settings.showDockIcon)
                Toggle("Dock에 아이콘 표시", isOn: $settings.showDockIcon)
                    .disabled(settings.showDockIcon && !settings.showMenuBarIcon)
                Text("창을 닫아도 앱은 종료되지 않고 메뉴바에서 계속 실행됩니다. 메뉴바 아이콘을 클릭하면 창 열기/닫기·설정·종료 메뉴가 나타납니다. \(settings.hotKey(for: .command(.hideWindow)).displayString) 는 앱을 종료하지 않고 창만 끕니다(Dock·⌘Tab 에서도 사라지고 메뉴바 아이콘만 남음). 두 아이콘을 모두 끌 수는 없습니다.")
                    .settingsNote()
            }

            Section("단축키") {
                Toggle("단축키로 빠른 검색창 열기", isOn: $settings.bubbleHotKeyEnabled)
                hotKeyRow(.global(.bubble))
                    .disabled(!settings.bubbleHotKeyEnabled)
                if let error = hotKeys.errors[.bubble], settings.bubbleHotKeyEnabled {
                    SettingsWarning(error)
                } else {
                    Text("어느 앱을 쓰고 있든 스팟라이트처럼 화면 위쪽 가운데에 검색창이 뜹니다. 검색하면 AllDict 창이 맨 앞에 나타나고, esc 를 누르면 닫힙니다.")
                        .settingsNote()
                }

                Toggle("단축키로 앱 열기/숨기기", isOn: $settings.hotKeyEnabled)
                hotKeyRow(.global(.window))
                    .disabled(!settings.hotKeyEnabled)
                if let error = hotKeys.errors[.window], settings.hotKeyEnabled {
                    SettingsWarning(error)
                }

                Text("단축키 버튼을 클릭한 뒤 원하는 키 조합을 누르세요. ⌘, ⌃, ⌥ 중 하나 이상을 포함해야 합니다(⇧Space 는 예외). Esc: 취소, 초기화: 기본 단축키로 되돌리기. 다른 단축키는 ‘단축키’ 탭에서 바꿀 수 있습니다.")
                    .settingsNote()
            }

            Section("검색 기록") {
                Picker("보관 기간", selection: $settings.historyRetention) {
                    ForEach(HistoryRetention.allCases) { retention in
                        Text(retention.title).tag(retention)
                    }
                }
                Text("검색창에서 검색한 검색어를 최대 \(SearchHistory.maxCount)개까지 이 Mac에만 저장합니다. 기간을 줄이면 지난 기록은 바로 삭제됩니다.")
                    .settingsNote()
                LabeledContent("저장된 검색어 \(history.entries.count)개") {
                    Button("모두 지우기…") { confirmClearHistory = true }
                        .disabled(history.entries.isEmpty)
                }
            }

            Section("로그인") {
                Toggle("앱을 다시 실행해도 로그인 유지", isOn: $settings.keepLoginAcrossLaunches)
                    .onChange(of: settings.keepLoginAcrossLaunches) { enabled in
                        if enabled {
                            SessionCookieKeeper.shared.saveNow()
                        } else {
                            SessionCookieKeeper.shared.deleteSavedCookies()
                        }
                    }
                Text("사이트에서 ‘로그인 상태 유지’를 선택하지 않아도, 등록된 사이트의 로그인 정보(세션 쿠키)를 이 Mac에만 저장해 다음 실행 때 복원합니다. 사이트에서 로그아웃하면 함께 지워집니다.")
                    .settingsNote()
            }

            Section("웹페이지") {
                Toggle("다른 사이트로 연결되는 링크는 기본 브라우저에서 열기", isOn: $settings.openExternalLinksInBrowser)
                Toggle("시스템 언어와 관계없이 웹페이지를 한국어로 표시", isOn: $settings.preferKoreanContent)
                if settings.preferKoreanContent != initialPreferKorean {
                    HStack {
                        Text("언어 변경은 앱을 다시 시작하면 적용됩니다.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("지금 다시 시작") { AppRelauncher.relaunch() }
                            .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .alert("검색 기록을 모두 지울까요?", isPresented: $confirmClearHistory) {
            Button("모두 지우기", role: .destructive) { history.removeAll() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("지운 검색 기록은 되돌릴 수 없습니다.")
        }
        .onAppear(perform: refreshLoginState)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginState()
        }
    }

    private func refreshLoginState() {
        launchAtLogin = LoginItem.isEnabled || LoginItem.requiresApproval
        loginMessage = LoginItem.requiresApproval
            ? "시스템 설정 > 일반 > 로그인 항목에서 허용해 주세요." : nil
    }

    /// [단축키 버튼] [초기화]
    private func hotKeyRow(_ id: ShortcutID) -> some View {
        LabeledContent("단축키") {
            HStack(spacing: 8) {
                HotKeyRecorderView(id: id, hotKey: settings.hotKey(for: id))
                    .frame(width: 170)
                Button("초기화") { ShortcutAlert.reset(id) }
                    .disabled(settings.isDefaultHotKey(id))
                    .help("기본 단축키(\(id.defaultHotKey.displayString))로 되돌리기")
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            refreshLoginState()
        } catch {
            refreshLoginState()
            loginMessage = "설정을 변경하지 못했습니다: \(error.localizedDescription)"
        }
    }
}

// MARK: - 웹사이트

struct SitesSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var selection: UUID?
    @State private var editing: SiteDraft?
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("탭으로 표시할 웹사이트입니다. 목록 순서가 탭 순서가 되며, 처음 9개는 ⌘1 ~ ⌘9 로 이동할 수 있습니다.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("\(AppSettings.siteLimitMessage) (현재 \(settings.sites.count)개)")
                .font(.callout)
                .foregroundStyle(settings.canAddSite ? Color.secondary : Color.orange)

            List(selection: $selection) {
                ForEach(Array(settings.sites.enumerated()), id: \.element.id) { index, site in
                    HStack(spacing: 10) {
                        Text(index < 9 ? "⌘\(index + 1)" : "")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 28, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(site.name)
                            Text(site.url).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(site.id)
                    .contextMenu {
                        Button("편집…") { edit(site) }
                        Button("삭제", role: .destructive) { remove(site.id) }
                            .disabled(!settings.canRemoveSite)
                    }
                }
                .onMove { from, to in settings.sites.move(fromOffsets: from, toOffset: to) }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack(spacing: 6) {
                Button { editing = SiteDraft(site: nil) } label: {
                    Image(systemName: "plus")
                }
                .help(settings.canAddSite ? "웹사이트 추가" : AppSettings.siteLimitMessage)
                .disabled(!settings.canAddSite)
                Button { if let selection { remove(selection) } } label: {
                    Image(systemName: "minus")
                }
                .help("선택한 웹사이트 삭제")
                .disabled(selection == nil || !settings.canRemoveSite)

                Divider().frame(height: 16)

                Button { move(by: -1) } label: { Image(systemName: "arrow.up") }
                    .help("위로 이동")
                    .disabled(!canMove(by: -1))
                Button { move(by: 1) } label: { Image(systemName: "arrow.down") }
                    .help("아래로 이동")
                    .disabled(!canMove(by: 1))

                Button("편집…") {
                    if let site = selection.flatMap(settings.site(withID:)) { edit(site) }
                }
                .disabled(selection == nil)

                Spacer()

                Button("기본값으로 복원") { confirmReset = true }
            }
        }
        .padding(20)
        .sheet(item: $editing) { draft in
            SiteEditorView(draft: draft) { name, url, searchURL in
                if let newID = settings.saveSite(id: draft.siteID, name: name, url: url, searchURL: searchURL) {
                    selection = newID
                }
            }
        }
        .alert("기본 웹사이트로 복원할까요?", isPresented: $confirmReset) {
            Button("복원", role: .destructive) { settings.resetSitesToDefault(); selection = nil }
            Button("취소", role: .cancel) {}
        } message: {
            Text("추가한 웹사이트가 모두 삭제되고 기본 3개 사전만 남습니다.")
        }
    }

    private func edit(_ site: Site) {
        editing = SiteDraft(site: site)
    }

    private func remove(_ id: UUID) {
        guard settings.canRemoveSite else { return }
        settings.removeSite(id)
        if selection == id { selection = nil }
    }

    private func canMove(by delta: Int) -> Bool {
        guard let index = settings.sites.firstIndex(where: { $0.id == selection }) else { return false }
        return settings.sites.indices.contains(index + delta)
    }

    private func move(by delta: Int) {
        guard canMove(by: delta), let index = settings.sites.firstIndex(where: { $0.id == selection }) else { return }
        settings.sites.swapAt(index, index + delta)
    }
}

/// 추가/편집 시트에 넘기는 값. `id` 는 시트 식별용, `siteID` 가 nil 이면 새 사이트.
struct SiteDraft: Identifiable {
    let id = UUID()
    var siteID: UUID?
    var name: String
    var url: String
    var searchURL: String

    /// site 가 nil 이면 새 사이트를 추가하는 빈 값
    init(site: Site?) {
        siteID = site?.id
        name = site?.name ?? ""
        url = site?.url ?? ""
        searchURL = site?.searchURL ?? ""
    }
}

struct SiteEditorView: View {
    let draft: SiteDraft
    /// (이름, 주소, 검색 주소 — nil 이면 자동)
    let onSave: (String, String, String?) -> Void
    /// AppKit 시트로 띄웠을 때 닫기용 (SwiftUI 시트에서는 nil)
    var onClose: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = AppSettings.shared
    @State private var name: String
    @State private var url: String
    @State private var searchURL: String

    init(draft: SiteDraft, onSave: @escaping (String, String, String?) -> Void, onClose: (() -> Void)? = nil) {
        self.draft = draft
        self.onSave = onSave
        self.onClose = onClose
        _name = State(initialValue: draft.name)
        _url = State(initialValue: draft.url)
        _searchURL = State(initialValue: draft.searchURL)
    }

    private var autoSearchTemplate: String? {
        normalizedURL.flatMap { SiteSearch.knownTemplate(for: $0) }
    }

    /// 시트를 연 뒤에 다른 창에서 한도를 채운 경우
    private var limitReached: Bool { draft.siteID == nil && !settings.canAddSite }

    private var searchURLValid: Bool { SiteSearch.isValidTemplate(searchURL) }

    private var normalizedURL: String? { AppSettings.normalizeURL(url) }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.siteID == nil ? "웹사이트 추가" : "웹사이트 편집").font(.headline)

            Form {
                TextField("탭 이름", text: $name, prompt: Text("예: 일본어사전"))
                TextField("주소", text: $url, prompt: Text("예: https://ja.dict.naver.com/"))
                TextField("검색 주소", text: $searchURL,
                          prompt: Text(autoSearchTemplate ?? "비우면 페이지의 검색창을 사용"))
            }
            .formStyle(.columns)

            Text(autoSearchTemplate != nil
                 ? "검색 주소를 비워 두면 위의 주소 형식이 자동으로 쓰입니다."
                 : "검색 주소는 선택 사항입니다. 검색어 자리에 {query} 를 넣으세요. 예: https://example.com/search?q={query}\n비워 두면 페이지 안의 검색창을 찾아 검색합니다.")
                .settingsNote()

            if !searchURLValid {
                Label("검색 주소는 http(s) 주소이고 {query} 를 포함해야 합니다.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }

            if !url.isEmpty && normalizedURL == nil {
                Label("올바른 웹 주소가 아닙니다.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }

            if draft.siteID == nil {
                Label(AppSettings.siteLimitMessage, systemImage: limitReached ? "exclamationmark.triangle" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(limitReached ? Color.orange : Color.secondary)
            }

            HStack {
                Spacer()
                Button("취소", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button(draft.siteID == nil ? "추가" : "저장") {
                    guard let normalized = normalizedURL else { return }
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = trimmedName.isEmpty
                        ? (URL(string: normalized)?.host ?? normalized) : trimmedName
                    let trimmedSearch = searchURL.trimmingCharacters(in: .whitespaces)
                    onSave(finalName, normalized, trimmedSearch.isEmpty ? nil : trimmedSearch)
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(normalizedURL == nil || !searchURLValid || limitReached)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

/// 설정 항목 아래의 주황색 경고 글
struct SettingsWarning: View {
    let message: String
    init(_ message: String) { self.message = message }

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// 설정 항목 아래의 회색 설명 글 (길면 줄바꿈)
    func settingsNote() -> some View {
        font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
