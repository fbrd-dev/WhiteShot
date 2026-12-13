import AppKit

/// Looks for a newer release on GitHub and tells the user. It never downloads or installs anything.
@MainActor
enum UpdateChecker {
    static let repository = "fbrd-dev/whiteshot"
    static var releasesPage: URL { URL(string: "https://github.com/\(repository)/releases")! }

    /// The part of GitHub's "latest release" answer that matters here.
    struct Release: Decodable {
        let tag_name: String
        let html_url: URL
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
    }

    /// The version of the running app. It is the git tag the app was built from (see `scripts/stamp_version.sh`), nothing
    /// maintained by hand; "0.0.0" means a build made without a tag.
    static var currentVersion: String {
        #if DEBUG
        // `WHITESHOT_DEBUG_VERSION=0.1.0`: behave as an older build, to see the update window for a real newer release.
        if let pretend = ProcessInfo.processInfo.environment["WHITESHOT_DEBUG_VERSION"] { return pretend }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Dotted-number comparison that tolerates a leading "v" and trailing text such as "-beta".
    static func isNewer(_ remote: String, than local: String) -> Bool {
        func parts(_ version: String) -> [Int] {
            var v = version.trimmingCharacters(in: .whitespaces)
            if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
            let core = v.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? v
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(remote), b = parts(local)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// The release in GitHub's answer, if it is a published release whose tag is newer than `current`. The release tag is the
    /// version, so this compares the tag the latest release was made under with the tag this app was built from.
    static func newerRelease(in data: Data, than current: String) throws -> Release? {
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard release.draft != true, release.prerelease != true else { return nil }
        return isNewer(release.tag_name, than: current) ? release : nil
    }

    /// How a check ended.
    enum Outcome { case upToDate, offered, skipped, failed }

    /// How the answer is fetched and how an offer is shown. Tests replace both.
    static var fetch: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    static var present: (Release) -> Void = { offer($0) }

    /// Whether the check at launch happens: the setting is on, and this is not a build made without a tag (a development build,
    /// which every release would be "newer" than).
    static func launchCheckApplies(enabled: Bool, version: String) -> Bool {
        enabled && version != "0.0.0"
    }

    /// Quiet check every time WhiteShot starts, silent unless something is new. It waits a moment (WhiteShot often starts at login,
    /// before the network is up) and if that attempt fails it tries once more a minute later. The task is returned for tests.
    @discardableResult
    static func checkAutomatically(enabled: Bool? = nil, version: String? = nil,
                                   startDelay: TimeInterval = 3, retryAfter: TimeInterval = 60) -> Task<Void, Never>? {
        let enabled = enabled ?? UserDefaults.standard.bool(forKey: Preferences.Key.checkForUpdates)
        let version = version ?? currentVersion
        guard launchCheckApplies(enabled: enabled, version: version) else { return nil }
        return Task {
            try? await Task.sleep(nanoseconds: UInt64(startDelay * 1_000_000_000))
            if await check(userInitiated: false, current: version) == .failed {
                try? await Task.sleep(nanoseconds: UInt64(retryAfter * 1_000_000_000))
                _ = await check(userInitiated: false, current: version)
            }
        }
    }

    static func checkNow() {
        Task { _ = await check(userInitiated: true) }
    }

    @discardableResult
    private static func check(userInitiated: Bool, current: String? = nil) async -> Outcome {
        let current = current ?? currentVersion
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
            request.timeoutInterval = 10
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await fetch(request)
            if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                if userInitiated { informUpToDate() }
                return .upToDate
            }
            guard let release = try newerRelease(in: data, than: current) else {
                #if DEBUG
                PlacementProbe.log("UPDATE check done: nothing newer than \(current)")
                #endif
                if userInitiated { informUpToDate() }
                return .upToDate
            }
            if !userInitiated, UserDefaults.standard.string(forKey: Preferences.Key.skippedVersion) == release.tag_name { return .skipped }
            #if DEBUG
            PlacementProbe.log("UPDATE check done: offering \(release.tag_name) to \(current)")
            #endif
            present(release)
            return .offered
        } catch {
            #if DEBUG
            PlacementProbe.log("UPDATE check failed: \(error.localizedDescription)")
            #endif
            if userInitiated {
                Exporter.showError(String(localized: "WhiteShot could not check for updates: \(error.localizedDescription)"))
            }
            return .failed
        }
    }

    private static func informUpToDate() {
        let alert = NSAlert()
        alert.messageText = String(localized: "You’re up to date")
        alert.informativeText = String(localized: "WhiteShot \(currentVersion) is the newest version.")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private static func offer(_ release: Release) {
        let alert = makeOfferAlert(for: release)
        NSApp.activate(ignoringOtherApps: true)
        // Overlay scroll bars stay hidden until used, so show for a moment that long notes go on.
        if let scroll = alert.accessoryView as? NSScrollView {
            scroll.perform(#selector(NSScrollView.flashScrollers), with: nil, afterDelay: 0.4, inModes: [.modalPanel, .default])
        }
        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(release.html_url)
        case .alertThirdButtonReturn: UserDefaults.standard.set(release.tag_name, forKey: Preferences.Key.skippedVersion)
        default: break
        }
    }

    /// The question about a newer release. Its notes sit in a scrolling box below, however long they are.
    static func makeOfferAlert(for release: Release, language: AppLanguage = .running) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "WhiteShot \(release.tag_name) is available")
        alert.informativeText = String(localized: "You have version \(currentVersion).")
        let notes = ReleaseNotes.notes(in: release.body ?? "", for: language)
        if !notes.isEmpty {
            alert.accessoryView = ReleaseNotes.scrollView(for: ReleaseNotes.attributedText(from: notes))
        }
        alert.addButton(withTitle: String(localized: "Download"))
        alert.addButton(withTitle: String(localized: "Later"))
        alert.addButton(withTitle: String(localized: "Skip This Version"))
        return alert
    }
}

