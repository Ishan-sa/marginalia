import SwiftUI
import PencilKit

enum InkTool: String, CaseIterable, Identifiable {
    case black, red, blue, marker, eraser
    var id: String { rawValue }

    var pkTool: PKTool {
        switch self {
        case .black: PKInkingTool(.pen, color: .label, width: 3)
        case .red: PKInkingTool(.pen, color: .systemRed, width: 3)
        case .blue: PKInkingTool(.pen, color: .systemBlue, width: 3)
        case .marker: PKInkingTool(.marker, color: MarkColor.yellow.uiColor, width: 18)
        case .eraser: PKEraserTool(.vector)
        }
    }

    var symbol: String {
        switch self {
        case .black, .red, .blue: "pencil.tip"
        case .marker: "highlighter"
        case .eraser: "eraser"
        }
    }

    var tint: Color {
        switch self {
        case .black: .primary
        case .red: .red
        case .blue: .blue
        case .marker: MarkColor.yellow.color
        case .eraser: .secondary
        }
    }
}

/// PencilKit layer over the workspace. It is only as big as the visible area
/// (a full-canvas PencilKit view is too large to render) and follows the
/// workspace's pan and zoom through its own zoom scale and scroll offset, so
/// strokes are stored in workspace coordinates. It only takes touches while
/// the workspace is in Ink mode.
struct InkCanvas: UIViewRepresentable {
    let drawing: Data
    /// Changes when the drawing was replaced elsewhere (undo/redo).
    let drawingRevision: Int
    let isActive: Bool
    let tool: InkTool
    let scale: CGFloat
    let offset: CGSize
    let onChange: (Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.bouncesZoom = false
        canvas.minimumZoomScale = 0.1
        canvas.maximumZoomScale = 4
        canvas.pinchGestureRecognizer?.isEnabled = false
        canvas.drawingPolicy = .anyInput
        if let drawing = try? PKDrawing(data: drawing) {
            canvas.drawing = drawing
        }
        context.coordinator.drawingRevision = drawingRevision
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.onChange = onChange
        if context.coordinator.drawingRevision != drawingRevision {
            context.coordinator.drawingRevision = drawingRevision
            canvas.drawing = (try? PKDrawing(data: drawing)) ?? PKDrawing()
        }
        canvas.isUserInteractionEnabled = isActive
        canvas.tool = tool.pkTool

        if abs(canvas.zoomScale - scale) > 0.0001 {
            canvas.setZoomScale(scale, animated: false)
        }
        canvas.contentSize = CGSize(width: Workspace.size.width * scale,
                                    height: Workspace.size.height * scale)
        // The workspace can be panned past its edges, so allow the scroll view
        // to sit anywhere.
        let slack = max(canvas.bounds.width, canvas.bounds.height) * 2
        canvas.contentInset = UIEdgeInsets(top: slack, left: slack, bottom: slack, right: slack)
        canvas.contentOffset = CGPoint(x: -offset.width, y: -offset.height)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var onChange: (Data) -> Void
        var drawingRevision = 0
        init(onChange: @escaping (Data) -> Void) { self.onChange = onChange }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            onChange(canvasView.drawing.dataRepresentation())
        }
    }
}
