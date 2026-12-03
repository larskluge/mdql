import Foundation
import Markdown

extension MarkdownRenderer {

    /// The body, and whether the parse found a ```mermaid fence in it.
    static func renderBodyNotingDiagrams(markdown: String,
                                         interactive: Bool = false) -> (html: String, hasMermaidFence: Bool) {
        let (frontMatter, body) = parseFrontMatter(markdown)
        let document = Document(parsing: body, options: [.parseBlockDirectives])
        var checkboxes = TaskCheckboxes(markdown: markdown, body: body, interactive: interactive)
        let html = HTMLFormatter.format(escapingAttributeValues(checkboxes.visit(document) ?? document))
        return (renderFrontMatter(frontMatter) + html, checkboxes.hasMermaidFence)
    }

    // MARK: - Task Checkboxes
    // Which list items are tasks, and where each one's marker sits in the file,
    // both come from the parse that renders them. A scan of the source lines or
    // of the HTML disagrees with it (indented code, `1)` lists, comments, raw
    // `<input>`s, a fence inside a longer fence), and a click then flipped some
    // other task's byte, or one inside code.

    /// Draws each task item's checkbox from its source. In interactive mode the
    /// checkbox carries `data-cb-offset`, the UTF-8 offset in the markdown text
    /// of the byte between its brackets, which `CheckboxToggle` flips; otherwise
    /// it is disabled. Either way it shows that byte's state, so the state a
    /// click asks for is always the other one. An item whose marker is not where
    /// the parse puts it keeps the formatter's disabled checkbox.
    ///
    /// The same walk notes whether a code block is a ```mermaid fence, so that
    /// what decides a page loads the runtime is the parse the formatter writes.
    private struct TaskCheckboxes: LinearRewriter {
        /// The whole markdown text, front matter included, which offsets count in.
        let source: [UInt8]
        /// The offset in `source` at which each line of the parsed body starts.
        let lineStarts: [Int]
        let interactive: Bool
        private(set) var hasMermaidFence = false

        init(markdown: String, body: String, interactive: Bool) {
            source = Array(markdown.utf8)
            let bodyStart = source.count - body.utf8.count // the body is what follows the front matter
            var starts = [bodyStart]
            for index in bodyStart..<source.count {
                // A line ends at \n, \r\n or a lone \r, as cmark reads it.
                let isLoneCR = source[index] == UInt8(ascii: "\r")
                    && (index + 1 == source.count || source[index + 1] != UInt8(ascii: "\n"))
                if source[index] == UInt8(ascii: "\n") || isLoneCR {
                    starts.append(index + 1)
                }
            }
            lineStarts = starts
            self.interactive = interactive
        }

        mutating func visitCodeBlock(_ codeBlock: CodeBlock) -> Markup? {
            if MermaidRuntime.isDiagram(language: codeBlock.language) { hasMermaidFence = true }
            return codeBlock
        }

        mutating func visitListItem(_ listItem: ListItem) -> Markup? {
            let visited = defaultVisit(listItem)
            guard listItem.checkbox != nil,
                  let start = listItem.range?.lowerBound,
                  let marker = markerOffset(line: start.line, column: start.column),
                  let item = visited as? ListItem else { return visited }
            let checked = source[marker] != UInt8(ascii: " ")
            let input = "<input type=\"checkbox\""
                + (interactive ? "" : " disabled=\"\"")
                + (checked ? " checked=\"\"" : "")
                + (interactive ? " data-cb-offset=\"\(marker)\"" : "")
                + " /> "
            return ListItem(checkbox: nil, [HTMLBlock(input)] + Array(item.blockChildren))
        }

