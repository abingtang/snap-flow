import XCTest
@testable import SnapFlow

final class CaptureToolbarLayoutTests: XCTestCase {
    @MainActor
    func testToolbarBackgroundIsTranslucentOnlyInsideSelection() {
        XCTAssertEqual(SnipStyle.toolbarBGInside.alphaComponent, 0.5, accuracy: 0.01)
        XCTAssertGreaterThan(SnipStyle.toolbarBG.alphaComponent, SnipStyle.toolbarBGInside.alphaComponent)

        let editor = SnipToolbarView(presentation: .captureEditor, showsRecordingAction: false)
        let actions = SnipToolbarView(presentation: .captureActions, showsRecordingAction: false)
        let options = AnnotateOptionsBar()
        assertToolbarChrome(editor)
        assertToolbarChrome(actions)
        assertToolbarChrome(options)
    }

    @MainActor
    private func assertToolbarChrome(_ view: NSView) {
        SnipStyle.applyToolbarBackground(to: view, overlapsSelection: false)
        XCTAssertEqual(
            view.layer?.backgroundColor?.alpha ?? 0,
            SnipStyle.toolbarBG.cgColor.alpha,
            accuracy: 0.01
        )
        SnipStyle.applyToolbarBackground(to: view, overlapsSelection: true)
        XCTAssertEqual(
            view.layer?.backgroundColor?.alpha ?? 0,
            SnipStyle.toolbarBGInside.cgColor.alpha,
            accuracy: 0.01
        )
    }

    private let bounds = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private let editor = NSSize(width: 360, height: 32)
    private let action = NSSize(width: 32, height: 220)
    private let options = NSSize(width: 180, height: 28)

    func testPrefersBelowAndRightWhenAllSidesHaveRoom() {
        let result = layout(selection: NSRect(x: 400, y: 300, width: 400, height: 240))
        XCTAssertFalse(result.editorInside)
        XCTAssertFalse(result.actionInside)
        XCTAssertEqual(result.editor.minY, 300 - 32 - 6, accuracy: 0.5)
        XCTAssertEqual(result.action.minX, 800 + 6, accuracy: 0.5)
    }

    func testMovesEditorInsideWhenBottomIsBlocked() {
        let result = layout(selection: NSRect(x: 400, y: 4, width: 400, height: 200))
        XCTAssertTrue(result.editorInside)
        XCTAssertFalse(result.actionInside)
        XCTAssertEqual(result.editor.minY, 4 + 6, accuracy: 0.5)
        XCTAssertEqual(result.editor.maxX, 800 - 6, accuracy: 0.5)
        XCTAssertEqual(result.action.minX, 800 + 6, accuracy: 0.5)
        XCTAssertEqual(result.action.minY, 8, accuracy: 0.5)
    }

    func testMovesActionInsideWhenRightIsBlocked() {
        let result = layout(selection: NSRect(x: 1100, y: 300, width: 320, height: 200))
        XCTAssertFalse(result.editorInside)
        XCTAssertTrue(result.actionInside)
        XCTAssertEqual(result.editor.minY, 300 - 32 - 6, accuracy: 0.5)
        XCTAssertEqual(result.editor.maxX, 1420, accuracy: 0.5)
        XCTAssertEqual(result.action.maxX, 1420 - 6, accuracy: 0.5)
        XCTAssertEqual(result.action.minY, 300 + 6, accuracy: 0.5)
    }

    func testMovesBothInsideAndStacksWhenBottomAndRightAreBlocked() {
        let result = layout(selection: NSRect(x: 1100, y: 4, width: 320, height: 200))
        XCTAssertTrue(result.editorInside)
        XCTAssertTrue(result.actionInside)
        XCTAssertEqual(result.editor.minY, 4 + 6, accuracy: 0.5)
        XCTAssertEqual(result.editor.maxX, 1420 - 6, accuracy: 0.5)
        XCTAssertEqual(result.action.minY, result.editor.maxY + 6, accuracy: 0.5)
        XCTAssertEqual(result.action.maxX, 1420 - 6, accuracy: 0.5)
    }

