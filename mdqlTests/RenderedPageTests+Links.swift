import XCTest
import WebKit

extension RenderedPageTests {

    // MARK: - mdql's own features still work

    func testFollowingAMarkdownLinkAndGoingBackStillWork() throws {
        let shown = try show("[Two](two.md)")
        let two = shown.file.deletingLastPathComponent().appendingPathComponent("two.md")
        try Data("Second page.".utf8).write(to: two)

        let followed = expectation(description: "followed the link to two.md")
        let wentBack = expectation(description: "went back to the first file")
        shown.controller.fileURLDidChange = { url in
            if url?.lastPathComponent == "two.md" { followed.fulfill() }
            if url?.lastPathComponent == shown.file.lastPathComponent { wentBack.fulfill() }
        }

        try evaluate("document.querySelector('a').click(); true", in: shown.webView)
        wait(for: [followed], timeout: 10)
        try waitUntil("!!document.getElementById('mdql-back') && document.readyState === 'complete'", in: shown.webView)
        try evaluate("document.getElementById('mdql-back').click(); true", in: shown.webView)
        wait(for: [wentBack], timeout: 10)
    }

    func testCheckboxStillToggles() throws {
        let toggled = expectation(description: "toggleCheckbox reached Swift")
        var toggledOffset: Int?
        var toggledChecked: Bool?
        let page = try show("- [ ] task") { controller in
            controller.toggleCheckbox = { offset, checked, completion in
                toggledOffset = offset
                toggledChecked = checked
                completion(.toggled)
                toggled.fulfill()
            }
        }.webView

        try evaluate("document.querySelector('input[type=checkbox]').click(); true", in: page)
        wait(for: [toggled], timeout: 10)
        XCTAssertEqual(toggledOffset, 3)
        XCTAssertEqual(toggledChecked, true)
    }

    func testExternalLinkStillOpens() throws {
        let opened = expectation(description: "openURL reached Swift")
        var openedURL: URL?
        let page = try show("[site](https://example.com/)") { controller in
            controller.openURL = { url, done in
                openedURL = url
                done(nil)
                opened.fulfill()
            }
        }.webView

        try evaluate("document.querySelector('a').click(); true", in: page)
        wait(for: [opened], timeout: 10)
        XCTAssertEqual(openedURL?.absoluteString, "https://example.com/")
    }

    func testDetailsAndImagesStillRenderAsHTML() throws {
        let dot = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
        let page = try show("<details><summary>s</summary>b</details>\n\n"
                            + "<img alt=\"dot\" src=\"data:image/png;base64,\(dot)\">").webView

        XCTAssertEqual(try evaluate("!!document.querySelector('.markdown-body details > summary')", in: page) as? Bool,
                       true, "<details> must render as an element")
        XCTAssertEqual(try evaluate("document.querySelector('.markdown-body img').naturalWidth", in: page) as? Int, 1,
                       "A data: image must load")
    }

    func testALinkToASectionOfAnotherFileOpensItThereAndBackReturns() throws {
        let shown = try show("[Section](two.md#sec)")
        let two = shown.file.deletingLastPathComponent().appendingPathComponent("two.md")
        try Data("Top.\n\n\(filler)\n\n<h2 id=\"sec\">Section</h2>\n\nSection text.\n\n\(filler)".utf8).write(to: two)

        let followed = expectation(description: "followed the link to two.md")
        let wentBack = expectation(description: "went back to the first file")
        shown.controller.fileURLDidChange = { url in
            if url?.lastPathComponent == "two.md" { followed.fulfill() }
            if url?.lastPathComponent == shown.file.lastPathComponent { wentBack.fulfill() }
        }

        try evaluate("document.querySelector('a').click(); true", in: shown.webView)
        wait(for: [followed], timeout: 10)
        try waitUntilScrolled(to: "sec", in: shown.webView)
        try evaluate("document.getElementById('mdql-back').click(); true", in: shown.webView)
        wait(for: [wentBack], timeout: 10)
    }

