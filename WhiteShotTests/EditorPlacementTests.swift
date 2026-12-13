import XCTest
@testable import WhiteShot

/// Where a new editor opens and how big it is, and the notification for one that opens behind a full-screen app.
final class EditorPlacementTests: XCTestCase {
    // The setup of the Mac this was written for: a 5K main display (2560 x 1440 points at 2x) and a 1080p display at 1x to its left.
    private let main = EditorPlacement.Area(displayID: 2, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
                                            visible: CGRect(x: 0, y: 77, width: 2560, height: 1333), backing: 2)
    private let side = EditorPlacement.Area(displayID: 3, frame: CGRect(x: -1920, y: 185, width: 1920, height: 1080),
                                            visible: CGRect(x: -1920, y: 185, width: 1920, height: 1050), backing: 1)
    private let chrome = CGSize(width: 98, height: 100)
    /// Title bar and toolbar the window adds above its content.
    private let titleBar: CGFloat = 52

    private func sizing(_ pixels: CGSize, on area: EditorPlacement.Area) -> EditorPlacement.Sizing {
        EditorPlacement.sizing(imageSize: pixels, area: area, chrome: chrome, minimumHeight: 430, comfortableHeight: 520)
    }

    private func windowSize(_ sizing: EditorPlacement.Sizing) -> CGSize {
        CGSize(width: sizing.content.width, height: sizing.content.height + titleBar)
    }

    // MARK: Size

    func testAPictureFromTheSharpDisplayStaysInsideTheSmallerOne() {
        // A full 5K screenshot, opened on the 1080p display.
        let fit = sizing(CGSize(width: 5120, height: 2880), on: side)
        XCTAssertTrue(fit.needsFit, "too big for that display at 100%, so it starts zoomed out")
        XCTAssertLessThanOrEqual(fit.content.width, side.visible.width * 0.9)
        XCTAssertLessThanOrEqual(fit.content.height, side.visible.height * 0.88)
        let frame = EditorPlacement.frame(size: windowSize(fit), in: side, anchor: nil)
        XCTAssertTrue(side.visible.contains(frame), "\(frame) is not inside \(side.visible)")
    }

    func testTheSamePictureTakesAsManyPointsAsItsPixelsNeedOnTheDisplay() {
        // 2000 x 1200 pixels: 2000 points on a plain display, 1000 on a Retina one.
        let plain = sizing(CGSize(width: 2000, height: 1200), on: side)
        let retina = sizing(CGSize(width: 2000, height: 1200), on: main)
        XCTAssertTrue(plain.needsFit, "2098 points do not fit into 90% of 1920")
        XCTAssertEqual(plain.content.width, side.visible.width * 0.9, accuracy: 0.5)
        XCTAssertFalse(retina.needsFit)
        XCTAssertEqual(retina.content.width, 1000 + chrome.width)
    }

    func testASmallPictureGetsTheMinimumAndNeedsNoFit() {
        let small = sizing(CGSize(width: 640, height: 400), on: main)
        XCTAssertFalse(small.needsFit)
        XCTAssertEqual(small.content.width, 760)
        XCTAssertEqual(small.content.height, 520, "at least as tall as the whole palette needs")
    }

    func testADisplayNarrowerThanTheUsualMinimumStillGetsAWindowThatFits() {
        let narrow = EditorPlacement.Area(displayID: 9, frame: CGRect(x: 0, y: 0, width: 700, height: 800),
                                          visible: CGRect(x: 0, y: 0, width: 700, height: 780), backing: 1)
        let fit = sizing(CGSize(width: 3000, height: 2000), on: narrow)
        XCTAssertLessThanOrEqual(fit.content.width, narrow.visible.width * 0.9)
        XCTAssertLessThanOrEqual(fit.minimum.width, narrow.visible.width * 0.9)
    }

    // MARK: Position

    func testWithoutAnAnchorTheWindowIsCentredOnTheDisplay() {
        let frame = EditorPlacement.frame(size: CGSize(width: 900, height: 620), in: side, anchor: nil)
        XCTAssertEqual(frame.midX, side.visible.midX, accuracy: 0.5)
        XCTAssertTrue(side.visible.contains(frame))
        XCTAssertLessThan(frame.minX, 0, "the 1080p display lies left of the main one")
    }

    func testTheLastEditorsTopLeftCornerIsKept() {
        let frame = EditorPlacement.frame(size: CGSize(width: 900, height: 620), in: main, anchor: .topLeft(CGPoint(x: 300, y: 1200)))
        XCTAssertEqual(frame.minX, 300)
        XCTAssertEqual(frame.maxY, 1200)
    }

