import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import PDFKit
import UIKit
import XCTest
@testable import MyNest

final class NestCaptureTests: XCTestCase {
    func testReceiptPreservesUnknownAndParsesEuropeanValuesAndLines() {
        let receipt = NestScanHints.receipt("""
        Store: Helsinki Market
        31.12.2026
        Apples 2 x 1,20 2,40
        Bread 3,10
        Total 5,50 EUR
        """, totalLabel: "Yhteensä", merchantLabel: "Kauppa")
        XCTAssertEqual(receipt.merchant, "Helsinki Market")
        XCTAssertEqual(receipt.date, "2026-12-31")
        XCTAssertEqual(receipt.currency, "EUR")
        XCTAssertEqual(receipt.total, "5.50")
        XCTAssertEqual(receipt.lines.first?.quantity, "2")
        XCTAssertEqual(receipt.lines.first?.unitPrice, "1.20")
        XCTAssertFalse(receipt.hasAmountMismatch)

        let conflict = NestScanHints.receipt("""
        Store: Test
        03/04/2026
        Coffee 3.10
        Total 3.10 USD
        Total 5.00 CAD
        """, totalLabel: "Total", merchantLabel: "Merchant")
        XCTAssertEqual(conflict.date, "")
        XCTAssertEqual(conflict.total, "")
        XCTAssertEqual(conflict.currency, "")
        XCTAssertNil(NestReceiptScan.amount("123,45EUR"))
    }

    func testManualReceiptPreservesUnknownsButRejectsInvalidMoneyAndQuantities() {
        XCTAssertNotNil(NestReceiptScan().validated())
        XCTAssertNil(NestReceiptScan(currency: "", total: "9.50").validated())
        XCTAssertNil(NestReceiptScan(currency: "JPY", total: "9.25").validated())
        XCTAssertNil(NestReceiptScan(date: "2026-02-31").validated())
        XCTAssertNil(NestReceiptScan(lines: [.init(name: "Item", quantity: "-2")]).validated())
        XCTAssertEqual(NestReceiptScan(currency: " eur ", total: "9,50").validated()?.total, "9.5")
    }

    func testReceiptRecognizesIsoAndUnambiguousUSDates() {
        for date in ["2026-09-17", "09/17/2026"] {
            let receipt = NestScanHints.receipt("\(date)\nTotal 12.35 USD", totalLabel: "Total", merchantLabel: "Store")
            XCTAssertEqual(receipt.date, "2026-09-17")
            XCTAssertEqual(receipt.total, "12.35")
            XCTAssertEqual(receipt.currency, "USD")
        }
        let invalid = NestScanHints.receipt("2026-02-31\nTotal 8,30 £", totalLabel: "Total", merchantLabel: "Store")
        XCTAssertEqual(invalid.date, "")
        XCTAssertEqual(invalid.currency, "GBP")
    }

    func testPlateOnlyMakesUnambiguousExplicitCandidates() {
        let hints = NestScanHints.plate("Malli: V 400\nSarjanumero: ZX-149\nModel: V 400", modelLabel: "Malli", serialLabel: "Sarjanumero")
        XCTAssertEqual(hints.model, "V 400")
        XCTAssertEqual(hints.serial, "ZX-149")
        XCTAssertEqual(NestScanHints.plate("SN: FIRST\nSerial No.: DIFFERENT", modelLabel: "Model", serialLabel: "Serial").serial, "")
        XCTAssertEqual(NestScanHints.plate("9877822", modelLabel: "Model", serialLabel: "Serial").serial, "")
    }

