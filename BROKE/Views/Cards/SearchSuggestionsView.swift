//
//  SearchSuggestionsView.swift
//  BROKE
//

import SwiftUI
import WebKit

/// Google's required Search-suggestions widget (`searchEntryPoint.renderedContent`).
struct SearchSuggestionsView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        if context.coordinator.html != html {
            context.coordinator.html = html
            web.loadHTMLString(html, baseURL: URL(string: "https://www.google.com"))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var html: String?

        /// Suggestion chips open in Search (Google's terms), never inside the 60pt view.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
