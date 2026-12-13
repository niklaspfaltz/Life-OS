import PencilKit
import StandardCore
import SwiftUI
import UIKit

/// Lets the editor's buttons reach the canvas (undo, redo) without keeping a view in SwiftUI state.
@MainActor
final class CanvasHandle {
    weak var canvas: PKCanvasView?
}

/// A PencilKit page on blank, lined, grid or dotted paper. The page keeps the width it was first
/// written at and is scaled to fit the screen, so writing looks the same on an iPhone and an iPad.
/// While editing it grows as you write and shows Apple's tool picker (pens, pencil, marker,
/// eraser, lasso, ruler, colours; Apple Pencil double tap and squeeze). Drawing with a finger
/// follows the system setting and the tool picker's "Draw with Finger" switch.
struct HandwritingCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let pageWidth: Double
    let paper: NotePaper
    var isEditable = true
    /// For read-only previews: the page height to show; the view does not scroll.
    var fixedPageHeight: Double?
    var handle: CanvasHandle?

    func makeCoordinator() -> Coordinator { Coordinator(drawing: $drawing) }

    func makeUIView(context: Context) -> PaperCanvasView {
        let canvas = PaperCanvasView()
        canvas.pageWidth = CGFloat(pageWidth)
        canvas.paper = paper
        canvas.fixedPageHeight = fixedPageHeight.map { CGFloat($0) }
        canvas.drawing = drawing
        canvas.drawingPolicy = .default
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentInsetAdjustmentBehavior = .never
        // The delegate is set after the drawing, so loading it is not reported as a change.
        canvas.delegate = context.coordinator
        if isEditable {
            canvas.alwaysBounceVertical = true
            context.coordinator.showToolPicker(on: canvas)
        } else {
            canvas.isUserInteractionEnabled = false
            canvas.isScrollEnabled = false
        }
        handle?.canvas = canvas
        return canvas
    }

    func updateUIView(_ canvas: PaperCanvasView, context: Context) {
        // The canvas owns the drawing while it is on screen; only the paper can change from outside.
        context.coordinator.drawing = $drawing
        canvas.paper = paper
    }

    static func dismantleUIView(_ canvas: PaperCanvasView, coordinator: Coordinator) {
        coordinator.hideToolPicker(from: canvas)
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, PKToolPickerObserver {
        var drawing: Binding<PKDrawing>
        private var toolPicker: PKToolPicker?
        private weak var canvas: PKCanvasView?

        init(drawing: Binding<PKDrawing>) {
            self.drawing = drawing
        }

        func showToolPicker(on canvas: PKCanvasView) {
            let picker = PKToolPicker()
            picker.addObserver(canvas)
            picker.addObserver(self)
            picker.setVisible(true, forFirstResponder: canvas)
            toolPicker = picker
            self.canvas = canvas
            DispatchQueue.main.async { canvas.becomeFirstResponder() }
        }

        func hideToolPicker(from canvas: PKCanvasView) {
            guard let picker = toolPicker else { return }
            picker.setVisible(false, forFirstResponder: canvas)
            picker.removeObserver(canvas)
            picker.removeObserver(self)
            toolPicker = nil
        }

        // Where the tool picker covers the page (docked at the bottom on iPhone), the page can
        // scroll up from under it.
        // PencilKit calls these on the main thread.
        nonisolated func toolPickerFramesObscuredDidChange(_ toolPicker: PKToolPicker) {
            MainActor.assumeIsolated { self.updateInsets(for: toolPicker) }
        }

        nonisolated func toolPickerVisibilityDidChange(_ toolPicker: PKToolPicker) {
            MainActor.assumeIsolated { self.updateInsets(for: toolPicker) }
        }

        private func updateInsets(for toolPicker: PKToolPicker) {
            guard let canvas else { return }
            let obscured = toolPicker.frameObscured(in: canvas)
            let bottom = obscured.isNull ? 0 : max(0, canvas.bounds.maxY - obscured.minY)
            canvas.contentInset.bottom = bottom
            canvas.verticalScrollIndicatorInsets.bottom = bottom
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            drawing.wrappedValue = canvasView.drawing
            (canvasView as? PaperCanvasView)?.updatePage()
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? PaperCanvasView)?.updatePage()
        }
    }
}