    func testGoesInsideWhenSelectionFillsTheScreen() {
        let result = layout(selection: NSRect(x: 8, y: 8, width: 1424, height: 884))
        XCTAssertTrue(result.editorInside)
        XCTAssertTrue(result.actionInside)
        XCTAssertEqual(result.editor.minY, 8 + 6, accuracy: 0.5)
        XCTAssertGreaterThan(result.action.minY, result.editor.maxY)
        XCTAssertLessThan(result.action.maxX, 8 + 1424)
    }

    func testKeepsEachBarInsideOnlyOnItsBlockedEdge() {
        let bottomAndRight = layout(selection: NSRect(x: 1100, y: 4, width: 320, height: 892))
        XCTAssertTrue(bottomAndRight.editorInside)
        XCTAssertTrue(bottomAndRight.actionInside)
        XCTAssertEqual(bottomAndRight.action.maxX, 1420 - 6, accuracy: 0.5)
        XCTAssertGreaterThan(bottomAndRight.action.minY, bottomAndRight.editor.maxY)

        let bottomOnly = layout(selection: NSRect(x: 400, y: 4, width: 400, height: 892))
        XCTAssertTrue(bottomOnly.editorInside)
        XCTAssertFalse(bottomOnly.actionInside)
        XCTAssertEqual(bottomOnly.action.minX, 800 + 6, accuracy: 0.5)
    }

    func testOptionsHeightMovesEditorInsideInsteadOfAbove() {
        let tightBelow = NSRect(x: 400, y: 50, width: 400, height: 200)
        let withoutOptions = layout(selection: tightBelow, showsOptions: false)
        XCTAssertFalse(withoutOptions.editorInside)
        XCTAssertEqual(withoutOptions.editor.minY, 50 - 32 - 6, accuracy: 0.5)

        let withOptions = layout(selection: tightBelow, showsOptions: true)
        XCTAssertTrue(withOptions.editorInside)
        XCTAssertEqual(withOptions.editor.minY, 50 + 6, accuracy: 0.5)
        XCTAssertEqual(withOptions.options.minY, withOptions.editor.maxY + 6, accuracy: 0.5)
        XCTAssertEqual(withOptions.editor.maxX, 800 - 6, accuracy: 0.5)
    }

    func testBottomBlockedWithWideOptionsDoesNotOverlapOutsideAction() {
        let result = layout(
            selection: NSRect(x: 400, y: 4, width: 220, height: 200),
            showsOptions: true,
            optionsSize: NSSize(width: 360, height: 35)
        )
        XCTAssertTrue(result.editorInside)
        XCTAssertFalse(result.actionInside)
        assertNonOverlapping(result, showsOptions: true)
    }

    func testBottomLeftCornerOneInsideOneOutsideAvoidsOverlap() {
        for showsOptions in [false, true] {
            let result = layout(
                selection: NSRect(x: 10, y: 4, width: 200, height: 200),
                showsOptions: showsOptions,
                optionsSize: NSSize(width: 340, height: 35)
            )
            XCTAssertTrue(result.editorInside)
            XCTAssertFalse(result.actionInside)
            let stackTop = showsOptions ? result.options.maxY : result.editor.maxY
            XCTAssertGreaterThanOrEqual(result.action.minY, stackTop + 6 - 0.5)
            assertNonOverlapping(result, showsOptions: showsOptions)
        }
    }

