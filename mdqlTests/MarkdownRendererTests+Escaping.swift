import XCTest

extension MarkdownRendererTests {

    // MARK: - HTML Escaping (Issue #11)

    func testCodeBlockEscapesAngleBrackets() {
        let markdown = """
        ```sql
        SELECT * FROM <table>;
        ```
        """
        let html = MarkdownRenderer.renderBody(markdown: markdown)
        XCTAssertTrue(html.contains("&lt;table&gt;"), "Angle brackets in code block must be escaped; got: \(html)")
        XCTAssertFalse(html.contains("<table>"), "Code block must not emit raw <table> tag; got: \(html)")
    }

    func testCodeBlockEscapesAmpersand() {
        let markdown = """
        ```
        A && B
        ```
        """
        let html = MarkdownRenderer.renderBody(markdown: markdown)
        XCTAssertTrue(html.contains("A &amp;&amp; B"), "Ampersands in code block must be escaped; got: \(html)")
    }

    func testInlineCodeEscapesAngleBrackets() {
        let markdown = "Use `<div>` for blocks."
        let html = MarkdownRenderer.renderBody(markdown: markdown)
        XCTAssertTrue(html.contains("<code>&lt;div&gt;</code>"), "Inline code content must be escaped; got: \(html)")
    }

    func testHeadingEscapesAngleBrackets() {
        let markdown = "## Using <Component>"
        let html = MarkdownRenderer.renderBody(markdown: markdown)
        XCTAssertTrue(html.contains("<h2 id=\"using-component\">Using &lt;Component&gt;</h2>"),
                      "Heading content must be escaped; got: \(html)")
    }

    func testLinkHrefEscapesAmpersand() {
        let markdown = "[q](https://a.com/?x=1&y=2)"
        let html = MarkdownRenderer.renderBody(markdown: markdown)
        XCTAssertTrue(html.contains("href=\"https://a.com/?x=1&amp;y=2\""),
                      "Link href must escape ampersand; got: \(html)")
    }

