import XCTest
import PDFKit
import CoreText
@testable import WorkTracker

final class CoursePresentationTests: XCTestCase {
    func testOutOfOrderSelectionPlaysInOriginalOrderAndCannotStepIntoSkippedPages() {
        var plan = CoursePresentationPlan(pageCount: 8)
        [6, 1, 4].forEach { plan.toggle($0) }
        XCTAssertTrue(plan.begin())
        XCTAssertEqual(plan.playingPages, [1, 4, 6])
        XCTAssertEqual(plan.currentPage, 1)
        plan.previous()
        XCTAssertEqual(plan.currentPage, 1)
        plan.next()
        XCTAssertEqual(plan.currentPage, 4)
        plan.next()
        plan.next()
        XCTAssertEqual(plan.currentPage, 6)
        XCTAssertFalse(plan.hasNext)
        plan.move(to: 8)
        XCTAssertEqual(plan.currentPage, 6)
    }

    func testInvalidPagesAndEmptySelectionCannotStart() {
        var plan = CoursePresentationPlan(pageCount: 3)
        plan.toggle(-1)
        plan.toggle(3)
        XCTAssertTrue(plan.selectedPages.isEmpty)
        XCTAssertFalse(plan.begin())
        XCTAssertNil(plan.currentPage)
        plan.selectAll()
        plan.invertSelection()
        XCTAssertFalse(plan.begin())
    }

    func testEditingSelectionDoesNotMutateCurrentPlaybackAndReturningKeepsSelection() {
        var plan = CoursePresentationPlan(pageCount: 5)
        plan.toggle(1)
        plan.toggle(3)
        XCTAssertTrue(plan.begin())
        plan.toggle(0)
        plan.toggle(1)
        XCTAssertEqual(plan.playingPages, [1, 3])
        plan.end()
        XCTAssertEqual(plan.orderedSelection, [0, 3])
        XCTAssertNil(plan.currentPage)
        XCTAssertTrue(plan.begin())
        XCTAssertEqual(plan.playingPages, [0, 3])
    }

    @MainActor
    func testPlaybackPDFContainsOnlySelectedPagesWithoutChangingSourcePDF() async throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let url = temporary.appendingPathComponent("课件.pdf")
        let data = makePDF()
        try data.write(to: url)
        let deck = CoursePresentationDeck()
        deck.load(url)
        for _ in 0..<200 {
            if !deck.isLoading { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(deck.errorMessage)
        XCTAssertEqual(deck.pageCount, 4)
        let annotation = PDFAnnotation(bounds: CGRect(x: 0, y: 0, width: 30, height: 30), forType: .link, withProperties: nil)
        annotation.action = PDFActionGoTo(destination: PDFDestination(page: try XCTUnwrap(deck.document?.page(at: 0)), at: .zero))
        deck.document?.page(at: 1)?.addAnnotation(annotation)
        deck.togglePage(3)
        deck.togglePage(1)
        deck.beginPresentation()
        XCTAssertEqual(deck.playbackDocument?.pageCount, 2)
        XCTAssertEqual(deck.playbackDocument?.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), "Slide 2")
        XCTAssertEqual(deck.playbackDocument?.page(at: 1)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), "Slide 4")
        XCTAssertEqual(deck.document?.pageCount, 4)
        XCTAssertNotNil(deck.document?.page(at: 1)?.annotations.first?.action)
        XCTAssertNil(deck.playbackDocument?.page(at: 0)?.annotations.first?.action)
        XCTAssertEqual(try Data(contentsOf: url), data)
        deck.next()
        deck.next()
        XCTAssertEqual(deck.plan.currentPage, 3)
        deck.endPresentation()
        XCTAssertEqual(deck.previewPage, 3)
        XCTAssertEqual(deck.selectedCount, 2)
        XCTAssertFalse(deck.isPresenting)
        deck.stop()
    }

    private func makePDF() -> Data {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        var mediaBox = CGRect(x: 0, y: 0, width: 600, height: 400)
        let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)!
        for index in 1...4 {
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 50, y: 200)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 24, nil)
            ]
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Slide \(index)", attributes: attributes)), context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