/// The notes of a GitHub release, written in Markdown, as text for the update window: headings, bullet and numbered lists,
/// bold, italic, code and links are shown as such; anything else stays plain text.
@MainActor
enum ReleaseNotes {
    /// A release's text can hold the notes in more than one language: the English notes first, then each other language under its
    /// own line `**Deutsch**`, alone on that line. The update window shows the part for the language WhiteShot runs in, and the
    /// English notes if there is none for that language. (Versions before 0.1.3 show the whole text, which reads fine.)
    private static let languageMarkers: [String: AppLanguage] = ["English": .en, "Deutsch": .de]

    /// The part of a release's text that is meant for `language`.
    static func notes(in body: String, for language: AppLanguage) -> String {
        var sections: [(language: AppLanguage?, lines: [String])] = [(nil, [])]
        for line in body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.count > 4, trimmed.hasPrefix("**"), trimmed.hasSuffix("**"),
               let marked = languageMarkers[String(trimmed.dropFirst(2).dropLast(2))] {
                sections.append((marked, []))
            } else {
                sections[sections.count - 1].lines.append(line)
            }
        }
        func text(_ section: (language: AppLanguage?, lines: [String])?) -> String {
            section?.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let own = text(sections.first { $0.language == language })
        if !own.isEmpty { return own }
        let unmarked = text(sections.first { $0.language == nil })
        if !unmarked.isEmpty { return unmarked }
        let english = text(sections.first { $0.language == .en })
        return english.isEmpty ? body.trimmingCharacters(in: .whitespacesAndNewlines) : english
    }

    static let width: CGFloat = 380
    /// Longer notes scroll.
    static let maxHeight: CGFloat = 200

    private enum Block {
        case heading(String)
        case item(marker: String, text: String)
        case paragraph(String)

        func continued(by line: String) -> Block {
            switch self {
            case .heading(let text): return .heading(text + " " + line)
            case .item(let marker, let text): return .item(marker: marker, text: text + " " + line)
            case .paragraph(let text): return .paragraph(text + " " + line)
            }
        }
    }

