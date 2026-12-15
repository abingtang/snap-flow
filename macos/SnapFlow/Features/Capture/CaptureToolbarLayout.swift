import Foundation

/// 截图与贴图工具栏定位：编辑栏贴在选区下方并右对齐，动作栏贴在选区右侧并底对齐，二级选项条与编辑栏右对齐。
/// 对应外侧贴到屏幕边缘时，改放到选区框内右下角；任意内外组合与收起态均保证三者互不重叠。
enum CaptureToolbarLayout {
    struct Request {
        var bounds: NSRect
        var selection: NSRect
        var editorSize: NSSize
        var actionSize: NSSize
        var optionsSize: NSSize
        var showsOptions: Bool
        var editorInsideSize: NSSize? = nil
        var actionInsideSize: NSSize? = nil
        var editorCollapsed: Bool = false
        var actionCollapsed: Bool = false
        var collapsedSize: NSSize = NSSize(width: 38, height: 32)
        var edgeInset: CGFloat = 8
        var gap: CGFloat = 6
    }

    struct Result: Equatable {
        var editor: NSRect
        var action: NSRect
        var options: NSRect
        var editorInside: Bool
        var actionInside: Bool
        var editorCollapsed: Bool = false
        var actionCollapsed: Bool = false
    }

    static func frames(for request: Request) -> Result {
        let inset = request.edgeInset
        let gap = request.gap
        let bounds = request.bounds
        let rect = request.selection
        let minX = bounds.minX + inset
        let maxX = bounds.maxX - inset
        let minY = bounds.minY + inset
        let maxY = bounds.maxY - inset

        // 始终按展开尺寸判定内外侧，避免框内工具栏收起后跳到框外。
        let expandedOptionsHeight = request.showsOptions ? gap + request.optionsSize.height : 0
        let expandedEditorClusterHeight = request.editorSize.height + expandedOptionsHeight

        let editorInside = rect.minY - gap - expandedEditorClusterHeight < minY
        let actionInside = rect.maxX + gap + request.actionSize.width > maxX

        let editorCollapsed = editorInside && request.editorCollapsed
        let actionCollapsed = actionInside && request.actionCollapsed
        let showsOptions = request.showsOptions && !editorCollapsed

        let editorSize = editorCollapsed
            ? request.collapsedSize
            : (editorInside ? (request.editorInsideSize ?? request.editorSize) : request.editorSize)
        let actionSize = actionCollapsed
            ? request.collapsedSize
            : (actionInside ? (request.actionInsideSize ?? request.actionSize) : request.actionSize)
        let optionsSize = showsOptions ? request.optionsSize : .zero

        let editorX = clampedRightX(
            width: editorSize.width,
            right: editorInside ? rect.maxX - gap : rect.maxX,
            minX: minX,
            maxX: maxX
        )
        var editorFrame = NSRect(
            x: editorX,
            y: editorInside ? rect.minY + gap : rect.minY - editorSize.height - gap,
            width: editorSize.width,
            height: editorSize.height
        )
        clampY(&editorFrame, minY: minY, maxY: maxY)

        var optionsFrame = NSRect.zero
        if showsOptions {
            let optionsX = clampedRightX(
                width: optionsSize.width,
                right: editorFrame.maxX,
                minX: minX,
                maxX: maxX
            )
            optionsFrame = NSRect(
                x: optionsX,
                y: editorInside
                    ? editorFrame.maxY + gap
                    : editorFrame.minY - gap - optionsSize.height,
                width: optionsSize.width,
                height: optionsSize.height
            )
            clampY(&optionsFrame, minY: minY, maxY: maxY)
        }

        let actionX = actionInside
            ? clampedRightX(
                width: actionSize.width,
                right: rect.maxX - gap,
                minX: minX,
                maxX: maxX
            )
            : clampedLeftX(
                width: actionSize.width,
                left: rect.maxX + gap,
                minX: minX,
                maxX: maxX
            )

        var actionFrame = NSRect(
            x: actionX,
            y: actionInside ? rect.minY + gap : rect.minY,
            width: actionSize.width,
            height: actionSize.height
        )
        clampY(&actionFrame, minY: minY, maxY: maxY)

        if editorInside && actionInside {
            let stackTop = showsOptions ? optionsFrame.maxY : editorFrame.maxY
            actionFrame.origin.y = stackTop + gap
            clampY(&actionFrame, minY: minY, maxY: maxY)
            if conflictsWithEditorCluster(
                actionFrame,
                editor: editorFrame,
                options: optionsFrame,
                showsOptions: showsOptions,
                gap: gap
            ) {
                shiftEditorClusterLeft(
                    editor: &editorFrame,
                    options: &optionsFrame,
                    showsOptions: showsOptions,
                    right: actionFrame.minX - gap,
                    minX: minX
                )
            }
        } else if editorInside && !actionInside {
            if conflictsWithEditorCluster(
                actionFrame,
                editor: editorFrame,
                options: optionsFrame,
                showsOptions: showsOptions,
                gap: gap
            ) {
                let stackTop = showsOptions ? optionsFrame.maxY : editorFrame.maxY
                actionFrame.origin.y = stackTop + gap
                clampY(&actionFrame, minY: minY, maxY: maxY)

                if conflictsWithEditorCluster(
                    actionFrame,
                    editor: editorFrame,
                    options: optionsFrame,
                    showsOptions: showsOptions,
                    gap: gap
                ) {
                    let clusterMaxX = showsOptions
                        ? max(editorFrame.maxX, optionsFrame.maxX)
                        : editorFrame.maxX
                    actionFrame.origin.x = clampedLeftX(
                        width: actionFrame.width,
                        left: clusterMaxX + gap,
                        minX: minX,
                        maxX: maxX
                    )
                }
            }
        } else if conflictsWithEditorCluster(
            actionFrame,
            editor: editorFrame,
            options: optionsFrame,
            showsOptions: showsOptions,
            gap: gap
        ) {
            // 动作栏被屏幕顶边压低后与框外编辑栏/二级菜单冲突：优先左移避让，左侧不够则下移至动作栏下方。
            let clusterWidth = max(editorFrame.width, showsOptions ? optionsFrame.width : 0)
            let clusterHeight = editorFrame.height + (showsOptions ? gap + optionsFrame.height : 0)
            if actionFrame.minX - gap - clusterWidth >= minX {
                shiftEditorClusterLeft(
                    editor: &editorFrame,
                    options: &optionsFrame,
                    showsOptions: showsOptions,
                    right: actionFrame.minX - gap,
                    minX: minX
                )
            } else if actionFrame.minY - gap - clusterHeight >= minY {
                editorFrame.origin.y = actionFrame.minY - gap - editorFrame.height
                if showsOptions {
                    optionsFrame.origin.y = editorFrame.minY - gap - optionsFrame.height
                }
            } else if actionFrame.maxX + gap + clusterWidth <= maxX {
                editorFrame.origin.x = actionFrame.maxX + gap
                if showsOptions {
                    optionsFrame.origin.x = actionFrame.maxX + gap
                }
            }
        }

        return Result(
            editor: editorFrame,
            action: actionFrame,
            options: optionsFrame,
            editorInside: editorInside,
            actionInside: actionInside,
            editorCollapsed: editorCollapsed,
            actionCollapsed: actionCollapsed
        )
    }

