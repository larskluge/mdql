import XCTest
import Markdown
import WebKit

/// The tags GFM's tagfilter escapes, plus `noscript` and `template`: each makes
/// the browser read what follows as raw text or inert content, up to its end
/// tag or the end of the file.
let tagfilterTags = ["title", "textarea", "style", "xmp", "iframe", "noembed", "noframes",
                     "script", "plaintext", "noscript", "template"]

final class MarkdownRendererTests: XCTestCase {

    // MARK: - Basic Markdown

    func testRenderBasicMarkdown() {
        let markdown = """
        # Hello

        A **bold** and *italic* paragraph.

        Some `inline code` here.

        [Link](https://example.com)
        """
        let html = MarkdownRenderer.render(markdown: markdown)
        XCTAssertTrue(html.contains("<h1"), "Should contain h1")
        XCTAssertTrue(html.contains("<p>"), "Should contain p")
        XCTAssertTrue(html.contains("<a href="), "Should contain link")
        XCTAssertTrue(html.contains("<em>"), "Should contain em")
        XCTAssertTrue(html.contains("<strong>"), "Should contain strong")
        XCTAssertTrue(html.contains("<code>"), "Should contain code")
    }

    // MARK: - GFM Features

    func testRenderGFMTable() {
        let markdown = """
        | A | B |
        |---|---|
        | 1 | 2 |
        """
        let html = MarkdownRenderer.render(markdown: markdown)
        XCTAssertTrue(html.contains("<table>"), "Should contain table")
        XCTAssertTrue(html.contains("<th>"), "Should contain th")
        XCTAssertTrue(html.contains("<td>"), "Should contain td")
    }

    func testRenderGFMTaskList() {
        let markdown = """
        - [x] Done
        - [ ] Not done
        """
        let html = MarkdownRenderer.render(markdown: markdown)
        XCTAssertTrue(html.contains("<input type=\"checkbox\""), "Should contain checkbox input")
    }

    func testRenderGFMStrikethrough() {
        let markdown = "This is ~~deleted~~ text."
        let html = MarkdownRenderer.render(markdown: markdown)
        XCTAssertTrue(html.contains("<del>"), "Should contain del for strikethrough")
    }

    func testRenderCodeBlock() {
        let markdown = """
        ```swift
        let x = 42
        ```
        """
        let html = MarkdownRenderer.render(markdown: markdown)
        XCTAssertTrue(html.contains("<pre><code class=\"language-swift\">"),
                      "Should contain code block with language class")
    }

    // MARK: - Titlebar chrome (host app window only)

    func testAppChromeTagsBody() {
        let html = MarkdownRenderer.render(markdown: "# Title", appChrome: true)
        XCTAssertTrue(html.contains("<body class=\"mdql-app\">"),
                      "Host app rendering must tag <body> so the titlebar headroom applies")
    }

    func testInteractiveAloneDoesNotAddAppChrome() {
        // QuickLook renders interactive too — its checkboxes toggle through XPC —
        // but it draws no titlebar, so it must not reserve headroom for one.
        let html = MarkdownRenderer.render(markdown: "# Title", interactive: true)
        XCTAssertFalse(html.contains("<body class="),
                       "Interactive rendering alone must not opt into host app chrome")
    }

    func testDefaultRenderHasNoAppChrome() {
        let html = MarkdownRenderer.render(markdown: "# Title")
        XCTAssertTrue(html.contains("<body>"),
                      "Plain rendering must leave <body> untagged")
    }

    func testAppChromeSpacingIsScopedToAppClass() {
        let html = MarkdownRenderer.render(markdown: "# Title", appChrome: true)
        XCTAssertTrue(html.contains("body.mdql-app::before"),
                      "The titlebar gradient must be scoped to body.mdql-app, not bare body")
        XCTAssertFalse(html.contains("padding: 60px"),
                       "Bare body must not carry the titlebar top padding")
    }

    // MARK: - HTML Document Structure