    func testALinkToAHeadingOfAnotherFileScrollsToIt() throws {
        let shown = try show("[Setup](two.md#setup)")
        let two = shown.file.deletingLastPathComponent().appendingPathComponent("two.md")
        try Data("Top.\n\n\(filler)\n\n## Setup\n\nSetup text.\n\n\(filler)".utf8).write(to: two)

        let followed = expectation(description: "followed the link to two.md")
        shown.controller.fileURLDidChange = { url in
            if url?.lastPathComponent == "two.md" { followed.fulfill() }
        }
        try evaluate("document.querySelector('a').click(); true", in: shown.webView)
        wait(for: [followed], timeout: 10)
        try waitUntilScrolled(to: "setup", in: shown.webView)
    }

    func testALinkToAHeadingInTheSameFileScrollsToIt() throws {
        let page = try show("[Setup](#setup)\n\n\(filler)\n\n## Setup\n\nSetup text.\n\n\(filler)").webView
        try evaluate("document.querySelector('a').click(); true", in: page)
        try waitUntilScrolled(to: "setup", in: page)
        XCTAssertEqual(page.url?.absoluteString, "about:blank", "A jump within the page stays on mdql's page")
    }

    func testAPercentEncodedSameFileLinkScrollsToItsHeading() throws {
        let page = try show("[Café](#caf%C3%A9)\n\n\(filler)\n\n## Café\n\nText.\n\n\(filler)").webView
        try evaluate("document.querySelector('a').click(); true", in: page)
        try waitUntilScrolled(to: "café", in: page)
    }

    func testInTheViewerALinkToAHeadingInTheSameFileLandsBelowTheTitlebar() throws {
        let page = try showUnderTitlebar("[Setup](#setup)\n\n\(filler)\n\n## Setup\n\nSetup text.\n\n\(filler)").webView
        try evaluate("document.querySelector('a').click(); true", in: page)
        try waitUntilScrolledBelowTitlebar(to: "setup", in: page)
    }

    func testInTheViewerALinkToAHeadingOfAnotherFileLandsBelowTheTitlebar() throws {
        let shown = try showUnderTitlebar("[Setup](two.md#setup)")
        let two = shown.file.deletingLastPathComponent().appendingPathComponent("two.md")
        try Data("Top.\n\n\(filler)\n\n## Setup\n\nSetup text.\n\n\(filler)".utf8).write(to: two)

        let followed = expectation(description: "followed the link to two.md")
        shown.controller.fileURLDidChange = { url in
            if url?.lastPathComponent == "two.md" { followed.fulfill() }
        }
        try evaluate("document.querySelector('a').click(); true", in: shown.webView)
        wait(for: [followed], timeout: 10)
        try waitUntilScrolledBelowTitlebar(to: "setup", in: shown.webView)
    }

    // MARK: - The back button covers no text

    func testInANarrowWindowTheBackButtonCoversNoHeading() throws {
        for inViewer in [true, false] {
            let host = inViewer ? "viewer" : "Quick Look"
            let shown = try show("[Two](two.md)", width: 600, inViewer: inViewer)
            try follow(shown, to: "# Watering the garden\n\nAt dawn.")
            let back = try rect(of: "#mdql-back", in: shown.webView)
            let heading = try textRect(of: ".markdown-body h1", in: shown.webView)
            XCTAssertFalse(heading.intersects(back),
                           "\(host): the back button \(back) covers the first heading \(heading)")
        }

        let shown = try show("[Watering](two.md#watering)", width: 600, inViewer: true)
        try follow(shown, to: "Top.\n\n\(filler)\n\n## Watering\n\nAt dawn.\n\n\(filler)")
        try waitUntilScrolledBelowTitlebar(to: "watering", in: shown.webView)
        let back = try rect(of: "#mdql-back", in: shown.webView)
        let heading = try textRect(of: "#watering", in: shown.webView)
        XCTAssertFalse(heading.intersects(back),
                       "viewer: the back button \(back) covers the heading a section link landed on \(heading)")
    }

