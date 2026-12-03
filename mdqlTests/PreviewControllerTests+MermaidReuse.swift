import XCTest
import WebKit

extension PreviewControllerTests {

    // MARK: - Live-update Mermaid reuse

    private static let flowAB = "```mermaid\nflowchart LR\n    A --> B\n```"
    private static let flowCD = "```mermaid\nflowchart LR\n    C --> D\n```"

    /// Test-only hook, injected at document start: traps the global mermaid
    /// assignment and wraps render so that, while __mdqlTestHold is set,
    /// renders wait for __mdqlTestRelease(). Lets tests keep renders in flight
    /// across a swap instead of racing them. While __mdqlTestFail holds a
    /// message, renders fail with it.
    private static let renderGateScript = """
        (function() {
            var held = [];
            var instance;
            window.__mdqlTestHold = false;
            window.__mdqlTestRelease = function() {
                window.__mdqlTestHold = false;
                held.splice(0).forEach(function(resume) { resume(); });
            };
            Object.defineProperty(window, 'mermaid', {
                configurable: true,
                get: function() { return instance; },
                set: function(value) {
                    instance = value;
                    var render = value.render;
                    value.render = function() {
                        var self = this, args = arguments;
                        if (window.__mdqlTestFail) return Promise.reject(new Error(window.__mdqlTestFail));
                        if (!window.__mdqlTestHold) return render.apply(self, args);
                        return new Promise(function(resume) { held.push(resume); })
                            .then(function() { return render.apply(self, args); });
                    };
                }
            });
        })();
        """

    /// Writes `markdown` to a temp file and loads it with the render gate
    /// installed (held from the start when `holdRenders`).
    private func loadGated(_ markdown: String, dark: Bool = false,
                           holdRenders: Bool = false) throws -> MarkdownWebController {
        let controller = MarkdownWebController()
        controller.webView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        controller.webView.configuration.userContentController.addUserScript(WKUserScript(
            source: Self.renderGateScript + (holdRenders ? "window.__mdqlTestHold = true;" : ""),
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: tmpDir) }

        let file = tmpDir.appendingPathComponent("doc.md")
        try markdown.write(to: file, atomically: true, encoding: .utf8)
        try controller.loadMarkdownFile(at: file)
        return controller
    }

    /// Serves `markdown` to the reload path through readFile. The file on disk
    /// is left alone: a write would also fire the watcher, and its second
    /// swap would mask what the first one did.
    private func serve(_ controller: MarkdownWebController, _ markdown: String) {
        controller.readFile = { _, completion in completion(.success(MarkdownText(string: markdown, encoding: .utf8))) }
    }

    /// Loads `markdown` and waits until `diagrams` SVGs are on screen, then
    /// numbers each wrapper node with a JS property that only survives if the
    /// node itself is reused. Also wraps __mdqlSwapBody to record, in the same
    /// task as the swap, the raw fences it left behind and the theme state,
    /// then releases any held renders.
    private func loadDiagrams(_ markdown: String, diagrams: Int, dark: Bool = false) throws -> MarkdownWebController {
        let controller = try loadGated(markdown, dark: dark)
        pollJS(controller.webView, """
            (function() {
                var divs = document.querySelectorAll('.markdown-body .mdql-mermaid');
                if (divs.length !== \(diagrams) ||
                    document.querySelectorAll('.markdown-body .mdql-mermaid svg').length !== \(diagrams)) return false;
                divs.forEach(function(d, i) { d.__mdqlTestMark = i + 1; });
                function stale(dark) {
                    var theme = dark ? 'dark' : 'default';
                    return Array.from(document.querySelectorAll('.markdown-body .mdql-mermaid')).filter(function(d) {
                        return d.getAttribute('data-mdql-theme') !== theme;
                    }).length;
                }
                var swap = window.__mdqlSwapBody;
                window.__mdqlSwapBody = function(html) {
                    var staleBefore = stale(window.matchMedia('(prefers-color-scheme: dark)').matches);
                    swap(html);
                    var dark = window.matchMedia('(prefers-color-scheme: dark)').matches;
                    window.__mdqlSwapSnapshot = {
                        raw: document.querySelectorAll('.markdown-body pre code.language-mermaid').length,
                        dark: dark,
                        staleBefore: staleBefore,
                        staleAfter: stale(dark)
                    };
                    window.__mdqlTestRelease();
                };
                return true;
            })()
            """, "Initial diagrams") { $0 as? Bool == true }
        return controller
    }

    private struct ReloadResult {
        /// Each wrapper's test mark, 0 for a new node.
        var marks: [Int] = []
        /// Each wrapper's data-mdql-source.
        var sources: [String] = []
        /// Swap-time snapshot: raw fences left, whether the media query was
        /// dark, and wrappers not tagged with that theme before and after.
        var rawAfterSwap = -1
        var darkAtSwap = false
        var staleBeforeSwap = -1
        var staleAfterSwap = -1
    }

