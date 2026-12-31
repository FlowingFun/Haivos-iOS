import SwiftUI
import WebKit

private func rendererAsset(_ name: String) -> String? {
    guard let data = NSDataAsset(name: name)?.data else { return nil }
    return String(data: data, encoding: .utf8)
}

struct FormulaText: View {
    let text: String
    let level: Int
    let cell: Bool
    let bold: Bool
    let type: ReplyTypography
    @State private var height: CGFloat = 0
    @State private var nearby = false
    @State private var failed = false

    var body: some View {
        let style = type.textStyle(level: level, cell: cell, bold: bold)
        ZStack(alignment: .topLeading) {
            if failed || height == 0 {
                Text(verbatim: text).modifier(style).textSelection(.enabled)
            }
            if !failed && nearby {
                FormulaWebView(text: text, size: style.font.pointSize, line: style.height,
                               bold: level > 0 || bold, height: $height, failed: $failed)
                    .frame(maxWidth: .infinity).frame(height: max(1, height)).opacity(height > 0 ? 1 : 0)
            } else if !failed && height > 0 {
                Color.clear.frame(height: height).accessibilityLabel(text)
            }
        }
        // Retain the measured layout but release distant web views in long replies.
        .onGeometryChange(for: MediaProximity.self) { proxy in
            MediaProximity.measure(viewport: proxy.bounds(of: .scrollView(axis: .vertical)), height: proxy.size.height)
        } action: { nearby = $0.shouldLoad(previous: nearby) }
        .onChange(of: text) {
            if failed { height = 0; failed = false }
        }
        #if DEBUG
        // Capture the typeset page only after WebKit reports a real line box.
        .onChange(of: height) {
            if height > 0 && ProcessInfo.processInfo.environment["GALLERY"]?.hasPrefix("richReply") == true {
                Gallery.settled = true
            }
        }
        #endif
        .clipped()
    }
}

private struct FormulaWebView: UIViewRepresentable {
    let text: String
    let size: CGFloat
    let line: CGFloat
    let bold: Bool
    @Binding var height: CGFloat
    @Binding var failed: Bool
    private static let page = rendererAsset("FormulaKit").map { ReplyFormula.document(runtime: $0) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "height")
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = context.coordinator
        if let page = Self.page {
            view.loadHTMLString(page, baseURL: nil)
        } else {
            DispatchQueue.main.async { failed = true }
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let old = context.coordinator.input
        context.coordinator.input = self
        if old.text != text || old.size != size || old.line != line || old.bold != bold {
            context.coordinator.update(view)
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.invalidate()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "height")
        view.navigationDelegate = nil
        view.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var input: FormulaWebView
        private var ready = false
        private var busy = false
        private var pending = false
        func invalidate() { ready = false; pending = false }
        init(_ input: FormulaWebView) { self.input = input }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            update(view)
        }

        func update(_ view: WKWebView) {
            guard ready else { return }
            // While WebKit is typesetting, only retain the latest input snapshot.
            guard !busy else { pending = true; return }
            busy = true
            view.callAsyncJavaScript("window.typeset(source,size,line,weight)",
                arguments: ["source": input.text, "size": Double(input.size), "line": Double(input.line),
                            "weight": input.bold ? 500 : 400], in: nil, in: .page) { [weak self, weak view] result in
                guard let self, ready, let view else { return }
                busy = false
                if pending { pending = false; update(view); return }
                if case .failure = result { input.failed = true }
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            // A queued typesetting pass already supersedes this measurement.
            guard ready, !pending, message.frameInfo.isMainFrame, let number = message.body as? NSNumber else { return }
            let height = CGFloat(number.doubleValue).rounded(.up)
            if height > 20_000 { input.failed = true }
            else if height > 0, height != input.height { input.height = height }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { input.failed = true }
        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { input.failed = true }
        }
        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            self.webView(view, didFail: navigation, withError: error)
        }
    }
}

// The preview is created only by an explicit user action. It never shares
// storage, native bridges, URLs or a web view with the app or the typesetter.
struct OfflinePreview: UIViewRepresentable {
    let kind: PreviewLanguage
    let source: String
    @Binding var failed: Bool

    @Binding var loading: Bool
    var program: AnswerWidget.Program? = nil

    func makeCoordinator() -> Coordinator { Coordinator(failed: $failed, loading: $loading) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.allowsLinkPreview = false
        Self.contentRules { [weak view] list in
            guard let view, view.navigationDelegate != nil else { return }
            guard let list else { failed = true; return }
            view.configuration.userContentController.add(list)
            let asset = kind.asset.flatMap { NSDataAsset(name: $0)?.data }
            guard kind.asset == nil || asset != nil else { failed = true; return }
            Task { @MainActor [weak view, kind, source, program] in
                let page = await Task.detached(priority: .userInitiated) { () -> String? in
                    if let program { return program.document() }
                    let runtime = asset.flatMap { String(data: $0, encoding: .utf8) }
                    guard kind.asset == nil || runtime != nil else { return nil }
                    return kind.document(code: source, runtime: runtime ?? "")
                }.value
                guard let view, view.navigationDelegate != nil else { return }
                guard let page else { failed = true; return }
                view.loadHTMLString(page, baseURL: nil)
            }
        }
        return view
    }

    // Share only the fixed network policy. Each preview gets its own
    // nonpersistent web view and freshly generated document.
    @MainActor private static var cachedRules: WKContentRuleList?
    @MainActor private static var waiting: [@MainActor (WKContentRuleList?) -> Void] = []

    // Prepare only the fixed URL policy when an interactive card appears.
    // No HTML, worker, website data store or content process is started here.
    @MainActor static func prepareRules() {
        guard cachedRules == nil, waiting.isEmpty else { return }
        contentRules { _ in }
    }

    @MainActor private static func contentRules(_ apply: @escaping @MainActor (WKContentRuleList?) -> Void) {
        if let cachedRules {
            Task { @MainActor in apply(cachedRules) }
            return
        }
        waiting.append(apply)
        guard waiting.count == 1 else { return }
        let rules = "[" + ["^https?:", "^wss?:", "^ftp:", "^file:"].map {
            #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"#
        }.joined(separator: ",") + "]"
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "HaivosOfflinePreview",
                                                               encodedContentRuleList: rules) { list, _ in
            Task { @MainActor in
                if let list { cachedRules = list }
                let callbacks = waiting
                waiting.removeAll()
                for callback in callbacks { callback(list) }
            }
        }
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.navigationDelegate = nil
        view.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let failed: Binding<Bool>
        let loading: Binding<Bool>
        init(failed: Binding<Bool>, loading: Binding<Bool>) {
            self.failed = failed
            self.loading = loading
        }
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            loading.wrappedValue = false
        }
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url?.absoluteString
            let allowed = action.targetFrame != nil && (url == "about:blank" || url == "about:srcdoc")
            decisionHandler(allowed ? .allow : .cancel)
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed.wrappedValue = true }
        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed.wrappedValue = true }
        }
        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            self.webView(view, didFail: navigation, withError: error)
        }
    }
}
