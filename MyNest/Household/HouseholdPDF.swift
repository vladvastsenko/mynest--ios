import UIKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A protected, explicitly shared text PDF. Source records and attachments are not modified.
enum HouseholdPDF {
    static func make(title: String, records: [NestRecord], associated: [NestRecord], documents: [NestRecord] = [], attachmentURL: (NestAttachment) -> URL, locale: Locale) throws -> URL {
        let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let body = UIFont.systemFont(ofSize: 11)
        let bold = UIFont.boldSystemFont(ofSize: 13)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mynest-pdf-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        let filename = records.first?.module == .transport ? "MyNest-transport.pdf" : "MyNest-inventory.pdf"
        let url = dir.appendingPathComponent(filename)
        do {
            try renderer.writePDF(to: url) { context in
                var y: CGFloat = 42
                var page = 0
                func nextPage() {
                    page += 1
                    context.beginPage()
                    y = 42
                    (title as NSString).draw(with: CGRect(x: 42, y: y, width: 508, height: 22), options: [.usesLineFragmentOrigin],
                                              attributes: [.font: UIFont.boldSystemFont(ofSize: 17), .foregroundColor: UIColor.black], context: nil)
                    ("\(page)" as NSString).draw(at: CGPoint(x: 528, y: 809),
                                                    withAttributes: [.font: body, .foregroundColor: UIColor.darkGray])
                    y = 76
                }
                func append(_ text: String, font: UIFont) {
                    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
                    // Split exceptionally long fields at grapheme boundaries to fit a page.
                    var remaining = text[...]
                    while !remaining.isEmpty {
                        let chunk = String(remaining.prefix(750))
                        remaining = remaining.dropFirst(chunk.count)
                        let size = (chunk as NSString).boundingRect(with: CGSize(width: 508, height: 900),
                           options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
                        if y + size.height + 5 > 790 { nextPage() }
                        (chunk as NSString).draw(with: CGRect(x: 42, y: y, width: 508, height: ceil(size.height) + 4),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
                        y += ceil(size.height) + 5
                    }
                }
                func addImage(_ attachment: NestAttachment) {
                    guard UTType(attachment.contentType)?.conforms(to: .image) == true,
                          let source = CGImageSourceCreateWithURL(attachmentURL(attachment) as CFURL, nil),
                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                              kCGImageSourceCreateThumbnailFromImageAlways: true,
                              kCGImageSourceCreateThumbnailWithTransform: true,
                              kCGImageSourceThumbnailMaxPixelSize: 1024
                          ] as CFDictionary) else { return }
                    let ratio = min(508 / CGFloat(image.width), 180 / CGFloat(image.height))
                    let height = CGFloat(image.height) * ratio
                    if y + height > 790 { nextPage() }
                    UIImage(cgImage: image).draw(in: CGRect(x: 42, y: y, width: CGFloat(image.width) * ratio, height: height))
                    y += height + 8
                }
                func addRow(_ row: NestRecord) {
                    append(row.title, font: bold)
                    for field in HouseholdSchema.fields(row) {
                        let value = row.h(field.id)
                        if value.isEmpty { continue }
                        let rendered: String
                        switch field.control {
                        case .link: continue
                        case .toggle: rendered = NestText.value(value == "true" ? "Yes" : "No", locale: locale, table: "Household")
                        case .options: rendered = NestText.value(value, locale: locale, table: "Household")
                        case .date: rendered = HouseholdRules.date(value)?.formatted(.dateTime.year().month().day().locale(locale)) ?? value
                        default: rendered = value
                        }
                        append(NestText.value(field.label, locale: locale, table: "Household") + ": " + rendered, font: body)
                    }
                    if let amount = row.amount { append(amount.formatted(.currency(code: row.currency ?? "EUR").locale(locale)), font: body) }
                    if !row.notes.isEmpty { append(row.notes, font: body) }
                    if row.module == .belongings && row.householdKind == "record" {
                        for asset in row.attachments { addImage(asset) }
                        let linked = Set(row.h("documentIDs").split(separator: ",").map(String.init))
                        for document in documents where linked.contains(document.id.uuidString) || HouseholdRules.documentLinkIDs(document).contains(row.id.uuidString) {
                            append(document.title, font: body)
                            for asset in document.attachments { addImage(asset) }
                        }
                    }
                }
                nextPage()
                for row in records {
                    if y > 700 { nextPage() }
                    addRow(row)
                    let children = HouseholdRules.children(of: row, associated)
                    for child in children.sorted(by: { $0.h("date") > $1.h("date") }) {
                        if y > 700 { nextPage() }
                        addRow(child)
                    }
                    y += 14
                }
            }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
            return url
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    static func discard(_ url: URL) {
        let dir = url.deletingLastPathComponent()
        guard dir.lastPathComponent.hasPrefix("mynest-pdf-") else { return }
        try? FileManager.default.removeItem(at: dir)
    }
}