    /// Runs the reload path with `markdown` and waits for `expecting` and
    /// `diagrams` rendered wrappers (all satisfying `ready`).
    private func reloadDiagrams(_ controller: MarkdownWebController, to markdown: String, expecting text: String,
                                diagrams: Int, ready: String = "true", beforeReload: () -> Void = {}) -> ReloadResult {
        serve(controller, markdown)
        beforeReload()
        controller.reloadContent()
        var result = ReloadResult()
        pollJS(controller.webView, """
            (function() {
                var body = document.querySelector('.markdown-body');
                var divs = Array.from(body.querySelectorAll('.mdql-mermaid'));
                var snap = window.__mdqlSwapSnapshot;
                if (!body.textContent.includes(\(String(reflecting: text))) || !snap) return null;
                if (divs.length !== \(diagrams) ||
                    body.querySelectorAll('pre code.language-mermaid').length) return null;
                if (!divs.every(function(d) { return d.querySelector('svg') && (\(ready)); })) return null;
                return {
                    marks: divs.map(function(d) { return d.__mdqlTestMark || 0; }),
                    sources: divs.map(function(d) { return d.getAttribute('data-mdql-source') || ''; }),
                    raw: snap.raw, dark: snap.dark, staleBefore: snap.staleBefore, staleAfter: snap.staleAfter
                };
            })()
            """, "Diagrams after reload") { value in
            guard let dict = value as? [String: Any], let marks = dict["marks"] as? [Int] else { return false }
            result.marks = marks
            result.sources = dict["sources"] as? [String] ?? []
            result.rawAfterSwap = dict["raw"] as? Int ?? -1
            result.darkAtSwap = dict["dark"] as? Bool ?? false
            result.staleBeforeSwap = dict["staleBefore"] as? Int ?? -1
            result.staleAfterSwap = dict["staleAfter"] as? Int ?? -1
            return true
        }
        return result
    }

    func testReloadReusesUnchangedDiagrams() throws {
        let controller = try loadDiagrams("# Doc\n\nBefore.\n\n\(Self.flowAB)\n\n\(Self.flowCD)", diagrams: 2)
        let result = reloadDiagrams(controller, to: "# Doc\n\nAfter.\n\n\(Self.flowAB)\n\n\(Self.flowCD)",
                                    expecting: "After.", diagrams: 2)
        XCTAssertEqual(result.marks, [1, 2], "Both unchanged diagrams must keep their rendered nodes")
        XCTAssertEqual(result.rawAfterSwap, 0, "Reused diagrams must be back in the same task as the swap")
    }

    func testReloadReRendersEditedDiagramOnly() throws {
        let controller = try loadDiagrams("# Doc\n\nBefore.\n\n\(Self.flowAB)\n\n\(Self.flowCD)", diagrams: 2)
        let edited = "```mermaid\nflowchart LR\n    C --> E\n```"
        let result = reloadDiagrams(controller, to: "# Doc\n\nAfter.\n\n\(Self.flowAB)\n\n\(edited)",
                                    expecting: "After.", diagrams: 2)
        XCTAssertEqual(result.marks, [1, 0], "Only the edited fence may get a new node")
        XCTAssertEqual(result.rawAfterSwap, 1, "Only the edited fence may be left to render after the swap")
        XCTAssertEqual(result.sources.count, 2)
        XCTAssertTrue(result.sources.last?.contains("C --> E") == true, "The new node must render the edited source")
    }

    func testReloadReusesDuplicateIdenticalDiagrams() throws {
        let controller = try loadDiagrams("# Doc\n\nBefore.\n\n\(Self.flowAB)\n\n\(Self.flowAB)", diagrams: 2)
        let result = reloadDiagrams(controller, to: "# Doc\n\nAfter.\n\n\(Self.flowAB)\n\n\(Self.flowAB)",
                                    expecting: "After.", diagrams: 2)
        XCTAssertEqual(result.marks, [1, 2], "Each identical fence must take back its own node")
    }

    func testReloadReusesReorderedDiagrams() throws {
        let controller = try loadDiagrams("# Doc\n\nBefore.\n\n\(Self.flowAB)\n\n\(Self.flowCD)", diagrams: 2)
        let result = reloadDiagrams(controller, to: "# Doc\n\nAfter.\n\n\(Self.flowCD)\n\n\(Self.flowAB)",
                                    expecting: "After.", diagrams: 2)
        XCTAssertEqual(result.marks, [2, 1], "Reordered fences must follow their sources to the old nodes")
        XCTAssertEqual(result.rawAfterSwap, 0)
    }