    func testTopRightCornerOneInsideOneOutsideAvoidsOverlap() {
        for showsOptions in [false, true] {
            let result = layout(
                selection: NSRect(x: 1100, y: 760, width: 340, height: 140),
                showsOptions: showsOptions,
                optionsSize: NSSize(width: 340, height: 35)
            )
            XCTAssertFalse(result.editorInside)
            XCTAssertTrue(result.actionInside)
            XCTAssertLessThanOrEqual(result.editor.maxX, result.action.minX - 6 + 0.5)
            if showsOptions {
                XCTAssertLessThanOrEqual(result.options.maxX, result.action.minX - 6 + 0.5)
            }
            assertNonOverlapping(result, showsOptions: showsOptions)
        }
    }

    func testTopLeftCornerBothOutsideAvoidsOverlap() {
        for showsOptions in [false, true] {
            let result = layout(
                selection: NSRect(x: 10, y: 760, width: 200, height: 140),
                showsOptions: showsOptions,
                optionsSize: NSSize(width: 340, height: 35)
            )
            XCTAssertFalse(result.editorInside)
            XCTAssertFalse(result.actionInside)
            XCTAssertLessThanOrEqual(result.editor.maxY, result.action.minY - 6 + 0.5)
            assertNonOverlapping(result, showsOptions: showsOptions)
        }
    }

    func testIndependentCollapseOnlyAppliesInsideAndStaysInside() {
        let bottomOnly = NSRect(x: 400, y: 50, width: 400, height: 200)
        let collapsedBottom = layout(
            selection: bottomOnly,
            showsOptions: true,
            editorCollapsed: true,
            actionCollapsed: true
        )
        // 按展开含二级菜单高度判定在框内，收起后不会跳出框外；动作栏在框外不受收起标志影响。
        XCTAssertTrue(collapsedBottom.editorInside)
        XCTAssertTrue(collapsedBottom.editorCollapsed)
        XCTAssertFalse(collapsedBottom.actionInside)
        XCTAssertFalse(collapsedBottom.actionCollapsed)
        XCTAssertEqual(collapsedBottom.editor.size, SnipToolbarView.collapsedSize)
        XCTAssertEqual(collapsedBottom.options, .zero)
        assertNonOverlapping(collapsedBottom, showsOptions: true)

        let bothInside = NSRect(x: 1100, y: 4, width: 320, height: 240)
        let actionOnlyCollapsed = layout(
            selection: bothInside,
            showsOptions: true,
            editorCollapsed: false,
            actionCollapsed: true
        )
        XCTAssertFalse(actionOnlyCollapsed.editorCollapsed)
        XCTAssertTrue(actionOnlyCollapsed.actionCollapsed)
        XCTAssertEqual(actionOnlyCollapsed.action.size, SnipToolbarView.collapsedSize)
        XCTAssertFalse(actionOnlyCollapsed.options.isEmpty)
        assertNonOverlapping(actionOnlyCollapsed, showsOptions: true)

        let editorOnlyCollapsed = layout(
            selection: bothInside,
            showsOptions: true,
            editorCollapsed: true,
            actionCollapsed: false
        )
        XCTAssertTrue(editorOnlyCollapsed.editorCollapsed)
        XCTAssertFalse(editorOnlyCollapsed.actionCollapsed)
        XCTAssertEqual(editorOnlyCollapsed.editor.size, SnipToolbarView.collapsedSize)
        XCTAssertEqual(editorOnlyCollapsed.options, .zero)
        XCTAssertEqual(editorOnlyCollapsed.action.minY, editorOnlyCollapsed.editor.maxY + 6, accuracy: 0.5)
        assertNonOverlapping(editorOnlyCollapsed, showsOptions: true)

        let bothCollapsed = layout(
            selection: bothInside,
            showsOptions: true,
            editorCollapsed: true,
            actionCollapsed: true
        )
        XCTAssertTrue(bothCollapsed.editorCollapsed)
        XCTAssertTrue(bothCollapsed.actionCollapsed)
        XCTAssertEqual(bothCollapsed.editor.size, SnipToolbarView.collapsedSize)
        XCTAssertEqual(bothCollapsed.action.size, SnipToolbarView.collapsedSize)
        XCTAssertEqual(bothCollapsed.action.minY, bothCollapsed.editor.maxY + 6, accuracy: 0.5)
        assertNonOverlapping(bothCollapsed, showsOptions: true)
    }

