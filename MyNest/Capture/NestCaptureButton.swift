import AVFoundation
import CoreImage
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
        case .load: NestCaptureWords.value("Scan image could not be opened.", locale: .current)
        case .tooLarge: NestCaptureWords.value("The file exceeds 100 MB.", locale: .current)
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
            let values = try barcodeValues(in: image, handler: handler)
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
    private static func barcodeValues(in image: CGImage, handler: VNImageRequestHandler) throws -> Set<String> {
        let request = VNDetectBarcodesRequest()
        var visionFailure: Error?
        do {
            try handler.perform([request])
            let recognized = Set((request.results ?? []).compactMap(\.payloadStringValue).filter { !$0.isEmpty })
            if !recognized.isEmpty { return recognized }
        } catch { visionFailure = error }

        // Some OS/device combinations return no Vision observation for valid QR images.
        // Core Image supplies a second on-device QR decoder; Vision remains primary for
        // linear and other 2D barcode formats as well as successful QR reads.
        let context = CIContext(options: [.useSoftwareRenderer: true])
        if let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                     options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
            let recognized = Set(detector.features(in: CIImage(cgImage: image)).compactMap {
                ($0 as? CIQRCodeFeature)?.messageString
            }.filter { !$0.isEmpty })
            if !recognized.isEmpty { return recognized }
        }
        if let visionFailure { throw visionFailure }
        return []
    }

}

struct NestCaptureButton: View {
    let kind: NestCaptureKind
    var onUse: (NestCaptureResult) throws -> Void
    @Environment(\.locale) private var locale
    @State private var choices = false
    @State private var camera = false
    @State private var pendingCameraPhoto: Data?
    @State private var pendingCameraCode: String?
    @State private var cameraFailed = false
    @State private var usePhotoPicker = false
    @State private var item: PhotosPickerItem?
    @State private var review = false
    @State private var output = NestCaptureResult()
    @State private var scanning = false
    @State private var error: String?

    private var title: String {
        switch kind {
        case .receipt: tr("Add receipt photo")
        case .barcode: tr("Scan barcode or QR code")
        case .label: tr("Scan equipment label")
        case .text: tr("Recognize text")
        }
    }

    private func tr(_ key: String) -> String { NestCaptureWords.value(key, locale: locale) }

    var body: some View {
        Button {
            choices = true
        } label: {
            if scanning { ProgressView() } else { Label(title, systemImage: kind == .barcode ? "barcode.viewfinder" : "viewfinder") }
        }
        .disabled(scanning)
        .confirmationDialog(title, isPresented: $choices) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button(tr("Take a photo")) { authorizeCamera() }
            }
            Button(tr("Choose photo")) { usePhotoPicker = true }
            Button(tr("Enter manually")) { output = NestCaptureResult(); review = true }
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
        .fullScreenCover(isPresented: $camera, onDismiss: handleCameraDismissal) {
            Group {
                if kind == .barcode && DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    NavigationStack {
                        NestLiveBarcodeScanner { code in
                            pendingCameraCode = code
                            cameraFailed = code == nil
                            camera = false
                        }
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { camera = false } } }
                    }
                } else {
                    NestStillCamera { result in
                        pendingCameraPhoto = result
                        camera = false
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
        .alert(tr("Scan unavailable"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("OK")) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func handleCameraDismissal() {
        defer { pendingCameraCode = nil; pendingCameraPhoto = nil; cameraFailed = false }
        if let code = pendingCameraCode {
            output = NestCaptureResult(barcode: code)
            review = true
        } else if let photo = pendingCameraPhoto {
            run(photo)
        } else if cameraFailed {
            error = tr("Scan unavailable")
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

    private func run(_ data: Data) {
        scanning = true
        let kind = kind
        let locale = locale
        let labels = (NestCaptureWords.value("Model", locale: locale), NestCaptureWords.value("Serial number", locale: locale),
                      NestCaptureWords.value("Total", locale: locale), NestCaptureWords.value("Merchant", locale: locale))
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

    @Environment(\.locale) private var locale
    private func tr(_ key: String) -> String { NestCaptureWords.value(key, locale: locale) }

    var body: some View {
        NavigationStack {
            Form {
                if let data = result.photo, let photo = UIImage(data: data) {
                    Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 160)
                        .accessibilityLabel(tr("Scan preview"))
                }
                switch kind {
                case .barcode:
                    TextField(tr("Barcode"), text: $result.barcode)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !result.text.isEmpty {
                        Section(tr("Detected codes")) {
                            ForEach(result.text.split(separator: "\n").map(String.init), id: \.self) { code in
                                Button(code) { result.barcode = code }
                            }
                        }
                    }
                case .label:
                    TextField(tr("Model"), text: $result.model)
                    TextField(tr("Serial number"), text: $result.serialNumber)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    textEditor
                case .text:
                    textEditor
                case .receipt:
                    receiptFields
                    textEditor
                }
            }
            .navigationTitle(tr("Review scan"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Use reviewed data")) {
                        var review = result
                        if kind == .receipt {
                            guard let valid = review.receipt.validated() else {
                                error = tr("Check the receipt values.")
                                return
                            }
                            review.receipt = valid
                        }
                        do { try onUse(review) }
                        catch { self.error = error.localizedDescription }
                    }
                    .disabled(kind == .barcode && result.barcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .alert(tr("Could not save"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("OK")) { error = nil }
        } message: { Text(error ?? "") }
    }

    private var textEditor: some View {
        Section(tr("Recognized text")) { TextEditor(text: $result.text).frame(minHeight: 100).accessibilityLabel(tr("Recognized text")) }
    }

    private var receiptFields: some View {
        Group {
            Section {
                TextField(tr("Merchant"), text: $result.receipt.merchant)
                TextField(tr("Date (YYYY-MM-DD)"), text: $result.receipt.date)
                TextField(tr("Currency"), text: $result.receipt.currency).textInputAutocapitalization(.characters)
                TextField(tr("Total"), text: $result.receipt.total).keyboardType(.numbersAndPunctuation)
            } footer: {
                if result.receipt.hasAmountMismatch {
                    Text(tr("Line amounts do not match the total. Check discounts, taxes and other charges."))
                } else {
                    Text(tr("Check all recognized values and remove non-purchase lines. Unknown values may remain blank."))
                }
            }
            Section(tr("Receipt lines")) {
                ForEach($result.receipt.lines) { $line in
                    VStack(alignment: .leading) {
                        TextField(tr("Name"), text: $line.name)
                        TextField(tr("Quantity"), text: $line.quantity).keyboardType(.numbersAndPunctuation)
                        TextField(tr("Unit price"), text: $line.unitPrice).keyboardType(.numbersAndPunctuation)
                        TextField(tr("Amount"), text: $line.amount).keyboardType(.numbersAndPunctuation)
                    }
                }
                .onDelete { result.receipt.lines.remove(atOffsets: $0) }
                Button(tr("Add line")) { result.receipt.lines.append(NestReceiptLine()) }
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
