import Cocoa

private class BundleAnchor {}

extension MarkdownRenderer {

    /// The page, and whether it loads the Mermaid runtime: it does when the
    /// parse found a ```mermaid fence and this build has the runtime.
    static func renderPage(markdown: String, title: String = "", showBackButton: Bool = false,
                           interactive: Bool = false, checkboxesClickable: Bool = true, appChrome: Bool = false,
                           topInset: CGFloat = 0) -> (html: String, loadsMermaid: Bool) {
        let body = renderBodyNotingDiagrams(markdown: markdown, interactive: interactive && checkboxesClickable)
        let loadsMermaid = body.hasMermaidFence && MermaidRuntime.runtimeFileURL != nil
        let html = wrapInHTMLDocument(body: body.html, title: title, showBackButton: showBackButton,
                                      interactive: interactive, appChrome: appChrome, topInset: topInset,
                                      loadsMermaid: loadsMermaid)
        return (html, loadsMermaid)
    }

    /// `appChrome` tags `<body class="mdql-app">`, which is what scopes the
    /// titlebar headroom and top fade in preview.css to the standalone window.
    /// It is deliberately separate from `interactive` — QuickLook renders
    /// interactive too, but draws no chrome to make room for.
    ///
    /// Nothing on the page waits for the body to parse as written. mdql's
    /// script sits in `<head>`, ahead of anything the document brings, and runs
    /// on DOMContentLoaded, which fires however the body ends — under an
    /// unclosed `<!--` too. The Content-Security-Policy lets only scripts
    /// carrying this render's nonce run, so a document's own `<script>`, its
    /// `on…=` attributes and its `javascript:` links stay inert, on first load
    /// and on live reload alike. `evaluateJavaScript` from Swift is not subject
    /// to it. Images and styles load as they would without a policy.
    ///
    /// `loadsMermaid` adds the one other script, the Mermaid runtime, under the
    /// same nonce and `async`, so the text does not wait on it (`MermaidRuntime`).
    private static func wrapInHTMLDocument(body: String, title: String, showBackButton: Bool = false,
                                           interactive: Bool = false, appChrome: Bool = false,
                                           topInset: CGFloat = 0, loadsMermaid: Bool = false) -> String {
        let css = loadCSS()
        let version = loadVersion()
        let escapedTitle = escapeHTML(title)
        let nonce = makeNonce()
        // Empty on a plain page, which is then the page it always was, byte for byte.
        let mermaidScript = loadsMermaid ? "\n" + MermaidRuntime.scriptTag(nonce: nonce) : ""
        let backButtonHTML = showBackButton ? """
        <div id="mdql-back" class="mdql-glass"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" \
        stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round">\
        <polyline points="15 18 9 12 15 6"></polyline></svg></div>
        """ : ""
        return """
        <!DOCTYPE html>
        <html lang="en" style="--mdql-top: \(max(0, Double(topInset)))px">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" \
        content="script-src 'nonce-\(nonce)'; object-src 'none'; base-uri 'none'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapedTitle)</title>
        <style>
        \(css)
        </style>\(mermaidScript)
        <script nonce="\(nonce)">
        document.addEventListener('DOMContentLoaded', function() {
        \(pageScript)
        \(interactive ? checkboxScript : "")
        });
        </script>
        </head>
        <body\(appChrome ? " class=\"mdql-app\"" : "")>
        \(backButtonHTML)
        <div id="mdql-version">\(escapeHTML(version))</div>
        <article class="markdown-body">
        \(body)
        </article>
        </body>
        </html>
        """
    }

    /// The page's own behavior: links, the back button, the notices on top
    /// and the label at the bottom. Swift shows a notice with
    /// `__mdqlNotice({id, kind, text, detail, lasting})` and takes it away
    /// with `__mdqlDismissNotice(id)`; `__mdqlShowToast(text, icon)` puts
    /// `text` in the label for a moment. All of them set text, never markup.
    private static let pageScript = #"""
            var back = document.getElementById('mdql-back');
            if (back) back.addEventListener('click', function() {
                window.webkit.messageHandlers.mdql.postMessage({action: 'goBack'});
            });

            function svg(shapes) {
                return '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" ' +
                    'stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' + shapes + '</svg>';
            }
            var icons = {
                failed: svg('<path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86' +
                    'a2 2 0 0 0-3.42 0z"/>' +
                    '<line x1="12" y1="9" x2="12" y2="13"/><line x1="12" y1="17" x2="12.01" y2="17"/>'),
                refused: svg('<circle cx="12" cy="12" r="10"/><line x1="4.93" y1="4.93" x2="19.07" y2="19.07"/>'),
                waiting: '<span class="mdql-dot"></span>',
                cleared: svg('<polyline points="20 6 9 17 4 12"/>'),
                web: svg('<line x1="7" y1="17" x2="17" y2="7"/><polyline points="7 7 17 7 17 17"/>'),
                note: svg('<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/>' +
                    '<polyline points="14 2 14 8 20 8"/>' +
                    '<line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/>')
            };

