import XCTest
import WebKit

extension RenderedPageTests {

    // MARK: - A click flips that task's marker, and nothing else

    /// Each source holds the tasks `task0`, `task1`, … and decoys that look like a
    /// task to a scan of the lines but render as none. Clicking task N, through the
    /// viewer's own wiring, must flip the byte inside task N's brackets and no other.
    func testClickingATaskFlipsExactlyThatTasksMarker() throws {
        let sources: [(name: String, markdown: [UInt8])] = [
            ("an indented code block",
             Array("Intro.\n\n    - [ ] decoy in indented code\n\n- [ ] task0\n- [ ] task1\n".utf8)),
            ("a 1) list", Array("1) [ ] task0\n\n- [ ] task1\n".utf8)),
            ("a raw <input type=checkbox>",
             Array("Raw: <input type=\"checkbox\"> inline.\n\n- [ ] task0\n- [ ] task1\n".utf8)),
            ("an HTML comment", Array("<!--\n- [ ] decoy in a comment\n-->\n\n- [ ] task0\n- [ ] task1\n".utf8)),
            ("a four-backtick fence holding three",
             Array("````\n```\n- [ ] decoy in a fence\n```\n````\n\n- [ ] task0\n- [ ] task1\n".utf8)),
            ("a UTF-8 BOM", [0xEF, 0xBB, 0xBF] + Array("- [ ] task0\n- [ ] task1\n".utf8)),
            ("front matter", Array("---\ntitle: Plan\n---\n- [ ] task0\n- [ ] task1\n".utf8)),
            ("CRLF line endings", Array("Intro.\r\n\r\n- [ ] task0\r\n- [ ] task1\r\n".utf8)),
            ("a nested list", Array("- parent\n  - [ ] task0\n    - [ ] task1\n".utf8))
        ]
        for source in sources {
            for task in 0..<2 {
                let shown = try showInViewer(Data(source.markdown))
                let original = try Data(contentsOf: shown.file)
                let marker = try XCTUnwrap(markerOffset(of: "task\(task)", in: original),
                                           "\(source.name): no task\(task)")
                var expected = original
                expected[marker] = UInt8(ascii: "x")

                // The innermost item holding the label is the task's own: a parent
                // item's text includes its children's.
                try evaluate("""
                    var items = Array.from(document.querySelectorAll('.markdown-body li'))
                        .filter(function (li) { return li.textContent.includes('task\(task)'); });
                    items[items.length - 1].querySelector('input[type=checkbox]').click();
                    true
                    """, in: shown.webView)
                // Compared as text, for a readable failure; `String(validating:)` keeps
                // a byte order mark, which `String(bytes:encoding:)` drops.
                let written = waitForChange(of: shown.file, from: original)
                XCTAssertEqual(written.flatMap { String(validating: $0, as: UTF8.self) },
                               String(validating: expected, as: UTF8.self),
                               "\(source.name): clicking task\(task) must flip its marker and nothing else")
            }
        }
    }

    // MARK: - A tick: nothing when fast, a notice when slow, and back when it fails

    func testATickSavedAtOnceShowsNothing() throws {
        let tick = try clickTask { $0(.toggled) }
        tick.clock.run(through: 10)
        settle()
        XCTAssertEqual(try notices(in: tick.page), [])
        XCTAssertEqual(try checked(in: tick.page), true)
    }

    func testATickNotSavedAfterTwoSecondsSaysItIsStillSaving() throws {
        let tick = try clickTask { _ in }
        settle()
        XCTAssertEqual(try notices(in: tick.page), [], "Nothing shows before 2 s")
        tick.clock.run(through: 2)
        try waitForNotice(.waiting, "Still saving the tick…", in: tick.page)
    }

