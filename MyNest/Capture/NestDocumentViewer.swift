import CoreTransferable
import CryptoKit
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct NestDocumentImportPhoto: Transferable, Sendable {
    let directory: URL
    let url: URL
    let type: UTType

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { incoming in
            let type = try incoming.file.resourceValues(forKeys: [.contentTypeKey]).contentType
                ?? UTType(filenameExtension: incoming.file.pathExtension) ?? .image
            guard type.conforms(to: .image) else { throw NestDocumentIOError.invalid }
            let directory = try NestDocumentIO.privateTemporaryDirectory()
            do {
                let name = incoming.file.lastPathComponent
                let url = directory.appendingPathComponent(name.isEmpty ? "Photo" : name)
                try NestDocumentIO.copyBounded(from: incoming.file, to: url)
                return Self(directory: directory, url: url, type: type)
            } catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
        }
    }
}

enum NestDocumentIOError: LocalizedError {
    case oversized, invalid
    var errorDescription: String? {
        switch self {
        case .oversized: NestCaptureWords.value("The file exceeds 100 MB.", locale: .current)
        case .invalid: NestCaptureWords.value("Document unavailable", locale: .current)
        }
    }
}

enum NestDocumentIO {
    static let maxBytes = 100 * 1024 * 1024
    /// Inbound Photos files are staged separately from outgoing share leases.
    static func privateTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mynest-staging", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let children = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        for child in children where UUID(uuidString: child.lastPathComponent) != nil {
            if let created = try? child.resourceValues(forKeys: [.creationDateKey]).creationDate,
               Date().timeIntervalSince(created) > 10 * 60 { try? fm.removeItem(at: child) }
        }
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.protectionKey: FileProtectionType.complete])
        return directory
    }

    private static let shareStagingName = "mynest-share-staging"
    static let shareOrphanMinimumAge: TimeInterval = 10 * 60

    static func makeShareLease(in temporaryBase: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let root = temporaryBase.appendingPathComponent(shareStagingName, isDirectory: true)
        let fm = FileManager.default
        let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        if let prior = try? root.resourceValues(forKeys: keys), prior.isSymbolicLink == true {
            throw NestDocumentIOError.invalid
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: protection)
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw NestDocumentIOError.invalid }
        let lease = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: lease, withIntermediateDirectories: false, attributes: protection)
        return lease
    }

    /// Call before exposing the app's share UI at process launch. Never run this sweep while
    /// any activity from this process could still use a lease. Leave recent crash remnants
    /// alone because an external extension might still be winding down.
    static func sweepAgedShareLeases(in temporaryBase: URL = FileManager.default.temporaryDirectory,
                                    now: Date = .now) {
        let root = temporaryBase.appendingPathComponent(shareStagingName, isDirectory: true)
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]
        guard let parent = try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              parent.isDirectory == true, parent.isSymbolicLink != true,
              let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys),
                                                         options: [.skipsHiddenFiles]) else { return }
        for child in children where UUID(uuidString: child.lastPathComponent) != nil {
            guard let values = try? child.resourceValues(forKeys: keys), values.isDirectory == true,
                  values.isSymbolicLink != true, let created = values.creationDate,
                  now.timeIntervalSince(created) >= shareOrphanMinimumAge else { continue }
            try? fm.removeItem(at: child)
        }
    }

    /// Fail closed even if file provider metadata is absent or inaccurate. Callers remove the
    /// private staging directory on every error and immediately after import or sharing.
    static func copyBounded(from source: URL, to destination: URL, limit: Int = maxBytes) throws {
        if let size = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
            throw NestDocumentIOError.oversized
        }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil,
                                             attributes: [.protectionKey: FileProtectionType.complete]) else {
            throw NestDocumentIOError.invalid
        }
        do {
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            var count = 0
            while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                guard chunk.count <= limit - count else { throw NestDocumentIOError.oversized }
                try output.write(contentsOf: chunk)
                count += chunk.count
            }
            guard count > 0 else { throw NestDocumentIOError.invalid }
            try output.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        var bytes = 0
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            guard data.count <= maxBytes - bytes else { throw NestDocumentIOError.oversized }
            bytes += data.count
            digest.update(data: data)
        }
        guard bytes > 0 else { throw NestDocumentIOError.invalid }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func thumbnail(_ url: URL, maxPixels: Int = 4096) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0,
            [kCGImageSourceCreateThumbnailFromImageAlways: true,
             kCGImageSourceCreateThumbnailWithTransform: true,
             kCGImageSourceThumbnailMaxPixelSize: maxPixels] as CFDictionary)
    }
}

