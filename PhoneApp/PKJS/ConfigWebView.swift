import SwiftUI
import WebKit

/// An app's settings page. It ends by navigating to `pebblejs://close#<response>`, whose
/// response goes back to the app's JS in a webviewclosed event.
struct ConfigPageView: View {
    let request: PKJSManager.ConfigRequest
    @State private var finished = false

    var body: some View {
        NavigationStack {
            ConfigWebView(url: request.url) { response in
                close(response)
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(request.app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close(nil) }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func close(_ response: String?) {
        guard !finished else { return }
        finished = true
        PKJSManager.shared.configurationClosed(request, response: response)
    }
}

struct ConfigWebView: UIViewRepresentable {
    let url: URL
    let onClose: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onClose: onClose) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        if #available(iOS 16.4, *) { web.isInspectable = true }
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let onClose: (String?) -> Void
        init(onClose: @escaping (String?) -> Void) { self.onClose = onClose }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, url.scheme?.lowercased() == "pebblejs" else {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            // pebblejs://close#<encoded>, or the response in the query or path of older pages.
            let s = url.absoluteString
            var response = ""
            if let hash = s.firstIndex(of: "#") {
                response = String(s[s.index(after: hash)...])
            } else if let range = s.range(of: "pebblejs://close") {
                response = String(s[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "?/"))
            }
            onClose(response.removingPercentEncoding ?? response)
        }

        // Pages that open links in a new window load them here instead.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil, let url = action.request.url { webView.load(URLRequest(url: url)) }
            return nil
        }
    }
}
