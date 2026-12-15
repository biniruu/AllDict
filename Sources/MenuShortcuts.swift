import Cocoa
import Carbon.HIToolbox

/// 설정에서 단축키를 바꿀 수 있는 메뉴 명령. rawValue 는 저장 키이므로 바꾸지 않는다.
/// (복사·붙여넣기 같은 편집 명령과 탭 번호 ⌘1~⌘9 는 고정)
enum MenuCommand: String, CaseIterable {
    case focusSearch, nextTab, previousTab, toggleSidebar
    case back, forward, reload, home, zoomIn, zoomOut, actualSize
    case showWindow, hideWindow, minimize, fullScreen, hideApp, hideOthers, openSettings

    /// 설정창에 보이는 이름
    var title: String {
        let app = AppInfo.displayName
        switch self {
        case .focusSearch: return "검색창으로 이동"
        case .nextTab: return "다음 탭"
        case .previousTab: return "이전 탭"
        case .toggleSidebar: return "사이드바 보기/가리기"
        case .back: return "뒤로"
        case .forward: return "앞으로"
        case .reload: return "새로 고침"
        case .home: return "처음 페이지로"
        case .zoomIn: return "확대"
        case .zoomOut: return "축소"
        case .actualSize: return "실제 크기"
        case .showWindow: return "\(app) 창 보기"
        case .hideWindow: return "\(app) 창 끄기"
        case .minimize: return "최소화"
        case .fullScreen: return "전체 화면"
        case .hideApp: return "\(app) 가리기"
        case .hideOthers: return "기타 앱 가리기"
        case .openSettings: return "설정 열기"
        }
    }

    var defaultHotKey: HotKey {
        switch self {
        case .focusSearch: return HotKey(kVK_ANSI_L, cmdKey)
        case .nextTab: return HotKey(kVK_Tab, controlKey)
        case .previousTab: return HotKey(kVK_Tab, controlKey | shiftKey)
        case .toggleSidebar: return HotKey(kVK_ANSI_S, controlKey | cmdKey)
        case .back: return HotKey(kVK_ANSI_LeftBracket, cmdKey)
        case .forward: return HotKey(kVK_ANSI_RightBracket, cmdKey)
        case .reload: return HotKey(kVK_ANSI_R, cmdKey)
        case .home: return HotKey(kVK_ANSI_H, shiftKey | cmdKey)
        case .zoomIn: return HotKey(kVK_ANSI_Equal, cmdKey, label: "+")
        case .zoomOut: return HotKey(kVK_ANSI_Minus, cmdKey)
        case .actualSize: return HotKey(kVK_ANSI_0, cmdKey)
        case .showWindow: return HotKey(kVK_ANSI_0, optionKey | cmdKey)
        case .hideWindow: return HotKey(kVK_ANSI_Q, cmdKey)
        case .minimize: return HotKey(kVK_ANSI_M, cmdKey)
        case .fullScreen: return HotKey(kVK_ANSI_F, controlKey | cmdKey)
        case .hideApp: return HotKey(kVK_ANSI_H, cmdKey)
        case .hideOthers: return HotKey(kVK_ANSI_H, optionKey | cmdKey)
        case .openSettings: return HotKey(kVK_ANSI_Comma, cmdKey)
        }
    }

    /// 기본 단축키일 때 함께 동작하는 같은 글자의 다른 키 (⇧⌘= 로 누르는 ⌘+, 숫자 키패드)
    var defaultAliases: [HotKey] {
        switch self {
        case .zoomIn: return [HotKey(kVK_ANSI_Equal, shiftKey | cmdKey), HotKey(kVK_ANSI_KeypadPlus, cmdKey, label: "+")]
        case .zoomOut: return [HotKey(kVK_ANSI_KeypadMinus, cmdKey, label: "-")]
        case .actualSize: return [HotKey(kVK_ANSI_Keypad0, cmdKey, label: "0")]
        default: return []
        }
    }
}

/// 설정에서 바꿀 수 있는 모든 단축키: 전역 단축키와 메뉴 명령
enum ShortcutID: Hashable {
    case global(HotKeyManager.Slot)
    case command(MenuCommand)

    static let allCases: [ShortcutID] =
        HotKeyManager.Slot.allCases.map(ShortcutID.global) + MenuCommand.allCases.map(ShortcutID.command)

    var title: String {
        switch self {
        case .global(let slot): return slot.title
        case .command(let command): return command.title
        }
    }

    var defaultHotKey: HotKey {
        switch self {
        case .global(.window): return .default
        case .global(.bubble): return .bubbleDefault
        case .command(let command): return command.defaultHotKey
        }
    }

