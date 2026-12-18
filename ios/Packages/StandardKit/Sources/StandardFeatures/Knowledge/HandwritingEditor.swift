import CoreTransferable
import PencilKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

/// A full-screen page for writing with Apple Pencil or a finger: a new handwritten note, or the
/// handwriting of an existing note.
struct HandwritingEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The note to write in; nil starts a new handwritten note.
    let note: KnowledgeNote?

    @AppStorage("handwriting.paper") private var lastPaper: NotePaper = .lined
    @State private var title = ""
    @State private var drawing = PKDrawing()
    @State private var paper: NotePaper = .lined
    @State private var pageWidth: Double?
    @State private var edited = false
    /// The stored handwriting could not be read (for example, written with a newer iOS); it is
    /// shown as unreadable and never overwritten.
    @State private var unreadable = false
    @State private var handle = CanvasHandle()
    @State private var loaded = false
    @State private var confirmDiscard = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    if note == nil {
                        TextField("Title", text: $title, prompt: Text("Title (optional)"))
                            .font(StandardFont.headline)
                            .padding(.horizontal, StandardSpacing.m)
                            .padding(.vertical, StandardSpacing.s)
                        Divider()
                    }
                    if unreadable {
                        ContentUnavailableView("Can't open this handwriting", systemImage: "exclamationmark.triangle",
                                               description: Text("It was probably written with a newer version of iOS. Update this device to open it; nothing was changed."))
                    } else if let pageWidth {
                        HandwritingCanvas(drawing: drawingBinding, pageWidth: pageWidth, paper: paper, handle: handle)
                            .ignoresSafeArea(.container, edges: .bottom)
                            .accessibilityLabel("Handwriting page")
                    }
                }
                .onAppear { load(viewWidth: proxy.size.width) }
            }
            .background(StandardColor.background.ignoresSafeArea())
            .navigationTitle(note?.title ?? "Handwritten note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if edited { confirmDiscard = true } else { dismiss() } }
                }
                if !unreadable {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { handle.canvas?.undoManager?.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                            .accessibilityLabel("Undo")
                        Button { handle.canvas?.undoManager?.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                            .accessibilityLabel("Redo")
                        Menu {
                            Picker("Paper", selection: paperBinding) {
                                ForEach(NotePaper.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                            }
                        } label: {
                            Image(systemName: paper.symbol)
                        }
                        .accessibilityLabel("Paper")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: save).disabled(!canSave)
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
            }
            .errorAlert($error)
        }
    }

    /// Every stroke, erase and undo goes through here, so the editor knows there is something to save.
    private var drawingBinding: Binding<PKDrawing> {
        Binding(get: { drawing }, set: { drawing = $0; edited = true })
    }

    private var paperBinding: Binding<NotePaper> {
        Binding(get: { paper }, set: { paper = $0; edited = true })
    }

    private var canSave: Bool {
        if unreadable { return true }
        if note == nil { return !drawing.strokes.isEmpty || !title.trimmingCharacters(in: .whitespaces).isEmpty }
        return true
    }

    private func load(viewWidth: CGFloat) {
        guard !loaded else { return }
        loaded = true
        if let note, let stored = app.store.knowledge.drawing(forNote: note.id) {
            if let data = stored.drawingData {
                do {
                    drawing = try PKDrawing(data: data)
                } catch {
                    unreadable = true
                    return
                }
            }
            paper = stored.paper
            pageWidth = stored.pageWidth > 0 ? stored.pageWidth : HandwritingLayout.newPageWidth(viewWidth: Double(viewWidth))
        } else {
            paper = lastPaper
            pageWidth = HandwritingLayout.newPageWidth(viewWidth: Double(viewWidth))
        }
    }

    private func save() {
        guard !unreadable, edited || note == nil else {
            dismiss()
            return
        }
        let data = drawing.dataRepresentation()
        let width = pageWidth ?? HandwritingLayout.pageWidths.lowerBound
        var savedID: UUID?
        perform($error) {
            if let note {
                try app.store.knowledge.saveHandwriting(data, pageWidth: width, paper: paper, to: note)
                savedID = note.id
            } else {
                savedID = try app.store.knowledge.createHandwritten(title: title, drawing: data, pageWidth: width, paper: paper).id
            }
        }
        guard let savedID else { return }
        lastPaper = paper
        // The text is recognised on this device after the page closes; search finds it then.
        let written = drawing
        let knowledge = app.store.knowledge
        Task { @MainActor in
            let text = await HandwritingRecognizer.text(in: written)
            try? knowledge.setRecognizedText(text, forNote: savedID)
        }
        dismiss()
    }
}

