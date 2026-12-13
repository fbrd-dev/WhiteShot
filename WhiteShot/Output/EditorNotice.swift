import AppKit

/// How WhiteShot tells the user that a new editor opened behind a full-screen app instead of in front of it.
enum EditorNoticeMode: String, CaseIterable {
    /// One notification that the next screenshot replaces, so three screenshots leave one.
    case single
    /// A notification for every screenshot.
    case each
    case off
}

/// The notification for editors that opened behind a full-screen app, and the list of those that have not been looked at yet.
@MainActor
enum EditorNotice {
    nonisolated static let singleIdentifier = "whiteshot.editor-waiting"
    nonisolated static let userInfoKey = "editorWaiting"

    struct Content: Equatable {
        var identifier: String
        var title: String
        var body: String
    }

    /// What to post, or nil for nothing. `waiting` counts the editors that have not been looked at yet, this one included.
    /// With one notification a second screenshot reuses the identifier, which makes the system replace the first notification.
    nonisolated static func content(mode: EditorNoticeMode, waiting: Int, uniqueID: () -> String = { UUID().uuidString }) -> Content? {
        let body = String(localized: "It opened behind the full-screen app. Click to show it.")
        switch mode {
        case .off:
            return nil
        case .each:
            return Content(identifier: uniqueID(), title: String(localized: "Screenshot ready in the editor"), body: body)
        case .single:
            let title = waiting > 1 ? String(localized: "\(waiting) screenshots are waiting in the editor")
                                    : String(localized: "Screenshot ready in the editor")
            return Content(identifier: singleIdentifier, title: title, body: body)
        }
    }

    private struct Entry {
        weak var editor: EditorWindowController?
        var identifier: String?
    }

    private static var waiting: [Entry] = []

    private static var spaceObserver: NSObjectProtocol?

    /// Watches for the display switching to another desktop, to bring waiting editors forward when the user arrives where they are.
    private static func watchSpaces() {
        guard spaceObserver == nil else { return }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { arrived() }
        }
    }

    /// The display switched to another desktop. If editors that were waiting are on it, the user has come to look at them. macOS
    /// has just made the app with the front window of that desktop active and raised its windows above WhiteShot's, which would
    /// bury the editors a moment after they appeared; so WhiteShot takes the front, with the newest editor on top.
    private static func arrived() {
        let here = waiting.compactMap(\.editor).filter { $0.window?.isOnActiveSpace == true }
        guard let newest = here.last else { return }
        #if DEBUG
        PlacementProbe.log("ARRIVED at \(here.count) waiting editor(s): bringing WhiteShot forward")
        #endif
        EditorWindowController.bringForward(newest)
        // Activating raises only the key window. Raise all of them, oldest first so the newest ends up on top, now and once more
        // when the activation has settled (macOS raises the previous app's windows once more while it hands over).
        func raiseAll() {
            for editor in here { editor.window?.orderFrontRegardless() }
            newest.window?.makeKeyAndOrderFront(nil)
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        raiseAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { raiseAll() }
        clear { editor in here.contains { $0 === editor } }
    }

    /// An editor just opened behind a full-screen app.
    static func editorOpenedBehind(_ editor: EditorWindowController) {
        watchSpaces()
        waiting.removeAll { $0.editor == nil }
        let content = content(mode: Preferences.editorNotice, waiting: waiting.count + 1)
        waiting.append(Entry(editor: editor, identifier: content?.identifier))
        guard let content else { return }
        Notifier.shared.post(content)
    }

    /// Drops the waiting editors that `isSeen` picks (and those that are gone), and the notifications that only they needed. The one
    /// notification stands for all that are waiting: it stays until the last of them is looked at, then it goes.
    private static func clear(where isSeen: (EditorWindowController) -> Bool) {
        let cleared = waiting.filter { $0.editor.map(isSeen) ?? true }
        guard !cleared.isEmpty else { return }
        waiting.removeAll { entry in entry.editor.map(isSeen) ?? true }
        var gone = cleared.compactMap(\.identifier).filter { $0 != singleIdentifier }
        if waiting.isEmpty, cleared.contains(where: { $0.identifier == singleIdentifier }) { gone.append(singleIdentifier) }
        if !gone.isEmpty { Notifier.shared.removeDelivered(gone) }
    }

    /// The user has seen this editor (it became the key window, or was closed): its notification is no longer needed. The others
    /// next to it are in view a moment later, once the display has switched to their desktop.
    static func seen(_ editor: EditorWindowController) {
        guard waiting.contains(where: { $0.editor === editor }) else { return }
        clear { $0 === editor }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard NSApp.isActive else { return }
            clear { $0.window?.isOnActiveSpace == true }
        }
    }

    /// The editor a click on the notification brings forward: the newest of those still waiting.
    static var editorToReveal: EditorWindowController? {
        waiting.last { $0.editor != nil }?.editor ?? EditorWindowController.controllers.last
    }

    /// Editors that opened behind a full-screen app and have not been looked at (exposed for tests).
    static var waitingCount: Int { waiting.filter { $0.editor != nil }.count }

    /// What a click on the notification does: shows the newest editor that is waiting. That is all of them as far as the notification
    /// goes: they sit next to each other on the same desktop.
    static func reveal() {
        guard let editor = editorToReveal else { return }
        EditorWindowController.bringForward(editor)
        clear { _ in true }
    }
}