    func testSupportsNonZeroBoundsOriginForPinnedWindow() {
        let secondaryScreen = NSRect(x: -1920, y: 40, width: 1920, height: 1040)
        let topRightSelection = NSRect(x: -360, y: 920, width: 360, height: 160)
        let result = CaptureToolbarLayout.frames(
            for: CaptureToolbarLayout.Request(
                bounds: secondaryScreen,
                selection: topRightSelection,
                editorSize: editor,
                actionSize: action,
                optionsSize: NSSize(width: 340, height: 35),
                showsOptions: true,
                edgeInset: 8,
                gap: 4
            )
        )
        XCTAssertFalse(result.editorInside)
        XCTAssertTrue(result.actionInside)
        assertNonOverlapping(result, showsOptions: true, bounds: secondaryScreen, inset: 8, gap: 4)
    }

    func testExhaustiveEdgeGridNeverOverlaps() {
        let xs: [CGFloat] = [0, 8, 120, 480, 1080, 1360]
        let ys: [CGFloat] = [0, 4, 48, 300, 680, 780, 860]
        let widths: [CGFloat] = [40, 180, 360, 900, 1440]
        let heights: [CGFloat] = [40, 140, 300, 880]
        let optionsSize = NSSize(width: 360, height: 35)

        for x in xs {
            for y in ys {
                for w in widths {
                    for h in heights {
                        let selection = NSRect(
                            x: x,
                            y: y,
                            width: min(w, bounds.width - x),
                            height: min(h, bounds.height - y)
                        )
                        guard selection.width >= 20, selection.height >= 20 else { continue }
                        for showsOptions in [false, true] {
                            for editorCollapsed in [false, true] {
                                for actionCollapsed in [false, true] {
                                    let result = layout(
                                        selection: selection,
                                        showsOptions: showsOptions,
                                        optionsSize: optionsSize,
                                        editorCollapsed: editorCollapsed,
                                        actionCollapsed: actionCollapsed
                                    )
                                    assertNonOverlapping(result, showsOptions: showsOptions)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @MainActor
    func testToolbarViewCollapseStateTogglesSizeAndFiresCallback() {
        let editorBar = SnipToolbarView(presentation: .captureEditor, showsRecordingAction: false)
        let actionBar = SnipToolbarView(presentation: .captureActions, showsRecordingAction: false)

        let editorOutside = editorBar.preferredSize(showsCollapseControl: false, collapsed: false)
        let editorInside = editorBar.preferredSize(showsCollapseControl: true, collapsed: false)
        XCTAssertGreaterThan(editorInside.width, editorOutside.width)
        XCTAssertEqual(editorInside.height, editorOutside.height)

        let actionOutside = actionBar.preferredSize(showsCollapseControl: false, collapsed: false)
        let actionInside = actionBar.preferredSize(showsCollapseControl: true, collapsed: false)
        XCTAssertEqual(actionInside.width, actionOutside.width)
        XCTAssertGreaterThan(actionInside.height, actionOutside.height)

        var toggled = false
        editorBar.onToggleCollapse = { toggled = true }
        editorBar.setCollapseState(showsControl: true, collapsed: true)
        XCTAssertTrue(editorBar.isCollapsed)
        XCTAssertEqual(editorBar.computePreferredSize(), SnipToolbarView.collapsedSize)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        editorBar.frame = NSRect(origin: NSPoint(x: 20, y: 20), size: SnipToolbarView.collapsedSize)
        window.contentView?.addSubview(editorBar)
        editorBar.layoutSubtreeIfNeeded()

        let click = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 20 + SnipToolbarView.collapsedSize.width / 2, y: 20 + SnipToolbarView.collapsedSize.height / 2),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        editorBar.mouseDown(with: click)
        XCTAssertTrue(toggled)
    }

    @MainActor
    func testCanvasInteractionActiveTracksDrawingDrag() {
        let canvas = AnnotationCanvasView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        canvas.tool = .shape
        var states: [Bool] = []
        canvas.onInteractionActiveChanged = { states.append($0) }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas

        func mouse(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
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

        canvas.mouseDown(with: mouse(.leftMouseDown, at: NSPoint(x: 20, y: 20)))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: 120, y: 90)))
        canvas.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: 120, y: 90)))

        XCTAssertEqual(states, [true, false])
    }

    private func assertNonOverlapping(
        _ result: CaptureToolbarLayout.Result,
        showsOptions: Bool,
        bounds: NSRect? = nil,
        inset: CGFloat = 8,
        gap: CGFloat = 6,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let container = (bounds ?? self.bounds).insetBy(dx: inset, dy: inset)
        let tolerance: CGFloat = 0.5
        XCTAssertGreaterThanOrEqual(result.editor.minX, container.minX - tolerance, file: file, line: line)
        XCTAssertLessThanOrEqual(result.editor.maxX, container.maxX + tolerance, file: file, line: line)
        XCTAssertGreaterThanOrEqual(result.editor.minY, container.minY - tolerance, file: file, line: line)
        XCTAssertLessThanOrEqual(result.editor.maxY, container.maxY + tolerance, file: file, line: line)

        XCTAssertGreaterThanOrEqual(result.action.minX, container.minX - tolerance, file: file, line: line)
        XCTAssertLessThanOrEqual(result.action.maxX, container.maxX + tolerance, file: file, line: line)
        XCTAssertGreaterThanOrEqual(result.action.minY, container.minY - tolerance, file: file, line: line)
        XCTAssertLessThanOrEqual(result.action.maxY, container.maxY + tolerance, file: file, line: line)

        XCTAssertFalse(
            overlaps(result.editor, result.action, gap: gap),
            "editor \(result.editor) overlaps action \(result.action)",
            file: file,
            line: line
        )

        if showsOptions && !result.editorCollapsed {
            XCTAssertGreaterThanOrEqual(result.options.minX, container.minX - tolerance, file: file, line: line)
            XCTAssertLessThanOrEqual(result.options.maxX, container.maxX + tolerance, file: file, line: line)
            XCTAssertGreaterThanOrEqual(result.options.minY, container.minY - tolerance, file: file, line: line)
            XCTAssertLessThanOrEqual(result.options.maxY, container.maxY + tolerance, file: file, line: line)
            XCTAssertFalse(
                overlaps(result.editor, result.options, gap: gap),
                "editor \(result.editor) overlaps options \(result.options)",
                file: file,
                line: line
            )
            XCTAssertFalse(
                overlaps(result.options, result.action, gap: gap),
                "options \(result.options) overlaps action \(result.action)",
                file: file,
                line: line
            )
        }
    }

    private func overlaps(_ a: NSRect, _ b: NSRect, gap: CGFloat) -> Bool {
        let eps: CGFloat = 0.05
        let horizontal = a.minX < b.maxX + gap - eps && a.maxX + gap - eps > b.minX
        let vertical = a.minY < b.maxY + gap - eps && a.maxY + gap - eps > b.minY
        return horizontal && vertical
    }

    private func layout(
        selection: NSRect,
        showsOptions: Bool = false,
        optionsSize: NSSize? = nil,
        editorCollapsed: Bool = false,
        actionCollapsed: Bool = false
    ) -> CaptureToolbarLayout.Result {
        CaptureToolbarLayout.frames(
            for: CaptureToolbarLayout.Request(
                bounds: bounds,
                selection: selection,
                editorSize: editor,
                actionSize: action,
                optionsSize: optionsSize ?? options,
                showsOptions: showsOptions,
                editorCollapsed: editorCollapsed,
                actionCollapsed: actionCollapsed
            )
        )
    }
}