    func testHTMLDocumentStructure() {
        let html = MarkdownRenderer.render(markdown: "# Test")
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"), "Should start with DOCTYPE")
        XCTAssertTrue(html.contains("<style>"), "Should contain style tag")
        XCTAssertTrue(html.contains("class=\"markdown-body\""), "Should contain markdown-body article")
    }

    func testTitleEscaping() {
        let html = MarkdownRenderer.render(markdown: "Hello", title: "<script>alert('xss')</script>")
        XCTAssertTrue(html.contains("&lt;script&gt;"), "Title should be HTML-escaped")
        XCTAssertFalse(html.contains("<script>alert"), "Title should not contain raw script tag")
    }

    func testEmptyFile() {
        let html = MarkdownRenderer.render(markdown: "")
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"), "Empty input should still produce valid HTML")
        XCTAssertTrue(html.contains("class=\"markdown-body\""), "Should contain article wrapper")
    }

    // MARK: - CSS

    func testCSSContainsDarkMode() {
        let html = MarkdownRenderer.render(markdown: "test")
        XCTAssertTrue(html.contains("prefers-color-scheme: dark"), "CSS should contain dark mode media query")
    }

    func testCSSContainsInkpadTokens() {
        let html = MarkdownRenderer.render(markdown: "test")
        XCTAssertTrue(html.contains("#3f3b3d"), "CSS should contain inkpad text color")
        XCTAssertTrue(html.contains("#4183c4"), "CSS should contain inkpad link color")
        XCTAssertTrue(html.contains("#f9f9f9"), "CSS should contain inkpad bg color")
    }

    // MARK: - File-based rendering

    func testRenderFromURL() throws {
        let url = fixtureURL("basic")
        let html = try MarkdownRenderer.render(fileAt: url)
        XCTAssertTrue(html.contains("<h1"), "Should render headings from file")
        XCTAssertTrue(html.contains("<strong>"), "Should render bold from file")
    }

    func testRenderFromString() {
        let html = MarkdownRenderer.render(markdown: "**hello**")
        XCTAssertTrue(html.contains("<strong>"), "Should render bold from string")
    }

    // MARK: - renderBody (body-only HTML for innerHTML updates)

    func testRenderBodyExcludesDoctype() {
        let body = MarkdownRenderer.renderBody(markdown: "# Hello")
        XCTAssertFalse(body.contains("<!DOCTYPE"), "renderBody should not include DOCTYPE")
        XCTAssertFalse(body.contains("<html"), "renderBody should not include html tag")
        XCTAssertFalse(body.contains("<head"), "renderBody should not include head tag")
        XCTAssertFalse(body.contains("<style"), "renderBody should not include style tag")
    }

    func testRenderBodyContainsMarkup() {
        let body = MarkdownRenderer.renderBody(markdown: "# Hello\n\nA **bold** word.")
        XCTAssertTrue(body.contains("<h1"), "renderBody should contain h1")
        XCTAssertTrue(body.contains("<strong>"), "renderBody should contain strong")
    }

    func testRenderBodyMatchesRenderContent() {
        let markdown = "# Test\n\nSome **content**."
        let fullHTML = MarkdownRenderer.render(markdown: markdown)
        let body = MarkdownRenderer.renderBody(markdown: markdown)
        XCTAssertTrue(fullHTML.contains(body), "Full render should contain renderBody output")
    }

    func testRenderBodyEmpty() {
        let body = MarkdownRenderer.renderBody(markdown: "")
        XCTAssertFalse(body.contains("<h1"), "Empty input should produce no headings")
    }

    // MARK: - Scaling

