import Foundation

/// 截图工具栏定位：编辑栏贴在选区下方并右对齐，动作栏贴在选区右侧并底对齐。
/// 对应外侧贴到屏幕边缘时，改放到选区框内右下角；两边都在框内时互相错开。
enum CaptureToolbarLayout {
    struct Request {
        var bounds: NSRect
        var selection: NSRect
        var editorSize: NSSize
        var actionSize: NSSize
        var optionsSize: NSSize
        var showsOptions: Bool
        var edgeInset: CGFloat = 8
        var gap: CGFloat = 6
    }

    struct Result: Equatable {
        var editor: NSRect
        var action: NSRect
        var options: NSRect
        var editorInside: Bool
        var actionInside: Bool
    }

    static func frames(for request: Request) -> Result {
        let inset = request.edgeInset
        let gap = request.gap
        let bounds = request.bounds
        let rect = request.selection
        let editorSize = request.editorSize
        let actionSize = request.actionSize
        let optionsSize = request.showsOptions ? request.optionsSize : .zero
        let extraOptions = request.showsOptions ? gap + optionsSize.height : 0
        let editorClusterHeight = editorSize.height + extraOptions

        let editorInside = rect.minY - gap - editorClusterHeight < inset
        let actionInside = rect.maxX + gap + actionSize.width > bounds.width - inset

        let editorX = clampedX(
            width: editorSize.width,
            right: editorInside ? rect.maxX - gap : rect.maxX,
            boundsWidth: bounds.width,
            inset: inset
        )
        let optionsX = clampedX(
            width: optionsSize.width,
            right: rect.midX + optionsSize.width / 2,
            boundsWidth: bounds.width,
            inset: inset
        )
        let actionX = actionInside
            ? clampedX(
                width: actionSize.width,
                right: rect.maxX - gap,
                boundsWidth: bounds.width,
                inset: inset
            )
            : min(
                max(rect.maxX + gap, inset),
                max(inset, bounds.width - actionSize.width - inset)
            )

        var editorFrame = NSRect(
            x: editorX,
            y: editorInside ? rect.minY + gap : rect.minY - editorSize.height - gap,
            width: editorSize.width,
            height: editorSize.height
        )
        clampY(&editorFrame, boundsHeight: bounds.height, inset: inset)

        var optionsFrame = NSRect.zero
        if request.showsOptions {
            optionsFrame = NSRect(
                x: optionsX,
                y: editorInside
                    ? editorFrame.maxY + gap
                    : editorFrame.minY - gap - optionsSize.height,
                width: optionsSize.width,
                height: optionsSize.height
            )
            clampY(&optionsFrame, boundsHeight: bounds.height, inset: inset)
        }

        var actionFrame = NSRect(
            x: actionX,
            y: actionInside ? rect.minY + gap : rect.minY,
            width: actionSize.width,
            height: actionSize.height
        )
        if editorInside && actionInside {
            let stackTop = request.showsOptions ? optionsFrame.maxY : editorFrame.maxY
            actionFrame.origin.y = stackTop + gap
        }
        clampY(&actionFrame, boundsHeight: bounds.height, inset: inset)

        return Result(
            editor: editorFrame,
            action: actionFrame,
            options: optionsFrame,
            editorInside: editorInside,
            actionInside: actionInside
        )
    }

    private static func clampedX(
        width: CGFloat,
        right: CGFloat,
        boundsWidth: CGFloat,
        inset: CGFloat
    ) -> CGFloat {
        min(max(inset, right - width), max(inset, boundsWidth - width - inset))
    }

    private static func clampY(_ frame: inout NSRect, boundsHeight: CGFloat, inset: CGFloat) {
        let minY = inset
        let maxY = max(minY, boundsHeight - frame.height - inset)
        frame.origin.y = min(max(frame.origin.y, minY), maxY)
    }
}
