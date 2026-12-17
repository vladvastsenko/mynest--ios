import AVFoundation
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct DocumentModuleView: View {
    @EnvironmentObject private var store: NestStore
    @State private var draft: DocumentDraft?
    @State private var search = ""
    @State private var category = ""

    @Environment(\.locale) private var locale
    private func tr(_ key: String) -> String { NestCaptureWords.value(key, locale: locale) }

    var body: some View {
        List {
            if filtered.isEmpty { Text(tr("No documents")) }
            ForEach(filtered) { record in
                Button {
                    draft = DocumentDraft(record: record)
                } label: {
                    HStack {
                        Image(systemName: record.attachments.first?.contentType == UTType.pdf.identifier ? "doc.richtext" : "photo")
                        VStack(alignment: .leading) {
                            Text(record.title)
                            if let file = record.attachments.first {
                                Text(file.filename).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(tr("Documents"))
        .searchable(text: $search)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { draft = DocumentDraft(record: NestRecord(module: .documents, title: "")) } label: {
                    Label(tr("Add document"), systemImage: "plus")
                }.accessibilityIdentifier("document-add")
            }
            ToolbarItem(placement: .secondaryAction) {
                Picker(tr("Category"), selection: $category) {
                    Text(tr("All categories")).tag("")
                    ForEach(NestDocumentCategory.allCases) { Text($0.label(locale: locale)).tag($0.rawValue) }
                }
            }
        }
        .sheet(item: $draft) { selected in
            NavigationStack { NestDocumentEditor(initial: selected.record) }
        }
    }

    private var filtered: [NestRecord] {
        store.records(in: .documents).filter { row in
            (category.isEmpty || row.fields["category"] == category)
                && (search.isEmpty || [row.title, row.notes, row.fields["tags"] ?? "",
                                       row.fields["recognizedText"] ?? "", row.attachments.first?.filename ?? ""]
                    .contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }
}

private struct DocumentDraft: Identifiable {
    var id: UUID { record.id }
    let record: NestRecord
}

private enum NestDocumentCategory: String, CaseIterable, Identifiable {
    case photo, receipt, manual, insurance, contract, invoice, other, custom
    var id: String { rawValue }
    func label(locale: Locale) -> String {
        let key: String = switch self {
        case .photo: "Photo"
        case .receipt: "Receipt"
        case .manual: "User manual"
        case .insurance: "Insurance document"
        case .contract: "Contract"
        case .invoice: "Invoice"
        case .other: "Other"
        case .custom: "Custom category"
        }
        return NestCaptureWords.value(key, locale: locale)
    }
}

private struct NestDocumentEditor: View {
    let initial: NestRecord
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NestRecord
    @State private var files = false
    @State private var photoItem: PhotosPickerItem?
    @State private var camera = false
    @State private var viewing: NestDocumentPresentation?
    @State private var shareCopy: NestDocumentPresentation?
    @State private var amountText = ""
    @State private var currencyText = ""
    @State private var confirmDelete = false
    @State private var processing = false
    @State private var error: String?
    @State private var scanPage = 1
    @State private var pdfPageCount = 1
    @State private var receiptReview = false
    @State private var receipt = NestCaptureResult()
    @State private var stagedReceiptDigest: String?
    @State private var stagedReceiptAttachmentID: UUID?
    @State private var correction: DocumentScanDraft?
    @State private var ocrLanguage = ""
    @State private var stockSource: DocumentDraft?
    @State private var newlyImported: [NestAttachment] = []

    init(initial: NestRecord) {
        self.initial = initial
        _draft = State(initialValue: initial)
        _amountText = State(initialValue: initial.amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? "")
        _currencyText = State(initialValue: initial.currency ?? "")
    }

    private func tr(_ key: String) -> String { NestCaptureWords.value(key, locale: locale) }

    var body: some View {
        Form { metadata; costs; attachments; recognition; linkedAssets; deleteAction }
        .scrollDismissesKeyboard(.interactively)
        .disabled(processing)
        .overlay(alignment: .center) { if processing { ProgressView() } }
        .navigationTitle(tr("Document"))
        .task(id: draft.attachments.first?.id) {
            scanPage = 1
            guard let attachment = draft.attachments.first, attachment.contentType == UTType.pdf.identifier else {
                pdfPageCount = 1
                return
            }
            let url = store.url(for: attachment)
            let count = await Task.detached(priority: .userInitiated) { PDFDocument(url: url)?.pageCount ?? 0 }.value
            if !Task.isCancelled { pdfPageCount = max(1, count) }
        }
        .interactiveDismissDisabled(!newlyImported.isEmpty)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { discardDraftImports(); dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("Save")) { save() }
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.attachments.isEmpty || processing)
                    .accessibilityIdentifier("document-save")
            }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.pdf, .image]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
                    ?? UTType(filenameExtension: url.pathExtension)
                guard let type, type.conforms(to: .pdf) || type.conforms(to: .image) else { throw NestDocumentError.fileType }
                try importAttachment(url, type: type, suggestedTitle: url.deletingPathExtension().lastPathComponent)
            } catch NestDataError.invalidFile {
                error = tr("Only PDF documents and photos are supported.")
            } catch {
                if (error as NSError).code != NSUserCancelledError { self.error = error.localizedDescription }
            }
        }
        .onChange(of: photoItem) { item in
            guard let item else { return }
            photoItem = nil
            processing = true
            Task {
                defer { processing = false }
                do {
                    guard let photo = try await item.loadTransferable(type: NestDocumentImportPhoto.self) else {
                        throw NestDocumentError.fileType
                    }
                    defer { try? FileManager.default.removeItem(at: photo.directory) }
                    try importAttachment(photo.url, type: photo.type)
                } catch { self.error = error.localizedDescription }
            }
        }
        .fullScreenCover(isPresented: $camera) {
            NestStillCamera { result in
                camera = false
                guard let result else { return }
                do {
                    _ = try NestCaptureResult(photo: result).withPhotoURL { url in
                        try importAttachment(url, type: .jpeg)
                    }
                } catch { self.error = error.localizedDescription }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $viewing) { item in NestDocumentViewer(presentation: item) }
        .sheet(item: $shareCopy) { item in NestShareSheet(presentation: item) }
        .sheet(item: $correction) { item in
            NestScanCorrection(source: item.data) { corrected in
                Task { await appendOCR(corrected) }
            }
        }
        .sheet(item: $stockSource) { source in
            FinanceReceiptStockView(purchase: source.record)
        }
        .sheet(isPresented: $receiptReview) {
            NestCaptureReview(kind: .receipt, result: $receipt) { output in
                draft.fields["receipt"] = String(decoding: try JSONEncoder().encode(output.receipt), as: UTF8.self)
                if let digest = stagedReceiptDigest, let attachment = stagedReceiptAttachmentID,
                   draft.attachments.first?.id == attachment {
                    draft.fields["finance.receipt_sha256"] = digest
                    draft.fields["receiptAttachmentID"] = attachment.uuidString
                }
                draft.fields["recognizedText"] = output.text
                draft.fields["category"] = "receipt"
                // Suggest receipt amount only when cost is empty; never post it without opt-in.
                if amountText.isEmpty { amountText = output.receipt.total }
                if currencyText.isEmpty { currencyText = output.receipt.currency }
                receiptReview = false
            }
        }
        .alert(tr("Delete document?"), isPresented: $confirmDelete) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Delete"), role: .destructive) {
                do { try store.delete(initial); discardDraftImports(); dismiss() }
                catch { self.error = error.localizedDescription }
            }
        }
        .alert(tr("Document unavailable"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("OK")) { error = nil }
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private var metadata: some View {
            Section(tr("Document")) {
                TextField(tr("Name"), text: $draft.title).accessibilityIdentifier("document-title")
                Picker(tr("Category"), selection: Binding(get: { draft.fields["category"] ?? "other" },
                                                      set: { draft.fields["category"] = $0 })) {
                    ForEach(NestDocumentCategory.allCases) { Text($0.label(locale: locale)).tag($0.rawValue) }
                }
                if draft.fields["category"] == "custom" { TextField(tr("Custom category"), text: field("customCategory")) }
                TextField(tr("Tags"), text: field("tags"))
                TextField(tr("Date (YYYY-MM-DD)"), text: field("expires"))
                    .accessibilityLabel(tr("Expiry date"))
                    .keyboardType(.numbersAndPunctuation)
                if !field("expires").wrappedValue.isEmpty {
                    Toggle(tr("Reminder"), isOn: Binding(get: { draft.fields["reminderEnabled"] != "false" },
                                                     set: { draft.fields["reminderEnabled"] = String($0) }))
                    if draft.fields["reminderEnabled"] != "false" {
                        Stepper(value: Binding(get: { Int(draft.fields["reminderDays"] ?? "") ?? 7 },
                                               set: { draft.fields["reminderDays"] = String($0) }), in: 0...365) {
                            LabeledContent(tr("Days before"), value: draft.fields["reminderDays"] ?? "7")
                        }
                    }
                }
                TextField(tr("Notes"), text: $draft.notes, axis: .vertical)
            }
    }

    @ViewBuilder private var costs: some View {
            Section(tr("Expenses")) {
                TextField(tr("Amount"), text: $amountText).keyboardType(.numbersAndPunctuation)
                if !amountText.isEmpty || draft.addToExpenses {
                    TextField(tr("Currency"), text: $currencyText).textInputAutocapitalization(.characters)
                    Toggle(tr("Add to expenses"), isOn: $draft.addToExpenses)
                }
            }
    }

    @ViewBuilder private var attachments: some View {
            Section(tr("Attachments")) {
                Button(tr("Import PDF or photo from Files"), systemImage: "folder") { files = true }
                    .accessibilityIdentifier("document-choose-file")
                PhotosPicker(selection: $photoItem, matching: .images, preferredItemEncoding: .current) {
                    Label(tr("Choose photo"), systemImage: "photo.on.rectangle")
                }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button(tr("Take a photo"), systemImage: "camera") { authorizeCamera() }
                }
                ForEach(draft.attachments, id: \.id) { attachment in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(attachment.filename).font(.subheadline)
                        Text(ByteCountFormatter.string(fromByteCount: attachment.byteCount, countStyle: .file))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(tr("Open document"), systemImage: "doc.text.magnifyingglass") {
                            viewing = NestDocumentPresentation(url: store.url(for: attachment), name: attachment.filename)
                        }
                        Button(tr("Share"), systemImage: "square.and.arrow.up") { prepareShare(attachment) }
                        Button(tr("Remove attachment"), role: .destructive) {
                            draft.attachments.removeAll { $0.id == attachment.id }
                        }
                    }
                }
            }
    }

    @ViewBuilder private var recognition: some View {
            if let attachment = draft.attachments.first {
                Section(tr("Recognized text")) {
                    if attachment.contentType == UTType.pdf.identifier {
                        Stepper(value: $scanPage, in: 1...pdfPageCount) {
                            LabeledContent(tr("PDF page"), value: scanPage.formatted())
                        }
                    }
                    Picker(tr("OCR language"), selection: $ocrLanguage) {
                        Text(tr("Interface language")).tag("")
                        ForEach(NestVisionCapture.recognitionLanguages(), id: \.self) { code in
                            Text(locale.localizedString(forIdentifier: code) ?? code).tag(code)
                        }
                    }
                    Button(tr("Recognize text")) { recognize(attachment, correct: false) }
                    Button(tr("Correct scan")) { recognize(attachment, correct: true) }
                    TextEditor(text: field("recognizedText")).frame(minHeight: 100).accessibilityLabel(tr("Recognized text"))
                    Button(tr("Review receipt")) { reviewReceipt() }
                    if let review = initial.fields["receipt"], review == draft.fields["receipt"],
                       let receipt = try? JSONDecoder().decode(NestReceiptScan.self, from: Data(review.utf8)),
                       !receipt.lines.isEmpty, !receipt.date.isEmpty {
                        Button(tr("Add stock from receipt")) { prepareStockSource() }
                    }
                }
            }
    }

    @ViewBuilder private var linkedAssets: some View {
            let assets = store.records(in: .belongings)
            if !assets.isEmpty {
                Section(tr("Linked items")) {
                    ForEach(assets) { asset in
                        Toggle(isOn: Binding(get: { links.contains(asset.id.uuidString) }, set: { include in
                            var selected = links
                            if include { selected.insert(asset.id.uuidString) } else { selected.remove(asset.id.uuidString) }
                            draft.fields["linkedItems"] = selected.sorted().joined(separator: ",")
                        })) { Text(asset.title) }
                    }
                }
            }
    }

    @ViewBuilder private var deleteAction: some View {
            if store.records(in: .documents).contains(where: { $0.id == initial.id }) {
                Section { Button(tr("Delete document"), role: .destructive) { confirmDelete = true } }
            }
    }

    private func discardDraftImports(keepingSaved: Bool = false) {
        for attachment in newlyImported where !keepingSaved || !draft.attachments.contains(where: { $0.id == attachment.id }) {
            try? store.discardUnreferencedAttachment(attachment)
        }
        newlyImported.removeAll()
    }

    private var links: Set<String> { Set((draft.fields["linkedItems"] ?? "").split(separator: ",").map(String.init)) }
    private func field(_ key: String) -> Binding<String> {
        Binding(get: { draft.fields[key] ?? "" }, set: { draft.fields[key] = $0 })
    }

    private func save() {
        do {
            let input = draft.fields["expires"] ?? ""
            if !input.isEmpty {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withFullDate]
                guard let date = formatter.date(from: input), formatter.string(from: date) == input else { throw NestDocumentError.date }
            }
            let raw = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
            let currency = currencyText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let defaultCurrency = store.settings.currency
            let useCurrency = currency.isEmpty ? defaultCurrency : currency
            let amount = FinanceRules.money(raw, currency: useCurrency, locale: locale)
                ?? FinanceRules.money(raw, currency: useCurrency, locale: Locale(identifier: "en_US_POSIX"))
            guard (raw.isEmpty && !draft.addToExpenses) || amount != nil else { throw NestDocumentError.cost }
            draft.amount = amount
            draft.currency = draft.amount == nil ? nil : useCurrency
            draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let latest = store.records(in: .documents).first(where: { $0.id == draft.id }) {
                // Receipt-to-stock commits its marker separately and it must survive editing this sheet.
                draft.fields["finance.stock_receipt_id"] = latest.fields["finance.stock_receipt_id"]
            }
            if draft.fields["receiptAttachmentID"] != draft.attachments.first?.id.uuidString {
                draft.fields.removeValue(forKey: "finance.receipt_sha256")
                draft.fields.removeValue(forKey: "receiptAttachmentID")
            }
            try store.upsert(draft)
            discardDraftImports(keepingSaved: true)
            for attachment in initial.attachments where !draft.attachments.contains(where: { $0.id == attachment.id }) {
                try? store.discardUnreferencedAttachment(attachment)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func importAttachment(_ url: URL, type: UTType, suggestedTitle: String? = nil) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 100 * 1024 * 1024 else { throw NestDocumentError.tooLarge }
        if type.conforms(to: .pdf) {
            guard PDFDocument(url: url) != nil else { throw NestDocumentError.fileType }
        } else if NestDocumentIO.thumbnail(url, maxPixels: 32) == nil {
            throw NestDocumentError.fileType
        }
        let attachment = try store.importAttachment(from: url, contentType: type.identifier)
        newlyImported.append(attachment)
        draft.attachments.append(attachment)
        if draft.title.isEmpty, let suggestedTitle { draft.title = suggestedTitle }
        if draft.fields["category"] == nil {
            draft.fields["category"] = type.conforms(to: .image) ? "photo" : "other"
        }
    }

    private func authorizeCamera() {
        Task {
            let granted: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: granted = true
            case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
            default: granted = false
            }
            if granted { camera = true }
            else { error = NestCaptureWords.value("Allow camera access in Settings or choose a photo.", locale: locale) }
        }
    }

    private func recognize(_ attachment: NestAttachment, correct: Bool) {
        let url = store.url(for: attachment)
        let page = scanPage
        let isPDF = attachment.contentType == UTType.pdf.identifier
        processing = true
        Task {
            defer { processing = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try documentScanSource(url: url, isPDF: isPDF, page: page, downsample: correct)
                }.value
                if correct { correction = DocumentScanDraft(data: data) }
                else { await appendOCR(data) }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func appendOCR(_ data: Data) async {
        let selected = ocrLanguage.isEmpty ? locale : Locale(identifier: ocrLanguage)
        processing = true
        defer { processing = false }
        do {
            let scan = try await Task.detached(priority: .userInitiated) {
                try NestVisionCapture.scan(data, kind: .text, locale: selected, modelLabel: "", serialLabel: "",
                                           totalLabel: "", merchantLabel: "")
            }.value
            guard !scan.text.isEmpty else { throw NestDocumentError.noText }
            let previous = draft.fields["recognizedText"] ?? ""
            draft.fields["recognizedText"] = previous.isEmpty ? scan.text : previous + "\n\n" + scan.text
        } catch { self.error = error.localizedDescription }
    }

    private func reviewReceipt() {
        guard let attachment = draft.attachments.first else { return }
        let url = store.url(for: attachment)
        let text = draft.fields["recognizedText"] ?? ""
        let receiptLocale = ocrLanguage.isEmpty ? locale : Locale(identifier: ocrLanguage)
        let review = draft.fields["receipt"].flatMap { try? JSONDecoder().decode(NestReceiptScan.self, from: Data($0.utf8)) }
            ?? NestScanHints.receipt(text, totalLabel: NestCaptureWords.value("Total", locale: receiptLocale),
                                     merchantLabel: NestCaptureWords.value("Merchant", locale: receiptLocale))
        processing = true
        Task {
            defer { processing = false }
            do {
                stagedReceiptDigest = try await Task.detached(priority: .userInitiated) { try NestDocumentIO.digest(url) }.value
                stagedReceiptAttachmentID = attachment.id
                receipt = NestCaptureResult(text: text, receipt: review)
                receiptReview = true
            } catch { self.error = error.localizedDescription }
        }
    }

    private func prepareStockSource() {
        guard var source = store.records(in: .documents).first(where: { $0.id == initial.id }),
              let attachment = source.attachments.first,
              !source.fields["receipt", default: ""].isEmpty else { return }
        let url = store.url(for: attachment)
        processing = true
        Task {
            defer { processing = false }
            do {
                let digest: String
                if let known = source.fields["finance.receipt_sha256"], source.fields["receiptAttachmentID"] == attachment.id.uuidString {
                    digest = known
                } else {
                    digest = try await Task.detached(priority: .userInitiated) { try NestDocumentIO.digest(url) }.value
                }
                source.fields["finance.receipt_sha256"] = digest
                source.fields["finance.receipt_review"] = source.fields["receipt"]
                stockSource = DocumentDraft(record: source)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func prepareShare(_ attachment: NestAttachment) {
        do { shareCopy = try NestDocumentPresentation.shareCopy(url: store.url(for: attachment), name: attachment.filename) }
        catch { self.error = error.localizedDescription }
    }
}

private enum NestDocumentError: LocalizedError {
    case fileType, date, tooLarge, noText, page, cost
    var errorDescription: String? {
        switch self {
        case .fileType: NestCaptureWords.value("Only PDF documents and photos are supported.", locale: .current)
        case .date: NestCaptureWords.value("Enter a valid expiry date in YYYY-MM-DD format.", locale: .current)
        case .tooLarge: NestCaptureWords.value("The file exceeds 100 MB.", locale: .current)
        case .noText: NestCaptureWords.value("No text was found on this page.", locale: .current)
        case .page: NestCaptureWords.value("This PDF page is unavailable or locked.", locale: .current)
        case .cost: NestCaptureWords.value("Enter a valid amount and currency.", locale: .current)
        }
    }
}

private struct DocumentScanDraft: Identifiable {
    let id = UUID()
    let data: Data
}

private func documentScanSource(url: URL, isPDF: Bool, page: Int, downsample: Bool) throws -> Data {
    if !isPDF {
        if downsample {
            guard let graphic = NestDocumentIO.thumbnail(url, maxPixels: 2400),
                  let data = UIImage(cgImage: graphic).jpegData(compressionQuality: 0.94) else {
                throw NestDocumentError.fileType
            }
            return data
        }
        return try Data(contentsOf: url, options: [.mappedIfSafe])
    }
    guard let document = PDFDocument(url: url), !document.isLocked,
          let pdfPage = document.page(at: page - 1) else { throw NestDocumentError.page }
    let size = pdfPage.bounds(for: .cropBox).size
    guard size.width > 0, size.height > 0 else { throw NestDocumentError.page }
    let scale = 2400 / max(size.width, size.height)
    let preview = pdfPage.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .cropBox)
    guard let data = preview.jpegData(compressionQuality: 0.94) else { throw NestDocumentError.page }
    return data
}
