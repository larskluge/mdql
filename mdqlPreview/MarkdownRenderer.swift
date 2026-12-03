import Cocoa

extension Bundle {
    /// A resource of this bundle, else of the Quick Look extension it embeds,
    /// where the app finds what only the extension ships.
    func ownOrEmbeddedPreviewURL(forResource name: String, withExtension ext: String) -> URL? {
        if let url = url(forResource: name, withExtension: ext) { return url }
        guard let plugIns = builtInPlugInsURL else { return nil }
        let url = plugIns.appendingPathComponent("mdqlPreview.appex/Contents/Resources/\(name).\(ext)")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// Markdown to HTML. The body's passes over the markup tree are in
/// MarkdownRenderer+Markup.swift, the page around it in MarkdownRenderer+Page.swift.
public struct MarkdownRenderer {

    /// Canonical preview size — used by QuickLook extension and screenshot tool.
    public static let previewSize = NSSize(width: 1060, height: 900)

    public static func render(fileAt url: URL) throws -> String {
        let markdown = try String(contentsOf: url, encoding: .utf8)
        let title = url.deletingPathExtension().lastPathComponent
        return render(markdown: markdown, title: title)
    }

    /// `checkboxesClickable` false, in interactive mode, draws the body's
    /// checkboxes disabled while the page still listens for clicks: a live
    /// update may bring clickable ones. `topInset` is how far the host's
    /// titlebar reaches over the page.
    public static func render(markdown: String, title: String = "", showBackButton: Bool = false,
                              interactive: Bool = false, checkboxesClickable: Bool = true,
                              appChrome: Bool = false, topInset: CGFloat = 0) -> String {
        renderPage(markdown: markdown, title: title, showBackButton: showBackButton, interactive: interactive,
                   checkboxesClickable: checkboxesClickable, appChrome: appChrome, topInset: topInset).html
    }

    public static func renderBody(markdown: String, interactive: Bool = false) -> String {
        renderBodyNotingDiagrams(markdown: markdown, interactive: interactive).html
    }

    // MARK: - Front Matter

    /// Parses YAML front matter from markdown. Returns (key-value pairs, remaining body).
    static func parseFrontMatter(_ markdown: String) -> ([(String, String)], String) {
        let trimmed = markdown.trimmingCharacters(in: .init(charactersIn: "\n"))
        guard trimmed.hasPrefix("---") else { return ([], markdown) }

        let lines = markdown.components(separatedBy: "\n")

        // Find the opening --- (allow leading blank lines)
        guard let open = frontMatterOpening(in: lines) else { return ([], markdown) }

        // Find the closing ---
        let afterOpen = lines[(open + 1)...]
        guard let close = afterOpen.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return ([], markdown)
        }

        // Parse key: value pairs from between the delimiters
        var pairs: [(String, String)] = []
        for line in lines[(open + 1)..<close] {
            guard let colonRange = line.range(of: ":") else { continue }
            let key = line[line.startIndex..<colonRange.lowerBound].trimmingCharacters(in: .whitespaces)
            let value = line[colonRange.upperBound...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                pairs.append((key, value))
            }
        }

        // Sort alphabetically by key
        pairs.sort { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }

        // Body is everything after the closing ---
        let bodyLines = Array(lines[(close + 1)...])
        let body = bodyLines.joined(separator: "\n")

        return (pairs, body)
    }

    /// The index of the line holding the opening `---`, past any blank lines
    /// before it; nil when the first line with anything on it is something else.
    private static func frontMatterOpening(in lines: [String]) -> Int? {
        for (index, line) in lines.enumerated() {
            let stripped = line.trimmingCharacters(in: .whitespaces)
            if stripped.isEmpty { continue }
            return stripped == "---" ? index : nil
        }
        return nil
    }

    /// Renders front matter pairs as a single horizontal line of HTML.
    static func renderFrontMatter(_ pairs: [(String, String)]) -> String {
        guard !pairs.isEmpty else { return "" }
        let items = pairs.map { key, value in
            "<span class=\"fm-key\">\(escapeHTML(key)):</span> \(escapeHTML(value))"
        }
        return "<div class=\"front-matter\">\(items.joined(separator: " <span class=\"fm-sep\">·</span> "))</div>\n"
    }

    static func escapeHTML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
