import XCTest
import WebKit

extension PreviewControllerTests {

    // MARK: - Live-update Mermaid loading

    /// Loads `initial`, marks the live page, rewrites the file with `updated`,
    /// and runs the FileWatcher's reload path directly. Returns once the
    /// update is on screen, and whether the page survived (an innerHTML swap)
    /// or was replaced (a full reload).
    private func reload(from initial: String, to updated: String,
                        expecting text: String) throws -> (MarkdownWebController, swapped: Bool) {
        let controller = MarkdownWebController()
        controller.readFile = { url, completion in completion(MarkdownText.read(url)) }
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: tmpDir) }

        let file = tmpDir.appendingPathComponent("doc.md")
        try initial.write(to: file, atomically: true, encoding: .utf8)
        try controller.loadMarkdownFile(at: file)
        XCTAssertFalse(controller.hasLoadedMermaid,
                       "Initial diagram-free document must not have loaded mermaid")
        pollJS(controller.webView, "!!document.querySelector('.markdown-body') && (window.__mdqlTestMarker = true)",
               "Initial load") { $0 as? Bool == true }

        try updated.write(to: file, atomically: true, encoding: .utf8)
        controller.reloadContent()
        var swapped = false
        pollJS(controller.webView,
               "[(document.querySelector('.markdown-body') || {}).textContent || '', " +
               "window.__mdqlTestMarker === true]",
               "Update on screen") { result in
            guard let pair = result as? [Any], let body = pair.first as? String, body.contains(text) else {
                return false
            }
            swapped = pair.last as? Bool == true
            return true
        }
        return (controller, swapped)
    }

    func testFirstFenceAddedLiveKeepsThePageWhereTheReaderWas() throws {
        // The first fence added to a page without diagrams brings the runtime
        // into the page as it is: no reload, so the reader stays where they
        // were, and the diagram is drawn there.
        let notes = "# Notes\n\n" + (1...80).map { "Paragraph \($0) of the notes." }.joined(separator: "\n\n")
        let controller = MarkdownWebController()
        controller.readFile = { url, completion in completion(MarkdownText.read(url)) }
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: tmpDir) }
        let file = tmpDir.appendingPathComponent("doc.md")
        try notes.write(to: file, atomically: true, encoding: .utf8)
        try controller.loadMarkdownFile(at: file)
        XCTAssertFalse(controller.hasLoadedMermaid)
        pollJS(controller.webView,
               "document.readyState === 'complete' && " +
               "(window.scrollTo(0, 600), window.__mdqlTestMarker = true, window.scrollY)",
               "Scrolled down") {
            ($0 as? Double ?? 0) >= 600
        }

        try (notes + "\n\n```mermaid\nflowchart LR\n    A --> B\n```")
            .write(to: file, atomically: true, encoding: .utf8)
        controller.reloadContent()
        pollJS(controller.webView,
               "[document.querySelectorAll('.markdown-body .mdql-mermaid svg').length, " +
               "window.__mdqlTestMarker === true, window.scrollY]",
               "Diagram drawn in the same page") { result in
            guard let values = result as? [Any] else { return false }
            return values[0] as? Int == 1 && values[1] as? Bool == true && (values[2] as? Double ?? 0) >= 600
        }
        XCTAssertTrue(controller.hasLoadedMermaid, "The page now loads the runtime")
    }

    func testReloadContentSwapsInPlaceWhenProseMentionsMermaidClass() throws {
        // Only a real fence warrants a full reload; a mention of the class
        // name keeps the seamless innerHTML swap (and the scroll position).
        let (controller, swapped) = try reload(
            from: "# Notes",
            to: "# Notes\n\nSee `language-mermaid` and language-mermaid in [docs](https://x.test/language-mermaid).",
            expecting: "See"
        )
        XCTAssertTrue(swapped, "A mention of language-mermaid must not force a full reload")
        XCTAssertFalse(controller.hasLoadedMermaid)
    }
}