    func testReloadDuringThemeChangeRendersEveryDiagramInNewTheme() throws {
        // Renders are held from before the appearance flip until the swap, so
        // the old wrappers are still tagged 'default' while the media query
        // already reports dark: without the harvest's theme check they would
        // be put back in the old theme.
        let controller = try loadDiagrams("# Doc\n\nBefore.\n\n\(Self.flowAB)\n\n\(Self.flowCD)", diagrams: 2)
        let result = reloadDiagrams(controller, to: "# Doc\n\nAfter.\n\n\(Self.flowAB)\n\n\(Self.flowCD)",
                                    expecting: "After.", diagrams: 2,
                                    ready: "d.getAttribute('data-mdql-theme') === 'dark' && " +
                                        "window.matchMedia('(prefers-color-scheme: dark)').matches",
                                    beforeReload: {
            pollJS(controller.webView, "window.__mdqlTestHold = true", "Hold renders") { $0 as? Bool == true }
            controller.webView.appearance = NSAppearance(named: .darkAqua)
            pollJS(controller.webView, "window.matchMedia('(prefers-color-scheme: dark)').matches",
                   "Media query dark") { $0 as? Bool == true }
        })
        XCTAssertTrue(result.darkAtSwap, "The swap must run after the media query flipped")
        XCTAssertEqual(result.staleBeforeSwap, 2, "Old wrappers must still be in the old theme at the swap")
        XCTAssertEqual(result.staleAfterSwap, 0, "The swap must not put old-theme diagrams back")
        XCTAssertEqual(result.marks, [0, 0], "Old-theme nodes must not be reused")
        // Let any in-flight renders land, then check nothing drifted back.
        settle()
        pollJS(controller.webView,
               "Array.from(document.querySelectorAll('.markdown-body .mdql-mermaid'))" +
               ".map(function(d) { return d.getAttribute('data-mdql-theme'); })",
               "Final themes") { result in
            (result as? [String]) == ["dark", "dark"]
        }
    }

    func testFailedRedrawForAnAppearanceChangeSaysWhy() throws {
        // A diagram drawn, then redrawn for dark mode, and the redraw fails: the
        // old drawing stays, and a note under it says why, as for a first
        // render that fails.
        let controller = try loadDiagrams("# Doc\n\n\(Self.flowAB)", diagrams: 1)
        pollJS(controller.webView, "window.__mdqlTestFail = 'no room for the arrows'", "Fail renders") {
            $0 as? String == "no room for the arrows"
        }
        controller.webView.appearance = NSAppearance(named: .darkAqua)
        pollJS(controller.webView, """
            (function() {
                var note = document.querySelector('.markdown-body .mdql-mermaid + .mdql-mermaid-error-msg');
                return [note ? note.textContent : '',
                        document.querySelectorAll('.markdown-body .mdql-mermaid svg').length];
            })()
            """, "Error under the diagram") { result in
            guard let pair = result as? [Any], let text = pair.first as? String else { return false }
            return text == "Diagram error: no room for the arrows" && pair.last as? Int == 1
        }

        // The next redraw that works takes the note away.
        pollJS(controller.webView, "window.__mdqlTestFail = ''", "Renders work again") { $0 as? String == "" }
        controller.webView.appearance = NSAppearance(named: .aqua)
        pollJS(controller.webView, """
            [document.querySelectorAll(
                '.markdown-body .mdql-mermaid-error-msg, .markdown-body .mdql-mermaid-error').length,
             (document.querySelector('.markdown-body .mdql-mermaid') || {}).getAttribute('data-mdql-theme')]
            """, "Note gone after a redraw that works") {
                ($0 as? [Any])?.first as? Int == 0 && ($0 as? [Any])?.last as? String == "default"
            }
    }

    func testReloadWhileFirstRendersInFlightRendersEachFenceOnce() throws {
        // The swap detaches pres whose first render is still pending; when
        // those renders land they must not add diagrams to the new body.
        let controller = try loadGated("# Doc\n\nBefore.\n\n\(Self.flowAB)\n\n\(Self.flowCD)", holdRenders: true)
        pollJS(controller.webView, """
            typeof window.__mdqlSwapBody === 'function' &&
                document.querySelectorAll('.markdown-body pre[data-mdql-mermaid]').length === 2
            """, "First renders pending") { $0 as? Bool == true }

        serve(controller, "# Doc\n\nAfter.\n\n\(Self.flowAB)\n\n\(Self.flowCD)")
        controller.reloadContent()
        pollJS(controller.webView, """
            (function() {
                var body = document.querySelector('.markdown-body');
                if (!body.textContent.includes('After.') ||
                    body.querySelectorAll('pre[data-mdql-mermaid]').length !== 2) return false;
                window.__mdqlTestRelease();
                return true;
            })()
            """, "Swapped with renders pending") { $0 as? Bool == true }

        let counts = "[document.querySelectorAll('.markdown-body .mdql-mermaid').length, " +
            "document.querySelectorAll('.markdown-body .mdql-mermaid svg').length, " +
            "document.querySelectorAll('.markdown-body pre code.language-mermaid, .mdql-mermaid-error-msg').length]"
        pollJS(controller.webView, counts, "Diagrams rendered") { ($0 as? [Int]) == [2, 2, 0] }
        settle()
        pollJS(controller.webView, counts, "No duplicate diagrams") { ($0 as? [Int]) == [2, 2, 0] }
    }
}
