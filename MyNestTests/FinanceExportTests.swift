import Foundation
import PDFKit
import XCTest
@testable import MyNest

final class FinanceExportTests: XCTestCase {
    let rows = [["Title", "Date", "Amount", "Currency", "Category", "Notes"],
                ["=SUM(99)", "2026-01-31", "1.25", "EUR", "Other", "A < B & C"]]

    func testWorkbookHasOfficeXMLAndTreatsNoteAndTitleAsLiteralText() throws {
        let data = try FinanceExport.workbook(rows)
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4b, 0x03, 0x04])
        XCTAssertEqual(Array(data.suffix(22).prefix(4)), [0x50, 0x4b, 0x05, 0x06])
        let content = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(content.contains("xl/worksheets/sheet1.xml"))
        XCTAssertTrue(content.contains("t=\"inlineStr\">"))
        XCTAssertTrue(content.contains("=SUM(99)</t>"))
        XCTAssertTrue(content.contains("A &lt; B &amp; C"))
        XCTAssertTrue(content.contains("<v>1.25</v>"))
        XCTAssertFalse(content.contains("<f>"))
    }

    @MainActor func testPDFKeepsLastRowAndMoreThanOnePage() throws {
        let data = try FinanceExport.pdf(title: "MyNest", rows: [rows[0]] +
           (1...80).map { ["Record \($0)", "2026-01-31", "1.25", "EUR", "Other", "Recorded manually"] })
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains("Record 1") == true)
        XCTAssertTrue(pdf.page(at: pdf.pageCount - 1)?.string?.contains("Record 80") == true)
    }
}