    func testInAWideWindowTheBackButtonMovesNoText() throws {
        let second = "# Watering the garden\n\nAt dawn."
        for inViewer in [true, false] {
            let without = try show(second, width: 1200, inViewer: inViewer)
            let with = try show("[Two](two.md)", width: 1200, inViewer: inViewer)
            try follow(with, to: second)
            XCTAssertEqual(try rect(of: ".markdown-body", in: with.webView).minX,
                           try rect(of: ".markdown-body", in: without.webView).minX, accuracy: 0.5,
                           "\(inViewer ? "viewer" : "Quick Look"): the text starts where it does without a back button")
        }
    }

    func testInANarrowWindowAPageWithoutABackButtonStartsItsTextAtTheBodysPadding() throws {
        for inViewer in [true, false] {
            let page = try show("# Watering the garden\n\nAt dawn.", width: 600, inViewer: inViewer).webView
            XCTAssertEqual(try rect(of: ".markdown-body", in: page).minX, 30, accuracy: 0.5,
                           "\(inViewer ? "viewer" : "Quick Look"): no back button, no room kept for one")
        }
    }

    // MARK: - Helpers

    /// Clicks the page's first link, to `two.md` beside it holding `markdown`,
    /// and waits until that shows, with its back button.
    func follow(_ shown: Shown, to markdown: String) throws {
        try Data(markdown.utf8).write(to: shown.file.deletingLastPathComponent().appendingPathComponent("two.md"))
        try evaluate("document.querySelector('a').click(); true", in: shown.webView)
        try waitUntil("!!document.getElementById('mdql-back') && document.readyState === 'complete'", in: shown.webView)
    }

    /// `show`, `width` points wide, with the viewer's chrome when `inViewer`, else as Quick Look shows it.
    private func show(_ markdown: String, width: CGFloat, inViewer: Bool) throws -> Shown {
        try show(markdown) { controller in
            controller.webView.setFrameSize(NSSize(width: width, height: MarkdownRenderer.previewSize.height))
            controller.appChrome = inViewer
            controller.topInset = inViewer ? 28 : 0
        }
    }

    /// Waits until the page has scrolled the element with `id` to its top.
    private func waitUntilScrolled(to id: String, in page: WKWebView,
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        let target = "document.getElementById(\(String(reflecting: id)))"
        try waitUntil("document.readyState === 'complete' && !!\(target) && window.scrollY > 0"
                      + " && Math.abs(\(target).getBoundingClientRect().top) < 2",
                      in: page, file: file, line: line)
    }

    /// `show`, with the viewer's chrome: a transparent titlebar 28 px high, its fade below.
    private func showUnderTitlebar(_ markdown: String) throws -> Shown {
        try show(markdown) { controller in
            controller.appChrome = true
            controller.topInset = 28
        }
    }

    /// Waits until the page has scrolled the element with `id` to where the viewer's
    /// first heading sits at scroll top: below the titlebar and its 50 px fade.
    private func waitUntilScrolledBelowTitlebar(to id: String, in page: WKWebView,
                                                file: StaticString = #filePath, line: UInt = #line) throws {
        let target = "document.getElementById(\(String(reflecting: id)))"
        try waitUntil("document.readyState === 'complete' && !!\(target) && window.scrollY > 0",
                      in: page, file: file, line: line)
        let measured = try XCTUnwrap(evaluate("""
            [\(target).getBoundingClientRect().top,
             parseFloat(getComputedStyle(document.body).paddingTop),
             parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--mdql-top'))]
            """, in: page) as? [Double], file: file, line: line)
        let (top, padding, inset) = (measured[0], measured[1], measured[2])
        XCTAssertGreaterThanOrEqual(top, 50, "Lands under the fade", file: file, line: line)
        XCTAssertGreaterThanOrEqual(top, inset, "Lands under the titlebar", file: file, line: line)
        XCTAssertEqual(top, padding, accuracy: 1, "Lands elsewhere than the first heading sits at scroll top",
                       file: file, line: line)
    }
}
