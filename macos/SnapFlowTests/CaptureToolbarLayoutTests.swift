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

    private func layout(
        selection: NSRect,
        showsOptions: Bool = false
    ) -> CaptureToolbarLayout.Result {
        CaptureToolbarLayout.frames(
            for: CaptureToolbarLayout.Request(
                bounds: bounds,
                selection: selection,
                editorSize: editor,
                actionSize: action,
                optionsSize: options,
                showsOptions: showsOptions
            )
        )
    }
}
