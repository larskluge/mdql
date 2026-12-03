import XCTest

extension MarkdownRendererTests {

    // MARK: - Heading ids
    // Each heading's id is GitHub's slug of its text, so that a link written
    // for GitHub, `guide.md#setup` or `#setup`, names it.

    /// The ids of the rendered headings, in order; nil for one without.
    private func headingIDs(_ markdown: String) throws -> [String?] {
        let html = MarkdownRenderer.renderBody(markdown: markdown)
        let heading = try NSRegularExpression(pattern: #"<h[1-6](?: id="([^"]*)")?>"#)
        return heading.matches(in: html, range: NSRange(html.startIndex..., in: html)).map { match in
            Range(match.range(at: 1), in: html).map { String(html[$0]) }
        }
    }

    func testAHeadingsIdIsItsSlug() {
        XCTAssertEqual(MarkdownRenderer.renderBody(markdown: "## Setup"), "<h2 id=\"setup\">Setup</h2>\n")
    }

    func testTheSlugIsLowercaseWithoutPunctuationAndDashesForSpaces() {
        XCTAssertEqual(try headingIDs("# Hello, World! (v2.0)"), ["hello-world-v20"])
        XCTAssertEqual(try headingIDs("# snake_case & kebab-case"), ["snake_case--kebab-case"])
        XCTAssertEqual(try headingIDs("# Two  spaces"), ["two--spaces"])
    }

    func testTheSlugKeepsLettersOfEveryScriptAndDropsSymbols() {
        XCTAssertEqual(try headingIDs("# Café über 日本"), ["café-über-日本"])
        XCTAssertEqual(try headingIDs("# 🎉 Party"), ["-party"])
    }

    func testTheSlugIsTheTextTheHeadingShows() {
        XCTAssertEqual(try headingIDs("## Using `code`, *emphasis* and [a link](other.md)"),
                       ["using-code-emphasis-and-a-link"])
        XCTAssertEqual(try headingIDs("## Using <Component>"), ["using-component"])
        XCTAssertEqual(try headingIDs("Two\nlines\n==="), ["twolines"])
    }

    func testRepeatedSlugsAreNumbered() {
        XCTAssertEqual(try headingIDs("# Notes\n\n## Notes\n\n### Notes"), ["notes", "notes-1", "notes-2"])
        // A heading whose own slug is a number taken already is numbered too.
        XCTAssertEqual(try headingIDs("# A\n\n# A\n\n# A-1"), ["a", "a-1", "a-1-1"])
    }

    func testAHeadingWithNoLettersOrDigitsHasNoId() {
        XCTAssertEqual(MarkdownRenderer.renderBody(markdown: "## ???"), "<h2>???</h2>\n")
    }

    func testHeadingsInQuotesAndListsGetIdsInDocumentOrder() {
        XCTAssertEqual(try headingIDs("> ## Step\n\n- ## Step\n\n## Step"), ["step", "step-1", "step-2"])
    }
}