    /// Rendering takes time linear in the document (mdql-4hx). The rewriters
    /// once rebuilt every ancestor of each node they visited: four times the
    /// blocks took some fourteen times as long, and a 1 MB file 5 s; now four.
    /// A ratio of timings, the fastest of three each, holds on a slow machine
    /// as on a fast one.
    func testRenderTimeGrowsLinearlyWithTheDocument() {
        let block = """
        ## A heading with <b>raw HTML</b>

        A [link](https://example.com/?a=1&b=2), an ![image](pic.png "title") and <span>inline HTML</span>.

        - [ ] a task
        - [x] a done task

        ```swift title=main
        let x = 1
        ```


        """
        func fastest(_ copies: Int) -> Double {
            let markdown = String(repeating: block, count: copies)
            return (0..<3).map { _ in
                let start = DispatchTime.now().uptimeNanoseconds
                _ = MarkdownRenderer.renderBody(markdown: markdown, interactive: true)
                return Double(DispatchTime.now().uptimeNanoseconds - start)
            }.min()!
        }
        let ratio = fastest(400) / fastest(100)
        XCTAssertLessThan(ratio, 8, "Four times the document took \(ratio) times as long")
    }

    // MARK: - UTF-8 handling (em-dashes, special chars)

    func testUTF8InRender() {
        let html = MarkdownRenderer.render(markdown: "Hello — world • bullet « guillemets »")
        XCTAssertTrue(html.contains("—"), "Should preserve em-dash")
        XCTAssertTrue(html.contains("•"), "Should preserve bullet")
        XCTAssertTrue(html.contains("«"), "Should preserve left guillemet")
    }

    func testUTF8InRenderBody() {
        let body = MarkdownRenderer.renderBody(markdown: "Héllo — wörld 中文")
        XCTAssertTrue(body.contains("Héllo"), "Should preserve accented chars")
        XCTAssertTrue(body.contains("—"), "Should preserve em-dash")
        XCTAssertTrue(body.contains("中文"), "Should preserve CJK chars")
    }

    func testUTF8Base64RoundTrip() {
        // Simulates the innerHTML update path: renderBody → base64 → atob+TextDecoder
        let body = MarkdownRenderer.renderBody(markdown: "Test — em-dash • bullet")
        let base64 = Data(body.utf8).base64EncodedString()
        guard let decoded = Data(base64Encoded: base64) else {
            XCTFail("Base64 decode failed")
            return
        }
        let roundTripped = String(data: decoded, encoding: .utf8)
        XCTAssertEqual(roundTripped, body, "Base64 round-trip should preserve UTF-8")
    }

    // MARK: - BundleAnchor CSS loading

    func testCSSLoadsFromBundle() {
        let html = MarkdownRenderer.render(markdown: "test")
        XCTAssertTrue(html.contains("Charter"), "CSS should contain Charter font family")
        XCTAssertTrue(html.contains("markdown-body"), "Should contain markdown-body class")
    }

    func testCSSNotEmpty() {
        let html = MarkdownRenderer.render(markdown: "test")
        // If CSS fails to load, the style tag would be nearly empty
        XCTAssertTrue(html.contains("font-family:"), "CSS should contain font-family rule")
        XCTAssertTrue(html.contains("line-height:"), "CSS should contain line-height rule")
    }

    // MARK: - Title from file path

    func testTitleFromFilePath() throws {
        let url = fixtureURL("basic")
        let html = try MarkdownRenderer.render(fileAt: url)
        XCTAssertTrue(html.contains("<title>basic</title>"), "Title should be filename without extension")
    }

    func testSpecialCharsFilePath() throws {
        let url = fixtureURL("special-chars")
        let html = try MarkdownRenderer.render(fileAt: url)
        XCTAssertTrue(html.contains("<title>special-chars</title>"), "Title should handle hyphens")
    }
}

extension XCTestCase {
    /// Evaluates `script` every 50ms until `done` accepts the result or 5s pass.
    func pollJS(_ webView: WKWebView, _ script: String, _ label: String, done: @escaping (Any?) -> Bool) {
        let exp = expectation(description: label)
        func attempt(_ retries: Int) {
            webView.evaluateJavaScript(script) { result, _ in
                if done(result) {
                    exp.fulfill()
                } else if retries > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(retries - 1) }
                }
            }
        }
        attempt(100)
        wait(for: [exp], timeout: 6)
    }
}
