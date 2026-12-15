import SwiftUI

// MARK: - 단축키

/// 설정창 '단축키' 탭: 앱에서 쓸 수 있는 키보드 단축키를 보고, 바꾸고, 기본값으로 되돌린다
struct ShortcutsSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var hotKeys = HotKeyManager.shared
    @State private var confirmResetAll = false

    private var allDefault: Bool { ShortcutID.allCases.allSatisfy(settings.isDefaultHotKey) }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("모두 초기화…") { confirmResetAll = true }
                        .disabled(allDefault)
                } label: {
                    Text("단축키 변경")
                    Text("버튼을 클릭한 뒤 원하는 키 조합을 누르세요. ⌘, ⌃, ⌥ 중 하나 이상이나 F1~F20 키가 필요합니다. esc 를 누르면 취소합니다. 바꾼 단축키 옆의 ↺ 를 누르면 그 단축키만 기본값으로 되돌립니다.")
                        .settingsNote()
                }
            }

            Section {
                globalShortcutRow("AllDict 창 열기/숨기기", slot: .window, enabled: settings.hotKeyEnabled)
            } header: {
                Text("어디서나 (전역 단축키)")
            } footer: {
                Text("다른 앱을 쓰는 중에도 동작합니다. 창이 열리면 바로 검색어를 입력할 수 있습니다.")
                    .sectionFooterNote()
            }

            Section {
                globalShortcutRow("빠른 검색창 열기/닫기 (어디서나)", slot: .bubble, enabled: settings.bubbleHotKeyEnabled)
                ShortcutRow("검색할 탭 바꾸기", keys: ["⌘", "1~9"], note: "앱 창은 그대로")
                ShortcutRow("검색", keys: ["↩"], note: "또는 돋보기 버튼")
                ShortcutRow("빠른 검색창 닫기", keys: ["esc"], note: "또는 바깥 클릭")
            } header: {
                Text("빠른 검색창")
            } footer: {
                Text("스팟라이트처럼 화면 위쪽 가운데에 뜹니다. 어느 앱을 쓰고 있든, AllDict 창이 열려 있든 닫혀 있든 같은 검색창이 뜨고, 검색하면 AllDict 창이 맨 앞에 나타납니다.")
                    .sectionFooterNote()
            }

            Section("검색") {
                commandRow(.focusSearch)
                ShortcutRow("검색 실행", keys: ["↩"], note: "검색창에서")
                ShortcutRow("검색어 지우기", keys: ["esc"], note: "검색창에서")
            }

            Section {
                ForEach(Array(settings.sites.prefix(9).enumerated()), id: \.element.id) { index, site in
                    ShortcutRow("\(site.name) 탭으로 이동", keys: ["⌘", "\(index + 1)"])
                }
                commandRow(.nextTab)
                commandRow(.previousTab)
                commandRow(.toggleSidebar)
            } header: {
                Text("탭")
            } footer: {
                if settings.sites.count > 9 {
                    Text("숫자 단축키는 사이드바 위에서부터 9번째 탭까지 쓸 수 있습니다.")
                        .sectionFooterNote()
                }
            }

            Section {
                commandRow(.back)
                commandRow(.forward)
                commandRow(.reload)
                commandRow(.home)
                commandRow(.zoomIn)
                commandRow(.zoomOut)
                commandRow(.actualSize)
                ShortcutRow("링크를 기본 브라우저에서 열기", keys: ["⌘", "클릭"])
            } header: {
                Text("페이지")
            } footer: {
                Text("초기화(검색어 삭제, 모든 탭을 처음 페이지로)는 툴바 오른쪽 버튼이나 보기 메뉴에서 실행합니다.")
                    .sectionFooterNote()
            }

            Section("창") {
                commandRow(.showWindow)
                commandRow(.hideWindow, note: "앱은 메뉴바에서 계속 실행")
                ShortcutRow("AllDict 창 열기/닫기", note: "메뉴바 아이콘 클릭 › 열기/닫기")
                commandRow(.minimize)
                commandRow(.fullScreen)
                commandRow(.hideApp)
                commandRow(.hideOthers)
                commandRow(.openSettings)
                ShortcutRow("AllDict 종료", note: "메뉴바 아이콘 클릭 › 종료")
            }

            Section {
                ShortcutRow("실행 취소", keys: ["⌘", "Z"])
                ShortcutRow("실행 복귀", keys: ["⇧", "⌘", "Z"])
                ShortcutRow("오려두기", keys: ["⌘", "X"])
                ShortcutRow("복사하기", keys: ["⌘", "C"])
                ShortcutRow("붙여넣기", keys: ["⌘", "V"])
                ShortcutRow("모두 선택", keys: ["⌘", "A"])
            } header: {
                Text("편집")
            } footer: {
                Text("편집 단축키와 탭 번호(⌘1~⌘9)는 바꿀 수 없습니다.")
                    .sectionFooterNote()
            }
        }
        .formStyle(.grouped)
        .alert("모든 단축키를 초기화할까요?", isPresented: $confirmResetAll) {
            Button("초기화", role: .destructive) { settings.resetAllHotKeys() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("바꾼 단축키가 모두 기본값으로 돌아갑니다. 전역 단축키도 포함됩니다.")
        }
    }

    private func commandRow(_ command: MenuCommand, note: String? = nil) -> some View {
        EditableShortcutRow(title: command.title, note: note, id: .command(command))
    }

    /// 전역 단축키 한 줄: 켜져 있으면 바꿀 수 있고, 꺼져 있으면 안내
    @ViewBuilder
    private func globalShortcutRow(_ title: String, slot: HotKeyManager.Slot, enabled: Bool) -> some View {
        if enabled {
            EditableShortcutRow(title: title, note: nil, id: .global(slot))
            if let error = hotKeys.errors[slot] { SettingsWarning(error) }
        } else {
            ShortcutRow(title, note: "꺼짐 — 일반 탭에서 켜면 키를 바꿀 수 있습니다")
        }
    }
}

/// 바꿀 수 있는 단축키 한 줄: 설명 ……… [↺] [⌘L]
private struct EditableShortcutRow: View {
    let title: String
    let note: String?
    let id: ShortcutID
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 12)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            if !settings.isDefaultHotKey(id) {
                Button { ShortcutAlert.reset(id) } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help("기본 단축키(\(id.defaultHotKey.displayString))로 되돌리기")
                .accessibilityLabel("\(title) 단축키 초기화")
            }
            HotKeyRecorderView(id: id, hotKey: settings.hotKey(for: id))
                .frame(width: 150)
        }
    }
}

private extension View {
    /// 섹션 아래의 회색 설명 글 (왼쪽 정렬)
    func sectionFooterNote() -> some View {
        font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 한 줄: 설명 ……… [⌘] [L]
private struct ShortcutRow: View {
    let title: String
    let keys: [String]
    let note: String?

    init(_ title: String, keys: [String] = [], note: String? = nil) {
        self.title = title
        self.keys = keys
        self.note = note
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 12)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            if !keys.isEmpty {
                HStack(spacing: 3) {
                    ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                        KeyCap(key)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(keys.joined(separator: " "))
            }
        }
    }
}

/// 키보드 키 모양
private struct KeyCap: View {
    let label: String
    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .frame(minWidth: 22, minHeight: 20)
            .padding(.horizontal, label.count > 1 ? 5 : 0)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor))
            )
            .shadow(color: .black.opacity(0.12), radius: 0, x: 0, y: 1)
    }
}
