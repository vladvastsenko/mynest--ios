import AVFoundation
import CoreTransferable
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision
import VisionKit

enum NestCaptureKind: Sendable { case label, barcode, receipt, text }

extension NestCaptureResult {
    @discardableResult
    func withPhotoURL<T>(_ use: (URL) throws -> T) throws -> T? {
        guard let photo else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Scan.jpg")
        try photo.write(to: url, options: [.atomic, .completeFileProtection])
        return try use(url)
    }
}

private enum NestCaptureError: LocalizedError {
    case load, tooLarge
    var errorDescription: String? {
        switch self {
        case .load: String(localized: "Scan image could not be opened.")
        case .tooLarge: String(localized: "The file exceeds 100 MB.")
        }
    }
}

private struct NestPickedScanImage: Transferable, Sendable {
    let source: Data
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { incoming in
            let size = try incoming.file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 100 * 1024 * 1024 else { throw NestCaptureError.tooLarge }
            let data = try Data(contentsOf: incoming.file)
            guard data.count <= 100 * 1024 * 1024 else { throw NestCaptureError.tooLarge }
            return Self(source: data)
        }
    }
}

enum NestVisionCapture {
    static func recognitionLanguages() -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return (try? request.supportedRecognitionLanguages()) ?? []
    }
    static func scan(_ data: Data, kind: NestCaptureKind, locale: Locale,
                     modelLabel: String, serialLabel: String, totalLabel: String,
                     merchantLabel: String) throws -> NestCaptureResult {
        guard !data.isEmpty, data.count <= 100 * 1024 * 1024 else { throw NestCaptureError.tooLarge }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let imageOptions = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 4000,
                            kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, imageOptions) else { throw NestCaptureError.load }
        var result = NestCaptureResult()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        if kind == .barcode {
            let request = VNDetectBarcodesRequest()
            try handler.perform([request])
            let values = Set((request.results ?? []).compactMap(\.payloadStringValue))
            if values.count == 1 { result.barcode = values.first ?? "" }
            if values.count > 1 { result.text = values.sorted().joined(separator: "\n") }
        } else {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = kind != .label
            let supported = (try? request.supportedRecognitionLanguages()) ?? []
            let language = locale.languageCode ?? ""
            let chosen = supported.first { $0 == locale.identifier.replacingOccurrences(of: "_", with: "-") }
                ?? supported.first { $0.split(separator: "-").first.map(String.init) == language }
            if chosen == nil { request.automaticallyDetectsLanguage = true }
            if let chosen {
                request.recognitionLanguages = [chosen] + (chosen != "en-US" && supported.contains("en-US") ? ["en-US"] : [])
            }
            try handler.perform([request])
            result.text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            if kind == .receipt {
                result.receipt = NestScanHints.receipt(result.text, totalLabel: totalLabel, merchantLabel: merchantLabel)
            } else if kind == .label {
                let hints = NestScanHints.plate(result.text, modelLabel: modelLabel, serialLabel: serialLabel)
                result.model = hints.model
                result.serialNumber = hints.serial
            }
        }
        let output = NSMutableData()
        if let writer = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            if CGImageDestinationFinalize(writer) { result.photo = output as Data }
        }
        return result
    }
}

struct NestCaptureButton: View {
    let kind: NestCaptureKind
    var onUse: (NestCaptureResult) throws -> Void
    @Environment(\.locale) private var locale
    @State private var choices = false
    @State private var camera = false
    @State private var usePhotoPicker = false
    @State private var item: PhotosPickerItem?
    @State private var review = false
    @State private var output = NestCaptureResult()
    @State private var scanning = false
    @State private var error: String?

    private var title: LocalizedStringKey {
        switch kind {
        case .receipt: "Add receipt photo"
        case .barcode: "Scan barcode or QR code"
        case .label: "Scan equipment label"
        case .text: "Recognize text"
        }
    }

