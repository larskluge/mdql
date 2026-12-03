import XCTest

extension PreviewControllerTests {

    // MARK: - openMarkdown handler

    func testLoadMarkdownFileUpdatesFileURL() throws {
        let controller = PreviewController()
        controller.loadView()

        // Create a temp directory with two .md files
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let file1 = tmpDir.appendingPathComponent("one.md")
        let file2 = tmpDir.appendingPathComponent("two.md")
        try "# One".write(to: file1, atomically: true, encoding: .utf8)
        try "# Two".write(to: file2, atomically: true, encoding: .utf8)

        // Load file1, then navigate to file2
        try controller.loadMarkdownFile(at: file1)
        XCTAssertEqual(controller.fileURL?.lastPathComponent, "one.md")

        try controller.loadMarkdownFile(at: file2)
        XCTAssertEqual(controller.fileURL?.lastPathComponent, "two.md")
    }

    func testHandleOpenMarkdownIgnoresNonMdExtension() {
        // handleOpenMarkdown checks extension before calling XPC
        let controller = PreviewController()
        controller.loadView()

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file1 = tmpDir.appendingPathComponent("one.md")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        try? "# One".write(to: file1, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        controller.preparePreviewOfFile(at: file1) { _ in }
        controller.handleOpenMarkdown("notes.txt")

        // fileURL unchanged because extension guard rejects .txt
        XCTAssertEqual(controller.fileURL?.lastPathComponent, "one.md",
                       "Should not navigate to non-markdown files")
    }

    func testHandleOpenMarkdownReadsOnlyMarkdownUnderTheDocumentsFolder() throws {
        let root = try makeFolder()
        let document = try write("# One", to: root.appendingPathComponent("docs/one.md"))
        try write("# Two", to: root.appendingPathComponent("docs/two.md"))
        try write("# Deep", to: root.appendingPathComponent("docs/sub/deep.md"))
        try write("plain", to: root.appendingPathComponent("docs/notes.txt"))
        let outside = try write("secret", to: root.appendingPathComponent("private.md"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("docs/link.md"),
                                                   withDestinationURL: outside)

        let controller = MarkdownWebController()
        var read: [String] = []
        controller.readFile = { url, completion in
            read.append(url.lastPathComponent)
            completion(MarkdownText.read(url))
        }
        try controller.loadMarkdownFile(at: document)

        for href in [outside.path, "../private.md", "link.md", "notes.txt"] {
            controller.handleOpenMarkdown(href)
        }
        XCTAssertEqual(read, [], "Nothing outside the document's folder, and nothing but Markdown, may be read")

        controller.handleOpenMarkdown("sub/deep.md")
        controller.handleOpenMarkdown("../two.md")
        controller.handleOpenMarkdown("../../private.md")
        XCTAssertEqual(read, ["deep.md", "two.md"],
                       "A sibling and a subfolder file may be read, the folder staying the original document's")
        XCTAssertEqual(controller.fileURL?.lastPathComponent, "two.md")
    }

    func testFileURLDidChangeFiresWhenFollowingALinkToAnotherFile() throws {
        // The host app titles its window from this callback. Without it the
        // titlebar — and the path menu behind it — keeps naming the file the
        // reader has already navigated away from.
        let controller = MarkdownWebController()
        controller.readFile = { url, completion in
            completion(MarkdownText.read(url))
        }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let file1 = tmpDir.appendingPathComponent("one.md")
        let file2 = tmpDir.appendingPathComponent("two.md")
        try "# One".write(to: file1, atomically: true, encoding: .utf8)
        try "# Two".write(to: file2, atomically: true, encoding: .utf8)

        var observed: [String] = []
        controller.fileURLDidChange = { observed.append($0?.lastPathComponent ?? "nil") }

        try controller.loadMarkdownFile(at: file1)
        controller.handleOpenMarkdown("two.md")

        XCTAssertEqual(observed, ["one.md", "two.md"],
                       "Every change of rendered file must be reported to the host")
    }

    func testALinkToASectionOfAnotherFileReadsThatFile() throws {
        // The fragment is not part of the file name: `two.md#sec` once had the
        // extension `md#sec`, and the link was dropped.
        let controller = MarkdownWebController()
        var read: [String] = []
        controller.readFile = { url, completion in
            read.append(url.lastPathComponent)
            completion(MarkdownText.read(url))
        }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let file1 = tmpDir.appendingPathComponent("one.md")
        try "# One".write(to: file1, atomically: true, encoding: .utf8)
        try "# Two".write(to: tmpDir.appendingPathComponent("two words.md"), atomically: true, encoding: .utf8)

        try controller.loadMarkdownFile(at: file1)
        controller.handleOpenMarkdown("two%20words.md#sec")

        XCTAssertEqual(read, ["two words.md"])
        XCTAssertEqual(controller.fileURL?.lastPathComponent, "two words.md")
    }
}