    func testAPositionThatWouldStickOutIsPulledBackIntoTheDisplay() {
        let frame = EditorPlacement.frame(size: CGSize(width: 900, height: 620), in: side, anchor: .topLeft(CGPoint(x: -300, y: 400)))
        XCTAssertTrue(side.visible.contains(frame), "\(frame)")
        XCTAssertEqual(frame.maxX, side.visible.maxX, "pushed back left until it fits")
    }

    func testEachNewEditorCascadesDownAndRightFromTheOneInFront() {
        let first = EditorPlacement.frame(size: CGSize(width: 900, height: 620), in: main, anchor: nil)
        let second = EditorPlacement.frame(size: CGSize(width: 900, height: 620), in: main, anchor: .cascade(from: first))
        XCTAssertEqual(second.minX, first.minX + EditorPlacement.cascadeStep)
        XCTAssertEqual(second.maxY, first.maxY - EditorPlacement.cascadeStep)
        XCTAssertEqual(second.size, first.size)
    }

    func testTheCascadeStartsOverInTheCornerWhenItWouldRunOutOfRoom() {
        let corner = CGRect(x: side.visible.maxX - 920, y: side.visible.minY + 5, width: 900, height: 620)
        let next = EditorPlacement.frame(size: CGSize(width: 900, height: 620), in: side, anchor: .cascade(from: corner))
        XCTAssertEqual(next.minX, side.visible.minX + EditorPlacement.cascadeStep)
        XCTAssertEqual(next.maxY, side.visible.maxY - EditorPlacement.cascadeStep)
        XCTAssertTrue(side.visible.contains(next))
    }

    func testAWindowBiggerThanTheDisplayIsCutDownToIt() {
        let frame = EditorPlacement.frame(size: CGSize(width: 5000, height: 4000), in: side, anchor: .topLeft(CGPoint(x: 0, y: 0)))
        XCTAssertEqual(frame, side.visible)
    }

    // MARK: Which display

    private func target(editor: CGRect? = nil, editorDisplay: UInt32? = nil, remembered: EditorPlacement.Remembered? = nil,
                        source: CGRect? = nil, pointer: CGPoint = .zero) -> EditorPlacement.Target? {
        EditorPlacement.target(editorFrame: editor.map { ($0, editorDisplay) }, remembered: remembered, sourceFrame: source,
                               pointer: pointer, areas: [main, side])
    }

    func testAnOpenEditorWinsOverEverythingElse() throws {
        let editor = CGRect(x: -1500, y: 300, width: 900, height: 620)
        let remembered = EditorPlacement.Remembered(windowFrame: CGRect(x: 100, y: 100, width: 900, height: 620), on: main)
        // The picture was taken on the main display, but the editor is on the 1080p one: the new one goes next to it.
        let placed = try XCTUnwrap(target(editor: editor, editorDisplay: 3, remembered: remembered, source: CGRect(x: 1000, y: 700, width: 400, height: 300)))
        XCTAssertEqual(placed.area.displayID, 3)
        XCTAssertEqual(placed.anchor, .cascade(from: editor))
    }

    func testWithNoEditorOpenTheLastOnesPlaceIsUsed() throws {
        let remembered = EditorPlacement.Remembered(windowFrame: CGRect(x: -1700, y: 400, width: 900, height: 620), on: side)
        let placed = try XCTUnwrap(target(remembered: remembered, source: CGRect(x: 1000, y: 700, width: 400, height: 300)))
        XCTAssertEqual(placed.area.displayID, 3, "the picture came from the other display, the editor stays where it was")
        XCTAssertEqual(placed.anchor, .topLeft(CGPoint(x: -1700, y: 1020)))
    }

    func testRememberedPlaceFollowsItsDisplayWhenTheArrangementChanges() throws {
        let remembered = EditorPlacement.Remembered(windowFrame: CGRect(x: -1700, y: 400, width: 900, height: 620), on: side)
        // The 1080p display is now to the right of the main one and a little lower.
        let moved = EditorPlacement.Area(displayID: 3, frame: CGRect(x: 2560, y: 100, width: 1920, height: 1080),
                                         visible: CGRect(x: 2560, y: 100, width: 1920, height: 1050), backing: 1)
        let place = try XCTUnwrap(remembered.resolve(in: [main, moved]))
        XCTAssertEqual(place.topLeft, CGPoint(x: 2560 + 220, y: 100 + (1020 - 185)))
    }

