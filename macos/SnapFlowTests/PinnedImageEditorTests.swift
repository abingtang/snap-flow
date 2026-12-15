import AppKit
import XCTest
@testable import SnapFlow

final class PinnedImageEditorTests: XCTestCase {
    @MainActor
    func testConfiguredShortcutTogglesSecondaryEditor() {
        let suite = "PinnedImageEditorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.setShortcut("space", for: .pinToggleEditor)
        let window = PinnedImageWindow(
            image: NSImage(size: NSSize(width: 120, height: 80)),
            screenRect: nil,
            settings: settings
        )
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        )!

        window.keyDown(with: event)
        XCTAssertTrue(window.isEditingAnnotations)
        window.keyDown(with: event)
        XCTAssertFalse(window.isEditingAnnotations)
        window.close()
    }

    @MainActor
    func testIdleEditorDragMovesPinAndToolbarTogether() {
        let suite = "PinnedImageEditorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = PinnedImageWindow(
            image: NSImage(size: NSSize(width: 120, height: 80)),
            screenRect: NSRect(x: 800, y: 500, width: 120, height: 80),
            settings: SettingsStore(defaults: defaults)
        )
        window.keyDown(with: keyEvent(window: window, characters: " ", keyCode: 49))
        guard let canvas = findCanvas(in: window.contentView),
              let toolbar = window.childWindows?.first
        else {
            return XCTFail("Expected editor canvas and toolbar")
        }
        let pinOrigin = window.frame.origin
        let toolbarOrigin = toolbar.frame.origin

        canvas.mouseDown(with: mouseEvent(.leftMouseDown, window: window, point: NSPoint(x: 20, y: 20)))
        canvas.mouseDragged(with: mouseEvent(.leftMouseDragged, window: window, point: NSPoint(x: 45, y: 35)))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, window: window, point: NSPoint(x: 45, y: 35)))

        XCTAssertEqual(window.frame.origin.x - pinOrigin.x, 25, accuracy: 0.5)
        XCTAssertEqual(window.frame.origin.y - pinOrigin.y, 15, accuracy: 0.5)
        XCTAssertEqual(toolbar.frame.origin.x - toolbarOrigin.x, 25, accuracy: 0.5)
        XCTAssertEqual(toolbar.frame.origin.y - toolbarOrigin.y, 15, accuracy: 0.5)
        window.close()
    }

    func testZoomLimitsPixelAreaAndLongestSide() {
        for aspect: CGFloat in [0.05, 0.75, 1, 2, 30] {
            let width = PinnedImageWindow.maximumDisplayWidth(aspect: aspect, backingScale: 2) * 2
            XCTAssertLessThanOrEqual(width * width / aspect, 4096 * 4096 + 0.01)
            XCTAssertLessThanOrEqual(max(width, width / aspect), 8192.01)
        }
    }

    func testProportionalResizedFramePreservesAspectAndAnchorsAcrossAllEdges() {
        let start = NSRect(x: 200, y: 300, width: 200, height: 100)
        let aspect: CGFloat = 2.0

        let east = PinnedImageWindow.proportionalResizedFrame(
            from: start,
            edge: .e,
            delta: CGPoint(x: 100, y: 0),
            minWidth: 30,
            maxWidth: 1600
        )
        XCTAssertEqual(east.width, 300, accuracy: 0.5)
        XCTAssertEqual(east.height, 150, accuracy: 0.5)
        XCTAssertEqual(east.minX, start.minX, accuracy: 0.5)
        XCTAssertEqual(east.midY, start.midY, accuracy: 0.5)

        let west = PinnedImageWindow.proportionalResizedFrame(
            from: start,
            edge: .w,
            delta: CGPoint(x: -60, y: 0),
            minWidth: 30,
            maxWidth: 1600
        )
        XCTAssertEqual(west.width, 260, accuracy: 0.5)
        XCTAssertEqual(west.height, 130, accuracy: 0.5)
        XCTAssertEqual(west.maxX, start.maxX, accuracy: 0.5)
        XCTAssertEqual(west.midY, start.midY, accuracy: 0.5)

        let north = PinnedImageWindow.proportionalResizedFrame(
            from: start,
            edge: .n,
            delta: CGPoint(x: 0, y: 50),
            minWidth: 30,
            maxWidth: 1600
        )
        XCTAssertEqual(north.width, 300, accuracy: 0.5)
        XCTAssertEqual(north.height, 150, accuracy: 0.5)
        XCTAssertEqual(north.midX, start.midX, accuracy: 0.5)
        XCTAssertEqual(north.minY, start.minY, accuracy: 0.5)

        let south = PinnedImageWindow.proportionalResizedFrame(
            from: start,
            edge: .s,
            delta: CGPoint(x: 0, y: -25),
            minWidth: 30,
            maxWidth: 1600
        )
        XCTAssertEqual(south.width, 250, accuracy: 0.5)
        XCTAssertEqual(south.height, 125, accuracy: 0.5)
        XCTAssertEqual(south.midX, start.midX, accuracy: 0.5)
        XCTAssertEqual(south.maxY, start.maxY, accuracy: 0.5)

        let cornerCases: [(PinnedImageWindow.ResizeEdge, CGPoint, CGPoint, (NSRect) -> CGPoint)] = [
            (.ne, CGPoint(x: 80, y: 20), CGPoint(x: start.minX, y: start.minY), { CGPoint(x: $0.minX, y: $0.minY) }),
            (.nw, CGPoint(x: -80, y: 20), CGPoint(x: start.maxX, y: start.minY), { CGPoint(x: $0.maxX, y: $0.minY) }),
            (.se, CGPoint(x: 80, y: -20), CGPoint(x: start.minX, y: start.maxY), { CGPoint(x: $0.minX, y: $0.maxY) }),
            (.sw, CGPoint(x: -80, y: -20), CGPoint(x: start.maxX, y: start.maxY), { CGPoint(x: $0.maxX, y: $0.maxY) }),
        ]
        for (edge, delta, expectedAnchor, anchorOf) in cornerCases {
            let resized = PinnedImageWindow.proportionalResizedFrame(
                from: start,
                edge: edge,
                delta: delta,
                minWidth: 30,
                maxWidth: 1600
            )
            XCTAssertEqual(resized.width / resized.height, aspect, accuracy: 0.01)
            let actualAnchor = anchorOf(resized)
            XCTAssertEqual(actualAnchor.x, expectedAnchor.x, accuracy: 0.5)
            XCTAssertEqual(actualAnchor.y, expectedAnchor.y, accuracy: 0.5)
        }
    }

    func testProportionalResizedFrameClampsMinAndMaxWidth() {
        let start = NSRect(x: 100, y: 100, width: 200, height: 100)
        let shrunk = PinnedImageWindow.proportionalResizedFrame(
            from: start,
            edge: .se,
            delta: CGPoint(x: -500, y: 500),
            minWidth: 30,
            maxWidth: 1600
        )
        XCTAssertEqual(shrunk.width, 30, accuracy: 0.5)
        XCTAssertEqual(shrunk.height, 15, accuracy: 0.5)

        let grown = PinnedImageWindow.proportionalResizedFrame(
            from: start,
            edge: .ne,
            delta: CGPoint(x: 3000, y: 3000),
            minWidth: 30,
            maxWidth: 1600
        )
        XCTAssertEqual(grown.width, 1600, accuracy: 0.5)
        XCTAssertEqual(grown.height, 800, accuracy: 0.5)
    }

    @MainActor
    func testEdgeDragResizesPinnedWindowProportionallyAndSyncsShadowToggle() {
        let suite = "PinnedImageEditorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = PinnedImageWindow(
            image: NSImage(size: NSSize(width: 200, height: 100)),
            screenRect: NSRect(x: 400, y: 400, width: 200, height: 100),
            settings: SettingsStore(defaults: defaults)
        )
        guard let contentView = window.contentView else {
            return XCTFail("Expected pinned image content view")
        }

        let pad: CGFloat = 22
        let initialImageFrame = window.frame.insetBy(dx: pad, dy: pad)
        let initialTopLeft = NSPoint(x: initialImageFrame.minX, y: initialImageFrame.maxY)

        // 按在图片右下角（局部坐标 = 右缘内侧 2pt、底缘内侧 2pt）并向右拖 100pt
        let cornerLocal = NSPoint(x: pad + initialImageFrame.width - 2, y: pad + 2)
        let dragScreenEnd = NSPoint(
            x: window.frame.origin.x + cornerLocal.x + 100,
            y: window.frame.origin.y + cornerLocal.y - 50
        )
        contentView.mouseDown(with: mouseEvent(.leftMouseDown, window: window, point: cornerLocal))
        contentView.mouseDragged(
            with: mouseEvent(
                .leftMouseDragged,
                window: window,
                point: window.convertPoint(fromScreen: dragScreenEnd)
            )
        )
        contentView.mouseUp(
            with: mouseEvent(
                .leftMouseUp,
                window: window,
                point: window.convertPoint(fromScreen: dragScreenEnd)
            )
        )

        let resizedImageFrame = window.frame.insetBy(dx: pad, dy: pad)
        XCTAssertEqual(resizedImageFrame.width, 300, accuracy: 1.0)
        XCTAssertEqual(resizedImageFrame.height, 150, accuracy: 1.0)
        XCTAssertEqual(resizedImageFrame.minX, initialTopLeft.x, accuracy: 1.0)
        XCTAssertEqual(resizedImageFrame.maxY, initialTopLeft.y, accuracy: 1.0)

        // 关闭阴影后应保持同一图片尺寸（说明 scaleFactor 已同步）
        window.setShadowEnabled(false)
        XCTAssertEqual(window.frame.width, 300, accuracy: 1.0)
        XCTAssertEqual(window.frame.height, 150, accuracy: 1.0)
        window.close()
    }

    @MainActor
    func testInteriorDragMovesPinnedWindowWithoutResizing() {
        let suite = "PinnedImageEditorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = PinnedImageWindow(
            image: NSImage(size: NSSize(width: 200, height: 100)),
            screenRect: NSRect(x: 400, y: 400, width: 200, height: 100),
            settings: SettingsStore(defaults: defaults)
        )
        guard let contentView = window.contentView else {
            return XCTFail("Expected pinned image content view")
        }

        let initialFrame = window.frame
        let centerLocal = NSPoint(x: initialFrame.width / 2, y: initialFrame.height / 2)
        let movedLocal = NSPoint(x: centerLocal.x + 40, y: centerLocal.y - 25)
        contentView.mouseDown(with: mouseEvent(.leftMouseDown, window: window, point: centerLocal))
        contentView.mouseDragged(with: mouseEvent(.leftMouseDragged, window: window, point: movedLocal))
        contentView.mouseUp(with: mouseEvent(.leftMouseUp, window: window, point: movedLocal))

        XCTAssertEqual(window.frame.width, initialFrame.width, accuracy: 0.5)
        XCTAssertEqual(window.frame.height, initialFrame.height, accuracy: 0.5)
        XCTAssertEqual(window.frame.origin.x - initialFrame.origin.x, 40, accuracy: 0.5)
        XCTAssertEqual(window.frame.origin.y - initialFrame.origin.y, -25, accuracy: 0.5)
        window.close()
    }

    @MainActor
    private func findCanvas(in view: NSView?) -> AnnotationCanvasView? {
        guard let view else { return nil }
        if let canvas = view as? AnnotationCanvasView { return canvas }
        return view.subviews.lazy.compactMap(findCanvas(in:)).first
    }

    @MainActor
    private func keyEvent(window: NSWindow, characters: String, keyCode: UInt16) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    @MainActor
    private func mouseEvent(_ type: NSEvent.EventType, window: NSWindow, point: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
    }
}