    static func attributedText(from markdown: String) -> NSAttributedString {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var blocks: [Block] = []
        // Whether the next plain line still belongs to the last block (Markdown joins the lines of a paragraph).
        var open = false
        for raw in normalized.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { open = false; continue }
            let hashes = line.prefix(while: { $0 == "#" }).count
            if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
                var title = line.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                while title.hasSuffix("#") { title.removeLast() }
                blocks.append(.heading(title.trimmingCharacters(in: .whitespaces)))
                open = false
            } else if let first = line.first, "-*+".contains(first), line.dropFirst().first == " " {
                blocks.append(.item(marker: "•", text: line.dropFirst(2).trimmingCharacters(in: .whitespaces)))
                open = true
            } else if let number = numberedItem(line) {
                blocks.append(.item(marker: number.marker, text: number.text))
                open = true
            } else if open, let last = blocks.popLast() {
                blocks.append(last.continued(by: line))
            } else {
                blocks.append(.paragraph(line))
                open = true
            }
        }

        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let result = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n")) }
            let style = NSMutableParagraphStyle()
            let start = result.length
            switch block {
            case .heading(let text):
                style.paragraphSpacingBefore = index == 0 ? 0 : 10
                result.append(inline(text, font: NSFont.boldSystemFont(ofSize: font.pointSize)))
            case .item(let marker, let text):
                let indent: CGFloat = marker == "•" ? 14 : 20
                style.paragraphSpacingBefore = index == 0 ? 0 : 4
                style.headIndent = indent
                style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
                result.append(NSAttributedString(string: marker + "\t", attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
                result.append(inline(text, font: font))
            case .paragraph(let text):
                style.paragraphSpacingBefore = index == 0 ? 0 : 8
                result.append(inline(text, font: font))
            }
            result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: result.length - start))
        }
        return result
    }

    /// "1. text" or "1) text".
    private static func numberedItem(_ line: String) -> (marker: String, text: String)? {
        let digits = line.prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " else { return nil }
        return (digits + ".", rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    /// Emphasis, code and links inside one line; web and mail links stay clickable.
    private static func inline(_ text: String, font: NSFont) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: text, options: options) else {
            return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        }
        let result = NSMutableAttributedString()
        for run in parsed.runs {
            var runFont = font
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.labelColor]
            if let intent = run.inlinePresentationIntent {
                let bold = intent.contains(.stronglyEmphasized) || font.fontDescriptor.symbolicTraits.contains(.bold)
                if intent.contains(.code) {
                    runFont = .monospacedSystemFont(ofSize: font.pointSize, weight: bold ? .bold : .regular)
                } else {
                    var traits: NSFontDescriptor.SymbolicTraits = []
                    if bold { traits.insert(.bold) }
                    if intent.contains(.emphasized) { traits.insert(.italic) }
                    if !traits.isEmpty {
                        runFont = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
                    }
                }
                if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            }
            if let link = run.link, ["http", "https", "mailto"].contains(link.scheme?.lowercased() ?? "") {
                attributes[.link] = link
            }
            attributes[.font] = runFont
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        return result
    }

    /// A read-only, selectable text box as tall as the notes, up to `maxHeight`; beyond that it scrolls.
    static func scrollView(for text: NSAttributedString) -> NSScrollView {
        let textView = NotesTextView(usingTextLayoutManager: false)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textStorage?.setAttributedString(text)
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 0)
        var used: CGFloat = 0
        if let layout = textView.layoutManager, let container = textView.textContainer {
            layout.ensureLayout(for: container)
            used = ceil(layout.usedRect(for: container).height)
        }
        let height = min(max(used, 16), maxHeight)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = textView
        textView.minSize = NSSize(width: 0, height: height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: max(used, height))
        textView.setAccessibilityLabel(String(localized: "Release notes"))
        return scroll
    }

    /// Selectable text with clickable links that stays out of the keyboard focus loop. Otherwise it gets the focus when the
    /// window appears, and macOS scrolls the focused view into sight, which left long notes scrolled to their middle
    /// (seen on macOS 27.2).
    private final class NotesTextView: NSTextView {
        override var canBecomeKeyView: Bool { false }
    }
}
