import XCTest
@testable import WhiteShot

/// The version of the app is the git tag, and the update check compares release tags: nothing else holds a version number.
final class VersioningTests: XCTestCase {
    // MARK: Update check

    private func payload(tag: String, draft: Bool = false, prerelease: Bool = false) -> Data {
        Data("""
        {"url":"https://api.github.com/repos/fbrd-dev/whiteshot/releases/1","tag_name":"\(tag)","name":"WhiteShot",
         "draft":\(draft),"prerelease":\(prerelease),"html_url":"https://github.com/fbrd-dev/whiteshot/releases/tag/\(tag)",
         "body":"What is new","assets":[{"name":"WhiteShot-0.2.0.dmg"}]}
        """.utf8)
    }

    @MainActor
    func testANewerReleaseTagIsOffered() throws {
        let release = try XCTUnwrap(UpdateChecker.newerRelease(in: payload(tag: "v0.2.0"), than: "0.1.0"))
        XCTAssertEqual(release.tag_name, "v0.2.0")
        XCTAssertEqual(release.html_url.absoluteString, "https://github.com/fbrd-dev/whiteshot/releases/tag/v0.2.0")
        XCTAssertEqual(release.body, "What is new")
    }

    @MainActor
    func testTheSameOrAnOlderTagIsNot() throws {
        XCTAssertNil(try UpdateChecker.newerRelease(in: payload(tag: "v0.1.0"), than: "0.1.0"))
        XCTAssertNil(try UpdateChecker.newerRelease(in: payload(tag: "v0.1.0"), than: "0.2.0"))
    }

    @MainActor
    func testDraftsAndPrereleasesAreNeverOffered() throws {
        XCTAssertNil(try UpdateChecker.newerRelease(in: payload(tag: "v9.0.0", draft: true), than: "0.1.0"))
        XCTAssertNil(try UpdateChecker.newerRelease(in: payload(tag: "v9.0.0", prerelease: true), than: "0.1.0"))
    }

    @MainActor
    func testABuildWithoutATagIsOfferedEveryRelease() throws {
        XCTAssertNotNil(try UpdateChecker.newerRelease(in: payload(tag: "v0.1.0"), than: "0.0.0"), "a 0.0.0 build is a development build")
    }