    func testOnDeviceVisionReadsQRFromGalleryImage() throws {
        let wanted = "MyNest stock fixture"
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(wanted.utf8)
        let qr = try XCTUnwrap(filter.outputImage)
        let enlarged = qr.transformed(by: CGAffineTransform(scaleX: 16, y: 16))
        let paddedExtent = enlarged.extent.insetBy(dx: -32, dy: -32)
        let padded = enlarged.composited(over: CIImage(color: .white).cropped(to: paddedExtent))
        let bitmap = try XCTUnwrap(CIContext().createCGImage(padded, from: paddedExtent))
        let imageData = try XCTUnwrap(UIImage(cgImage: bitmap).pngData())
        let result = try NestVisionCapture.scan(imageData, kind: .barcode, locale: Locale(identifier: "en"),
                                               modelLabel: "", serialLabel: "", totalLabel: "", merchantLabel: "")
        XCTAssertEqual(result.barcode, wanted)
        XCTAssertNotNil(result.photo)
    }

    func testProtectedSharePreservesOriginalPDFAndCleansUpTemporaryCopy() throws {
        let directory = try NestDocumentIO.privateTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("internal-name.pdf")
        let bytes = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 300)).pdfData { context in
            context.beginPage(); context.beginPage()
        }
        try bytes.write(to: source)
        let presentation = try NestDocumentPresentation.shareCopy(url: source, name: "Warranty.pdf", temporaryBase: directory)
        defer { presentation.cleanUp() }
        XCTAssertEqual(presentation.url.lastPathComponent, "Warranty.pdf")
        XCTAssertEqual(try Data(contentsOf: presentation.url), bytes)
        XCTAssertEqual(try NestDocumentIO.digest(presentation.url), try NestDocumentIO.digest(source))
        XCTAssertEqual(PDFDocument(url: presentation.url)?.pageCount, 2)
        presentation.cleanUp()
        XCTAssertFalse(FileManager.default.fileExists(atPath: presentation.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testStartupShareSweepOnlyRemovesAgedOwnedLeaseDirectories() throws {
        let fm = FileManager.default
        let sandbox = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: sandbox, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: sandbox) }
        let oldLease = try NestDocumentIO.makeShareLease(in: sandbox)
        let secondLease = try NestDocumentIO.makeShareLease(in: sandbox)
        XCTAssertNotEqual(oldLease, secondLease)
        XCTAssertEqual(oldLease.deletingLastPathComponent(), secondLease.deletingLastPathComponent())
        let source = sandbox.appendingPathComponent("User-original.pdf")
        let bytes = Data("private document".utf8)
        try bytes.write(to: source)
        let orphan = oldLease.appendingPathComponent("copy.pdf")
        try bytes.write(to: orphan)

        let root = oldLease.deletingLastPathComponent()
        let outsideAllowlist = root.appendingPathComponent("do-not-remove")
        try fm.createDirectory(at: outsideAllowlist, withIntermediateDirectories: false)
        let nonDirectory = root.appendingPathComponent(UUID().uuidString)
        try bytes.write(to: nonDirectory)
        let symbolicLink = root.appendingPathComponent(UUID().uuidString)
        try fm.createSymbolicLink(at: symbolicLink, withDestinationURL: sandbox)

        let created = try XCTUnwrap(oldLease.resourceValues(forKeys: [.creationDateKey]).creationDate)
        NestDocumentIO.sweepAgedShareLeases(in: sandbox, now: created.addingTimeInterval(30))
        XCTAssertEqual(try Data(contentsOf: orphan), bytes)
        NestDocumentIO.sweepAgedShareLeases(in: sandbox, now: created.addingTimeInterval(601))
        XCTAssertFalse(fm.fileExists(atPath: oldLease.path))
        XCTAssertTrue(fm.fileExists(atPath: outsideAllowlist.path))
        XCTAssertTrue(fm.fileExists(atPath: nonDirectory.path))
        XCTAssertTrue(fm.fileExists(atPath: symbolicLink.path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testOversizedTransferLeavesNoPartialCopy() throws {
        let directory = try NestDocumentIO.privateTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("large.pdf")
        let destination = directory.appendingPathComponent("copy.pdf")
        XCTAssertTrue(FileManager.default.createFile(atPath: source.path, contents: nil))
        let handle = try FileHandle(forWritingTo: source)
        try handle.truncate(atOffset: UInt64(NestDocumentIO.maxBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try NestDocumentIO.copyBounded(from: source, to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
}
