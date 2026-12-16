import SwiftUI
import WebKit

struct BrowserWeb: NSViewRepresentable {
    let page: BrowserPage
    func makeNSView(context: Context) -> WKWebView { page.view ?? WKWebView() }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