    func testADisplayThatIsGoneFallsBackToTheOneTheScreenshotCameFrom() throws {
        let remembered = EditorPlacement.Remembered(windowFrame: CGRect(x: -1700, y: 400, width: 900, height: 620), on: side)
        XCTAssertNil(remembered.resolve(in: [main]))
        let placed = try XCTUnwrap(EditorPlacement.target(editorFrame: nil, remembered: remembered, sourceFrame: CGRect(x: 1000, y: 700, width: 400, height: 300),
                                                          pointer: .zero, areas: [main]))
        XCTAssertEqual(placed.area.displayID, 2)
        XCTAssertNil(placed.anchor)
    }

    func testWithNothingElseTheDisplayOfTheScreenshotIsUsed() throws {
        let fromSide = try XCTUnwrap(target(source: CGRect(x: -1000, y: 500, width: 400, height: 300)))
        XCTAssertEqual(fromSide.area.displayID, 3)
        // No picture position (a file or the clipboard): the display under the pointer.
        let pointed = try XCTUnwrap(target(pointer: CGPoint(x: -100, y: 500)))
        XCTAssertEqual(pointed.area.displayID, 3)
        // Nowhere in particular: the main display.
        let none = try XCTUnwrap(target(pointer: CGPoint(x: 9000, y: 9000)))
        XCTAssertEqual(none.area.displayID, 2)
    }

    func testTheLastPlaceSurvivesARestart() throws {
        let suite = "WhiteShotTests.editorPlacement"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(EditorPlacement.loadRemembered(from: defaults))
        let remembered = EditorPlacement.Remembered(windowFrame: CGRect(x: -1700, y: 400, width: 900, height: 620), on: side)
        EditorPlacement.saveRemembered(remembered, to: defaults)
        XCTAssertEqual(EditorPlacement.loadRemembered(from: defaults), remembered)
        // "Reset All Settings" forgets it too.
        Preferences.resetToDefaults(in: defaults)
        XCTAssertNil(EditorPlacement.loadRemembered(from: defaults))
    }

    // MARK: Full-screen Spaces

    private let sideInWindowList = CGRect(x: -1920, y: 175, width: 1920, height: 1080)

    private func window(pid: pid_t = 500, layer: Int = 0, frame: CGRect, alpha: Double = 1) -> FullScreenSpaces.Window {
        FullScreenSpaces.Window(pid: pid, layer: layer, frame: frame, alpha: alpha)
    }

    func testAWindowCoveringTheWholeDisplayIsAFullScreenSpace() {
        XCTAssertTrue(FullScreenSpaces.isShowing(windows: [window(frame: sideInWindowList)], on: sideInWindowList, ownPID: 1))
    }

    func testAnOrdinaryOrMaximisedWindowIsNot() {
        // Maximised under the menu bar: 30 points shorter than the display.
        let maximised = CGRect(x: -1920, y: 205, width: 1920, height: 1050)
        XCTAssertFalse(FullScreenSpaces.isShowing(windows: [window(frame: maximised)], on: sideInWindowList, ownPID: 1))
        XCTAssertFalse(FullScreenSpaces.isShowing(windows: [window(frame: CGRect(x: -1646, y: 348, width: 1470, height: 846))], on: sideInWindowList, ownPID: 1))
    }

    func testWhiteShotsOwnWindowsAndOverlaysDoNotCount() {
        XCTAssertFalse(FullScreenSpaces.isShowing(windows: [window(pid: 1, frame: sideInWindowList)], on: sideInWindowList, ownPID: 1),
                       "the capture overlay covers the display too")
        XCTAssertFalse(FullScreenSpaces.isShowing(windows: [window(layer: 20, frame: sideInWindowList), window(layer: -2147483623, frame: sideInWindowList)],
                                                  on: sideInWindowList, ownPID: 1), "only ordinary windows (layer 0)")
        XCTAssertFalse(FullScreenSpaces.isShowing(windows: [window(frame: sideInWindowList, alpha: 0)], on: sideInWindowList, ownPID: 1), "invisible")
    }

    func testAFullScreenAppOnTheOtherDisplayDoesNotCount() {
        let main = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        XCTAssertFalse(FullScreenSpaces.isShowing(windows: [window(frame: main)], on: sideInWindowList, ownPID: 1))
        XCTAssertTrue(FullScreenSpaces.isShowing(windows: [window(frame: main)], on: main, ownPID: 1))
    }