            // An icon, then the text and, quieter, its detail after a `·`.
            function fill(el, icon, text, detail) {
                el.textContent = '';
                if (icons[icon]) {
                    var i = document.createElement('span');
                    i.className = 'mdql-icon';
                    i.innerHTML = icons[icon];
                    el.appendChild(i);
                }
                var t = document.createElement('span');
                t.className = 'mdql-text';
                t.textContent = text;
                if (detail) {
                    var d = document.createElement('span');
                    d.className = 'mdql-detail';
                    d.textContent = ' · ' + detail;
                    t.appendChild(d);
                }
                el.appendChild(t);
            }

            // Problems, on top. Lasting ones stay until Swift takes them away
            // and come first; the others fade, unless the pointer holds them.
            var notices = document.createElement('div');
            notices.id = 'mdql-notices';
            document.body.appendChild(notices);

            // Gives the page the room the notices take, so that nothing in the
            // document is under them at scroll top.
            function makeRoom() {
                var shown = Array.prototype.filter.call(notices.children, function(el) {
                    return !el.classList.contains('mdql-leaving');
                });
                var room = 0;
                if (shown.length) {
                    room = parseFloat(getComputedStyle(notices).top) + 20 + 8 * (shown.length - 1);
                    shown.forEach(function(el) { room += el.offsetHeight; });
                }
                document.body.style.setProperty('--mdql-notice-room', room + 'px');
            }

            function noticeNamed(id) {
                return Array.prototype.find.call(notices.children, function(el) {
                    return el.mdqlId === id && !el.classList.contains('mdql-leaving');
                });
            }

            function dismiss(el) {
                if (!el || el.classList.contains('mdql-leaving')) return;
                clearTimeout(el.mdqlTimer);
                el.classList.add('mdql-leaving');
                makeRoom();
                setTimeout(function() { el.remove(); makeRoom(); }, 200);
            }

            function countDown(el) {
                clearTimeout(el.mdqlTimer);
                if (el.mdqlFadesAfter) el.mdqlTimer = setTimeout(function() { dismiss(el); }, el.mdqlFadesAfter);
            }

            window.__mdqlNotice = function(notice) {
                var el = noticeNamed(notice.id);
                if (!el) {
                    el = document.createElement('div');
                    el.mdqlId = notice.id;
                    el.setAttribute('role', 'status');
                    el.addEventListener('mouseenter', function() { clearTimeout(el.mdqlTimer); });
                    el.addEventListener('mouseleave', function() { countDown(el); });
                }
                var wasLasting = el.classList.contains('mdql-lasting');
                el.className = 'mdql-notice mdql-glass mdql-' + notice.kind + (notice.lasting ? ' mdql-lasting' : '');
                fill(el, notice.kind, notice.text, notice.detail);
                var firstFading = Array.prototype.find.call(notices.children, function(other) {
                    return other !== el && !other.classList.contains('mdql-lasting');
                });
                if (el.parentNode !== notices) {
                    // A lasting one goes after the others that last, a fading one last.
                    notices.insertBefore(el, notice.lasting ? firstFading || null : null);
                } else if (notice.lasting !== wasLasting) {
                    notices.insertBefore(el, firstFading || null);
                }
                el.mdqlFadesAfter = notice.lasting ? 0 : notice.kind === 'cleared' ? 2500 : 6000;
                if (!el.matches(':hover')) countDown(el);
                makeRoom();
            };

            window.__mdqlDismissNotice = function(id) { dismiss(noticeNamed(id)); };

            // What is fine to miss, at the bottom: where a link goes, and
            // that it is opening.
            var label = document.createElement('div');
            label.id = 'mdql-label';
            label.className = 'mdql-glass';
            document.body.appendChild(label);

            function showLabel(icon, text, detail) {
                fill(label, icon, text, detail);
                label.classList.add('visible');
            }

            window.__mdqlShowToast = function(text, icon) {
                showLabel(icon, text);
                clearTimeout(label.mdqlTimer);
                label.mdqlTimer = setTimeout(function() {
                    label.mdqlTimer = null;
                    label.classList.remove('visible');
                }, 2000);
            };