    /// ⇧Space 는 전역 단축키에만 허용 (앱 안에서는 검색어 입력을 방해함)
    var allowsShiftSpace: Bool {
        if case .global = self { return true }
        return false
    }
}

/// 바꿀 수 없는 단축키
enum FixedShortcut {
    /// 이 키 조합을 쓰는 고정 단축키의 이름. 없으면 nil
    static func title(for hotKey: HotKey) -> String? {
        if hotKey.modifiers == UInt32(cmdKey),
           SearchBubbleController.digitKeys[UInt16(truncatingIfNeeded: hotKey.keyCode)] != nil {
            return "탭 번호로 이동"
        }
        return editing.first { $0.hotKey.matches(hotKey) }?.title
    }

    private static let editing: [(hotKey: HotKey, title: String)] = [
        (HotKey(kVK_ANSI_Z, cmdKey), "실행 취소"),
        (HotKey(kVK_ANSI_Z, shiftKey | cmdKey), "실행 복귀"),
        (HotKey(kVK_ANSI_X, cmdKey), "오려두기"),
        (HotKey(kVK_ANSI_C, cmdKey), "복사하기"),
        (HotKey(kVK_ANSI_V, cmdKey), "붙여넣기"),
        (HotKey(kVK_ANSI_A, cmdKey), "모두 선택"),
    ]
}

/// 메뉴 항목에 현재 단축키를 붙이고, 사용자가 바꾼 단축키를 처리한다.
///
/// 기본 단축키는 메뉴가 직접 처리한다. 바꾼 단축키는 ⌘ 없이 ⌃·⌥·F키만 쓸 수도 있는데, 메뉴는 글자로
/// 비교하므로 한글 입력 상태나 글자 입력 중에 놓칠 수 있다 → 키 위치(키 코드)로 비교해 먼저 실행한다.
final class MenuShortcuts {
    private let settings = AppSettings.shared
    private var items: [MenuCommand: NSMenuItem] = [:]
    /// 단축키를 바꾸기 전의 메뉴 항목 상태 (기본값으로 되돌릴 때 사용)
    private var originals: [MenuCommand: [(item: NSMenuItem, key: String, modifiers: NSEvent.ModifierFlags)]] = [:]
    private var monitor: Any?

    /// 메뉴 항목을 명령에 연결하고 기본 단축키를 붙인다. 바꾼 단축키는 메뉴를 다 만든 뒤 apply 로 반영
    func bind(_ item: NSMenuItem, to command: MenuCommand) {
        items[command] = item
        originals[command] = nil
        item.setShortcut(command.defaultHotKey)
    }

    /// 현재 설정을 메뉴 항목에 반영
    func apply(_ commands: [MenuCommand] = MenuCommand.allCases) {
        for command in commands {
            guard let item = items[command] else { continue }
            if settings.isDefaultHotKey(.command(command)) {
                originals.removeValue(forKey: command)?.forEach {
                    $0.item.keyEquivalent = $0.key
                    $0.item.keyEquivalentModifierMask = $0.modifiers
                }
                continue
            }
            // 같은 동작의 숨은 항목(확대 ⌘=, macOS 가 자동으로 넣는 전체 화면 ⌃⌘F)도 있다.
            // 그대로 두면 바꾼 뒤에도 예전 단축키가 동작하므로 함께 뗀다
            for sibling in item.menu?.items ?? [] where sibling.action == item.action {
                if originals[command]?.contains(where: { $0.item === sibling }) != true {
                    originals[command, default: []].append((sibling, sibling.keyEquivalent, sibling.keyEquivalentModifierMask))
                }
                if sibling !== item { sibling.keyEquivalent = "" }
            }
            item.setShortcut(settings.hotKey(for: .command(command)))
        }
    }

    func startMonitoring() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.handle(event) else { return event }
            return nil
        }
    }

    /// 사용자가 바꾼 단축키면 실행하고 true
    func handle(_ event: NSEvent) -> Bool {
        // 새 단축키를 입력받는 중이거나 알림 창이 떠 있으면 건드리지 않는다
        guard !HotKeyManager.shared.isPaused, NSApp.modalWindow == nil,
              let command = settings.customizedCommand(for: HotKey(event: event)) else { return false }
        // 메뉴를 갱신하면 항목이 새로 만들어질 수 있어(사이트 메뉴) 갱신한 뒤에 다시 찾는다
        items[command]?.menu?.update()
        if let item = items[command], let menu = item.menu, item.isEnabled {
            menu.performActionForItem(at: menu.index(of: item))
        }
        return true
    }
}

extension NSMenuItem {
    func setShortcut(_ hotKey: HotKey) {
        keyEquivalent = hotKey.menuKeyEquivalent
        keyEquivalentModifierMask = hotKey.modifierFlags
    }
}
