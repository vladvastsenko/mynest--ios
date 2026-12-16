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
    @Environment(\.locale) private var locale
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
    @State private var notice: String?

    private func t(_ key: String) -> String { NestSecurityText.value(key, locale: locale) }

    var body: some View {
        Section(t("sec_backup")) {
            Button(t("sec_create_backup")) { resetEntry(); mode = .export }.disabled(busy)
            Button(t("sec_restore")) { resetEntry(); choosing = true }.disabled(busy)
            Text(t("sec_backup_hint"))
                .font(.footnote).foregroundStyle(.secondary)
            if let mode {
                SecureField(t("sec_password"), text: $password)
                    .textContentType(mode.isExport ? .newPassword : .password)
                if mode.isExport {
                    SecureField(t("backup_repeat"), text: $repeated).textContentType(.newPassword)
                    Text(t("sec_password_hint"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(t("sec_confirm")) { run(mode) }
                        .disabled(password.count < 4 || password != repeated || busy)
                } else {
                    Button(t("sec_restore"), role: .destructive) { confirmingRestore = true }
                        .disabled(password.count < 4 || busy)
                }
                Button(t("cancel"), role: .cancel) { resetEntry() }.disabled(busy)
            }
            if busy { ProgressView() }
            if let notice { Text(t(notice)).font(.footnote).foregroundStyle(.secondary) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [NestBackupCodec.fileType, .data]) { result in
            switch result {
            case .success(let url): mode = .restore(url)
            case .failure: notice = "sec_restore_failed"
            }
        }
        .fileExporter(isPresented: $saving, document: file, contentType: NestBackupCodec.fileType,
                      defaultFilename: "MyNest-backup") { result in
            file = nil
            switch result {
            case .success: notice = "sec_backup_done"
            case .failure: notice = "sec_backup_failed"
            }
        }
        .confirmationDialog(t("sec_restore"), isPresented: $confirmingRestore, titleVisibility: .visible) {
            Button(t("sec_confirm"), role: .destructive) { if let mode { run(mode) } }
            Button(t("cancel"), role: .cancel) {}
        } message: {
            Text(t("sec_restore_warning"))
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
                    notice = "sec_restore_done"
                }
            } catch NestBackupError.authenticationFailed {
                notice = "backup_wrong"
            } catch NestBackupError.unsupportedVersion {
                notice = "backup_unsupported"
            } catch NestBackupError.unsupportedFormat {
                notice = "backup_unsupported"
            } catch NestBackupError.sizeLimit {
                notice = "backup_size"
            } catch {
                notice = selectedMode.isExport ? "sec_backup_failed" : "sec_restore_failed"
            }
        }
    }
}

