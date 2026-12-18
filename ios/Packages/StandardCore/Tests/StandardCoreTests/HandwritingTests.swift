import Foundation
import Testing
@testable import StandardCore

@Suite("Handwriting")
struct HandwritingTests {
    @Test func paperRowsAndColumns() {
        let spacing = HandwritingLayout.lineSpacing
        #expect(NotePaper.blank.rows(pageHeight: 400).isEmpty)
        #expect(NotePaper.blank.columns(pageWidth: 400).isEmpty)
        #expect(NotePaper.lined.rows(pageHeight: spacing * 5) == [spacing * 2, spacing * 3, spacing * 4, spacing * 5])
        #expect(NotePaper.lined.columns(pageWidth: 400).isEmpty)
        #expect(NotePaper.grid.rows(pageHeight: spacing * 3 + 1) == [spacing, spacing * 2, spacing * 3])
        #expect(NotePaper.grid.columns(pageWidth: spacing * 2) == [spacing, spacing * 2])
        #expect(NotePaper.dotted.columns(pageWidth: spacing - 1).isEmpty)
        #expect(NotePaper.lined.rows(pageHeight: spacing).isEmpty)
    }

    @Test func newPagesTakeTheScreenWidthWithinLimits() {
        #expect(HandwritingLayout.newPageWidth(viewWidth: 393.4) == 393)
        #expect(HandwritingLayout.newPageWidth(viewWidth: 200) == 320)
        #expect(HandwritingLayout.newPageWidth(viewWidth: 1366) == 1024)
        #expect(HandwritingLayout.newPageWidth(viewWidth: 0) == 320)
        #expect(HandwritingLayout.newPageWidth(viewWidth: .nan) == 320)
    }

    @Test func pagesScaleToFitOtherScreens() {
        #expect(HandwritingLayout.fitScale(viewWidth: 820, pageWidth: 410) == 2)
        #expect(HandwritingLayout.fitScale(viewWidth: 390, pageWidth: 780) == 0.5)
        #expect(HandwritingLayout.fitScale(viewWidth: 390, pageWidth: 0) == 1)
    }

    @Test func thePageGrowsWithTheWriting() {
        let spacing = HandwritingLayout.lineSpacing
        // Empty page: one screen.
        #expect(HandwritingLayout.pageHeight(drawingBottom: nil, visibleHeight: 700) == 700)
        // Writing near the top: still one screen.
        #expect(HandwritingLayout.pageHeight(drawingBottom: 100, visibleHeight: 700) == 700)
        // Writing at the bottom: three quarters of a screen more, ending on a line.
        let grown = HandwritingLayout.pageHeight(drawingBottom: 690, visibleHeight: 700)
        #expect(grown >= 690 + 525)
        #expect(grown.truncatingRemainder(dividingBy: spacing) == 0)
        #expect(grown - (690 + 525) < spacing)
        // A tiny view still leaves room to write.
        #expect(HandwritingLayout.pageHeight(drawingBottom: 10, visibleHeight: 20) >= spacing * 4)
    }

    @Test func previewsEndOneLineBelowTheWriting() {
        let spacing = HandwritingLayout.lineSpacing
        #expect(HandwritingLayout.previewHeight(drawingBottom: nil) == spacing * 4)
        #expect(HandwritingLayout.previewHeight(drawingBottom: 50) == spacing * 4)
        #expect(HandwritingLayout.previewHeight(drawingBottom: spacing * 10) == spacing * 11)
        #expect(HandwritingLayout.previewHeight(drawingBottom: spacing * 10 + 1) == spacing * 12)
    }

    @Test func recognisedTextIsTidied() {
        #expect(HandwrittenNote.text(fromLines: ["  Buy   milk ", "", "call  Anna"]) == "Buy milk\ncall Anna")
        #expect(HandwrittenNote.text(fromLines: []) == "")
        let long = Array(repeating: String(repeating: "a", count: 100), count: 80)
        #expect(HandwrittenNote.text(fromLines: long).count == HandwrittenNote.textLimit)
    }

    @Test func titles() {
        #expect(HandwrittenNote.title(typed: "  ") == HandwrittenNote.defaultTitle)
        #expect(HandwrittenNote.title(typed: " Ideas ") == "Ideas")

        let untitled = HandwrittenNote.defaultTitle
        #expect(HandwrittenNote.suggestedTitle(current: untitled, recognized: "Shopping  list\nmilk") == "Shopping list")
        #expect(HandwrittenNote.suggestedTitle(current: "My title", recognized: "Shopping list") == nil)
        #expect(HandwrittenNote.suggestedTitle(current: untitled, recognized: "") == nil)
        #expect(HandwrittenNote.suggestedTitle(current: untitled, recognized: "1 2 3") == nil)

        let sentence = "This is a rather long first line that goes on and on beyond the limit of a title"
        let title = HandwrittenNote.suggestedTitle(current: untitled, recognized: sentence)
        #expect(title?.hasSuffix("…") == true)
        #expect((title?.count ?? 0) <= HandwrittenNote.titleLimit + 1)
        #expect(title?.hasPrefix("This is a rather long") == true)
        #expect(title?.dropLast().hasSuffix(" ") == false)
    }
}
