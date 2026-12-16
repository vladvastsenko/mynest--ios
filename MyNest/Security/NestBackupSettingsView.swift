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
        case export, restore(URL), verify(URL)
        var isExport: Bool { if case .export = self { return true }; return false }
        var isRestore: Bool { if case .restore = self { return true }; return false }
        var isVerification: Bool { if case .verify = self { return true }; return false }
    }

    let export: @MainActor () throws -> Data
    let prepareRestore: @MainActor () -> (@MainActor (Data) throws -> Void)
    let validate: @MainActor (Data) throws -> Void
    let canExport: Bool
    let canRestore: Bool
    @State private var operation: Task<Void, Never>?
    @State private var mode: Mode?
    @State private var busy = false
    @State private var password = ""
    @State private var repeated = ""
    @State private var choosing = false
    @State private var chooseToVerify = false
    @State private var saving = false
    @State private var file: NestBackupDocument?
    @State private var confirmingRestore = false
    @State private var notice: String?

    private func t(_ key: String) -> String { NestSecurityText.value(key, locale: locale) }

    var body: some View {
        Section(t("sec_backup")) {
            Button { resetEntry(); mode = .export } label: {
                HStack {
                    Text(t("sec_create_backup"))
                    if !canExport { Text("Premium").font(.caption) }
                }
            }.disabled(!canExport || busy)
            Button(t("sec_restore")) {
                resetEntry(); chooseToVerify = false; choosing = true
            }.disabled(!canRestore || busy)
            Button(t("sec_verify")) {
                resetEntry(); chooseToVerify = true; choosing = true
            }.disabled(!canRestore || busy)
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
                } else if mode.isVerification {
                    Button(t("sec_verify")) { run(mode) }.disabled(password.count < 4 || busy)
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
            case .success(let url): mode = chooseToVerify ? .verify(url) : .restore(url)
            case .failure: notice = chooseToVerify ? "sec_verify_failed" : "sec_restore_failed"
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
        .onDisappear { cancelOperation() }
        .onChange(of: canExport) { allowed in
            if !allowed, mode?.isExport == true { cancelOperation() }
        }
        .onChange(of: canRestore) { allowed in
            if !allowed, mode?.isExport == false { cancelOperation() }
        }
    }

    @MainActor private func resetEntry() {
        mode = nil
        password = ""
        repeated = ""
        notice = nil
    }

    @MainActor private func cancelOperation() {
        operation?.cancel()
        resetEntry()
    }

    @MainActor private func run(_ selectedMode: Mode) {
        guard !busy, selectedMode.isExport ? canExport : canRestore else { return }
        busy = true
        let key = password
        // Capture the active target at destructive confirmation, before any async read.
        let applyRestore: (@MainActor (Data) throws -> Void)? = selectedMode.isRestore ? prepareRestore() : nil
        password = ""
        repeated = ""
        notice = nil
        operation = Task { @MainActor in
            defer { busy = false; operation = nil }
            do {
                switch selectedMode {
                case .export:
                    let original = try export()
                    let protected = try await Task.detached(priority: .userInitiated) {
                        try NestBackupCodec.seal(original, password: key)
                    }.value
                    try Task.checkCancellation()
                    file = NestBackupDocument(data: protected)
                    mode = nil
                    saving = true
                case .restore(let url):
                    let opened = try await Task.detached(priority: .userInitiated) {
                        try NestBackupCodec.open(NestBackupCodec.readEnvelope(url), password: key)
                    }.value
                    try Task.checkCancellation()
                    guard let applyRestore else { return }
                    try applyRestore(opened)
                    mode = nil
                    notice = "sec_restore_done"
                case .verify(let url):
                    let opened = try await Task.detached(priority: .userInitiated) {
                        try NestBackupCodec.open(NestBackupCodec.readEnvelope(url), password: key)
                    }.value
                    try Task.checkCancellation()
                    try validate(opened)
                    mode = nil
                    notice = "sec_verify_done"
                }
            } catch is CancellationError {
                // No file export or data replacement happens after cancellation.
            } catch NestBackupError.authenticationFailed {
                notice = "backup_wrong"
            } catch NestBackupError.unsupportedVersion {
                notice = "backup_unsupported"
            } catch NestBackupError.unsupportedFormat {
                notice = "backup_unsupported"
            } catch NestBackupError.sizeLimit {
                notice = "backup_size"
            } catch {
                notice = selectedMode.isExport ? "sec_backup_failed" : selectedMode.isVerification ? "sec_verify_failed" : "sec_restore_failed"
            }
        }
    }
}

