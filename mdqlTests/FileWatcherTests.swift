import XCTest
import WebKit

final class FileWatcherTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileWatcherTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    private func tempFile(_ name: String = "test.md", content: String = "# Hello") throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Writes `contents` over `url` from another thread after `delay`, as an
    /// editor saving the file would.
    private func writeInBackground(_ contents: String, to url: URL, after delay: TimeInterval) {
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
            do {
                try contents.write(to: url, atomically: false, encoding: .utf8)
            } catch {
                XCTFail("Couldn't write \(url.lastPathComponent): \(error)")
            }
        }
    }

    func testCallbackOnFileWrite() throws {
        let url = try tempFile()
        let expectation = self.expectation(description: "callback fires")

        let watcher = FileWatcher(url: url) {
            expectation.fulfill()
        }
        watcher.start()

        writeInBackground("# Updated", to: url, after: 0.2)

        waitForExpectations(timeout: 2)
        watcher.stop()
    }

    func testCoalescing() throws {
        let url = try tempFile()
        var callCount = 0
        let expectation = self.expectation(description: "coalesced callback")

        let watcher = FileWatcher(url: url) {
            callCount += 1
            if callCount == 1 {
                expectation.fulfill()
            }
        }
        watcher.start()

        // Rapid-fire writes
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            do {
                for index in 0..<10 {
                    try "# Write \(index)".write(to: url, atomically: false, encoding: .utf8)
                    usleep(5000) // 5ms between writes
                }
            } catch {
                XCTFail("Couldn't write \(url.lastPathComponent): \(error)")
            }
        }

        waitForExpectations(timeout: 2)
        // Wait a bit more to ensure no extra callbacks
        let extra = self.expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { extra.fulfill() }
        waitForExpectations(timeout: 1)

        // Should have fired very few times due to coalescing (not 10)
        XCTAssertLessThanOrEqual(callCount, 3, "Coalescing should batch rapid writes")
        watcher.stop()
    }

    func testAtomicSave() throws {
        let url = try tempFile()
        let expectation = self.expectation(description: "atomic save detected")

        let watcher = FileWatcher(url: url) {
            expectation.fulfill()
        }
        var availability: [Bool] = []
        watcher.availabilityChanged = { availability.append($0) }
        watcher.start()

        // Simulate atomic save: write to temp file, then rename over original
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            let tmpURL = self.tempDir.appendingPathComponent("tmp-atomic")
            do {
                try "# Atomic".write(to: tmpURL, atomically: false, encoding: .utf8)
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tmpURL)
            } catch {
                XCTFail("Couldn't replace \(url.lastPathComponent): \(error)")
            }
        }

        waitForExpectations(timeout: 2)
        XCTAssertEqual(availability, [], "A file replaced in place was never missing")
        watcher.stop()
    }

    func testStop() throws {
        let url = try tempFile()
        var callbackFired = false

        let watcher = FileWatcher(url: url) {
            callbackFired = true
        }
        watcher.start()
        watcher.stop()

        XCTAssertFalse(watcher.isWatching)

        // Write after stop
        try "# After stop".write(to: url, atomically: false, encoding: .utf8)

        let settle = self.expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settle.fulfill() }
        waitForExpectations(timeout: 1)

        XCTAssertFalse(callbackFired, "Callback should not fire after stop")
    }

    func testDeinit() throws {
        let url = try tempFile()
        var watcher: FileWatcher? = FileWatcher(url: url) {}
        watcher?.start()
        XCTAssertTrue(watcher!.isWatching)
        watcher = nil
        // No crash = pass
    }

    func testDoubleStart() throws {
        let url = try tempFile()
        var callCount = 0
        let expectation = self.expectation(description: "callback fires")

        let watcher = FileWatcher(url: url) {
            callCount += 1
            if callCount == 1 { expectation.fulfill() }
        }
        watcher.start()
        watcher.start() // Should be no-op

        writeInBackground("# Updated", to: url, after: 0.2)

        waitForExpectations(timeout: 2)
        let settle = self.expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settle.fulfill() }
        waitForExpectations(timeout: 1)

        // Double start should not cause double callbacks
        XCTAssertEqual(callCount, 1, "Double start should not cause duplicate callbacks")
        watcher.stop()
    }

    func testStopThenRestart() throws {
        let url = try tempFile()
        let expectation = self.expectation(description: "callback after restart")

        let watcher = FileWatcher(url: url) {
            expectation.fulfill()
        }
        watcher.start()
        watcher.stop()
        XCTAssertFalse(watcher.isWatching)

        watcher.start()
        XCTAssertTrue(watcher.isWatching)

        writeInBackground("# Restarted", to: url, after: 0.2)

        waitForExpectations(timeout: 2)
        watcher.stop()
    }

    func testRapidStopStartDoesNotLoseEvents() throws {
        let url = try tempFile()
        let expectation = self.expectation(description: "callback after rapid stop/start")

        let watcher = FileWatcher(url: url) {
            expectation.fulfill()
        }

        // Rapid stop/start cycles — the old cancel handler must not close
        // the new file descriptor (race condition fixed in df22604)
        for _ in 0..<5 {
            watcher.start()
            watcher.stop()
        }
        watcher.start()
        XCTAssertTrue(watcher.isWatching)

        // Give the async cancel handlers from previous cycles time to fire
        writeInBackground("# After rapid cycles", to: url, after: 0.3)

        waitForExpectations(timeout: 2)
        watcher.stop()
    }

    func testStoppingAndStartingWhileTheFileChanges() throws {
        // Events arrive while the owner stops and restarts the watcher, as
        // following links does. Run under Thread Sanitizer, this is the check that
        // the watcher's state is only touched from one thread.
        let url = try tempFile()
        let watcher = FileWatcher(url: url) {}
        let written = expectation(description: "writes finished")
        DispatchQueue.global().async {
            for index in 0..<200 {
                try? "# Write \(index)".write(to: url, atomically: index % 2 == 0, encoding: .utf8)
                usleep(1000)
            }
            written.fulfill()
        }
        let deadline = Date().addingTimeInterval(0.5)
        while Date() < deadline {
            watcher.start()
            RunLoop.current.run(until: Date().addingTimeInterval(0.003))
            watcher.stop()
        }
        wait(for: [written], timeout: 10)
        XCTAssertFalse(watcher.isWatching)
    }

    func testCallbackOnMainThread() throws {
        let url = try tempFile()
        let expectation = self.expectation(description: "callback on main")
        var wasMainThread = false

        let watcher = FileWatcher(url: url) {
            wasMainThread = Thread.isMainThread
            expectation.fulfill()
        }
        watcher.start()

        writeInBackground("# Thread test", to: url, after: 0.2)

        waitForExpectations(timeout: 2)
        XCTAssertTrue(wasMainThread, "Callback should fire on main thread")
        watcher.stop()
    }

    func testNonexistentFile() {
        let url = tempDir.appendingPathComponent("nonexistent.md")
        let watcher = FileWatcher(url: url) {}
        watcher.start()
        // Should not crash, just silently fail to monitor
        XCTAssertTrue(watcher.isWatching, "isWatching should be true even if file doesn't exist")
        watcher.stop()
    }
}