        /// The offset of the byte between a task item's brackets, given the line
        /// and byte column its list marker starts at: past `-`, `+` or `*`, or
        /// digits and their delimiter, then the spaces or tabs after it, as
        /// cmark-gfm's tasklist scanner reads it. Nil unless `[ ]`, `[x]` or `[X]`
        /// is there.
        private func markerOffset(line: Int, column: Int) -> Int? {
            guard line >= 1, line <= lineStarts.count, column >= 1 else { return nil }
            func byte(_ index: Int) -> UInt8? { index < source.count ? source[index] : nil }
            func isDigit(_ value: UInt8?) -> Bool { value.map { (0x30...0x39).contains($0) } ?? false }
            var index = lineStarts[line - 1] + column - 1
            if let bullet = byte(index), [UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*")].contains(bullet) {
                index += 1
            } else if isDigit(byte(index)) {
                while isDigit(byte(index)) { index += 1 }
                index += 1 // `.` or `)`
            } else {
                return nil
            }
            let afterBullet = index
            while byte(index) == UInt8(ascii: " ") || byte(index) == UInt8(ascii: "\t") { index += 1 }
            guard index > afterBullet,
                  byte(index) == UInt8(ascii: "["), byte(index + 2) == UInt8(ascii: "]"),
                  let marker = byte(index + 1),
                  [UInt8(ascii: " "), UInt8(ascii: "x"), UInt8(ascii: "X")].contains(marker)
            else { return nil }
            return index + 1
        }
    }

    // MARK: - HTML Escaping
    // HTMLFormatter escapes text, code blocks and inline code itself. It still
    // writes `Link.destination`, `Image.source`, `Image.title` and
    // `CodeBlock.language` (a fence's whole info string) raw into `href="…"` /
    // `src="…"` / `title="…"` / `class="language-…"`, and raw HTML verbatim,
    // so we escape those on the tree before it formats. See
    // docs/specs/2026-04-17-html-escaping-fix-design.md.

    /// Escapes the URLs, titles and code-block languages that `HTMLFormatter`
    /// drops straight into attribute values, before it does so, and runs the
    /// tagfilter over the raw HTML it would emit verbatim. Gives each heading
    /// its id on the way (`HeadingIDs`), an attribute the formatter has none of.
    ///
    /// Repairing the formatter's output with a regex cannot work here: once a
    /// destination containing `"` has been written out, the quote has already
    /// closed the attribute and whatever followed it is a sibling attribute
    /// indistinguishable from a real one. `[](a"onmouseover="alert(1))` is
    /// enough — and this preview runs JS with a bridge that opens URLs and
    /// writes to the file on disk. Escaping on the tree removes the hole
    /// instead of papering over it.
    static func escapingAttributeValues(_ markup: Markup) -> Markup {
        var escaper = AttributeValueEscaper()
        return escaper.visit(markup) ?? markup
    }

    private struct AttributeValueEscaper: LinearRewriter {
        private var headingIDs = HeadingIDs()

