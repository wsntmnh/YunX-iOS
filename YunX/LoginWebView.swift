import SwiftUI
import WebKit

/// WKWebView 登录页：加载平台登录页，登录成功后从 WKHTTPCookieStore 取 Cookie。
/// 成功标志：该平台域名的 Cookie 里同时含 __pus 与 __puus。
struct LoginWebView: UIViewRepresentable {
    let platform: PanPlatform
    /// 父视图递增该值时手动触发一次登录检查
    let checkNonce: Int
    let onLogin: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(platform: platform, onLogin: onLogin)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: config)
        // 桌面 Chrome UA，让 PC 版登录页正常加载
        webView.customUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        webView.load(URLRequest(url: PanAPI.loginURL(for: platform)))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if checkNonce != context.coordinator.lastCheckedNonce {
            context.coordinator.lastCheckedNonce = checkNonce
            context.coordinator.checkCookies()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let platform: PanPlatform
        let onLogin: (String) -> Void
        weak var webView: WKWebView?
        var lastCheckedNonce = 0
        private var didReportLogin = false

        init(platform: PanPlatform, onLogin: @escaping (String) -> Void) {
            self.platform = platform
            self.onLogin = onLogin
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies()
        }

        func checkCookies() {
            guard let webView = webView, !didReportLogin else { return }
            let domainKeyword = platform == .quark ? "quark.cn" : "uc.cn"
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self = self, !self.didReportLogin else { return }
                let mine = cookies.filter { $0.domain.contains(domainKeyword) }
                let cookieString = mine.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                guard CookieUtil.isValidCookie(cookieString) else { return }
                self.didReportLogin = true
                self.onLogin(cookieString)
            }
        }
    }
}
