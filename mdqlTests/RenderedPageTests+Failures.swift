import XCTest
import WebKit
import OSLog

extension RenderedPageTests {

    // MARK: - A link mdql won't open, or can't

    func testEachRefusalSaysWhyInGreyAndIsLogged() throws {
        let root = try makeFolder()
        let document = try write("Text.", to: root.appendingPathComponent("docs/page.md"))
        try write("secret", to: root.appendingPathComponent("private.md"))
        try write("plain", to: root.appendingPathComponent("docs/notes.txt"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("docs/chapter.md"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("docs/link.md"),
                                                   withDestinationURL: root.appendingPathComponent("private.md"))
        let controller = try load(document)
        let since = Date()

        let refusals = [
            Refusal("smb://server/share", controller.handleOpenURL, "smb: links are off in mdql"),
            Refusal("../private.md", controller.handleOpenMarkdown, "../private.md is outside this folder"),
            Refusal("link.md", controller.handleOpenMarkdown, "link.md is outside this folder"),
            Refusal("notes.txt", controller.handleOpenMarkdown, "notes.txt isn't a Markdown file"),
            Refusal("chapter.md", controller.handleOpenMarkdown, "chapter.md isn't a regular file")
        ]
        for refusal in refusals {
            refusal.open(refusal.href)
            try waitForNotice(.refused, "Not opened · \(refusal.reason)", in: controller.webView)
        }
        XCTAssertEqual(controller.fileURL, document, "Nothing refused may open")

        let logged = try accessLog(since: since)
        for refusal in refusals {
            XCTAssertTrue(logged.contains { $0.contains(refusal.href.replacingOccurrences(of: "../", with: "")) },
                          "\(refusal.href) must still be logged; logged: \(logged)")
        }
    }

    func testARefusedSchemeInRawHTMLSaysSoWhenClicked() throws {
        var opened: [URL] = []
        let page = try show("<a href=\"smb://server/share\">share</a> and "
                            + "<a href=\"mailto:someone@example.com\">mail</a>") { controller in
            controller.openURL = { url, done in opened.append(url); done(nil) }
        }.webView
        try evaluate("document.querySelector('a[href^=smb]').click(); true", in: page)
        try waitForNotice(.refused, "Not opened · smb: links are off in mdql", in: page)
        try evaluate("document.querySelector('a[href^=mailto]').click(); true", in: page)
        let deadline = Date().addingTimeInterval(5)
        while opened.isEmpty && Date() < deadline { settle(0.05) }
        XCTAssertEqual(opened.map(\.absoluteString), ["mailto:someone@example.com"], "A mailto: link opens")
    }

    func testARelativeLinkToAFileThatIsNotMarkdownSaysWhy() throws {
        let shown = try show("[plain](notes.txt)")
        try write("plain", to: shown.file.deletingLastPathComponent().appendingPathComponent("notes.txt"))
        try evaluate("document.querySelector('a').click(); true", in: shown.webView)
        try waitForNotice(.refused, "Not opened · notes.txt isn't a Markdown file", in: shown.webView)
    }

    func testALinkThatDidNotOpenSaysWhy() throws {
        let page = try show("[site](https://example.com/)") { controller in
            controller.openURL = { _, done in done(PlainError("macOS couldn't open it")) }
        }.webView
        try evaluate("document.querySelector('a').click(); true", in: page)
        try waitForNotice(.failed, "Couldn't open the link · macOS couldn't open it", in: page)
    }

    func testALinkedNoteTheViewerCannotReadSaysWhy() throws {
        let shown = try showInViewer(Data("[Notes](notes.md) and [Gone](gone.md)".utf8))
        let notes = try write("# Notes", to: shown.file.deletingLastPathComponent().appendingPathComponent("notes.md"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: notes.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notes.path)
        }

        try evaluate("document.querySelector('a[href=\"notes.md\"]').click(); true", in: shown.webView)
        try waitForNotice(.failed, "Couldn't open notes.md · no permission to read it", in: shown.webView)
        try evaluate("document.querySelector('a[href=\"gone.md\"]').click(); true", in: shown.webView)
        try waitForNotice(.failed, "Couldn't open gone.md · file not found", in: shown.webView)
        XCTAssertEqual(shown.controller.fileURL, shown.file, "The page stays on the file it showed")
    }

    // MARK: - A file that is not UTF-8 shows anyway

    func testAWindowsLatin1FileShowsWithALastingNoticeAndNoClickableTicks() throws {
        let file = try scratchFile(Data(contentsOf: fixtureURL("windows-1252")))
        let controller = try load(file)
        let page = controller.webView

        let visible = try visibleText(of: page)
        XCTAssertTrue(visible.contains("The crème brûlée costs 5 € and the müesli is über good."), visible)
        try waitForNotice(.failed, "Not UTF-8 · shown as Windows Latin-1, some characters may be off", in: page)
        XCTAssertEqual(try evaluate("document.querySelectorAll('input[type=checkbox]').length", in: page) as? Int, 2)
        XCTAssertEqual(try evaluate("document.querySelectorAll('input[type=checkbox][data-cb-offset]').length",
                                    in: page) as? Int, 0, "A file not read as UTF-8 has no clickable checkbox")
        XCTAssertEqual(try evaluate("Array.from(document.querySelectorAll('input[type=checkbox]'))"
                                    + ".every(function (el) { return el.disabled; })", in: page) as? Bool, true)

        // A live update keeps the notice, as it keeps the encoding.
        var bytes = try Data(contentsOf: file)
        bytes.append(contentsOf: Array("\nMore.\n".utf8))
        try bytes.write(to: file)
        try waitUntil("document.body.innerText.includes('More.')", in: page)
        settle()
        XCTAssertEqual(try notices(in: page),
                       ["failed: Not UTF-8 · shown as Windows Latin-1, some characters may be off"])
        XCTAssertEqual(try evaluate("document.querySelectorAll('input[type=checkbox][data-cb-offset]').length",
                                    in: page) as? Int, 0)

        // Saved as UTF-8, it is an ordinary file again.
        try Data("- [ ] Order the crème brûlée\n".utf8).write(to: file)
        try waitUntil("document.querySelectorAll('input[type=checkbox][data-cb-offset]').length === 1", in: page)
        try waitUntil("document.querySelectorAll('#mdql-notices .mdql-notice:not(.mdql-leaving)').length === 0",
                      in: page)
    }

    func testAUTF8FilesTicksAreClickable() throws {
        let page = try show("- [ ] Order the crème brûlée\n").webView
        XCTAssertEqual(try evaluate("document.querySelectorAll('input[type=checkbox][data-cb-offset]').length",
                                    in: page) as? Int, 1)
        settle()
        XCTAssertEqual(try notices(in: page), [])
    }

    func testAUTF16FileWithAByteOrderMarkShows() throws {
        let page = try load(try scratchFile(Data(contentsOf: fixtureURL("utf16-bom")))).webView
        let visible = try visibleText(of: page)
        XCTAssertTrue(visible.contains("Übung macht den Meister: 5 €."), visible)
        try waitForNotice(.failed, "Not UTF-8 · shown as UTF-16", in: page)
    }

    // MARK: - Helpers

    /// A link mdql refuses: its href, the handler it goes to, and the reason its notice gives.
    private struct Refusal {
        let href: String
        let open: (String) -> Void
        let reason: String

        init(_ href: String, _ open: @escaping (String) -> Void, _ reason: String) {
            self.href = href
            self.open = open
            self.reason = reason
        }
    }

    /// What mdql logged to `com.mdql.app` / `access` since `date`.
    private func accessLog(since date: Date) throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        return try store.getEntries(at: store.position(date: date.addingTimeInterval(-1)))
            .compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == "com.mdql.app" && $0.category == "access" }
            .map(\.composedMessage)
    }
}