    var body: some View {
        Button {
            choices = true
        } label: {
            if scanning { ProgressView() } else { Label(title, systemImage: kind == .barcode ? "barcode.viewfinder" : "viewfinder") }
        }
        .disabled(scanning)
        .confirmationDialog(title, isPresented: $choices) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take a photo") { authorizeCamera() }
            }
            Button("Choose photo") { usePhotoPicker = true }
            Button("Enter manually") { output = NestCaptureResult(); review = true }
        }
        .photosPicker(isPresented: $usePhotoPicker, selection: $item, matching: .images, preferredItemEncoding: .current)
        .onChange(of: item) { next in
            guard let next else { return }
            item = nil
            scanning = true
            Task {
                do {
                    if let image = try await next.loadTransferable(type: NestPickedScanImage.self) {
                        run(image.source)
                    } else { throw NestCaptureError.load }
                } catch {
                    scanning = false
                    self.error = error.localizedDescription
                }
            }
        }
        .fullScreenCover(isPresented: $camera) {
            Group {
                if kind == .barcode && DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    NavigationStack {
                        NestLiveBarcodeScanner { code in
                            camera = false
                            if let code {
                                output = NestCaptureResult(barcode: code)
                                review = true
                            } else { error = String(localized: "Scan unavailable", locale: locale) }
                        }
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { camera = false } } }
                    }
                } else {
                    NestStillCamera { result in
                        camera = false
                        if let result { run(result) }
                    }
                    .ignoresSafeArea()
                }
            }
        }
        .sheet(isPresented: $review) {
            NestCaptureReview(kind: kind, result: $output) { result in
                try onUse(result)
                review = false
            }
        }
        .alert("Scan unavailable", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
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
            else { error = String(localized: "Allow camera access in Settings or choose a photo.", locale: locale) }
        }
    }

    private func run(_ data: Data) {
        scanning = true
        let kind = kind
        let locale = locale
        let labels = (String(localized: "Model", locale: locale), String(localized: "Serial number", locale: locale),
                      String(localized: "Total", locale: locale), String(localized: "Merchant", locale: locale))
        Task {
            defer { scanning = false }
            do {
                output = try await Task.detached(priority: .userInitiated) {
                    try NestVisionCapture.scan(data, kind: kind, locale: locale, modelLabel: labels.0,
                                               serialLabel: labels.1, totalLabel: labels.2, merchantLabel: labels.3)
                }.value
                review = true
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct NestCaptureReview: View {
    let kind: NestCaptureKind
    @Binding var result: NestCaptureResult
    let onUse: (NestCaptureResult) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let data = result.photo, let photo = UIImage(data: data) {
                    Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 160)
                        .accessibilityLabel("Scan preview")
                }
                switch kind {
                case .barcode:
                    TextField("Barcode", text: $result.barcode)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !result.text.isEmpty {
                        Section("Detected codes") {
                            ForEach(result.text.split(separator: "\n").map(String.init), id: \.self) { code in
                                Button(code) { result.barcode = code }
                            }
                        }
                    }
                case .label:
                    TextField("Model", text: $result.model)
                    TextField("Serial number", text: $result.serialNumber)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    textEditor
                case .text:
                    textEditor
                case .receipt:
                    receiptFields
                    textEditor
                }
            }
            .navigationTitle("Review scan")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use reviewed data") {
                        do { try onUse(result) }
                        catch { self.error = error.localizedDescription }
                    }
                    .disabled(kind == .barcode && result.barcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .alert("Could not save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private var textEditor: some View {
        Section("Recognized text") { TextEditor(text: $result.text).frame(minHeight: 100).accessibilityLabel("Recognized text") }
    }

    private var receiptFields: some View {
        Group {
            Section {
                TextField("Merchant", text: $result.receipt.merchant)
                TextField("Date (YYYY-MM-DD)", text: $result.receipt.date)
                TextField("Currency", text: $result.receipt.currency).textInputAutocapitalization(.characters)
                TextField("Total", text: $result.receipt.total).keyboardType(.numbersAndPunctuation)
            } footer: {
                if result.receipt.hasAmountMismatch {
                    Text("Line amounts do not match the total. Check discounts, taxes and other charges.")
                } else {
                    Text("Check all recognized values and remove non-purchase lines. Unknown values may remain blank.")
                }
            }
            Section("Receipt lines") {
                ForEach($result.receipt.lines) { $line in
                    VStack(alignment: .leading) {
                        TextField("Name", text: $line.name)
                        TextField("Quantity", text: $line.quantity).keyboardType(.numbersAndPunctuation)
                        TextField("Unit price", text: $line.unitPrice).keyboardType(.numbersAndPunctuation)
                        TextField("Amount", text: $line.amount).keyboardType(.numbersAndPunctuation)
                    }
                }
                .onDelete { result.receipt.lines.remove(atOffsets: $0) }
                Button("Add line") { result.receipt.lines.append(NestReceiptLine()) }
            }
        }
    }
}

struct NestStillCamera: UIViewControllerRepresentable {
    let onFinish: (Data?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onFinish: (Data?) -> Void
        init(onFinish: @escaping (Data?) -> Void) { self.onFinish = onFinish }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.92))
        }
    }
}

private struct NestLiveBarcodeScanner: UIViewControllerRepresentable {
    let onFinish: (String?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode()], qualityLevel: .balanced,
                                                recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: false,
                                                isPinchToZoomEnabled: true, isGuidanceEnabled: true, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() } catch { onFinish(nil) }
        }
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFinish: (String?) -> Void
        init(onFinish: @escaping (String?) -> Void) { self.onFinish = onFinish }
        func dataScanner(_ scanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue {
                scanner.stopScanning()
                onFinish(payload)
            }
        }
        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            onFinish(nil)
        }
    }
}