    private static func conflicts(_ a: NSRect, _ b: NSRect, gap: CGFloat) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let eps: CGFloat = 0.01
        let horizontalOverlap = a.minX < b.maxX + gap - eps && a.maxX + gap - eps > b.minX
        let verticalOverlap = a.minY < b.maxY + gap - eps && a.maxY + gap - eps > b.minY
        return horizontalOverlap && verticalOverlap
    }

    private static func conflictsWithEditorCluster(
        _ action: NSRect,
        editor: NSRect,
        options: NSRect,
        showsOptions: Bool,
        gap: CGFloat
    ) -> Bool {
        if conflicts(action, editor, gap: gap) { return true }
        if showsOptions, conflicts(action, options, gap: gap) { return true }
        return false
    }

    private static func shiftEditorClusterLeft(
        editor: inout NSRect,
        options: inout NSRect,
        showsOptions: Bool,
        right: CGFloat,
        minX: CGFloat
    ) {
        let clusterWidth = max(editor.width, showsOptions ? options.width : 0)
        guard right - clusterWidth >= minX else { return }
        editor.origin.x = right - editor.width
        if showsOptions {
            options.origin.x = right - options.width
        }
    }

    private static func clampedRightX(
        width: CGFloat,
        right: CGFloat,
        minX: CGFloat,
        maxX: CGFloat
    ) -> CGFloat {
        min(max(minX, right - width), max(minX, maxX - width))
    }

    private static func clampedLeftX(
        width: CGFloat,
        left: CGFloat,
        minX: CGFloat,
        maxX: CGFloat
    ) -> CGFloat {
        min(max(minX, left), max(minX, maxX - width))
    }

    private static func clampY(_ frame: inout NSRect, minY: CGFloat, maxY: CGFloat) {
        let upper = max(minY, maxY - frame.height)
        frame.origin.y = min(max(frame.origin.y, minY), upper)
    }
}
