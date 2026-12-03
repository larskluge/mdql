import XCTest
import WebKit

extension RenderedPageTests {

    // MARK: - Problems show on top, what is fine to miss at the bottom

    func testTheNoticeSitsOnTheBackButtonsLineBesideIt() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let page = try showSecondPage(in: appearance).webView
            try showRefusal(in: page)
            let back = try rect(of: "#mdql-back", in: page)
            let notice = try rect(of: "#mdql-notices .mdql-notice", in: page)

            XCTAssertLessThanOrEqual(back.maxX, notice.minX,
                                     "\(appearance): the notice must sit beside the back button, never under it")
            XCTAssertEqual(back.minY, notice.minY, accuracy: 0.5,
                           "\(appearance): the notice and the back button share their top")
            XCTAssertEqual(back.height, notice.height, accuracy: 0.5,
                           "\(appearance): the notice and the back button share their height")
            XCTAssertEqual(back.minY, 20, accuracy: 0.5, "\(appearance): 20 px from the top of a page with no titlebar")
            XCTAssertEqual(back.minX, 20, accuracy: 0.5, "\(appearance): 20 px from the left")
            XCTAssertEqual(back.width, 36, accuracy: 0.5)
            XCTAssertEqual(back.height, 36, accuracy: 0.5)
        }
    }

    func testTheNoticeAndTheLabelAreOneSizeAndClipNoDescender() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let page = try show("Text.", appearance: appearance).webView
            try showRefusal(in: page)
            try evaluate("window.__mdqlShowToast('Opening example.org — typography', 'web'); true", in: page)

            let style = "['paddingTop', 'paddingRight', 'paddingBottom', 'paddingLeft', "
                + "'borderTopLeftRadius', 'borderBottomRightRadius', 'lineHeight', 'fontSize']"
            let values = "\(style).map(function (k) { return s[k]; })"
            let notice = try XCTUnwrap(evaluate(
                "var s = getComputedStyle(document.querySelector('#mdql-notices .mdql-notice')); \(values)",
                in: page) as? [String])
            let label = try XCTUnwrap(evaluate(
                "var s = getComputedStyle(document.getElementById('mdql-label')); \(values)",
                in: page) as? [String])
            XCTAssertEqual(notice, label, "\(appearance): the notice and the label share padding, radius and type")
            XCTAssertEqual(notice, ["9px", "14px", "9px", "14px", "10px", "10px", "17.5px", "12.5px"], "\(appearance)")

            let noticeRect = try rect(of: "#mdql-notices .mdql-notice", in: page)
            let labelRect = try rect(of: "#mdql-label", in: page)
            let height = try XCTUnwrap(evaluate("window.innerHeight", in: page) as? Double)
            XCTAssertEqual(noticeRect.minY, 20, accuracy: 0.5, "\(appearance): the notice's gap from the top edge")
            XCTAssertEqual(height - labelRect.maxY, 20, accuracy: 0.5,
                           "\(appearance): the label's gap from the bottom edge")
            XCTAssertEqual(noticeRect.height, labelRect.height, accuracy: 0.5, "\(appearance): one size top and bottom")

            let clipped = try XCTUnwrap(evaluate("""
                Array.from(document.querySelectorAll('#mdql-notices .mdql-text, #mdql-label .mdql-text'))
                    .filter(function (el) { return el.scrollHeight > el.clientHeight; }).length
                """, in: page) as? Int)
            XCTAssertEqual(clipped, 0, "\(appearance): no text in the notice or the label may be clipped")
        }
    }

    func testContentMovesDownBelowTheNoticesAtScrollTop() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let shown = try show("# Heading\n\nText.", appearance: appearance)
            try showRefusal(in: shown.webView)
            shown.controller.show(PageNotice(id: "second", kind: .failed, text: "Couldn't open the link",
                                             detail: "a second problem"))
            try waitForNotice(.failed, "Couldn't open the link · a second problem", in: shown.webView)
            try waitUntil("""
                (function () {
                    var notices = document.querySelectorAll('#mdql-notices .mdql-notice');
                    var last = notices[notices.length - 1].getBoundingClientRect();
                    return document.querySelector('.markdown-body > :first-child').getBoundingClientRect().top
                        >= last.bottom;
                })()
                """, in: shown.webView)
            let tops = try XCTUnwrap(evaluate("Array.from(document.querySelectorAll('#mdql-notices .mdql-notice'))"
                                              + ".map(function (el) { return el.getBoundingClientRect().top; })",
                                              in: shown.webView) as? [Double])
            XCTAssertEqual(tops.count, 2, "\(appearance): two problems stack")
            XCTAssertEqual(tops[1] - tops[0], 36 + 8, accuracy: 0.5, "\(appearance): stacked 8 px apart")
        }
    }

    func testALastingNoticeStacksFirst() throws {
        let shown = try show("Text.")
        try showRefusal(in: shown.webView)
        shown.controller.show(PageNotice(id: "lasting", kind: .waiting, text: "page.md was moved or deleted",
                                         lasting: true))
        try waitForNotice(.waiting, "page.md was moved or deleted", in: shown.webView)
        XCTAssertEqual(try notices(in: shown.webView),
                       ["waiting: page.md was moved or deleted", "refused: Not opened · smb: links are off in mdql"])
    }

    func testTheVersionSitsFaintAtTheBottomRight() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let page = try show("Text.", appearance: appearance).webView
            let version = try rect(of: "#mdql-version", in: page)
            let width = try XCTUnwrap(evaluate("window.innerWidth", in: page) as? Double)
            let height = try XCTUnwrap(evaluate("window.innerHeight", in: page) as? Double)
            XCTAssertEqual(width - version.maxX, 12, accuracy: 0.5, "\(appearance)")
            XCTAssertEqual(height - version.maxY, 8, accuracy: 0.5, "\(appearance)")
        }
    }

    func testTheGlassFollowsTheAppearance() throws {
        let expected: [NSAppearance.Name: String] = [.aqua: "rgba(255, 255, 255, 0.74)",
                                                     .darkAqua: "rgba(44, 44, 46, 0.72)"]
        for (appearance, background) in expected {
            let page = try show("Text.", appearance: appearance).webView
            try showRefusal(in: page)
            XCTAssertEqual(try evaluate("matchMedia('(prefers-color-scheme: dark)').matches", in: page) as? Bool,
                           appearance == .darkAqua)
            XCTAssertEqual(try evaluate("getComputedStyle(document.querySelector('#mdql-notices .mdql-notice'))"
                                        + ".backgroundColor", in: page) as? String,
                           background, "\(appearance)")
            XCTAssertEqual(try evaluate("getComputedStyle(document.getElementById('mdql-label')).backgroundColor",
                                        in: page) as? String,
                           background, "\(appearance)")
        }
    }

    func testHoveringALinkShowsWhereItGoesInTheLabel() throws {
        let page = try show("[site](https://example.com/projects/timeline) and [notes](notes.md)").webView
        try evaluate("document.querySelector('a[href^=\"https\"]')"
                     + ".dispatchEvent(new MouseEvent('mouseover', {bubbles: true})); true", in: page)
        XCTAssertEqual(try evaluate("document.getElementById('mdql-label').textContent", in: page) as? String,
                       "example.com/projects/timeline")
        XCTAssertEqual(try evaluate("document.getElementById('mdql-label').classList.contains('visible')",
                                    in: page) as? Bool, true)

        try evaluate("document.querySelector('a[href=\"notes.md\"]')"
                     + ".dispatchEvent(new MouseEvent('mouseover', {bubbles: true})); true", in: page)
        XCTAssertEqual(try evaluate("document.getElementById('mdql-label').textContent", in: page) as? String,
                       "notes.md · opens here")

        try evaluate("document.querySelector('a[href=\"notes.md\"]')"
                     + ".dispatchEvent(new MouseEvent('mouseout', {bubbles: true})); true", in: page)
        XCTAssertEqual(try evaluate("document.getElementById('mdql-label').classList.contains('visible')",
                                    in: page) as? Bool, false)
        XCTAssertEqual(try evaluate("document.getElementById('mdql-status') === null", in: page) as? Bool, true,
                       "The full-width hover strip is gone")
    }

    func testClickingAWebLinkSaysItIsOpening() throws {
        let page = try show("[site](https://example.com/projects/timeline)").webView
        try evaluate("document.querySelector('a').click(); true", in: page)
        XCTAssertEqual(try evaluate("document.getElementById('mdql-label').textContent", in: page) as? String,
                       "Opening example.com")
    }

    // MARK: - Helpers

    /// `show`, in `appearance`.
    private func show(_ markdown: String, appearance: NSAppearance.Name) throws -> Shown {
        try show(markdown) { $0.webView.appearance = NSAppearance(named: appearance) }
    }

    /// A page reached by following a link, which has a back button.
    private func showSecondPage(in appearance: NSAppearance.Name) throws -> Shown {
        let shown = try show("[Two](two.md)", appearance: appearance)
        try follow(shown, to: "Second page.")
        return shown
    }

    /// Shows the grey notice a refused `smb:` link gets, at rest.
    private func showRefusal(in page: WKWebView, file: StaticString = #filePath, line: UInt = #line) throws {
        try stopMotion(in: page)
        try evaluate("window.webkit.messageHandlers.mdql.postMessage("
                     + "{action: 'openURL', url: 'smb://server/share'}); true", in: page)
        try waitForNotice(.refused, "Not opened · smb: links are off in mdql", in: page, file: file, line: line)
    }

    /// An offscreen web view never advances its animations and transitions,
    /// so a notice would stay where it enters from: this measures the page at
    /// rest instead.
    private func stopMotion(in page: WKWebView) throws {
        try evaluate("""
            var still = document.createElement('style');
            still.textContent = '*, *::before, *::after { animation: none !important; transition: none !important; }';
            document.head.appendChild(still);
            true
            """, in: page)
    }
}
