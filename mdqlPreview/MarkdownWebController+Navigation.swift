import Cocoa
import WebKit
import os

// MARK: - Links and the back stack

extension MarkdownWebController {

    /// Handles an openURL action. Exposed for testing.
    func handleOpenURL(_ urlString: String) {
        guard !urlString.isEmpty else { return }
        do {
            guard let url = URL(string: urlString) else {
                throw AccessPolicy.Refusal(kind: .noScheme, description: "it is not a URL")
            }
            try AccessPolicy.checkOpening(url)
            openURL(url) { [weak self] error in
                guard let error else { return }
                self?.show(PageNotice(id: "open \(urlString)", kind: .failed, text: "Couldn't open the link",
                                      detail: error.reason))
            }
        } catch {
            AccessPolicy.log.error("""
                Refused to open \(urlString, privacy: .public): \(String(describing: error), privacy: .public)
                """)
            show(refusal(error, naming: urlString))
        }
    }

    /// Handles an openMarkdown action: `href` is a link's relative `.md` or
    /// `.markdown` target, with or without a `#section`. Exposed for testing.
    func handleOpenMarkdown(_ href: String) {
        // The fragment names a place in the file, not part of its name, and each
        // half is percent-decoded on its own: `%23` is a `#` in the name.
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let decoded = parts[0].removingPercentEncoding ?? parts[0]
        let anchor = parts.count > 1 ? parts[1].removingPercentEncoding ?? parts[1] : ""
        guard let currentURL = self.fileURL, let documentURL,
              !decoded.isEmpty else { return }

        let resolved = URL(fileURLWithPath: decoded, relativeTo: currentURL.deletingLastPathComponent()).standardized
        do {
            _ = try AccessPolicy.file(resolved, previewing: documentURL)
        } catch {
            AccessPolicy.log.error("""
                Refused to open \(resolved.path, privacy: .public) in the preview: \
                \(String(describing: error), privacy: .public)
                """)
            if let refusal = error as? AccessPolicy.Refusal, case .unresolvable = refusal.kind {
                // Not refused on purpose: the file is not there to read.
                showCouldNotOpen(resolved, PlainError(refusal.plainReason(naming: decoded)))
            } else {
                show(refusal(error, naming: decoded))
            }
            return
        }

        readFile(resolved) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let text):
                self.fileHistory.append(currentURL)
                self.showMarkdown(text, url: resolved, scrollingTo: anchor.isEmpty ? nil : anchor)
            case .failure(let error):
                self.showCouldNotOpen(resolved, error)
            }
        }
    }

    private func goBack() {
        guard let previousURL = fileHistory.popLast() else { return }
        readFile(previousURL) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let text):
                self.showMarkdown(text, url: previousURL)
            case .failure(let error):
                self.fileHistory.append(previousURL) // so that back still leads there
                self.showCouldNotOpen(previousURL, error)
            }
        }
    }

    /// `error`, which `AccessPolicy` threw, as the notice that says so.
    private func refusal(_ error: Error, naming name: String) -> PageNotice {
        let reason = (error as? AccessPolicy.Refusal)?.plainReason(naming: name) ?? String(describing: error)
        return PageNotice(id: "refused \(name)", kind: .refused, text: "Not opened", detail: reason)
    }
}

// MARK: - WKScriptMessageHandler

extension MarkdownWebController {

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only mdql's own page speaks for the user: not a frame inside it,
        // nor a page that replaced it.
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url == Self.pageURL else {
            let frame = message.frameInfo.request.url?.absoluteString ?? "no URL"
            AccessPolicy.log.error("""
                Ignored a message from \
                \(message.frameInfo.isMainFrame ? "main frame" : "subframe", privacy: .public) \
                \(frame, privacy: .public), which is not mdql's page
                """)
            return
        }
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }

        switch action {
        case "openURL":
            if let urlString = body["url"] as? String {
                handleOpenURL(urlString)
            }
        case "openMarkdown":
            if let urlString = body["url"] as? String {
                handleOpenMarkdown(urlString)
            }
        case "goBack":
            goBack()
        case "toggleCheckbox":
            if let offset = body["offset"] as? Int, let checked = body["checked"] as? Bool {
                handleToggleCheckbox(offset: offset, checked: checked)
            }
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate: what may load

extension MarkdownWebController {

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Cancel all link-activated navigations: a link opens through
        // `handleOpenURL`, which opens it or says why not. A jump within
        // mdql's own page (`about:blank#…`) opens nothing: the page scrolls
        // to it itself (`__mdqlScrollTo`).
        if navigationAction.navigationType == .linkActivated {
            if let url = navigationAction.request.url, url.scheme?.lowercased() != "about" {
                handleOpenURL(url.absoluteString)
            }
            decisionHandler(.cancel)
            return
        }
        // mdql's own pages load; nothing a document asks for does — a meta
        // refresh, a form, `window.open`, a subframe — wherever it points.
        if pageLoadsPending > 0, navigationAction.targetFrame?.isMainFrame == true,
           navigationAction.request.url == Self.pageURL {
            pageLoadsPending -= 1
            decisionHandler(.allow)
            return
        }
        AccessPolicy.log.error("""
            Cancelled a navigation to \(navigationAction.request.url?.absoluteString ?? "no URL", privacy: .public): \
            only mdql's own page loads
            """)
        decisionHandler(.cancel)
    }
}