        /// Raw inline HTML in a heading is shown, not run. `## Using <Component>`
        /// means what it says; nobody titles a section with a live element. Turning
        /// the node into text lets the formatter escape it exactly once. Raw HTML
        /// elsewhere still renders, less the tagfilter's tags — see AGENTS.md.
        ///
        /// The heading comes out as the HTML the formatter would write for it,
        /// plus its id: its content formatted as the formatter formats it.
        mutating func visitHeading(_ heading: Heading) -> Markup? {
            let children = heading.children.map { child -> Markup in
                guard let inlineHTML = child as? InlineHTML else { return child }
                return Text(inlineHTML.rawHTML)
            }
            let shown = heading.detached.withUncheckedChildren(children)
            let visited = defaultVisit(shown) ?? shown
            let id = headingIDs.id(forText: visited.children.map(HeadingIDs.shownText).joined())
            let tag = "h\(heading.level)"
            return HTMLBlock("<\(tag)\(id.map { " id=\"\(MarkdownRenderer.escapeAttribute($0))\"" } ?? "")>"
                             + visited.children.map { HTMLFormatter.format($0) }.joined()
                             + "</\(tag)>\n")
        }

        mutating func visitLink(_ link: Link) -> Markup? {
            var link = link.detached
            link.destination = link.destination.flatMap(MarkdownRenderer.allowedURL)
                .map(MarkdownRenderer.escapeAttribute)
            return defaultVisit(link)
        }

        mutating func visitImage(_ image: Image) -> Markup? {
            var image = image.detached
            image.source = image.source.flatMap(MarkdownRenderer.allowedURL).map(MarkdownRenderer.escapeAttribute)
            image.title = image.title.map(MarkdownRenderer.escapeAttribute)
            return defaultVisit(image)
        }

        /// The class holds the info string's first word only, as in CommonMark's
        /// reference renderer: ```` ```swift title=main ```` is `language-swift`.
        mutating func visitCodeBlock(_ codeBlock: CodeBlock) -> Markup? {
            var codeBlock = codeBlock.detached
            codeBlock.language = codeBlock.language?
                .split(whereSeparator: \.isWhitespace).first
                .map { MarkdownRenderer.escapeAttribute(String($0)) }
            return codeBlock
        }

        mutating func visitInlineHTML(_ inlineHTML: InlineHTML) -> Markup? {
            var inlineHTML = inlineHTML.detached
            inlineHTML.rawHTML = MarkdownRenderer.filteringRawTextTags(inlineHTML.rawHTML)
            return inlineHTML
        }

        mutating func visitHTMLBlock(_ html: HTMLBlock) -> Markup? {
            var html = html.detached
            html.rawHTML = MarkdownRenderer.filteringRawTextTags(html.rawHTML)
            return html
        }
    }

    // MARK: - Heading ids
    // A link written for GitHub names a heading by GitHub's slug of its text:
    // `## Setup` is `guide.md#setup`, or `#setup` in its own file. Each heading
    // gets that slug as its id, which is what a section link scrolls to.

    /// The ids of a document's headings, given in document order: GitHub's
    /// slug of each one's text, numbered `-1`, `-2` … when taken already.
    private struct HeadingIDs {
        /// Every id given, each with how many times its slug came again.
        private var taken: [String: Int] = [:]

        /// The next heading's id, nil when its slug is empty (`## ???`). As
        /// GitHub's slugger does, a repeated slug takes the first number whose
        /// id is free, so that `A`, `A`, `A-1` are `a`, `a-1`, `a-1-1`.
        mutating func id(forText text: String) -> String? {
            let slug = Self.slug(text)
            var id = slug
            while taken[id] != nil {
                let repeats = taken[slug, default: 0] + 1
                taken[slug] = repeats
                id = "\(slug)-\(repeats)"
            }
            taken[id] = 0
            return id.isEmpty ? nil : id
        }

        /// Lowercase, each space a `-`, and nothing kept but letters, marks,
        /// digits, `-` and `_`: punctuation, symbols and emoji go.
        static func slug(_ text: String) -> String {
            var slug = String.UnicodeScalarView()
            for scalar in text.lowercased().unicodeScalars {
                switch (scalar, scalar.properties.generalCategory) {
                case (" ", _):
                    slug.append("-")
                case ("-", _),
                     (_, .uppercaseLetter), (_, .lowercaseLetter), (_, .titlecaseLetter),
                     (_, .modifierLetter), (_, .otherLetter),
                     (_, .nonspacingMark), (_, .spacingMark), (_, .enclosingMark),
                     (_, .decimalNumber), (_, .letterNumber), (_, .connectorPunctuation):
                    slug.append(scalar)
                default:
                    break
                }
            }
            return String(slug)
        }

        /// The text a heading's `markup` shows, as the page's `textContent`
        /// reads it: an image's alt text and a tag are not in it.
        static func shownText(_ markup: Markup) -> String {
            switch markup {
            case let text as Text: text.string
            case let code as InlineCode: code.code
            case is SoftBreak, is LineBreak: "\n"
            case is Image, is InlineHTML: ""
            default: markup.children.map(shownText).joined()
            }
        }
    }

    // MARK: - Tagfilter
    // GFM's tagfilter, plus `noscript` and `template`. Each of these tags makes
    // the browser read what follows as raw text, or as inert template content,
    // up to its end tag or the end of the file: one `<title>` in a paragraph
    // swallowed the rest of the document. Escaping the `<` shows the tag as
    // text, as on GitHub; every other tag (`<details>`, `<img>`, `<kbd>`) stays
    // live.

    /// The `<` of an open or close tag of a filtered name. A browser ends a tag
    /// name at whitespace, `/`, `>` or the end of the input and ignores ASCII
    /// case, so this matches exactly the tags it would open: `<title/x>` is a
    /// <title>, `<title-card>` is not.
    private static let rawTextTag = compiled(
        #"<(?=/?(?:title|textarea|style|xmp|iframe|noembed|noframes|script|plaintext|noscript|template)"#
            + #"(?:[\t\n\f\r />]|$))"#,
        options: [.caseInsensitive]
    )

    static func filteringRawTextTags(_ html: String) -> String {
        rawTextTag.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html),
                                            withTemplate: "&lt;")
    }

    // MARK: - URL schemes
    // A link or image keeps its URL only when the URL is relative (a sibling
    // `.md`, a `#fragment`) or names one of `AccessPolicy.allowedSchemes`.
    // Any other — `file:`, `smb:`, an app's own scheme — is dropped, and the
    // formatter writes the `<a>` without an href, the `<img>` without a src.

    /// A scheme as a browser reads one: a letter, then letters, digits, `+`,
    /// `-` or `.`, up to the first `:`.
    private static let scheme = compiled("^([A-Za-z][A-Za-z0-9+.-]*):")

    static func allowedURL(_ url: String) -> String? {
        // A browser drops leading C0 controls and spaces, and every tab and
        // newline, before it reads the scheme: `java\tscript:` is `javascript:`.
        let read = String(String.UnicodeScalarView(url.unicodeScalars
            .drop { $0.value <= 0x20 }
            .filter { !["\t", "\n", "\r"].contains($0) }))
        guard let match = scheme.firstMatch(in: read, range: NSRange(read.startIndex..., in: read)),
              let range = Range(match.range(at: 1), in: read) else {
            return url
        }
        return AccessPolicy.allowedSchemes.contains(read[range].lowercased()) ? url : nil
    }

    private static func escapeAttribute(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// One of the patterns above, which are mdql's own and compile.
    private static func compiled(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("mdql's own pattern \(pattern) does not compile: \(error)")
        }
    }
}