/// The handwriting of a note as it looks on paper, in a list. Read only; tap to write.
struct HandwritingPreview: View {
    let drawing: NoteDrawing
    @State private var decoded: PKDrawing?
    @State private var failed = false

    var body: some View {
        Group {
            if let decoded {
                let width = drawing.pageWidth > 0 ? drawing.pageWidth : HandwritingLayout.pageWidths.lowerBound
                let height = HandwritingLayout.previewHeight(drawingBottom: decoded.bounds.isNull ? nil : Double(decoded.bounds.maxY))
                HandwritingCanvas(drawing: .constant(decoded), pageWidth: width, paper: drawing.paper,
                                  isEditable: false, fixedPageHeight: height)
                    .aspectRatio(width / height, contentMode: .fit)
                    .accessibilityElement()
                    .accessibilityLabel(drawing.recognizedText.isEmpty ? "Handwriting" : "Handwriting: \(drawing.recognizedText)")
            } else if failed {
                Label("This handwriting can't be shown on this device.", systemImage: "exclamationmark.triangle")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .task(id: drawing.updatedAt) {
            guard let data = drawing.drawingData else { decoded = PKDrawing(); return }
            do {
                decoded = try PKDrawing(data: data)
                failed = false
            } catch {
                decoded = nil
                failed = true
            }
        }
    }
}

/// A handwritten page as a picture to share: the writing on its paper, light like a sheet of paper.
struct HandwritingImage: Transferable {
    let drawingData: Data
    let pageWidth: Double
    let paper: NotePaper

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            try await item.pngData()
        }
        .suggestedFileName("Handwriting.png")
    }

    func pngData() async throws -> Data {
        let data = drawingData
        let width = pageWidth
        let paper = paper
        return try await MainActor.run {
            let drawing = try PKDrawing(data: data)
            guard let png = Self.render(drawing, pageWidth: width, paper: paper).pngData() else {
                throw CocoaError(.fileWriteUnknown)
            }
            return png
        }
    }

    @MainActor
    static func render(_ drawing: PKDrawing, pageWidth: Double, paper: NotePaper) -> UIImage {
        let width = pageWidth > 0 ? pageWidth : HandwritingLayout.pageWidths.lowerBound
        let height = HandwritingLayout.previewHeight(drawingBottom: drawing.bounds.isNull ? nil : Double(drawing.bounds.maxY))
        let page = CGRect(x: 0, y: 0, width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: page, scale: 2)
        }
        return UIGraphicsImageRenderer(size: page.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(page)
            let lines = UIBezierPath()
            for y in paper.rows(pageHeight: height) where paper != .dotted {
                lines.move(to: CGPoint(x: 0, y: y))
                lines.addLine(to: CGPoint(x: width, y: y))
            }
            if paper == .grid {
                for x in paper.columns(pageWidth: width) {
                    lines.move(to: CGPoint(x: x, y: 0))
                    lines.addLine(to: CGPoint(x: x, y: height))
                }
            }
            UIColor(white: 0.85, alpha: 1).setStroke()
            lines.lineWidth = 1
            lines.stroke()
            if paper == .dotted {
                UIColor(white: 0.75, alpha: 1).setFill()
                for y in paper.rows(pageHeight: height) {
                    for x in paper.columns(pageWidth: width) {
                        UIBezierPath(ovalIn: CGRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3)).fill()
                    }
                }
            }
            ink.draw(in: page)
        }
    }
}

/// Finds the text in handwriting on the device with Vision, for search. Nothing leaves the device.
enum HandwritingRecognizer {
    /// The recognised text, top to bottom; empty when there is none or recognition fails.
    @MainActor
    static func text(in drawing: PKDrawing) async -> String {
        guard let image = renderForRecognition(drawing) else { return "" }
        return await Task.detached(priority: .utility) {
            recognize(image)
        }.value
    }

    /// Dark writing on white, at most 4096 pixels on its longest side.
    @MainActor
    private static func renderForRecognition(_ drawing: PKDrawing) -> CGImage? {
        guard !drawing.strokes.isEmpty, !drawing.bounds.isNull else { return nil }
        let rect = drawing.bounds.insetBy(dx: -24, dy: -24)
        let scale = min(2, 4096 / max(rect.width, rect.height, 1))
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: rect, scale: scale)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let size = rect.size
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ink.draw(in: CGRect(origin: .zero, size: size))
        }
        return image.cgImage
    }

    private static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return HandwrittenNote.text(fromLines: lines)
    }
}
