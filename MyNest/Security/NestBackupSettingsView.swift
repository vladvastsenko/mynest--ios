import Foundation
import SwiftUI
import UniformTypeIdentifiers

private struct NestBackupDocument: FileDocument {
    static let readableContentTypes = [NestBackupCodec.fileType]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard configuration.file.isRegularFile,
              let data = configuration.file.regularFileContents, data.count <= NestBackupCodec.maxEnvelope else {
            throw NestBackupError.sizeLimit
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct NestBackupSettingsView: View {
    private enum Mode {
        case export, restore(URL)
        var isExport: Bool { if case .export = self { return true }; return false }
    }

    let export: @MainActor () throws -> Data
    let restore: @MainActor (Data) throws -> Void
    @State private var mode: Mode?
    @State private var busy = false
    @State private var password = ""
    @State private var repeated = ""
    @State private var choosing = false
    @State private var saving = false
    @State private var file: NestBackupDocument?
    @State private var confirmingRestore = false
    @State private var notice: LocalizedStringKey?

    var body: some View {
        Section("Encrypted backups") {
            Button("Create backup") { resetEntry(); mode = .export }.disabled(busy)
            Button("Choose backup to restore") { resetEntry(); choosing = true }.disabled(busy)
            Text("Save an encrypted copy to Files or iCloud Drive. Keep the password: there is no way to recover it.")
                .font(.footnote).foregroundStyle(.secondary)
            if let mode {
                SecureField("Backup password", text: $password)
                    .textContentType(mode.isExport ? .newPassword : .password)
                if mode.isExport {
                    SecureField("Repeat backup password", text: $repeated).textContentType(.newPassword)
                    Text("Use at least four characters. A longer unique password is safer.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Encrypt and save") { run(mode) }
                        .disabled(password.count < 4 || password != repeated || busy)
                } else {
                    Button("Restore backup", role: .destructive) { confirmingRestore = true }
                        .disabled(password.count < 4 || busy)
                }
                Button("Cancel", role: .cancel) { resetEntry() }.disabled(busy)
            }
            if busy { ProgressView() }
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [NestBackupCodec.fileType, .data]) { result in
            switch result {
            case .success(let url): mode = .restore(url)
            case .failure: notice = "Could not open the selected backup."
            }
        }
        .fileExporter(isPresented: $saving, document: file, contentType: NestBackupCodec.fileType,
                      defaultFilename: "MyNest-backup") { result in
            file = nil
            switch result {
            case .success: notice = "Encrypted backup saved."
            case .failure: notice = "Could not save the encrypted backup."
            }
        }
        .confirmationDialog("Replace MyNest data?", isPresented: $confirmingRestore, titleVisibility: .visible) {
            Button("Replace with backup", role: .destructive) { if let mode { run(mode) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A successful restore replaces your current records, files, and settings. It does not merge them.")
        }
        .onDisappear { resetEntry() }
    }

    @MainActor private func resetEntry() {
        mode = nil
        password = ""
        repeated = ""
        notice = nil
    }

    @MainActor private func run(_ selectedMode: Mode) {
        guard !busy else { return }
        busy = true
        let key = password
        password = ""
        repeated = ""
        notice = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                switch selectedMode {
                case .export:
                    let original = try export()
                    let protected = try await Task.detached(priority: .userInitiated) {
                        try NestBackupCodec.seal(original, password: key)
                    }.value
                    file = NestBackupDocument(data: protected)
                    mode = nil
                    saving = true
                case .restore(let url):
                    let opened = try await Task.detached(priority: .userInitiated) {
                        try NestBackupCodec.open(NestBackupCodec.readEnvelope(url), password: key)
                    }.value
                    try restore(opened)
                    mode = nil
                    notice = "Backup restored."
                }
            } catch NestBackupError.authenticationFailed {
                notice = "Wrong password or damaged backup. Your current data was not changed."
            } catch NestBackupError.unsupportedVersion {
                notice = "This backup needs a newer MyNest version."
            } catch NestBackupError.unsupportedFormat {
                notice = "This is not a supported MyNest iOS backup."
            } catch NestBackupError.sizeLimit {
                notice = "This backup exceeds the supported size."
            } catch {
                notice = selectedMode.isExport ? "Could not create a backup." : "Could not restore the backup. Your current data was not changed."
            }
        }
    }
}