    func testATickSavedLateTurnsTheNoticeGreen() throws {
        var answer: ((CheckboxToggleResult) -> Void)?
        let tick = try clickTask { answer = $0 }
        tick.clock.run(through: 2)
        try waitForNotice(.waiting, "Still saving the tick…", in: tick.page)
        try XCTUnwrap(answer)(.toggled)
        try waitForNotice(.cleared, "Saved · it just took a while", in: tick.page)
        XCTAssertEqual(try notices(in: tick.page), ["cleared: Saved · it just took a while"])
        XCTAssertEqual(try checked(in: tick.page), true)
    }

    func testAFailedTickGoesBackAndSaysWhy() throws {
        let tick = try clickTask { $0(.failed(PlainError("the file is read-only"))) }
        try waitForNotice(.failed, "Tick not saved · the file is read-only", in: tick.page)
        try waitUntil("document.querySelector('input[type=checkbox]').checked === false", in: tick.page)
    }

    func testATickWithNoAnswerByTenSecondsGivesUp() throws {
        var answer: ((CheckboxToggleResult) -> Void)?
        let tick = try clickTask { answer = $0 }
        tick.clock.run(through: 2)
        try waitForNotice(.waiting, "Still saving the tick…", in: tick.page)
        tick.clock.run(through: 10)
        try waitForNotice(.failed, "Tick not saved · mdql's helper didn't answer", in: tick.page)
        try waitUntil("document.querySelector('input[type=checkbox]').checked === false", in: tick.page)
        XCTAssertEqual(try notices(in: tick.page), ["failed: Tick not saved · mdql's helper didn't answer"])

        try XCTUnwrap(answer)(.toggled) // too late: it is the live update that shows it
        settle()
        XCTAssertEqual(try notices(in: tick.page), ["failed: Tick not saved · mdql's helper didn't answer"])
    }

    // MARK: - Helpers

    /// Clicks `- [ ] task` on a page whose saves `answer` replies to, with the
    /// controller's time run by hand.
    private func clickTask(
        answer: @escaping (@escaping (CheckboxToggleResult) -> Void) -> Void
    ) throws -> (page: WKWebView, clock: ManualClock) {
        let clock = ManualClock()
        let asked = expectation(description: "the tick reached Swift")
        let page = try show("- [ ] task") { controller in
            controller.schedule = clock.schedule
            controller.toggleCheckbox = { _, _, completion in
                asked.fulfill()
                answer(completion)
            }
        }.webView
        try evaluate("document.querySelector('input[type=checkbox]').click(); true", in: page)
        wait(for: [asked], timeout: 10)
        return (page, clock)
    }

    private func checked(in page: WKWebView) throws -> Bool? {
        try evaluate("document.querySelector('input[type=checkbox]').checked", in: page) as? Bool
    }

    /// The offset in `data` of the marker byte inside `[ ] <label>`'s brackets.
    private func markerOffset(of label: String, in data: Data) -> Int? {
        let needle = Array("[ ] \(label)".utf8)
        let bytes = Array(data)
        guard bytes.count >= needle.count else { return nil }
        return (0...(bytes.count - needle.count))
            .first { Array(bytes[$0..<($0 + needle.count)]) == needle }
            .map { $0 + 1 }
    }

    /// The contents of `file` once they differ from `original`, or nil if they do
    /// not within `timeout`. Runs the main run loop meanwhile, where the page's
    /// message and the write's completion arrive.
    private func waitForChange(of file: URL, from original: Data, timeout: TimeInterval = 5) -> Data? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let contents = try? Data(contentsOf: file), contents != original { return contents }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return nil
    }
}

/// Time run by hand: what a controller schedules runs when the test says.
final class ManualClock {
    private var now: TimeInterval = 0
    private var pending: [(at: TimeInterval, work: () -> Void)] = []

    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        pending.append((now + delay, work))
    }

    /// Runs, in order, all that is due by `time` seconds after the start.
    func run(through time: TimeInterval) {
        now = time
        let due = pending.filter { $0.at <= time }.sorted { $0.at < $1.at }
        pending.removeAll { $0.at <= time }
        due.forEach { $0.work() }
    }
}
