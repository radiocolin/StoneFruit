import SwiftUI
import WebKit

/// An app's settings page. It ends by navigating to `pebblejs://close#<response>`, whose
/// response goes back to the app's JS in a webviewclosed event. Cancel, or a swipe down, closes it
/// with no response.
struct ConfigPageView: View {
    let request: PKJSManager.ConfigRequest
    @Environment(\.dismiss) private var dismiss
    @State private var finished = false
    @State private var state = ConfigWebView.LoadState.loading

    var body: some View {
        NavigationStack {
            ConfigWebView(url: request.url, state: $state) { response in
                close(response)
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay {
                switch state {
                case .loading:
                    ProgressView()
                case .loaded:
                    EmptyView()
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Settings unavailable", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Close") { close(nil) }
                    }
                    .background(Color(.systemBackground))
                }
            }
            .navigationTitle(request.app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close(nil) }
                }
            }
        }
        // Swiping it away is a cancel too.
        .onDisappear { close(nil) }
    }

    private func close(_ response: String?) {
        guard !finished else { return }
        finished = true
        PKJSManager.shared.configurationClosed(request, response: response)
        dismiss()
    }
}

struct ConfigWebView: UIViewRepresentable {
    enum LoadState: Equatable {
        case loading, loaded, failed(String)
    }

    let url: URL
    @Binding var state: LoadState
    let onClose: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(state: $state, onClose: onClose) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        if #available(iOS 16.4, *) { web.isInspectable = true }
        web.load(URLRequest(url: url, timeoutInterval: 20))
        return web
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var state: LoadState
        let onClose: (String?) -> Void

        init(state: Binding<LoadState>, onClose: @escaping (String?) -> Void) {
            _state = state
            self.onClose = onClose
        }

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

        /// Pages that are gone answer with an error status and a page of their own: say so.
        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                let host = http.url?.host ?? "its website"
                state = .failed(http.statusCode == 404 || http.statusCode == 410
                    ? "This app's settings page is no longer on \(host). Its developer may have taken it down."
                    : "\(host) answered with an error (\(http.statusCode)).")
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if state == .loading { state = .loaded }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        private func fail(_ error: Error) {
            let e = error as NSError
            // A pebblejs:// close, cancelled above, is not a failure.
            if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
            if e.domain == "WebKitErrorDomain" && e.code == 102 { return }
            if case .failed = state { return }
            state = .failed("The settings page couldn't be loaded: \(e.localizedDescription)")
        }

        // Pages that open links in a new window load them here instead.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil, let url = action.request.url { webView.load(URLRequest(url: url)) }
            return nil
        }
    }
}