    @MainActor
    func testTheAnswerMayLeaveOutTheOptionalFields() throws {
        let minimal = Data(#"{"tag_name":"v1.0.0","html_url":"https://github.com/fbrd-dev/whiteshot/releases/tag/v1.0.0"}"#.utf8)
        XCTAssertEqual(try UpdateChecker.newerRelease(in: minimal, than: "0.9.0")?.tag_name, "v1.0.0")
        XCTAssertThrowsError(try UpdateChecker.newerRelease(in: Data("{}".utf8), than: "0.9.0"), "not a release at all")
    }

    @MainActor
    func testTheRunningAppReportsAVersionNumber() {
        let version = UpdateChecker.currentVersion
        XCTAssertNotNil(version.range(of: #"^\d+(\.\d+)*$"#, options: .regularExpression), "“\(version)” is not a plain version number")
    }

    // MARK: Release notes in the update window

    @MainActor
    func testReleaseNotesShowHeadingsAndListsWithoutMarkdownSigns() {
        let text = ReleaseNotes.attributedText(from: "### Fixed\r\n- First thing\r\n- Second thing\r\n  goes on here\r\n\r\n1. Step one\r\n2) Step two\r\n\r\nA closing\r\nparagraph.")
        XCTAssertEqual(text.string, "Fixed\n•\tFirst thing\n•\tSecond thing goes on here\n1.\tStep one\n2.\tStep two\nA closing paragraph.")
        let headingFont = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertTrue(headingFont?.fontDescriptor.symbolicTraits.contains(.bold) == true, "the heading is bold")
    }

    @MainActor
    func testReleaseNotesKeepEmphasisCodeAndWebLinks() throws {
        let text = ReleaseNotes.attributedText(from: "- **Bold**, *italic*, `code`, [web](https://example.com) and [file](file:///etc/hosts)")
        func font(of word: String) throws -> NSFont {
            let range = (text.string as NSString).range(of: word)
            XCTAssertNotEqual(range.location, NSNotFound, word)
            return try XCTUnwrap(text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
        }
        XCTAssertTrue(try font(of: "Bold").fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertTrue(try font(of: "italic").fontDescriptor.symbolicTraits.contains(.italic))
        XCTAssertTrue(try font(of: "code").fontDescriptor.symbolicTraits.contains(.monoSpace))
        let web = (text.string as NSString).range(of: "web")
        XCTAssertEqual(text.attribute(.link, at: web.location, effectiveRange: nil) as? URL, URL(string: "https://example.com"))
        let file = (text.string as NSString).range(of: "file")
        XCTAssertNil(text.attribute(.link, at: file.location, effectiveRange: nil), "only web and mail links can be clicked")
        XCTAssertFalse(text.string.contains("*") || text.string.contains("`") || text.string.contains("]("))
    }

    @MainActor
    func testLongReleaseNotesScrollAndShortOnesDoNot() throws {
        let long = ReleaseNotes.scrollView(for: ReleaseNotes.attributedText(from: String(repeating: "- A change that takes a line or two to explain.\n", count: 40)))
        XCTAssertEqual(long.frame.height, ReleaseNotes.maxHeight)
        XCTAssertGreaterThan(try XCTUnwrap(long.documentView).frame.height, ReleaseNotes.maxHeight)
        let short = ReleaseNotes.scrollView(for: ReleaseNotes.attributedText(from: "- One fix."))
        XCTAssertLessThan(short.frame.height, 40)
        XCTAssertEqual(try XCTUnwrap(short.documentView).frame.height, short.frame.height)
    }

    @MainActor
    func testTheUpdateWindowPutsTheNotesBelowTheVersion() throws {
        let release = UpdateChecker.Release(tag_name: "v9.0.0", html_url: UpdateChecker.releasesPage, body: "### Fixed\n- A fix.", draft: false, prerelease: false)
        let alert = UpdateChecker.makeOfferAlert(for: release)
        XCTAssertFalse(alert.informativeText.contains("Fixed"), "the notes are not squeezed into the informative text any more")
        let notes = try XCTUnwrap((alert.accessoryView as? NSScrollView)?.documentView as? NSTextView)
        XCTAssertEqual(notes.string, "Fixed\n•\tA fix.")
        XCTAssertFalse(notes.canBecomeKeyView, "otherwise macOS scrolls the focused notes to their middle")
        let none = UpdateChecker.makeOfferAlert(for: UpdateChecker.Release(tag_name: "v9.0.0", html_url: UpdateChecker.releasesPage, body: "  ", draft: nil, prerelease: nil))
        XCTAssertNil(none.accessoryView)
    }

    // MARK: Stamping the version from the tag

    /// A scratch git repository with a copy of the real stamping script in it, and a plist to stamp.
    private final class Scratch {
        let root: URL
        let plist: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("whiteshot-version-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root.appendingPathComponent("scripts"), withIntermediateDirectories: true)
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/stamp_version.sh")
            try FileManager.default.copyItem(at: source, to: root.appendingPathComponent("scripts/stamp_version.sh"))
            plist = root.appendingPathComponent("Info.plist")
            let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "0.0.0", "CFBundleVersion": "0"], format: .xml, options: 0)
            try data.write(to: plist)
            try git("init", "-q")
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        @discardableResult
        func git(_ args: String...) throws -> String {
            try run("/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false"] + args)
        }

        func commit() throws { try git("commit", "-q", "--allow-empty", "-m", "change") }

        @discardableResult
        func stamp() throws -> String { try run(root.appendingPathComponent("scripts/stamp_version.sh").path, [plist.path]) }

        func print() throws -> String { try run(root.appendingPathComponent("scripts/stamp_version.sh").path, ["--print"]) }

        var versions: (short: String?, build: String?) {
            let dict = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)) as? [String: Any]
            return (dict?["CFBundleShortVersionString"] as? String, dict?["CFBundleVersion"] as? String)
        }

        private func run(_ path: String, _ args: [String]) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            process.currentDirectoryURL = root
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, "\(path) \(args) failed: \(output)")
            return output
        }
    }

    func testTheTagBecomesTheVersion() throws {
        let repo = try Scratch()
        try repo.commit()
        try repo.git("tag", "v1.2.3")
        try repo.stamp()
        XCTAssertEqual(repo.versions.short, "1.2.3")
        XCTAssertEqual(repo.versions.build, "1.2.3")
    }

    func testWithoutATagThePlaceholderStays() throws {
        let repo = try Scratch()
        try repo.commit()
        let output = try repo.stamp()
        XCTAssertEqual(repo.versions.short, "0.0.0")
        XCTAssertTrue(output.contains("no version tag"), output)
    }

    func testTheNewestTagWinsAndCommitsAfterItDoNotChangeTheVersion() throws {
        let repo = try Scratch()
        try repo.commit()
        try repo.git("tag", "v1.2.3")
        try repo.commit()
        try repo.git("tag", "v1.3.0")
        try repo.commit()
        try repo.commit()
        try repo.stamp()
        XCTAssertEqual(repo.versions.short, "1.3.0")
    }

    func testPrintGivesTheVersionOrNothing() throws {
        let repo = try Scratch()
        try repo.commit()
        XCTAssertEqual(try repo.print().trimmingCharacters(in: .whitespacesAndNewlines), "", "no tag, nothing printed")
        try repo.git("tag", "v2.0.1")
        XCTAssertEqual(try repo.print().trimmingCharacters(in: .whitespacesAndNewlines), "2.0.1")
        XCTAssertEqual(repo.versions.short, "0.0.0", "printing never touches the plist")
    }

    func testTagsThatAreNotVersionsAreIgnored() throws {
        let repo = try Scratch()
        try repo.commit()
        try repo.git("tag", "nightly")
        try repo.git("tag", "release-candidate")
        try repo.stamp()
        XCTAssertEqual(repo.versions.short, "0.0.0")
        try repo.git("tag", "v0.4.0")
        try repo.stamp()
        XCTAssertEqual(repo.versions.short, "0.4.0")
    }

    // MARK: Release notes in more than one language

    private let bilingual = "- The editor opens where it was.\r\n- Second.\r\n\r\n**Deutsch**\r\n\r\n- Der Editor öffnet sich dort, wo er war.\r\n- Zweitens."

    @MainActor
    func testTheUpdateWindowShowsTheNotesInTheAppsLanguage() {
        XCTAssertEqual(ReleaseNotes.notes(in: bilingual, for: .en), "- The editor opens where it was.\n- Second.")
        XCTAssertEqual(ReleaseNotes.notes(in: bilingual, for: .de), "- Der Editor öffnet sich dort, wo er war.\n- Zweitens.")
    }

    @MainActor
    func testNotesWithoutAMarkerAreShownAsTheyAreInEveryLanguage() {
        let plain = "- One thing.\n- Another."
        XCTAssertEqual(ReleaseNotes.notes(in: plain, for: .de), plain)
        XCTAssertEqual(ReleaseNotes.notes(in: plain, for: .en), plain)
    }

    @MainActor
    func testALanguageWithoutNotesFallsBackToTheEnglishOnes() {
        let marked = "**English**\n- English notes.\n\n**Deutsch**\n- Deutsche Hinweise."
        XCTAssertEqual(ReleaseNotes.notes(in: marked, for: .en), "- English notes.")
        XCTAssertEqual(ReleaseNotes.notes(in: "- English only.", for: .de), "- English only.")
        XCTAssertEqual(ReleaseNotes.notes(in: "**English**\n- English notes.", for: .de), "- English notes.")
    }

    @MainActor
    func testTheWordInsideALineOfNotesDoesNotSplitThem() {
        let line = "- **Deutsch** is now a language you can pick.\n- Another."
        XCTAssertEqual(ReleaseNotes.notes(in: line, for: .de), line)
    }

    @MainActor
    func testTheUpdateWindowTextFollowsTheLanguage() throws {
        let release = UpdateChecker.Release(tag_name: "v9.9.9", html_url: UpdateChecker.releasesPage, body: bilingual, draft: false, prerelease: false)
        for (language, expected) in [(AppLanguage.en, "The editor opens where it was."), (.de, "Der Editor öffnet sich dort, wo er war.")] {
            let alert = UpdateChecker.makeOfferAlert(for: release, language: language)
            let scroll = try XCTUnwrap(alert.accessoryView as? NSScrollView)
            let text = try XCTUnwrap((scroll.documentView as? NSTextView)?.string)
            XCTAssertTrue(text.contains(expected), text)
            XCTAssertFalse(text.contains("Deutsch"), "the language marker itself is never shown")
        }
    }

    // MARK: The check when WhiteShot starts

    @MainActor
    func testTheLaunchCheckNeedsTheSettingAndATaggedBuild() {
        XCTAssertTrue(UpdateChecker.launchCheckApplies(enabled: true, version: "0.1.3"))
        XCTAssertFalse(UpdateChecker.launchCheckApplies(enabled: false, version: "0.1.3"))
        XCTAssertFalse(UpdateChecker.launchCheckApplies(enabled: true, version: "0.0.0"), "a build made without a tag")
        XCTAssertNil(UpdateChecker.checkAutomatically(enabled: false, version: "0.1.3"))
    }

    @MainActor
    func testALaunchCheckThatFailsIsTriedOnceMore() async throws {
        var requests = 0
        var offered: [String] = []
        let (oldFetch, oldPresent) = (UpdateChecker.fetch, UpdateChecker.present)
        defer { (UpdateChecker.fetch, UpdateChecker.present) = (oldFetch, oldPresent) }
        let url = URL(string: "https://api.github.com/x")!
        UpdateChecker.fetch = { _ in
            requests += 1
            if requests == 1 { throw URLError(.notConnectedToInternet) }   // WhiteShot started at login, the network is not up yet
            return (self.payload(tag: "v9.0.0"), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        UpdateChecker.present = { offered.append($0.tag_name) }
        await UpdateChecker.checkAutomatically(enabled: true, version: "0.1.0", startDelay: 0, retryAfter: 0.01)?.value
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(offered, ["v9.0.0"])
    }

    @MainActor
    func testALaunchCheckThatSucceedsIsNotRepeatedAndAnUpToDateOneStaysQuiet() async throws {
        var requests = 0
        var offered: [String] = []
        let (oldFetch, oldPresent) = (UpdateChecker.fetch, UpdateChecker.present)
        defer { (UpdateChecker.fetch, UpdateChecker.present) = (oldFetch, oldPresent) }
        let url = URL(string: "https://api.github.com/x")!
        UpdateChecker.fetch = { _ in
            requests += 1
            return (self.payload(tag: "v0.1.0"), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        UpdateChecker.present = { offered.append($0.tag_name) }
        await UpdateChecker.checkAutomatically(enabled: true, version: "0.1.0", startDelay: 0, retryAfter: 0.01)?.value
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(offered.isEmpty)
    }
}