            function isMdLink(href) {
                if (!href) return false;
                if (/^https?:/i.test(href)) return false;
                return /\.(?:md|markdown)(#.*)?$/i.test(href);
            }

            function findLink(el) {
                while (el && el.tagName !== 'A') el = el.parentElement;
                return el;
            }

            // A web link's address as a reader would say it: no scheme, no
            // trailing slash.
            function address(href) {
                try {
                    var url = new URL(href);
                    return (url.host + url.pathname + url.search + url.hash).replace(/\/$/, '');
                } catch (e) {
                    return href;
                }
            }

            // Percent-decoded, or as written when it is not valid UTF-8 that way.
            function decoded(text) {
                try { return decodeURIComponent(text); } catch (e) { return text; }
            }

            function noteName(href) {
                return decoded(href.replace(/#.*$/, '').split('/').pop());
            }

            // Brings the place a fragment names to the top (in the viewer, below
            // its titlebar: preview.css's scroll-margin-top): the element with
            // that id, else the <a> with that name, as a browser resolves a
            // fragment. No such element leaves the page where it is. Swift
            // calls it too, once a file a section link opened has loaded.
            window.__mdqlScrollTo = function(id) {
                var target = document.getElementById(id)
                    || Array.from(document.getElementsByName(id)).find(function (el) { return el.tagName === 'A'; });
                if (target) target.scrollIntoView();
            };

            document.addEventListener('mouseover', function(e) {
                var el = findLink(e.target);
                if (!el) return;
                var href = el.getAttribute('href') || '';
                if (isMdLink(href)) {
                    showLabel('note', noteName(href), 'opens here');
                } else if (/^https?:/i.test(el.href || href)) {
                    showLabel('web', address(el.href || href));
                } else {
                    return;
                }
                clearTimeout(label.mdqlTimer);
                label.mdqlTimer = null;
            });

            document.addEventListener('mouseout', function(e) {
                var el = findLink(e.target);
                if (el && !el.contains(e.relatedTarget) && !label.mdqlTimer) label.classList.remove('visible');
            });

            // Every link goes to Swift, which opens it or says why not: a web
            // link in the browser, mailto: in Mail, a relative link in place
            // when it is Markdown. A jump within the page scrolls it here, as
            // a section link into another file does once that file loads.
            // Only about: links, and the javascript: ones the CSP keeps inert,
            // are left alone.
            document.addEventListener('click', function(e) {
                var el = findLink(e.target);
                if (!el) return;
                var href = el.getAttribute('href') || '';
                if (!href || /^(about|javascript):/i.test(href)) return;
                e.preventDefault();
                if (href.charAt(0) === '#') {
                    window.__mdqlScrollTo(decoded(href.slice(1)));
                } else if (/^https?:/i.test(href)) {
                    var target = el.href || href;
                    var host;
                    try { host = new URL(target).host; } catch (err) { host = target; }
                    window.__mdqlShowToast('Opening ' + host, 'web');
                    window.webkit.messageHandlers.mdql.postMessage({action: "openURL", url: target});
                } else if (/^[a-z][a-z0-9+.-]*:/i.test(href)) {
                    window.webkit.messageHandlers.mdql.postMessage({action: "openURL", url: href});
                } else {
                    window.webkit.messageHandlers.mdql.postMessage({action: "openMarkdown", url: href});
                }
            });
    """#

    /// Interactive pages only: a click on a checkbox asks Swift to save it.
    private static let checkboxScript = #"""
            // By the time a click reaches this listener the box has already
            // flipped, so `checked` is the state asked for. Swift writes it to
            // the marker at `data-cb-offset`, or reverts the box if it cannot.
            document.addEventListener('click', function(e) {
                var el = e.target;
                if (el && el.matches && el.matches('input[type="checkbox"][data-cb-offset]')) {
                    window.webkit.messageHandlers.mdql.postMessage({
                        action: "toggleCheckbox",
                        offset: parseInt(el.getAttribute('data-cb-offset'), 10),
                        checked: el.checked
                    });
                }
            });

            // Puts the box back as it was before a click asked for `checked`.
            window.__mdqlRevertCheckbox = function(offset, checked) {
                var el = document.querySelector('input[type="checkbox"][data-cb-offset="' + offset + '"]');
                if (el) el.checked = !checked;
            };
    """#

    /// A fresh nonce for every page, so no document can know in advance the
    /// one that would let its script run.
    private static func makeNonce() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
    }

    private static func loadCSS() -> String {
        guard let url = Bundle(for: BundleAnchor.self).url(forResource: "preview", withExtension: "css"),
              let css = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return css
    }

    static func loadVersion() -> String {
        loadVersion(in: Bundle(for: BundleAnchor.self))
    }

    static func loadVersion(in bundle: Bundle) -> String {
        guard let url = locateVersion(in: bundle),
              let version = try? String(contentsOf: url, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines) else {
            return "dev"
        }
        return version
    }

    /// The build's version.txt. Only the extension's Stamp version phase writes
    /// one, so the app reads the copy in the extension it embeds.
    static func locateVersion(in bundle: Bundle) -> URL? {
        bundle.ownOrEmbeddedPreviewURL(forResource: "version", withExtension: "txt")
    }
}
