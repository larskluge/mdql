import XCTest

extension MarkdownRendererTests {

    // MARK: - Interactive checkboxes (host app mode)

    func testInteractiveCheckboxesCarryTheOffsetOfTheirMarker() {
        let markdown = """
        - [ ] one
        - [x] two
        """
        let html = MarkdownRenderer.render(markdown: markdown, interactive: true)
        XCTAssertTrue(html.contains(#"<input type="checkbox" data-cb-offset="3" />"#), html)
        XCTAssertTrue(html.contains(#"<input type="checkbox" checked="" data-cb-offset="13" />"#), html)
    }

    func testCheckboxOffsetsCountTheFrontMatter() {
        let markdown = "---\ntitle: Plan\n---\n- [ ] one\n"
        let html = MarkdownRenderer.renderBody(markdown: markdown, interactive: true)
        XCTAssertTrue(html.contains(#"data-cb-offset="23""#), html)
    }

    func testACheckboxShowsTheStateOfItsOwnMarker() {
        // cmark-gfm checks an item when `[x]` appears anywhere on its line; the
        // marker is what a click flips, so it is what the checkbox shows.
        let html = MarkdownRenderer.renderBody(markdown: "- [ ] compare with [x]\n", interactive: true)
        XCTAssertTrue(html.contains(#"<input type="checkbox" data-cb-offset="3" />"#), html)
    }

    func testOnlyRealTasksGetACheckbox() {
        let markdown = "    - [ ] indented code\n\n<!--\n- [ ] comment\n-->\n\n````\n```\n- [ ] fence\n```\n````\n"
        let html = MarkdownRenderer.renderBody(markdown: markdown, interactive: true)
        XCTAssertFalse(html.contains("<input"), html)
    }

    func testInteractiveModeStripsDisabledAttribute() {
        let markdown = "- [ ] task\n"
        let html = MarkdownRenderer.render(markdown: markdown, interactive: true)
        XCTAssertFalse(html.contains("disabled"),
                       "Interactive mode should not have disabled attribute on checkboxes")
    }

    func testNonInteractiveModeIsUnchanged() {
        let markdown = "- [ ] task\n"
        let html = MarkdownRenderer.render(markdown: markdown) // default interactive=false
        XCTAssertTrue(html.contains(#"<input type="checkbox" disabled="" /> "#),
                      "Non-interactive mode keeps the formatter's disabled checkbox, without an offset")
    }

    func testInteractiveModeIncludesToggleClickHandler() {
        let markdown = "- [ ] task\n"
        let html = MarkdownRenderer.render(markdown: markdown, interactive: true)
        XCTAssertTrue(html.contains("toggleCheckbox"),
                      "Interactive mode should include the toggle JS handler")
    }

    func testRenderBodyAddsOffsetsInInteractiveMode() {
        // renderBody is used by FileWatcher for innerHTML updates — its
        // checkboxes must carry offsets too, or a reloaded page cannot toggle.
        let markdown = "- [ ] one\n- [ ] two\n"
        let body = MarkdownRenderer.renderBody(markdown: markdown, interactive: true)
        XCTAssertTrue(body.contains(#"data-cb-offset="3""#))
        XCTAssertTrue(body.contains(#"data-cb-offset="13""#))
        XCTAssertFalse(body.contains("disabled"))
    }
}
