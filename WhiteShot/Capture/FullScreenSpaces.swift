import AppKit

/// Finds out whether a display is showing another app's full-screen Space (a full-screen remote desktop, video, editor, …).
///
/// A window WhiteShot opens there while it is a menu-bar app lands on top of that Space, and stays there when the user clicks
/// the full-screen app, so the editor has to wait on the display's regular desktop instead. macOS tells apps nothing about other
/// apps' Spaces, so this goes by what is on screen: an ordinary window of another app that covers the whole display, menu bar
/// included, which only a full-screen window does.
enum FullScreenSpaces {
    struct Window: Equatable {
        var pid: pid_t
        var layer: Int
        /// In display coordinates, origin top-left of the main display, like `CGWindowListCopyWindowInfo` reports it.
        var frame: CGRect
        var alpha: Double
    }

    /// True if one of `windows` that does not belong to `ownPID` is an ordinary, visible window covering `display` (same coordinates).
    static func isShowing(windows: [Window], on display: CGRect, ownPID: pid_t) -> Bool {
        let slack: CGFloat = 2
        return windows.contains { window in
            window.pid != ownPID && window.layer == 0 && window.alpha >= 0.05
                && window.frame.minX <= display.minX + slack && window.frame.minY <= display.minY + slack
                && window.frame.maxX >= display.maxX - slack && window.frame.maxY >= display.maxY - slack
        }
    }

    /// The windows on screen right now.
    static func onScreenWindows() -> [Window] {
        let raw = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        return raw.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Window(pid: pid, layer: layer, frame: frame, alpha: entry[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    /// The display's frame in the coordinates of `onScreenWindows`.
    static func displayFrame(of area: EditorPlacement.Area, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: area.frame.minX, y: primaryHeight - area.frame.maxY, width: area.frame.width, height: area.frame.height)
    }

    /// True while `area` shows another app's full-screen Space.
    @MainActor
    static func isShowing(on area: EditorPlacement.Area) -> Bool {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? area.frame.height
        return isShowing(windows: onScreenWindows(), on: displayFrame(of: area, primaryHeight: primaryHeight),
                         ownPID: ProcessInfo.processInfo.processIdentifier)
    }
}
