import Foundation

/// 페이지를 불러오지 못했을 때 웹뷰에 대신 보여주는 안내 페이지
enum ErrorPage {
    /// retryURL 이 있으면 '다시 시도' 링크를 단다
    static func html(message: String, retryURL: URL?) -> String {
        let message = escapeHTML(message)
        let retryLink = retryURL.map { "<a href=\"\(escapeHTML($0.absoluteString))\">다시 시도</a>" } ?? ""
        return """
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
    }

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
