import SwiftUI

// MARK: - 정보

/// 설정창 '정보' 탭: 왼쪽에 앱 아이콘, 오른쪽에 버전·업데이트·제작자·저장소·카피라이트
struct AboutSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var updates = UpdateChecker.shared
    @State private var showsUpdateSheet = false
    /// 업데이트 버튼과 선택 메뉴를 같은 너비로 오른쪽에 맞춘다
    private let controlWidth: CGFloat = 90

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 120, height: 120)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                Text(AppInfo.displayName).font(.largeTitle)
                Divider()

                HStack {
                    Text("v\(AppInfo.version ?? "?") (\(AppInfo.build ?? "?"))")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        updates.check()
                        showsUpdateSheet = true
                    } label: {
                        Text("업데이트 확인").frame(maxWidth: .infinity)
                    }
                    .frame(width: controlWidth)
                }
                HStack {
                    Text("자동 업데이트 확인")
                    Spacer()
                    Picker("자동 업데이트 확인", selection: $settings.updateInterval) {
                        ForEach(UpdateInterval.allCases) { interval in
                            Text(interval.title).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .frame(width: controlWidth)
                }

                VStack(alignment: .leading, spacing: 6) {
                    infoRow("제작자") { Text(AppInfo.author) }
                    infoRow("GitHub") {
                        Link(destination: AppInfo.repositoryURL) {
                            HStack(spacing: 4) {
                                Text("github.com\(AppInfo.repositoryURL.path)")
                                Image(systemName: "arrow.up.right.square")
                            }
                        }
                        .help(AppInfo.repositoryURL.absoluteString)
                    }
                }
                .padding(.top, 10)

                Divider().padding(.vertical, 6)
                Text(AppInfo.copyright).foregroundStyle(.secondary)
                Text("AllDict 는 개인이 만든 비공식 앱이며 네이버(NAVER Corp.)와 제휴하거나 승인·후원을 받지 않았습니다. “네이버”, “NAVER” 및 관련 명칭은 해당 회사의 상표입니다.")
                    .settingsNote()
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $showsUpdateSheet) { UpdateSheet() }
    }

    /// [이름] 값
    private func infoRow<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            value()
        }
    }
}

/// 업데이트 확인의 진행 상황과 결과를 보여주는 모달
struct UpdateSheet: View {
    @ObservedObject private var updates = UpdateChecker.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 10) {
            content
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 70)

            HStack {
                Spacer()
                if !updates.isChecking {
                    if updates.didFail {
                        Button("다시 시도") { updates.check() }
                            .keyboardShortcut(.defaultAction)
                    } else if updates.availableVersion != nil {
                        Button("다운로드 페이지 열기") {
                            updates.openDownloadPage()
                            dismiss()
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
                // 닫기는 어느 상태에서든 맨 오른쪽
                Button("닫기", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    @ViewBuilder private var content: some View {
        if updates.isChecking {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("업데이트를 확인하는 중…")
            }
        } else if updates.didFail {
            message("업데이트를 확인하지 못했습니다.", "인터넷 연결을 확인해 주세요.")
        } else if let version = updates.availableVersion {
            message("새 버전이 있습니다.", "새 버전 \(version) · 지금 버전 \(AppInfo.version ?? "?")")
        } else {
            message("최신 버전입니다.", updates.lastChecked.map { "마지막 확인: \(Self.dateFormatter.string(from: $0))" } ?? "")
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.headline)
            Text(detail).settingsNote()
        }
    }

    /// "오늘 오후 2:05" 처럼
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}