/// A canvas with paper behind the writing. The paper is drawn in page points and scaled with the
/// zoom, so the lines stay under the words on every screen and at every zoom.
final class PaperCanvasView: PKCanvasView {
    var pageWidth: CGFloat = 390 {
        didSet { if oldValue != pageWidth { fittedWidth = 0; setNeedsLayout() } }
    }
    var paper: NotePaper = .lined {
        didSet { if oldValue != paper { paperView.paper = paper } }
    }
    var fixedPageHeight: CGFloat? {
        didSet { if oldValue != fixedPageHeight { fittedWidth = 0; setNeedsLayout() } }
    }

    private let paperView = PaperView()
    /// The view width the zoom was last fitted to.
    private var fittedWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        paperView.isUserInteractionEnabled = false
        insertSubview(paperView, at: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, bounds.width != fittedWidth {
            fittedWidth = bounds.width
            let fit = CGFloat(HandwritingLayout.fitScale(viewWidth: Double(bounds.width), pageWidth: Double(pageWidth)))
            minimumZoomScale = fit
            maximumZoomScale = fixedPageHeight == nil ? fit * CGFloat(HandwritingLayout.maximumZoom) : fit
            zoomScale = fit
        }
        updatePage()
        if subviews.first !== paperView { sendSubviewToBack(paperView) }
    }

    /// Sizes the scrollable page, which grows with the writing, and the paper under it.
    func updatePage() {
        let zoom = max(zoomScale, 0.01)
        let pageHeight: CGFloat
        if let fixedPageHeight {
            pageHeight = fixedPageHeight
        } else {
            let bottom: Double? = drawing.bounds.isNull ? nil : Double(drawing.bounds.maxY)
            pageHeight = CGFloat(HandwritingLayout.pageHeight(drawingBottom: bottom, visibleHeight: Double(bounds.height / zoom)))
        }
        let size = CGSize(width: pageWidth * zoom, height: pageHeight * zoom)
        if contentSize != size { contentSize = size }
        paperView.update(pageSize: CGSize(width: pageWidth, height: pageHeight), zoom: zoom)
    }
}

/// The lines, grid or dots of a page: one shape in page points, scaled to the zoom.
final class PaperView: UIView {
    override class var layerClass: AnyClass { CAShapeLayer.self }

    var paper: NotePaper = .lined {
        didSet { if oldValue != paper { rebuild() } }
    }

    private var shape: CAShapeLayer? { layer as? CAShapeLayer }
    private var pageSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.anchorPoint = .zero
        shape?.fillColor = nil
        shape?.lineCap = .round
        updateColor()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PaperView, _: UITraitCollection) in
            view.updateColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func update(pageSize newSize: CGSize, zoom: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if newSize != pageSize {
            pageSize = newSize
            transform = .identity
            bounds = CGRect(origin: .zero, size: newSize)
            rebuild()
        }
        transform = CGAffineTransform(scaleX: zoom, y: zoom)
        center = .zero
        CATransaction.commit()
    }

    private func rebuild() {
        guard let shape else { return }
        let path = UIBezierPath()
        let width = Double(pageSize.width)
        let height = Double(pageSize.height)
        let spacing = HandwritingLayout.lineSpacing
        switch paper {
        case .blank:
            break
        case .lined, .grid:
            for y in paper.rows(pageHeight: height) {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: width, y: y))
            }
            for x in paper.columns(pageWidth: width) where paper == .grid {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: height))
            }
        case .dotted:
            // One dashed line per row: zero-length dashes with round caps are dots.
            for y in paper.rows(pageHeight: height) {
                path.move(to: CGPoint(x: spacing, y: y))
                path.addLine(to: CGPoint(x: width, y: y))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path.cgPath
        shape.lineWidth = paper == .dotted ? 3 : 1
        shape.lineDashPattern = paper == .dotted ? [0, NSNumber(value: spacing)] : nil
        CATransaction.commit()
        updateColor()
    }

    private func updateColor() {
        let color: UIColor = paper == .dotted ? .tertiaryLabel : .separator
        shape?.strokeColor = color.resolvedColor(with: traitCollection).cgColor
    }
}
