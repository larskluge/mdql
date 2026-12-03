# How Live Updates Work

Getting live-updating QuickLook previews on macOS is surprisingly difficult. QuickLook extensions run in a strict sandbox, and the obvious approaches all fail. Here's what we learned and how we solved it.

## The problem

By default, QuickLook extensions use **data-based previews** (`QLIsDataBasedPreview=true`): the extension returns an HTML blob once, QuickLook renders it, and that's it. The preview is a static snapshot — if the file changes, nothing happens until the user closes and re-opens the preview.

## What doesn't work

We tried every approach we could find. None of them work inside the QuickLook extension sandbox:

- **JavaScript polling** — Embedding `fetch()`, `XMLHttpRequest`, or `EventSource` in the HTML to poll for changes. The sandbox blocks all network access from the WebView, including `file://` URLs and `http://127.0.0.1`.

- **NSAttributedString(html:)** — Renders HTML in-process (no sandbox issues), but its CSS engine is extremely limited. No CSS custom properties (`var()`), no `@media` queries, no advanced selectors. Our stylesheet renders with broken fonts, colors, and layout.

- **Embedded HTTP server** — Running an `NWListener` inside the extension to serve updated content. The sandbox denies `networkd.plist` access and the port stays at 0.

- **localStorage / WebSocket / SSE** — All blocked by the sandbox.

## What works: WKWebView + WKScriptMessageHandler + DispatchSource FileWatcher

The solution uses four components working together:

### 1. View-based preview (`QLIsDataBasedPreview=false`)

Instead of returning data, the extension provides an `NSView` that stays alive for the lifetime of the QuickLook panel. This is the key enabler — it gives us a persistent view we can update.

```swift
func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
    do {
        try loadMarkdownFile(at: url)   // renders, loads HTML, starts FileWatcher
        handler(nil)
    } catch {
        handler(error)
    }
}
```

### 2. WKWebView with `network.client` entitlement

WKWebView spawns out-of-process XPC subprocesses (WebContent, GPU, Networking) that the sandbox blocks by default. The fix is adding the `com.apple.security.network.client` entitlement to the extension — WKWebView requires this even for local HTML because it communicates with its subprocesses via XPC. This was a known WebKit bug on macOS Big Sur (fixed in macOS 12 via WebKit Changeset 271895).

Link clicks are intercepted in JavaScript and dispatched to Swift via `WKScriptMessageHandler`, where they are routed to one of three actions: `openURL` (http/https opened in the default browser via XPC), `openMarkdown` (relative `.md` link navigated in-place, scrolled to its `#section` if it has one; a heading's id is GitHub's slug of its text), and `goBack` (pops the history stack).

### 3. FileWatcher (DispatchSource with `O_EVTONLY`)

A `DispatchSource.makeFileSystemObjectSource` monitors the file for `.write`, `.rename`, `.delete`, and `.attrib` events. This works inside the sandbox because the extension has read access to the previewed file.

Key details:
- **Atomic save recovery** — Editors like vim and `sed -i` delete the original file and rename a temp file in its place. The watcher detects `.rename`/`.delete` events, closes the old file descriptor, waits 50ms for the new file to settle, then re-opens at the same path.
- **A file moved or deleted is not given up on** — when nothing is at the path after those 50ms, the watcher tells the controller (an amber "notes.md was moved or deleted" notice) and watches the parent folder with a second `DispatchSource`; once a file is back at the path it watches that one, says so (green "notes.md is back") and calls back, which reloads it. The Quick Look sandbox may not let the extension open the folder: then it looks for the file once a second instead.
- **100ms coalescing** — Rapid writes (e.g., `echo` in a loop) are batched via a `DispatchWorkItem` that resets on each event. Only the final state triggers a callback.
- **Main queue throughout** — The source delivers its events on the main queue, where `start`, `stop` and the callback also run, so the watcher's state is touched from one thread and the callback can update the WebView.

### 4. innerHTML injection (no flicker, no scroll loss)

On file change, instead of reloading the entire page (which would flicker and reset scroll position), we:
1. Re-read the file (via the unsandboxed XPC service) and render body-only HTML via `MarkdownRenderer.renderBody()`
2. Base64-encode the HTML
3. Inject it via JavaScript: `window.__mdqlSwapBody(html)`, which sets `.markdown-body`'s `innerHTML`

The page frame (CSS, `<head>`, etc.) stays loaded — only the content inside `<article class="markdown-body">` swaps.

Mermaid diagrams survive the swap. In the same JavaScript task, `__mdqlSwapBody` first collects the rendered `.mdql-mermaid` wrappers (keyed by their fence source, skipping any drawn in a stale theme), then sets `innerHTML`, then moves each wrapper back in place of a fence with identical source. Only new or edited fences go through `mermaid.render`, so an edit elsewhere in the file — or a checkbox toggle — doesn't make diagrams flash. The first fence added to a diagram-free document brings the Mermaid runtime into the page as it is: the body swaps as usual, and the runtime's script is added under the nonce of mdql's own, so the reader keeps their place ([mermaid.md](mermaid.md)).

The base64 + `TextDecoder` dance is necessary because JavaScript's `atob()` produces a Latin-1 string, not UTF-8. Multi-byte characters like em-dashes (`—`) would get mangled without it:
```javascript
// This breaks UTF-8: atob(base64)
// This works: decode bytes as UTF-8
new TextDecoder().decode(Uint8Array.from(atob(base64), c => c.charCodeAt(0)))
```

## Installation matters

Finder's QuickLook **only reliably discovers extensions** from apps installed in `/Applications` or `~/Applications`. Running from Xcode's DerivedData directory causes:
- Finder shows a file icon instead of the rendered preview
- Multiple DerivedData copies create duplicate extension registrations
- Duplicate registrations cause `key cannot be nil` crashes in `ExtensionFoundation`

This is handled by `scripts/install.sh`, the single source of truth for installation and registration. It copies the app to `/Applications/`, unregisters every other `mdql.app` and the stale sandbox container entries from `lsregister`, registers the canonical copy, and launches the app to finalize `pluginkit` registration — quitting a viewer that is already running first, and reopening its documents in the new build. Both the Xcode post-build phase and `make install` call this script. The AppDelegate itself is a no-op — the app sandbox prevents it from running `lsregister` or `qlmanage`.

## Cross-target bundle resolution

`MarkdownRenderer.swift` is compiled into multiple targets (mdqlPreview, mdqlTests). Using `Bundle(for: PreviewController.self)` to load `preview.css` fails in the test target because `PreviewController` resolves to the test bundle, which doesn't contain the CSS. The fix is a private `BundleAnchor` class in one of its files (`MarkdownRenderer+Page.swift`):

```swift
private class BundleAnchor {}
// ...
Bundle(for: BundleAnchor.self).url(forResource: "preview", withExtension: "css")
```

`BundleAnchor` always resolves to the bundle that contains MarkdownRenderer's sources, regardless of which target is running.