    func testDisplayFramesAreConvertedToWindowListCoordinates() {
        // The window list counts from the top-left of the main display, Cocoa from the bottom-left.
        XCTAssertEqual(FullScreenSpaces.displayFrame(of: side, primaryHeight: 1440), sideInWindowList)
        XCTAssertEqual(FullScreenSpaces.displayFrame(of: main, primaryHeight: 1440), CGRect(x: 0, y: 0, width: 2560, height: 1440))
    }

    // MARK: Notification

    func testOneNotificationIsReplacedByTheNextOne() throws {
        let first = try XCTUnwrap(EditorNotice.content(mode: .single, waiting: 1))
        let third = try XCTUnwrap(EditorNotice.content(mode: .single, waiting: 3))
        XCTAssertEqual(first.identifier, third.identifier, "the same identifier makes the system replace the notification instead of stacking")
        XCTAssertNotEqual(first.title, third.title)
        XCTAssertTrue(third.title.contains("3"), third.title)
    }

    func testEachScreenshotCanGetItsOwnNotification() throws {
        var next = 0
        let ids = try (0..<3).map { _ in try XCTUnwrap(EditorNotice.content(mode: .each, waiting: 3, uniqueID: { next += 1; return "id\(next)" })).identifier }
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertNotEqual(ids.first, EditorNotice.singleIdentifier)
    }

    func testTheNotificationCanBeTurnedOff() {
        XCTAssertNil(EditorNotice.content(mode: .off, waiting: 1))
    }

    func testTheDefaultIsOneNotification() {
        XCTAssertEqual(Preferences.registeredDefaults[Preferences.Key.editorNotice] as? String, EditorNoticeMode.single.rawValue)
        XCTAssertEqual(EditorNoticeMode.allCases.map(\.rawValue).sorted(), ["each", "off", "single"])
    }

    // MARK: A real window

    @MainActor
    func testTheEditorOpensInsideTheDisplayItIsPlacedOn() throws {
        // 5K screenshot on the 1080p display, 2x picture on a 1x display: the window must not be bigger than that display.
        let model = EditorModel(image: TestImage.solid(5120, 2880), scale: 2)
        let controller = EditorWindowController(model: model, target: .init(area: side, anchor: nil))
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        XCTAssertTrue(side.visible.contains(window.frame), "\(window.frame) is not inside \(side.visible)")
        XCTAssertLessThanOrEqual(window.frame.width, side.visible.width * 0.9 + 0.5)
        XCTAssertLessThan(model.zoom, 1, "a picture that does not fit starts zoomed out")
    }

    @MainActor
    private func densityChange(from old: CGFloat, controller: EditorWindowController, window: NSWindow) -> Notification {
        Notification(name: NSWindow.didChangeBackingPropertiesNotification, object: window,
                     userInfo: ["NSBackingPropertyOldScaleFactorKey": old])
    }

    @MainActor
    func testTheZoomFollowsThePixelDensityWhenTheWindowChangesDisplays() throws {
        // A picture that fits at 100% on a Retina display would be twice as big in points on a plain one, with scroll bars.
        let model = EditorModel(image: TestImage.solid(1600, 1000), scale: 2)
        let controller = EditorWindowController(model: model, target: .init(area: main, anchor: nil))
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let current = window.backingScaleFactor
        controller.setZoom(1)
        // The window comes from a display with twice the density of the one it is on now: the picture shrinks to half the zoom...
        controller.windowDidChangeBackingProperties(densityChange(from: current * 2, controller: controller, window: window))
        XCTAssertEqual(model.zoom, 0.5, accuracy: 0.0001)
        // ... and from one with half the density: it grows again.
        controller.windowDidChangeBackingProperties(densityChange(from: current / 2, controller: controller, window: window))
        XCTAssertEqual(model.zoom, 1, accuracy: 0.0001)
    }

    @MainActor
    func testNothingChangesWhenTheDensityStaysTheSame() throws {
        let model = EditorModel(image: TestImage.solid(1600, 1000), scale: 2)
        let controller = EditorWindowController(model: model, target: .init(area: main, anchor: nil))
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        controller.setZoom(1.5)
        let size = controller.canvasPointSize
        controller.windowDidChangeBackingProperties(densityChange(from: window.backingScaleFactor, controller: controller, window: window))
        XCTAssertEqual(model.zoom, 1.5, accuracy: 0.0001)
        XCTAssertEqual(controller.canvasPointSize, size)
    }
}