// MARK: - A file moved or deleted is not given up on

extension FileWatcherTests {

    func testADeletedFileRecreated300msLaterIsWatchedAgain() throws {
        try assertWatchedAgain(afterRecreatingIn: 0.3)
    }

    func testADeletedFileRecreated3sLaterIsWatchedAgain() throws {
        try assertWatchedAgain(afterRecreatingIn: 3)
    }

    func testAMovedFileIsMissingUntilOneIsBackAtItsPath() throws {
        let url = try tempFile()
        var availability: [Bool] = []
        let watcher = FileWatcher(url: url) {}
        watcher.availabilityChanged = { availability.append($0) }
        watcher.start()
        defer { watcher.stop() }

        try FileManager.default.moveItem(at: url, to: tempDir.appendingPathComponent("elsewhere.md"))
        waitUntil { availability == [false] }
        try "# Back".write(to: url, atomically: true, encoding: .utf8)
        waitUntil { availability == [false, true] }
    }

    func testTheControllerSaysTheFileIsMissingThenBackAndShowsTheLatest() throws {
        let url = try tempFile("notes.md", content: "First version.")
        let controller = MarkdownWebController()
        addTeardownBlock { controller.teardown() }
        controller.readFile = { url, completion in completion(MarkdownText.read(url)) }
        try controller.loadMarkdownFile(at: url)
        try waitUntilLoaded(controller.webView)

        try FileManager.default.removeItem(at: url)
        try waitForNotice(.waiting, "notes.md was moved or deleted · updates resume when it's back",
                          in: controller.webView)
        settle(0.3)
        try "Second version.".write(to: url, atomically: false, encoding: .utf8)
        try waitForNotice(.cleared, "notes.md is back · showing the latest", in: controller.webView)
        try waitUntil("document.body.innerText.includes('Second version.')", in: controller.webView)
        XCTAssertEqual(try notices(in: controller.webView), ["cleared: notes.md is back · showing the latest"],
                       "The green notice replaces the amber one")
    }

    /// Deletes the watched file, recreates it `delay` later, and checks the
    /// watcher says it went and came back, calls back, and keeps watching it.
    private func assertWatchedAgain(afterRecreatingIn delay: TimeInterval,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        let url = try tempFile()
        var availability: [Bool] = []
        var callbacks = 0
        let watcher = FileWatcher(url: url) { callbacks += 1 }
        watcher.availabilityChanged = { availability.append($0) }
        watcher.start()
        defer { watcher.stop() }

        try FileManager.default.removeItem(at: url)
        waitUntil(file: file, line: line) { availability == [false] }
        let before = callbacks
        RunLoop.current.run(until: Date().addingTimeInterval(delay))
        try "# Recreated".write(to: url, atomically: false, encoding: .utf8)
        waitUntil(timeout: 2, file: file, line: line) { availability == [false, true] && callbacks > before }

        let afterReturn = callbacks
        try "# Written again".write(to: url, atomically: false, encoding: .utf8)
        waitUntil(timeout: 2, file: file, line: line) { callbacks > afterReturn }
    }

    private func waitUntil(timeout: TimeInterval = 2, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }
}