    func testLinkDestinationCannotBreakOutOfTheHrefAttribute() {
        // A link destination may legally contain a double quote. Written into
        // href raw it closes the attribute, and the rest becomes a live event
        // handler in a WebView that can open URLs and write to the file.
        let html = MarkdownRenderer.renderBody(markdown: #"[x](a"onmouseover="alert(1))"#)
        XCTAssertFalse(html.contains("onmouseover=\"alert"),
                       "Link destination must not inject an attribute; got: \(html)")
        XCTAssertTrue(html.contains("&quot;"),
                      "Quote in destination must be escaped; got: \(html)")
    }

    func testImageSourceCannotBreakOutOfTheSrcAttribute() {
        let html = MarkdownRenderer.renderBody(markdown: #"![x](a"onerror="alert(1))"#)
        XCTAssertFalse(html.contains("onerror=\"alert"),
                       "Image source must not inject an attribute; got: \(html)")
    }

    func testImageSourceEscapesAmpersand() {
        let html = MarkdownRenderer.renderBody(markdown: "![x](https://a.com/i.png?w=1&h=2)")
        XCTAssertTrue(html.contains("src=\"https://a.com/i.png?w=1&amp;h=2\""),
                      "Image src must escape ampersand; got: \(html)")
    }

    func testFenceInfoStringCannotBreakOutOfTheClassAttribute() {
        // The formatter writes a fence's language into class="language-…" raw,
        // so a quote in it closes the attribute and the rest becomes another.
        let html = MarkdownRenderer.renderBody(markdown: "```x\"onmouseover=\"alert(1)\ncode\n```")
        XCTAssertTrue(html.contains("<pre><code class=\"language-x&quot;onmouseover=&quot;alert(1)\">"),
                      "Quotes in the fence's language must be escaped; got: \(html)")

        let spaced = MarkdownRenderer.renderBody(markdown: "```x\" onmouseover=\"alert(1)\ncode\n```")
        XCTAssertTrue(spaced.contains("<pre><code class=\"language-x&quot;\">"),
                      "Only the escaped first word may reach the class; got: \(spaced)")
    }

    func testFenceInfoStringEscapesAngleBracketsAndAmpersands() {
        let html = MarkdownRenderer.renderBody(markdown: "```a<b>&c\ncode\n```")
        XCTAssertTrue(html.contains("<pre><code class=\"language-a&lt;b>&amp;c\">"),
                      "< and & in the fence's language must be escaped; got: \(html)")
    }

    func testFenceInfoStringKeepsOnlyItsFirstWord() {
        let html = MarkdownRenderer.renderBody(markdown: "```swift title=main\nlet x = 1\n```")
        XCTAssertTrue(html.contains("<pre><code class=\"language-swift\">"),
                      "The class must hold only the info string's first word; got: \(html)")
    }

    func testFenceWithOnlyWhitespaceAfterTheBackticksHasNoClass() {
        let html = MarkdownRenderer.renderBody(markdown: "```   \ncode\n```")
        XCTAssertTrue(html.contains("<pre><code>code"),
                      "A fence without a language must render no class; got: \(html)")
    }

    // MARK: - Link and image schemes

    func testLinksWithAnotherSchemeLoseTheirHref() {
        let refused = ["file:///System/Applications/Calculator.app", "smb://server/share", "javascript:alert(1)",
                       "JavaScript:alert(1)", "x-custom-app://do", "data:text/html,hi", "java&#9;script:alert(1)"]
        for destination in refused {
            let html = MarkdownRenderer.renderBody(markdown: "[label](\(destination))")
            XCTAssertFalse(html.contains("href"), "\(destination) must not reach the page; got: \(html)")
            XCTAssertTrue(html.contains("label"), "The link text still shows; got: \(html)")
        }
    }

    func testImagesWithAnotherSchemeLoseTheirSrc() {
        for source in ["file:///Users/someone/photo.png", "smb://server/share/i.png", "x-custom-app://i.png"] {
            let html = MarkdownRenderer.renderBody(markdown: "![alt](\(source))")
            XCTAssertFalse(html.contains("src="), "\(source) must not reach the page; got: \(html)")
        }
    }

    func testAllowedAndRelativeDestinationsAreKept() {
        for destination in ["https://example.com/", "http://example.com/", "mailto:someone@example.com",
                            "two.md", "../up/three.markdown", "sub/four.md#part", "#section", "?q=1", "/abs/five.md"] {
            let html = MarkdownRenderer.renderBody(markdown: "[label](\(destination))")
            XCTAssertTrue(html.contains("href=\"\(destination)\""), "\(destination) must be kept; got: \(html)")
        }
        let image = MarkdownRenderer.renderBody(markdown: "![alt](images/pic.png)")
        XCTAssertTrue(image.contains("src=\"images/pic.png\""), "A relative image is kept; got: \(image)")
    }

    func testIssue11Repro() throws {
        let url = fixtureURL("code-with-html")
        let markdown = try String(contentsOf: url, encoding: .utf8)
        let html = MarkdownRenderer.renderBody(markdown: markdown)

        let preCount = html.components(separatedBy: "<pre><code").count - 1
        XCTAssertEqual(preCount, 2, "Expected exactly two code blocks; got \(preCount). HTML:\n\(html)")

        XCTAssertTrue(html.contains("Paragraph between blocks."), "Paragraph between code blocks must be preserved")
        XCTAssertFalse(html.contains("<table>"), "Must not emit raw <table> tag")
        XCTAssertFalse(html.contains("<pattern>"), "Must not emit raw <pattern> tag")
    }

    func testIssue11ReproViaRender() throws {
        // Exercise the public render() path (used by the extension), not just renderBody.
        let url = fixtureURL("code-with-html")
        let markdown = try String(contentsOf: url, encoding: .utf8)
        let html = MarkdownRenderer.render(markdown: markdown)

        let preCount = html.components(separatedBy: "<pre><code").count - 1
        XCTAssertEqual(preCount, 2, "Expected exactly two code blocks; got \(preCount).")
        XCTAssertTrue(html.contains("&lt;table&gt;"), "render() must escape angle brackets in code blocks")
        XCTAssertTrue(html.contains("Paragraph between blocks."), "Paragraph between code blocks must be preserved")
    }

    func testPlainHeadingUnchanged() {
        // Regression guard: ordinary headings must not be mangled by the heading pass.
        let html = MarkdownRenderer.renderBody(markdown: "## Regular Heading")
        XCTAssertTrue(html.contains("<h2 id=\"regular-heading\">Regular Heading</h2>"),
                      "Plain heading must render verbatim; got: \(html)")
    }

    func testHeadingWithInlineCodeNoDoubleEscape() {
        // A heading's inline code is escaped once, by the formatter, as it
        // descends into the heading's children. Regression guard against
        // re-escaping that output: any "&" must appear as "&amp;", never as
        // "&amp;amp;" or "&amp;lt;".
        let html = MarkdownRenderer.renderBody(markdown: "## Using `<div>`")
        XCTAssertTrue(html.contains("&lt;div&gt;"), "Angle brackets must be escaped once; got: \(html)")
        XCTAssertFalse(html.contains("&amp;lt;"), "Must not double-escape; got: \(html)")
        XCTAssertFalse(html.contains("&amp;amp;"), "Must not double-escape; got: \(html)")
    }

    // MARK: - Tagfilter

    func testTagfilterEscapesRawTextTagsInline() {
        for tag in tagfilterTags {
            let mixed = mixedCase(tag)
            let html = MarkdownRenderer.renderBody(markdown: "a <\(mixed)>b</\(mixed)> c")
            XCTAssertTrue(html.contains("&lt;\(mixed)>b&lt;/\(mixed)>"), "<\(mixed)> must show as text; got: \(html)")
            XCTAssertNil(html.range(of: "<\(tag)", options: .caseInsensitive),
                         "No live <\(tag)> may remain; got: \(html)")
            XCTAssertNil(html.range(of: "</\(tag)", options: .caseInsensitive),
                         "No live </\(tag)> may remain; got: \(html)")
        }
    }

    func testTagfilterEscapesRawTextTagsInBlocks() {
        for tag in tagfilterTags {
            let mixed = mixedCase(tag)
            let html = MarkdownRenderer.renderBody(markdown: "<\(mixed) class=\"x\">\nb\n</\(mixed)>\n\nAfter.")
            XCTAssertTrue(html.contains("&lt;\(mixed) class=\"x\">"), "<\(mixed)> must show as text; got: \(html)")
            XCTAssertNil(html.range(of: "<\(tag)", options: .caseInsensitive),
                         "No live <\(tag)> may remain; got: \(html)")
            XCTAssertNil(html.range(of: "</\(tag)", options: .caseInsensitive),
                         "No live </\(tag)> may remain; got: \(html)")
        }
    }

    func testTagfilterCatchesEveryWayABrowserEndsTheTagName() {
        // The browser's tag name ends at whitespace, `/` or `>`, so each of
        // these opens a <title>; `<title-card>` names another element.
        for raw in ["<title/>", "<title\tx>", "<title\nx>", "<TITLE >"] {
            let html = MarkdownRenderer.renderBody(markdown: "a \(raw) b")
            XCTAssertNil(html.range(of: "<title", options: .caseInsensitive),
                         "\(raw.debugDescription) must not stay live; got: \(html)")
        }
        let html = MarkdownRenderer.renderBody(markdown: "a <title-card> b")
        XCTAssertTrue(html.contains("<title-card>"), "Only the listed tags are filtered; got: \(html)")
    }

    func testTagfilterLeavesOtherHTMLLive() {
        let html = MarkdownRenderer.renderBody(markdown: """
        <details><summary>More</summary>Body</details>

        Press <kbd>⌘</kbd>, line<br>break, <img src="a.png" alt="a">.
        """)
        for tag in ["<details>", "<summary>", "<kbd>", "<br>", "<img src="] {
            XCTAssertTrue(html.contains(tag), "\(tag) must stay live HTML; got: \(html)")
        }
    }

    // MARK: - Content Security Policy

    func testOnlyMdqlsOwnScriptsCarryThePagesNonce() throws {
        let html = MarkdownRenderer.render(markdown: "# Title\n\n- [ ] task", showBackButton: true, interactive: true)
        let policy = try XCTUnwrap(
            firstMatch(of: #"<meta http-equiv="Content-Security-Policy" content="([^"]*)">"#, in: html),
            "The page must carry a Content-Security-Policy")
        let nonce = try XCTUnwrap(firstMatch(of: #"script-src 'nonce-([^']+)'"#, in: policy),
                                  "script-src must name a nonce")
        XCTAssertFalse(policy.contains("unsafe-inline"), policy)
        XCTAssertFalse(policy.contains("unsafe-eval"), policy)
        XCTAssertTrue(policy.contains("object-src 'none'"), policy)
        XCTAssertTrue(policy.contains("base-uri 'none'"), policy)

        let scripts = html.components(separatedBy: "<script").dropFirst()
        XCTAssertFalse(scripts.isEmpty, "mdql's own script must be on the page")
        for script in scripts {
            XCTAssertTrue(script.hasPrefix(" nonce=\"\(nonce)\">"),
                          "Every mdql script must carry the nonce: <script\(script.prefix(40))")
        }
        XCTAssertNil(html.range(of: #"\son[a-z]+\s*="#, options: .regularExpression),
                     "mdql's markup must not use inline event handlers, which the policy blocks")
    }

    func testEachRenderHasItsOwnNonce() throws {
        let pattern = #"'nonce-([^']+)'"#
        let first = try firstMatch(of: pattern, in: MarkdownRenderer.render(markdown: "x"))
        let second = try firstMatch(of: pattern, in: MarkdownRenderer.render(markdown: "x"))
        XCTAssertNotNil(first)
        XCTAssertNotEqual(first, second, "A document must not be able to know the nonce in advance")
    }

    private func mixedCase(_ text: String) -> String {
        String(text.enumerated().map { $0.offset.isMultiple(of: 2) ? Character($0.element.uppercased()) : $0.element })
    }

    private func firstMatch(of pattern: String, in text: String) throws -> String? {
        let regex = try NSRegularExpression(pattern: pattern)
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
