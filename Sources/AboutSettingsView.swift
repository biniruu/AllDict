import SwiftUI

// MARK: - 정보

/// 설정창 '정보' 탭: 왼쪽에 앱 아이콘, 오른쪽에 버전·업데이트·제작자·저장소·카피라이트
struct AboutSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var updates = UpdateChecker.shared
    @State private var showsUpdateSheet = false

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
                    Text("버전 \(AppInfo.version ?? "?") (빌드 \(AppInfo.build ?? "?"))")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer()
                    Button("업데이트 확인") {
                        updates.check()
                        showsUpdateSheet = true
                    }
                }
                Picker("자동 업데이트 확인", selection: $settings.updateInterval) {
                    ForEach(UpdateInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                .fixedSize()

                VStack(alignment: .leading, spacing: 6) {
                    linkRow("제작자", AppInfo.author, AppInfo.authorURL)
                    linkRow("GitHub", "github.com\(AppInfo.repositoryURL.path)", AppInfo.repositoryURL)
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

    private func linkRow(_ label: String, _ title: String, _ url: URL) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            Link(destination: url) {
                HStack(spacing: 4) {
                    Text(title)
                    Image(systemName: "arrow.up.right.square")
                }
            }
            .help(url.absoluteString)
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
                Button("닫기", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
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
