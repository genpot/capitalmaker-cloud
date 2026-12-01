import SwiftUI
import WebKit

struct WebTerminalView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    @Binding var loadError: String?
    @Binding var reloadTrigger: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.allowsInlineMediaPlayback = true
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true

        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "capitalMoonNative")
        cfg.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.024, green: 0.035, blue: 0.059, alpha: 1.0)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.bounces = true

        let refresh = UIRefreshControl()
        refresh.tintColor = UIColor(red: 0.0, green: 0.878, blue: 0.588, alpha: 1.0)
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.handleRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        context.coordinator.webView = webView
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadTrigger != reloadTrigger {
            context.coordinator.lastReloadTrigger = reloadTrigger
            uiView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: WebTerminalView
        weak var webView: WKWebView?
        var lastReloadTrigger: Int = 0

        init(_ parent: WebTerminalView) {
            self.parent = parent
        }

        @objc func handleRefresh(_ sender: UIRefreshControl) {
            webView?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                sender.endRefreshing()
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if let haptic = body["haptic"] as? String {
                switch haptic {
                case "success": NativeHaptics.notify(.success)
                case "warning": NativeHaptics.notify(.warning)
                case "error": NativeHaptics.notify(.error)
                default: NativeHaptics.impact(.medium)
                }
            }
            if let title = body["notifyTitle"] as? String, let msg = body["notifyBody"] as? String {
                LocalNotifier.send(title: title, body: msg)
            }
            if let kKey = body["keychainSaveKey"] as? String, let kVal = body["keychainSaveVal"] as? String {
                KeychainStore.save(key: kKey, value: kVal)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
                self.parent.loadError = nil
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.loadError = error.localizedDescription
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let targetUrl = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            let scheme = (targetUrl.scheme ?? "").lowercased()
            let host = (targetUrl.host ?? "").lowercased()
            if ["phantom", "solflare", "backpack", "okx", "cbwallet", "trust"].contains(scheme) {
                UIApplication.shared.open(targetUrl, options: [:], completionHandler: nil)
                decisionHandler(.cancel)
                return
            }
            if navigationAction.targetFrame == nil || ["twitter.com", "x.com", "t.me", "jup.ag", "solscan.io", "dexscreener.com"].contains(where: { host.contains($0) }) {
                UIApplication.shared.open(targetUrl, options: [:], completionHandler: nil)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let u = navigationAction.request.url {
                UIApplication.shared.open(u, options: [:], completionHandler: nil)
            }
            return nil
        }
    }
}
