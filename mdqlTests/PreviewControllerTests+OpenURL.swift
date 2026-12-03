import XCTest

extension PreviewControllerTests {

    // MARK: - URL opening via injectable handler

    func testOpenURLCallbackIsInvoked() {
        let controller = PreviewController()
        controller.loadView()

        let expectation = expectation(description: "openURL callback invoked")
        var receivedURL: URL?

        controller.openURL = { url, done in
            receivedURL = url
            done(nil)
            expectation.fulfill()
        }

        controller.handleOpenURL("https://example.com")

        waitForExpectations(timeout: 1)
        XCTAssertEqual(receivedURL?.absoluteString, "https://example.com")
    }

    func testOpenURLIgnoresEmptyString() {
        let controller = PreviewController()
        controller.loadView()

        var callbackInvoked = false
        controller.openURL = { _, done in
            callbackInvoked = true
            done(nil)
        }

        controller.handleOpenURL("")

        XCTAssertFalse(callbackInvoked, "Should not invoke callback for empty URL")
    }

    func testOpenURLHandlesVariousSchemes() {
        let controller = PreviewController()
        controller.loadView()

        var receivedURLs: [URL] = []
        controller.openURL = { url, done in
            receivedURLs.append(url)
            done(nil)
        }

        controller.handleOpenURL("https://example.com")
        controller.handleOpenURL("http://example.com")

        XCTAssertEqual(receivedURLs.count, 2, "Should handle both http and https URLs")
        XCTAssertEqual(receivedURLs[0].scheme, "https")
        XCTAssertEqual(receivedURLs[1].scheme, "http")
    }

    func testOpenURLRefusesSchemesOutsideTheAllowlist() {
        let controller = MarkdownWebController()
        var opened: [String] = []
        controller.openURL = { url, done in opened.append(url.absoluteString); done(nil) }

        for string in refusedURLs {
            controller.handleOpenURL(string)
        }
        controller.handleOpenURL("mailto:someone@example.com")

        XCTAssertEqual(opened, ["mailto:someone@example.com"], "Only http, https and mailto may be opened")
    }
}