struct NestDocumentPresentation: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    private var temporaryDirectory: URL?
    init(url: URL, name: String) {
        self.url = url
        self.name = name
    }

    private init(url: URL, name: String, lease: URL) {
        self.init(url: url, name: name)
        temporaryDirectory = lease
    }

    var isPDF: Bool {
        if url.pathExtension.lowercased() == "pdf" || name.lowercased().hasSuffix(".pdf") { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 5)) == Data("%PDF-".utf8)
    }

    static func shareCopy(url: URL, name: String,
                          temporaryBase: URL = FileManager.default.temporaryDirectory) throws -> Self {
        let directory = try NestDocumentIO.makeShareLease(in: temporaryBase)
        let basename = ((name.replacingOccurrences(of: "\\", with: "/")) as NSString).lastPathComponent
        let valid = !basename.isEmpty && basename != "." && basename != ".."
        let copy = directory.appendingPathComponent(valid ? basename : "Document")
        do {
            try NestDocumentIO.copyBounded(from: url, to: copy)
            return Self(url: copy, name: copy.lastPathComponent, lease: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func cleanUp() { if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) } }
}

struct NestShareSheet: UIViewControllerRepresentable {
    let presentation: NestDocumentPresentation
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [presentation.url], applicationActivities: nil)
        let copy = presentation
        // UIKit calls this after completion, cancellation or error. SwiftUI dismantling can
        // happen earlier, so it must not delete files a destination extension might still read.
        controller.completionWithItemsHandler = { _, _, _, _ in copy.cleanUp() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct NestDocumentViewer: View {
    let presentation: NestDocumentPresentation
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var image: CGImage?
    @State private var error = false
    @State private var passwordPrompt = false
    @State private var password = ""

    @Environment(\.locale) private var locale
    private func tr(_ key: String) -> String { NestCaptureWords.value(key, locale: locale) }

    var body: some View {
        NavigationStack {
            Group {
                if let document, !document.isLocked {
                    NestPDFViewport(document: document)
                } else if let image {
                    NestImageViewport(image: UIImage(cgImage: image))
                } else if document?.isLocked == true {
                    Button(tr("Unlock PDF")) { passwordPrompt = true }
                } else if error {
                    Label(tr("Document unavailable"), systemImage: "doc.badge.ellipsis")
                } else { ProgressView() }
            }
            .navigationTitle(presentation.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Close")) { dismiss() } } }
        }
        .task {
            if presentation.isPDF {
                document = PDFDocument(url: presentation.url)
                error = document == nil
            } else {
                image = NestDocumentIO.thumbnail(presentation.url)
                error = image == nil
            }
        }
        .alert(tr("PDF password"), isPresented: $passwordPrompt) {
            SecureField(tr("Password"), text: $password)
            Button(tr("Cancel"), role: .cancel) { password = "" }
            Button(tr("Unlock")) {
                if let current = document, current.unlock(withPassword: password) {
                    document = nil
                    Task { document = current }
                } else { error = true }
                password = ""
            }
        } message: { if error { Text(tr("The password did not unlock this PDF.")) } }
    }
}

private struct NestPDFViewport: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.backgroundColor = .secondarySystemBackground
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = document
        view.autoScales = true
        view.maxScaleFactor = 8
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct NestImageViewport: UIViewRepresentable {
    let image: UIImage
    func makeCoordinator() -> Coordinator { Coordinator(image: image) }
    func makeUIView(context: Context) -> UIScrollView {
        let view = UIScrollView()
        view.maximumZoomScale = 8
        view.delegate = context.coordinator
        let graphic = context.coordinator.graphic
        graphic.translatesAutoresizingMaskIntoConstraints = false
        graphic.contentMode = .scaleAspectFit
        graphic.isAccessibilityElement = true
        graphic.accessibilityLabel = NestCaptureWords.value("Photo", locale: .current)
        view.addSubview(graphic)
        NSLayoutConstraint.activate([
            graphic.leadingAnchor.constraint(equalTo: view.contentLayoutGuide.leadingAnchor),
            graphic.trailingAnchor.constraint(equalTo: view.contentLayoutGuide.trailingAnchor),
            graphic.topAnchor.constraint(equalTo: view.contentLayoutGuide.topAnchor),
            graphic.bottomAnchor.constraint(equalTo: view.contentLayoutGuide.bottomAnchor),
            graphic.widthAnchor.constraint(equalTo: view.frameLayoutGuide.widthAnchor),
            graphic.heightAnchor.constraint(equalTo: view.frameLayoutGuide.heightAnchor)
        ])
        return view
    }
    func updateUIView(_ view: UIScrollView, context: Context) {}
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let graphic: UIImageView
        init(image: UIImage) { graphic = UIImageView(image: image) }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { graphic }
    }
}