// MARK: - Rewriting in linear time
// swift-markdown's own `MarkupRewriter.defaultVisit` rebuilds each node with
// `withUncheckedChildren` while it is still attached to its parent, and so do
// the nodes' property setters. For an attached node that rebuilds every
// ancestor up to the root, copying each one's children, so every node costs
// as much as the document has top-level blocks: the two passes over a 1 MB
// file took 5 s (mdql-4hx). A detached node rebuilds only itself, and the
// rewriters keep only what a node holds, never where it hangs.

/// A `MarkupRewriter` in time linear in the size of the tree: it rebuilds a
/// node, detached from its parent, only when something under it changed.
private protocol LinearRewriter: MarkupRewriter {}

private extension LinearRewriter {
    mutating func defaultVisit(_ markup: Markup) -> Markup? {
        var changed = false
        var children: [Markup] = []
        children.reserveCapacity(markup.childCount)
        for child in markup.children {
            guard let new = visit(child) else { changed = true; continue }
            changed = changed || !new.isIdentical(to: child)
            children.append(new)
        }
        return changed ? markup.detached.withUncheckedChildren(children) : markup
    }
}

private extension Markup {
    /// This node as the root of a tree of its own, made in O(1): changing it
    /// then rebuilds it alone, not its ancestors.
    var detached: Self {
        guard let node = detachedFromParent as? Self else {
            preconditionFailure("detachedFromParent returns a node of the type it was called on")
        }
        return node
    }
}
