import AppKit

/// Where a new editor window opens, and how big it is: on the display and at the position of the editor before it, and never
/// bigger than that display. The arithmetic is plain geometry so it can be tested without any display.
enum EditorPlacement {
    /// What placement needs to know about one display. `frame` and `visible` are in Cocoa screen coordinates (origin bottom-left),
    /// `visible` without the menu bar and the Dock.
    struct Area: Equatable {
        var displayID: UInt32
        var frame: CGRect
        var visible: CGRect
        /// Device pixels per point: 2 on a Retina display, 1 on a plain one.
        var backing: CGFloat
    }

    /// Where on the display the window goes.
    enum Anchor: Equatable {
        /// Down and to the right of an editor that is open, wrapping to the display's top-left corner when it would run out of room.
        case cascade(from: CGRect)
        /// The top-left corner the last editor had.
        case topLeft(CGPoint)
    }

    /// A display, and where on it. No anchor means centred.
    struct Target: Equatable {
        var area: Area
        var anchor: Anchor?
    }

    static let cascadeStep: CGFloat = 24

    // MARK: - Size

    struct Sizing: Equatable {
        /// Size of the window's content.
        var content: CGSize
        /// Smallest content size the window may be resized to.
        var minimum: CGSize
        /// The picture is bigger than the window can be on this display, so it starts zoomed out.
        var needsFit: Bool
    }

    /// The content size for a picture of `imageSize` pixels on `area`. A picture shows one pixel per device pixel, so the same
    /// picture is half as many points wide on a Retina display as on a plain one; the window never takes more than 90% of the
    /// display's width or 88% of its height, and a picture that is bigger than that starts zoomed out. `chrome` is what the
    /// window adds around the picture.
    static func sizing(imageSize: CGSize, area: Area, chrome: CGSize, minimumHeight: CGFloat, comfortableHeight: CGFloat) -> Sizing {
        let backing = max(area.backing, 1)
        let natural = CGSize(width: imageSize.width / backing + chrome.width, height: imageSize.height / backing + chrome.height)
        let maxSize = CGSize(width: area.visible.width * 0.9, height: area.visible.height * 0.88)
        // Never smaller than the palette needs, so a small screenshot does not cut the tool palette off.
        let minimum = CGSize(width: min(760, maxSize.width), height: min(minimumHeight, maxSize.height))
        let wantedHeight = max(natural.height, comfortableHeight)
        let content = CGSize(width: max(minimum.width, min(natural.width, maxSize.width)),
                             height: max(minimum.height, min(wantedHeight, maxSize.height)))
        return Sizing(content: content, minimum: minimum, needsFit: natural.width > maxSize.width || natural.height > maxSize.height)
    }

    // MARK: - Position

    /// The window frame of `size` on `area`, fully inside the area's visible part.
    static func frame(size: CGSize, in area: Area, anchor: Anchor?) -> CGRect {
        let visible = area.visible
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height)
        var origin: CGPoint
        switch anchor {
        case nil:
            // A little above the middle, where `NSWindow.center()` puts it.
            origin = CGPoint(x: visible.midX - width / 2, y: visible.midY - height / 2 + (visible.height - height) * 0.1)
        case .topLeft(let corner)?:
            origin = CGPoint(x: corner.x, y: corner.y - height)
        case .cascade(let from)?:
            origin = CGPoint(x: from.minX + cascadeStep, y: from.maxY - cascadeStep - height)
            if origin.x + width > visible.maxX || origin.y < visible.minY {
                origin = CGPoint(x: visible.minX + cascadeStep, y: visible.maxY - cascadeStep - height)
            }
        }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - height)
        return CGRect(origin: origin, size: CGSize(width: width, height: height))
    }

    // MARK: - The last editor's place

    /// Where the last editor was, kept across restarts. Stored relative to its display, so a display that moved in the
    /// arrangement takes the window along, and a display that is gone is noticed.
    struct Remembered: Codable, Equatable {
        var displayID: UInt32
        var screenFrame: CGRect
        /// Top-left corner of the window, in the same coordinates as `screenFrame`.
        var topLeft: CGPoint

        init(windowFrame: CGRect, on area: Area) {
            displayID = area.displayID
            screenFrame = area.frame
            topLeft = CGPoint(x: windowFrame.minX, y: windowFrame.maxY)
        }

        /// The display it was on, if that display is still connected, and the top-left corner on it now.
        func resolve(in areas: [Area]) -> (area: Area, topLeft: CGPoint)? {
            guard let area = areas.first(where: { $0.displayID == displayID }) else { return nil }
            return (area, CGPoint(x: area.frame.minX + (topLeft.x - screenFrame.minX), y: area.frame.minY + (topLeft.y - screenFrame.minY)))
        }
    }

    static func loadRemembered(from defaults: UserDefaults = .standard) -> Remembered? {
        defaults.data(forKey: Preferences.Key.lastEditorLocation).flatMap { try? JSONDecoder().decode(Remembered.self, from: $0) }
    }

    static func saveRemembered(_ remembered: Remembered, to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(remembered) { defaults.set(data, forKey: Preferences.Key.lastEditorLocation) }
    }

    /// Which display and position the next editor takes, in this order: down and to the right of the editor that is in front, the
    /// place the last editor was left at, the display the picture was taken on (centred). `areas` lists the connected displays,
    /// the first one being the one with the menu bar.
    static func target(editorFrame: (frame: CGRect, display: UInt32?)?, remembered: Remembered?, sourceFrame: CGRect?,
                       pointer: CGPoint, areas: [Area]) -> Target? {
        guard let fallback = areas.first else { return nil }
        if let editorFrame {
            let area = areas.first { $0.displayID == editorFrame.display }
                ?? areas.max { overlap($0.frame, editorFrame.frame) < overlap($1.frame, editorFrame.frame) }
            if let area, overlap(area.frame, editorFrame.frame) > 0 { return Target(area: area, anchor: .cascade(from: editorFrame.frame)) }
        }
        if let place = remembered?.resolve(in: areas) { return Target(area: place.area, anchor: .topLeft(place.topLeft)) }
        let centre = sourceFrame.map { CGPoint(x: $0.midX, y: $0.midY) } ?? pointer
        let area = areas.first { $0.frame.contains(centre) } ?? areas.first { $0.frame.contains(pointer) } ?? fallback
        return Target(area: area, anchor: nil)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let r = a.intersection(b)
        return r.isNull ? 0 : r.width * r.height
    }
}

extension EditorPlacement.Area {
    @MainActor
    init(_ screen: NSScreen) {
        self.init(displayID: ScreenGrabber.displayID(of: screen) ?? 0, frame: screen.frame, visible: screen.visibleFrame,
                  backing: screen.backingScaleFactor)
    }

    @MainActor
    static var connected: [EditorPlacement.Area] { NSScreen.screens.map(EditorPlacement.Area.init) }
}
