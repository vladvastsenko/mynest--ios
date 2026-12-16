import Foundation
import UIKit
import UniformTypeIdentifiers

enum FinanceExport {
    enum Format: String, CaseIterable {
        case csv, pdf, xlsx
        var type: UTType {
            switch self {
            case .csv: .commaSeparatedText
            case .pdf: .pdf
            case .xlsx: UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet")
            }
        }
    }

    static func csv(_ rows: [[String]]) -> Data {
        Data(rows.map { $0.map(FinanceRules.csvField).joined(separator: ",") }.joined(separator: "\r\n").utf8)
    }

    /// An actual OpenXML workbook, not CSV with an XLSX extension.
    static func workbook(_ rows: [[String]]) throws -> Data {
        guard rows.count <= 100_001, rows.allSatisfy({ $0.count <= 26 }) else { throw NestDataError.limitExceeded }
        var sheetBytes = 0
        var sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
        for (i, row) in rows.enumerated() {
            sheet += "<row r=\"\(i + 1)\">"
            for (j, value) in row.enumerated() {
                let col = String(UnicodeScalar(65 + j)!)
                guard value.utf16.count <= 32767 else { throw NestDataError.limitExceeded }
                let safe = xml(value)
                sheetBytes += safe.utf8.count + 96
                guard sheetBytes < 32 * 1024 * 1024 else { throw NestDataError.limitExceeded }
                if i > 0 && j == 2 && value.range(of: #"^-?[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil {
                    sheet += "<c r=\"\(col)\(i + 1)\"><v>\(safe)</v></c>"
                } else {
                    sheet += "<c r=\"\(col)\(i + 1)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(safe)</t></is></c>"
                }
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"
        return try zip([
            ("[Content_Types].xml", """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
             <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
             <Default Extension="xml" ContentType="application/xml"/>
             <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
             <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
            </Types>
            """),
            ("_rels/.rels", """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
             <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
            </Relationships>
            """),
            ("xl/workbook.xml", """
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
             <sheets><sheet name="MyNest" sheetId="1" r:id="rId1"/></sheets>
            </workbook>
            """),
            ("xl/_rels/workbook.xml.rels", """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
             <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
            </Relationships>
            """),
            ("xl/worksheets/sheet1.xml", sheet)
        ])
    }

    @MainActor static func pdf(title: String, rows: [[String]]) throws -> Data {
        guard let headings = rows.first, headings.count == 6, rows.count <= 10_001,
              rows.allSatisfy({ $0.count == 6 }),
              rows.reduce(0, { $0 + $1.reduce(0, { $0 + $1.utf8.count }) }) <= 4 * 1024 * 1024 else { throw NestDataError.limitExceeded }
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let ink = UIColor(white: 0.10, alpha: 1)
        let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: ink]
        let label: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 10), .foregroundColor: ink]
        let banner: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 18), .foregroundColor: ink]
        let left: CGFloat = 38
        let width: CGFloat = 519
        return renderer.pdfData { context in
            var y: CGFloat = 0
            var number = 0
            func nextPage() {
                context.beginPage(); number += 1
                NSAttributedString(string: title, attributes: banner).draw(in: CGRect(x: left, y: 37, width: width, height: 32))
                NSAttributedString(string: String(number), attributes: body).draw(at: CGPoint(x: 541, y: 804))
                y = 81
            }
            nextPage()
            for row in rows.dropFirst() {
                let heading = NSAttributedString(string: row[0], attributes: label)
                let summary = [(1, row[1]), (2, [row[2], row[3]].filter { !$0.isEmpty }.joined(separator: " ")),
                               (4, row[4]), (5, row[5])].filter { !$0.1.isEmpty }
                let detailText = summary.map { headings[$0.0] + ": " + $0.1 }.joined(separator: "\n")
                func height(_ value: NSAttributedString) -> CGFloat {
                    ceil(value.boundingRect(with: CGSize(width: width, height: 10000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
                }
                let headHeight = max(15, height(heading))
                if y + headHeight + 20 > 785 { nextPage() }
                heading.draw(with: CGRect(x: left, y: y, width: width, height: headHeight), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                y += headHeight + 3
                // Split long details by line without dropping later records.
                var remaining = detailText
                while !remaining.isEmpty {
                    if y + 14 > 785 { nextPage() }
                    let available = 785 - y
                    var take = remaining.count
                    var excerpt = NSAttributedString(string: remaining, attributes: body)
                    if height(excerpt) > available {
                        var low = 1, high = remaining.count
                        while low < high {
                            let mid = (low + high + 1) / 2
                            let candidate = NSAttributedString(string: String(remaining.prefix(mid)), attributes: body)
                            if height(candidate) <= available { low = mid } else { high = mid - 1 }
                        }
                        take = low
                        if let space = remaining.prefix(take).lastIndex(where: { $0.isWhitespace }) {
                            let boundary = remaining.distance(from: remaining.startIndex, to: space)
                            if boundary > 0 { take = boundary }
                        }
                        excerpt = NSAttributedString(string: String(remaining.prefix(take)), attributes: body)
                    }
                    let h = height(excerpt)
                    excerpt.draw(with: CGRect(x: left, y: y, width: width, height: h), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                    y += h
                    remaining = String(remaining.dropFirst(take)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                y += 14
            }
        }
    }

    private static func xml(_ raw: String) -> String {
        String(String.UnicodeScalarView(raw.unicodeScalars.filter { s in
            s == "\t" || s == "\n" || s == "\r" || (0x20...0xd7ff).contains(s.value) ||
            (0xe000...0xfffd).contains(s.value) || (0x10000...0x10ffff).contains(s.value)
        })).replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
          .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func zip(_ entries: [(String, String)]) throws -> Data {
        var result = Data(), central = Data()
        for (path, text) in entries {
            let name = Data(path.utf8), body = Data(text.utf8)
            guard body.count <= 100 * 1024 * 1024, result.count <= 100 * 1024 * 1024 else { throw NestDataError.limitExceeded }
            let length = UInt32(body.count), crc = crc32(body), offset = UInt32(result.count)
            result.le(UInt32(0x04034b50)); result.le(UInt16(20)); result.le(UInt16(0x0800))
            result.le(UInt16(0)); result.le(UInt16(0)); result.le(UInt16(33))
            result.le(crc); result.le(length); result.le(length)
            result.le(UInt16(name.count)); result.le(UInt16(0)); result.append(name); result.append(body)
            central.le(UInt32(0x02014b50)); central.le(UInt16(20)); central.le(UInt16(20)); central.le(UInt16(0x0800))
            central.le(UInt16(0)); central.le(UInt16(0)); central.le(UInt16(33))
            central.le(crc); central.le(length); central.le(length); central.le(UInt16(name.count))
            central.le(UInt16(0)); central.le(UInt16(0)); central.le(UInt16(0)); central.le(UInt16(0))
            central.le(UInt32(0)); central.le(offset); central.append(name)
        }
        let start = UInt32(result.count)
        result.append(central)
        result.le(UInt32(0x06054b50)); result.le(UInt16(0)); result.le(UInt16(0))
        result.le(UInt16(entries.count)); result.le(UInt16(entries.count))
        result.le(UInt32(central.count)); result.le(start); result.le(UInt16(0))
        return result
    }

    private static let crcTable: [UInt32] = (0..<256).map { seed in
        var code = UInt32(seed)
        for _ in 0..<8 { code = code & 1 == 1 ? (code >> 1) ^ 0xedb88320 : code >> 1 }
        return code
    }
    private static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(UInt32.max) { (crc, byte) in
            (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xff)]
        }
    }
}

private extension Data {
    mutating func le<I: FixedWidthInteger>(_ value: I) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
