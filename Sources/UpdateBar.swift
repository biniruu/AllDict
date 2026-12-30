import SwiftUI

/// 사전 화면 위의 새 버전 알림 막대
struct UpdateBar: View {
    static let height: CGFloat = 28

    @ObservedObject private var updates = UpdateChecker.shared
    @ObservedObject private var downloader = UpdateDownloader.shared

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            content
            Button { updates.dismissBar() } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("알림 닫기 (메뉴바 메뉴에는 남습니다)")
            .accessibilityLabel("알림 닫기")
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.accentColor.opacity(0.18))
    }

    @ViewBuilder private var content: some View {
        switch downloader.state {
        case .idle:
            message("새 버전이 있습니다 (\(updates.availableVersion ?? ""))")
            Button("내려받기") { downloader.start() }
        case .downloading(let fraction):
            message("내려받는 중… \(Int(fraction * 100))%")
            ProgressView(value: fraction).frame(width: 120)
        case .finished:
            message("내려받았습니다. AllDict 를 종료한 뒤 Applications 폴더로 옮겨 주세요.")
            Button("설치 파일 열기") { downloader.openDownloaded() }
        case .failed:
            message("내려받지 못했습니다.")
            Button("다시 시도") { downloader.start() }
            Button("다운로드 페이지 열기") { updates.openDownloadPage() }
        case .untrusted:
            // 다운로드 페이지에도 같은 파일이 있으므로 그쪽으로 안내하지 않는다
            message("배포자의 서명을 확인할 수 없는 버전입니다. 설치하지 마세요.")
            Button("다시 시도") { downloader.start() }
        }
    }

    /// 글은 왼쪽, 버튼은 오른쪽
    private func message(_ text: String) -> some View {
        Text(text)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
