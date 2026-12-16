import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import QuickLook

private struct HouseholdDraft: Identifiable {
    var record: NestRecord
    var parent: NestRecord?
    var completion: NestRecord?
    var id: UUID { record.id }
}

struct HouseholdModuleView: View {
    let module: NestModule
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @State private var draft: HouseholdDraft?
    @State private var selected: UUID?
    @State private var deleting: NestRecord?
    @State private var category = ""
    @State private var query = ""
    @State private var error: String?
    @State private var categories = false
    @State private var upgrade = false
    @State private var export: HouseholdPreview?

    private var records: [NestRecord] { store.records(in: module) }
    private var roots: [NestRecord] { records.filter { $0.householdKind == "record" } }
    private var categoriesList: [String] {
        Array(Set(roots.map { $0.h("category") } + records.filter { $0.householdKind == "assetCategory" }.map(\.title)))
            .filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        List {
            if !categoriesList.isEmpty {
                Picker(t("Category"), selection: $category) {
                    Text(t("All categories")).tag("")
                    ForEach(categoriesList, id: \.self) { Text($0).tag($0) }
                }
            }
            if visible.isEmpty {
                ContentUnavailableView(t("No records"), systemImage: "tray")
            }
            if module == .belongings, !roots.isEmpty {
                Button { makeExport() } label: { Label(t("Export inventory PDF"), systemImage: "square.and.arrow.up") }
            }
            if module == .maintenance {
                let rootIDs = Set(roots.map { $0.id.uuidString })
                let history = records.filter { $0.householdKind == "careLog" && !rootIDs.contains($0.h("parentID")) }
                if !history.isEmpty {
                    Section(t("Completed work")) {
                        ForEach(history) { row in
                            Button { draft = HouseholdDraft(record: row) } label: { listRow(row) }.buttonStyle(.plain)
                                .swipeActions { Button(role: .destructive) { deleting = row } label: { Label(t("Delete"), systemImage: "trash") } }
                        }
                    }
                }
            }
            ForEach(visible) { row in
                Button {
                    if [.medicine].contains(module) { draft = HouseholdDraft(record: row) }
                    else { selected = row.id }
                } label: { listRow(row) }
                .buttonStyle(.plain)
                .swipeActions {
                    Button(role: .destructive) { deleting = row } label: { Label(t("Delete"), systemImage: "trash") }
                    Button { draft = HouseholdDraft(record: row) } label: { Label(t("Edit"), systemImage: "pencil") }
                }
                .accessibilityLabel(Text(row.title))
                .accessibilityIdentifier("household-record-" + row.id.uuidString)
            }
        }
        .navigationTitle(t(HouseholdSchema.title(module)))
        .searchable(text: $query, prompt: Text(t("Search records")))
        .toolbar {
            if module == .stock {
                ToolbarItem(placement: .topBarTrailing) {
                    NestCaptureButton(kind: .barcode) { result in
                        guard !result.barcode.isEmpty else { return }
                        if let found = roots.first(where: { $0.h("barcode") == result.barcode }) {
                            category = ""; query = ""; selected = found.id
                        } else {
                            var product = HouseholdSchema.newRoot(.stock)
                            product.fields["barcode"] = result.barcode
                            draft = HouseholdDraft(record: product)
                        }
                    }
                }
            }
            if module == .belongings {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { categories = true } label: { Label(t("Categories"), systemImage: "tag") }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { draft = HouseholdDraft(record: HouseholdSchema.newRoot(module)) } label: {
                    Label(t("Add"), systemImage: "plus")
                }.accessibilityIdentifier("household-add")
            }
        }
        .sheet(item: $draft) { item in HouseholdRecordForm(draft: item) }
        .sheet(isPresented: $categories) { HouseholdCategoriesView() }
        .sheet(isPresented: $upgrade) { NestCommercePlans() }
        .sheet(item: $export) { HouseholdExportSheet(url: $0.url) }
        .navigationDestination(item: $selected) { id in HouseholdDetail(module: module, id: id) }
        .confirmationDialog(t("Delete this record?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { row in
            Button(t("Delete"), role: .destructive) { remove(row) }
        } message: { row in if row.module != .maintenance && row.householdKind == "record" { Text(t("This also removes its linked history.")) } }
        .alert(t("Could not save"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(t("OK")) { error = nil }
        } message: { Text(error ?? "") }
    }

    private var visible: [NestRecord] {
        roots.filter { row in
            (category.isEmpty || row.h("category") == category) && (query.isEmpty ||
             ([row.title, row.notes] + Array(row.fields.values)).contains { $0.localizedCaseInsensitiveContains(query) })
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func listRow(_ row: NestRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(row.title).font(.headline)
            if module == .stock {
                let quantity = HouseholdRules.total(row, records)
                let low = quantity < ((try? HouseholdRules.quantity(row.h("minimum"))) ?? 0)
                Text("\(quantity.formatted(.number.locale(locale))) \(row.h("unit"))")
                    .foregroundStyle(low ? Color.orange : Color.secondary)
                if low { Label(t("Below minimum"), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            } else {
                let subtitle = ["category", "model", "dueDate", "expires", "species"].map { row.h($0) }.first { !$0.isEmpty }
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private func makeExport() {
        guard commerce.isPremium else { upgrade = true; return }
        do {
            export = HouseholdPreview(url: try HouseholdPDF.make(title: t("Export inventory PDF"), records: roots, associated: records,
                documents: store.records(in: .documents), attachmentURL: store.url(for:), locale: locale))
        } catch { self.error = t("The change could not be saved.") }
    }

    private func remove(_ row: NestRecord) {
        let linked = HouseholdRules.children(of: row, records).filter { row.module != .maintenance || $0.householdKind != "careLog" }
        let docs = row.module == .belongings ? store.records(in: .documents).compactMap { document -> NestRecord? in
            var related = HouseholdRules.documentLinkIDs(document)
            guard related.remove(row.id.uuidString) != nil else { return nil }
            var changed = document
            changed.fields["linkedItems"] = related.sorted().joined(separator: ",")
            return changed
        } : []
        do { try store.transact(upserting: docs, deleting: linked + [row]) }
        catch { self.error = t("The change could not be saved.") }
        deleting = nil
    }

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "Household") }
}

private struct HouseholdDetail: View {
    let module: NestModule
    let id: UUID
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @State private var draft: HouseholdDraft?
    @State private var deleting: NestRecord?
    @State private var error: String?
    @State private var preview: HouseholdPreview?
    @State private var showLinks = false
    @State private var upgrade = false
    @State private var export: HouseholdPreview?
    @State private var notice = false

    private var rows: [NestRecord] { store.records(in: module) }
    private var root: NestRecord? { rows.first { $0.id == id } }

    var body: some View {
        Group {
            if let row = root {
                List {
                    Section {
                        ForEach(HouseholdSchema.fields(row)) { field in
                            let value = display(row, field)
                            if !value.isEmpty { LabeledContent(t(field.label), value: value) }
                        }
                        if !row.notes.isEmpty { Text(row.notes) }
                        if let amount = row.amount { LabeledContent(t("Cost"), value: amount.formatted(.currency(code: row.currency ?? "EUR").locale(locale))) }
                        let linked = linkedDocuments(row)
                        ForEach(linked) { doc in
                            if let first = doc.attachments.first {
                                Button { preview = HouseholdPreview(url: store.url(for: first)) } label: { Label(doc.title, systemImage: "doc") }
                            }
                        }
                        ForEach(row.attachments, id: \.id) { attachment in
                            Button { preview = HouseholdPreview(url: store.url(for: attachment)) } label: {
                                Label(attachment.filename, systemImage: "paperclip")
                            }
                        }
                    }
                    if [.belongings, .transport].contains(module) {
                        Button { showLinks = true } label: { Label(t("Link documents"), systemImage: "link") }
                    }
                    if module == .transport {
                        transportSummary(row)
                        Button { makeExport(row) } label: { Label(t("Export transport PDF"), systemImage: "square.and.arrow.up") }
                    }
                    if module == .stock { stockSummary(row) }
                    ForEach(groups(row), id: \.kind) { group in
                        childGroup(group, row: row)
                    }
                    if module == .stock {
                        Button { open("stockConsume", row) } label: { Label(t("Use stock"), systemImage: "minus.circle") }
                    }
                    if module == .maintenance, row.householdIsActive {
                        Button { open("careLog", row, completing: row) } label: { Label(t("Mark complete"), systemImage: "checkmark.circle") }
                    }
                }
                .navigationTitle(row.title)
                .toolbar { Button(t("Edit")) { draft = HouseholdDraft(record: row) }.accessibilityIdentifier("household-edit") }
                .sheet(isPresented: $showLinks) { HouseholdDocumentLinks(record: row) }
            } else {
                ContentUnavailableView(t("This record is no longer available."), systemImage: "tray")
            }
        }
        .sheet(item: $draft) { item in HouseholdRecordForm(draft: item) }
        .sheet(item: $preview) { item in HouseholdQuickLook(url: item.url) }
        .sheet(item: $export) { HouseholdExportSheet(url: $0.url) }
        .sheet(isPresented: $upgrade) { NestCommercePlans() }
        .alert(t("Added to shopping"), isPresented: $notice) { Button(t("OK")) {} }
        .confirmationDialog(t("Delete this record?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { row in
            Button(t("Delete"), role: .destructive) {
                do { try store.delete(row) } catch { self.error = t("The change could not be saved.") }
                deleting = nil
            }
        }
        .alert(t("Could not save"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(t("OK")) { error = nil }
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private func childGroup(_ group: ChildGroup, row: NestRecord) -> some View {
        Section(t(group.title)) {
            let children = HouseholdRules.children(of: row, rows).filter { $0.householdKind == group.kind }.sorted {
                let a = $0.h("date").isEmpty ? $0.h("dueDate") : $0.h("date")
                let b = $1.h("date").isEmpty ? $1.h("dueDate") : $1.h("date")
                return a == b ? $0.createdAt > $1.createdAt : a > b
            }
            ForEach(children) { child in
                VStack(alignment: .leading, spacing: 5) {
                    Group {
                        if group.readOnly { childText(child, group: group) }
                        else {
                            Button { draft = HouseholdDraft(record: child, parent: row) } label: { childText(child, group: group) }
                                .buttonStyle(.plain)
                        }
                    }
                    if group.kind == "careMaterial", let product = store.records(in: .stock).first(where: { $0.id.uuidString == child.h("productID") }),
                       let required = try? HouseholdRules.quantity(child.h("quantity"), positive: true),
                       required > HouseholdRules.total(product, store.records(in: .stock)) {
                        Button(t("Add shortage to shopping list")) { addShortage(product, required: required) }.buttonStyle(.borderless)
                    }
                    if group.kind == "vehiclePlan" {
                        Button(t("Mark complete")) { open("vehicleLog", row, completing: child) }
                            .buttonStyle(.borderless)
                    }
                }
                .swipeActions {
                    if !group.readOnly { Button(role: .destructive) { deleting = child } label: { Label(t("Delete"), systemImage: "trash") } }
                }
            }
            if let add = group.add { Button { open(group.kind, row) } label: { Label(t(add), systemImage: "plus") } }
        }
    }

    private func childText(_ child: NestRecord, group: ChildGroup) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            let material = store.records(in: .stock).first { $0.id.uuidString == child.h("productID") }?.title
            Text(material ?? (["stockMovement", "stockBatch"].contains(group.kind) ? child.h("quantity") : child.title))
            let info = ["date", "received", "expires", "dueDate", "endsOn", "nextDate", "km", "dueKm", "materialsUsed"].compactMap {
                child.h($0).isEmpty ? nil : child.h($0)
            }.joined(separator: " · ")
            if !info.isEmpty { Text(info).font(.caption).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private struct ChildGroup {
        let kind: String
        let title: String
        let add: String?
        var readOnly = false
    }

    private func groups(_ row: NestRecord) -> [ChildGroup] {
        switch module {
        case .belongings: [.init(kind: "warranty", title: "Warranties", add: "Add warranty")]
        case .transport: [.init(kind: "vehiclePlan", title: "Scheduled maintenance", add: "Add plan"), .init(kind: "vehicleLog", title: "Vehicle history", add: "Add log")]
        case .stock: [.init(kind: "stockBatch", title: "Stock batches", add: "Receive stock", readOnly: true), .init(kind: "stockMovement", title: "Stock movements", add: nil, readOnly: true)]
        case .maintenance: [.init(kind: "careMaterial", title: "Materials", add: "Add material"), .init(kind: "careLog", title: "Completed work", add: "Add history")]
        case .pets: [.init(kind: "petRecord", title: "Pet records", add: "Add pet record")]
        default: []
        }
    }

    @ViewBuilder private func transportSummary(_ row: NestRecord) -> some View {
        let history = HouseholdRules.children(of: row, rows)
        let odometer = history.compactMap { Int($0.h("km")) }.max()
        let fuel = HouseholdRules.fuelConsumption(history, type: "fuel")
        let electricity = HouseholdRules.fuelConsumption(history, type: "charge")
        if odometer != nil || fuel != nil || electricity != nil {
            Section(t("Statistics")) {
                if let odometer { LabeledContent(t("Odometer (km)"), value: odometer.formatted(.number.locale(locale))) }
                if let fuel { LabeledContent(t("Fuel (L/100 km)"), value: fuel.formatted(.number.precision(.fractionLength(2)).locale(locale))) }
                if let electricity { LabeledContent(t("Charge (kWh/100 km)"), value: electricity.formatted(.number.precision(.fractionLength(2)).locale(locale))) }
            }
        }
    }

    @ViewBuilder private func stockSummary(_ row: NestRecord) -> some View {
        let positive = HouseholdRules.total(row, rows)
        let minimum = (try? HouseholdRules.quantity(row.h("minimum"))) ?? 0
        Section(t("Quantity")) {
            Text(positive.formatted(.number.locale(locale)) + " " + row.h("unit"))
            if positive < minimum {
                Button(t("Add shortage to shopping list")) { addShortage(row, required: minimum) }
            }
            if commerce.isPremium {
                let result = HouseholdRules.estimatedDepletion(row, rows)
                let hint = result.flatMap(HouseholdRules.date)?.formatted(.dateTime.year().month().day().locale(locale)) ?? t("Not enough history yet")
                LabeledContent(t("Estimated stock depletion"), value: hint)
            } else {
                Button(t("Estimated stock depletion") + " · Premium") { upgrade = true }
            }
        }
    }

    private func addShortage(_ product: NestRecord, required: Decimal) {
        guard let change = HouseholdRules.shoppingShortage(product: product, required: required,
            stock: store.records(in: .stock), shopping: store.records(in: .shopping)) else { return }
        do { try store.transact(upserting: [change.upsert], deleting: change.delete); notice = true }
        catch { self.error = t("The change could not be saved.") }
    }

    private func makeExport(_ row: NestRecord) {
        guard commerce.isPremium else { upgrade = true; return }
        do {
            export = HouseholdPreview(url: try HouseholdPDF.make(title: t("Export transport PDF"), records: [row], associated: rows,
                attachmentURL: store.url(for:), locale: locale))
        } catch { self.error = t("The change could not be saved.") }
    }

    private func linkedDocuments(_ row: NestRecord) -> [NestRecord] {
        let ids = Set(row.h("documentIDs").split(separator: ",").map(String.init))
        return store.records(in: .documents).filter {
            ids.contains($0.id.uuidString) || (row.module == .belongings && HouseholdRules.documentLinkIDs($0).contains(row.id.uuidString))
        }
    }

    private func display(_ row: NestRecord, _ field: HouseholdField) -> String {
        let value = row.h(field.id)
        if value.isEmpty { return "" }
        switch field.control {
        case let .link(module): return store.records(in: module).first { $0.id.uuidString == value }?.title ?? ""
        case .toggle: return t(value == "true" ? "Yes" : "No")
        case .options: return t(value)
        case .date: return HouseholdRules.date(value)?.formatted(.dateTime.year().month().day().locale(locale)) ?? value
        default: return value
        }
    }

    private func open(_ kind: String, _ row: NestRecord, completing: NestRecord? = nil) {
        var record = HouseholdSchema.newChild(kind, row)
        if let completing {
            record.title = completing.title
            if kind == "vehicleLog" { record.fields["type"] = completing.h("type") }
        }
        draft = HouseholdDraft(record: record, parent: row, completion: completing)
    }

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "Household") }
}

private struct HouseholdExportSheet: View {
    let url: URL
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            HouseholdQuickLook(url: url)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(t("Close")) { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { ShareLink(item: url) { Label(t("Share PDF"), systemImage: "square.and.arrow.up") } }
                }
        }.onDisappear { HouseholdPDF.discard(url) }
    }
    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "Household") }
}

private struct HouseholdPreview: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct HouseholdQuickLook: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let view = QLPreviewController()
        view.dataSource = context.coordinator
        return view
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}

private struct HouseholdRecordForm: View {
    let source: HouseholdDraft
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NestRecord
    @State private var costText: String
    @State private var staged: [NestAttachment] = []
    @State private var photo: PhotosPickerItem?
    @State private var preview: HouseholdPreview?
    @State private var imported = false
    @State private var error: String?
    @State private var consumeMaterials = false
    @State private var formOpen = true

    init(draft: HouseholdDraft) {
        source = draft
        _draft = State(initialValue: draft.record)
        _costText = State(initialValue: draft.record.amount.map(HouseholdRules.number) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if showsTitle { TextField(t("Name"), text: $draft.title).accessibilityIdentifier("household-name") }
                    if draft.module == .maintenance && draft.householdKind == "record" &&
                        !store.records(in: .maintenance).contains(where: { $0.id == draft.id }) {
                        Menu(t("Templates")) {
                            ForEach(["filter", "service", "repair", "Cleaning", "Seasonal work", "Periodic check"], id: \.self) { template in
                                Button(t(template)) { draft.title = t(template) }
                            }
                        }
                    }
                    if draft.householdKind == "warranty" {
                        Text(t("Commercial warranty is separate from statutory consumer rights.")).font(.footnote)
                    }
                    ForEach(HouseholdSchema.fields(draft)) { field in editor(field) }
                    capture
                    if draft.householdKind != "stockConsume" && draft.householdKind != "careMaterial" {
                        TextField(t("Notes"), text: $draft.notes, axis: .vertical)
                    }
                    if source.completion != nil, draft.householdKind == "careLog" {
                        Toggle(t("Use listed materials from stock"), isOn: $consumeMaterials)
                    }
                }
                if HouseholdSchema.hasCosts(draft) { costs }
                if allowsAttachments { attachments }
            }
            .navigationTitle(t("Record"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("Save"), action: save).accessibilityIdentifier("household-save")
                }
            }
            .alert(t("Could not save"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(t("OK")) { error = nil }
            } message: { Text(error ?? "") }
            .sheet(item: $preview) { item in HouseholdQuickLook(url: item.url) }
            .fileImporter(isPresented: $imported, allowedContentTypes: [.image, .pdf]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let type = UTType(filenameExtension: url.pathExtension) ?? .data
                    guard type.conforms(to: .image) || type == .pdf else { throw HouseholdRules.Problem.details }
                    add(try store.importAttachment(from: url, contentType: type.identifier))
                } catch { failure(error) }
            }
            .onChange(of: photo) { _, selected in
                guard let selected else { return }
                Task { @MainActor in
                    do {
                        guard let data = try await selected.loadTransferable(type: Data.self),
                              data.count <= 100 * 1024 * 1024 else { throw HouseholdRules.Problem.details }
                        guard formOpen else { return }
                        let type = selected.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                            .appendingPathExtension(type.preferredFilenameExtension ?? "jpg")
                        defer { try? FileManager.default.removeItem(at: temp) }
                        try data.write(to: temp, options: [.atomic, .completeFileProtection])
                        add(try store.importAttachment(from: temp, contentType: type.identifier))
                    } catch { failure(error) }
                    photo = nil
                }
            }
            .onDisappear {
                formOpen = false
                for attachment in staged { try? store.discardUnreferencedAttachment(attachment) }
            }
        }
    }

    private var allowsAttachments: Bool { !["stockMovement", "stockBatch", "stockConsume", "careMaterial", "vehiclePlan", "warranty"].contains(draft.householdKind) }
    private var showsTitle: Bool { !["stockBatch", "stockConsume", "careMaterial"].contains(draft.householdKind) }

    @ViewBuilder private var capture: some View {
        if draft.module == .belongings, draft.householdKind == "record" {
            NestCaptureButton(kind: .label) { result in
                let value = result.serialNumber
                if !value.isEmpty { draft.fields["serialNumber"] = value }
                if !result.model.isEmpty { draft.fields["model"] = result.model }
                if let image = result.photo {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
                    defer { try? FileManager.default.removeItem(at: url) }
                    try image.write(to: url, options: [.atomic, .completeFileProtection])
                    add(try store.importAttachment(from: url, contentType: UTType.jpeg.identifier))
                }
            }
        }
        if draft.module == .stock, draft.householdKind == "record" {
            NestCaptureButton(kind: .barcode) { result in
                let value = result.barcode
                if !value.isEmpty { draft.fields["barcode"] = value }
            }
        }
        if draft.householdKind == "vehicleLog" {
            NestCaptureButton(kind: .label) { result in
                if let value = HouseholdRules.odometerCandidate(result.text) { draft.fields["km"] = value }
                else { error = t("No unambiguous odometer reading was found.") }
            }
        }
    }

    @ViewBuilder private func editor(_ field: HouseholdField) -> some View {
        switch field.control {
        case .date:
            if field.required {
                DatePicker(t(field.label), selection: dateBinding(field.id), displayedComponents: .date)
            } else {
                Toggle(t(field.label), isOn: Binding(get: { !draft.h(field.id).isEmpty }, set: { draft.fields[field.id] = $0 ? HouseholdRules.today : "" }))
                if !draft.h(field.id).isEmpty { DatePicker(t(field.label), selection: dateBinding(field.id), displayedComponents: .date) }
            }
        case .number:
            TextField(t(field.label), text: textBinding(field.id)).keyboardType(.decimalPad)
        case .toggle:
            Toggle(t(field.label), isOn: Binding(get: { draft.h(field.id) == "true" }, set: { draft.fields[field.id] = $0 ? "true" : "false" }))
        case let .options(options):
            Picker(t(field.label), selection: textBinding(field.id)) {
                if draft.h(field.id).isEmpty { Text(t("None")).tag("") }
                ForEach(options, id: \.self) { Text(t($0)).tag($0) }
            }
        case let .link(module):
            let options = store.records(in: module).filter { $0.householdKind == "record" }
            Picker(t(field.label), selection: textBinding(field.id)) {
                Text(t("None")).tag("")
                ForEach(options) { Text($0.title).tag($0.id.uuidString) }
            }
        case .text:
            TextField(t(field.label), text: textBinding(field.id)).autocorrectionDisabled(["barcode", "serialNumber", "vin", "times"].contains(field.id))
            if field.id == "category" {
                let names = Set(store.records(in: draft.module).compactMap { row -> String? in
                    if row.householdKind == "assetCategory" { return row.title }
                    let name = row.h("category")
                    return name.isEmpty ? nil : name
                }).sorted()
                if !names.isEmpty {
                    Menu(t("Choose existing category")) {
                        ForEach(names, id: \.self) { name in Button(name) { draft.fields["category"] = name } }
                    }
                }
            }
        }
    }

    private var costs: some View {
        Section(t("Cost")) {
            TextField(t("Amount"), text: $costText).keyboardType(.decimalPad)
            Picker(t("Currency"), selection: Binding(get: { draft.currency ?? store.settings.currency }, set: { draft.currency = $0 })) {
                ForEach(Locale.commonISOCurrencyCodes.sorted(), id: \.self) { code in Text(code).tag(code) }
            }
            Toggle(t("Add to expenses"), isOn: $draft.addToExpenses)
        }
    }

    private var attachments: some View {
        Section(t("Photos and documents")) {
            PhotosPicker(selection: $photo, matching: .images) { Label(t("Choose photo"), systemImage: "photo") }
            Button { imported = true } label: { Label(t("Import file"), systemImage: "doc.badge.plus") }
            ForEach(draft.attachments, id: \.id) { attachment in
                HStack {
                    Button { preview = HouseholdPreview(url: store.url(for: attachment)) } label: { Text(attachment.filename) }
                        .buttonStyle(.borderless)
                    Spacer()
                    Button(role: .destructive) { draft.attachments.removeAll { $0.id == attachment.id } } label: {
                        Image(systemName: "minus.circle").accessibilityLabel(t("Remove attachment"))
                    }.buttonStyle(.borderless)
                }
            }
        }
    }

    private func textBinding(_ key: String) -> Binding<String> {
        Binding(get: { draft.h(key) }, set: {
            draft.fields[key] = $0
            if draft.householdKind == "record" && draft.module == .maintenance && !$0.isEmpty {
                if key == "repeatMonths" { draft.fields["repeatDays"] = "" }
                if key == "repeatDays" { draft.fields["repeatMonths"] = "" }
            }
        })
    }

    private func dateBinding(_ key: String) -> Binding<Date> {
        Binding(get: { HouseholdRules.date(draft.h(key)) ?? Date() }, set: { draft.fields[key] = HouseholdRules.iso($0) })
    }

    private func add(_ attachment: NestAttachment) { staged.append(attachment); draft.attachments.append(attachment) }

    private func save() {
        do {
            var row = draft
            row.title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            row.fields = row.fields.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            row.notes = row.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let entries = store.records(in: row.module)
            if let parent = source.parent, !entries.contains(where: { $0.id == parent.id }) { throw HouseholdRules.Problem.missing }
            if row.householdKind == "warranty" && row.h("endsOn").isEmpty {
                guard let purchase = source.parent?.h("purchased"), let months = Int(row.h("months")), (0...1200).contains(months),
                      let end = HouseholdRules.adding(.month, months, to: purchase) else { throw HouseholdRules.Problem.date }
                row.fields["endsOn"] = end
            }
            try HouseholdSchema.validate(row, siblings: entries)
            if !costText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                row.amount = try HouseholdRules.quantity(costText)
                row.currency = row.currency ?? store.settings.currency
                if row.addToExpenses {
                    row.fields["paidOn"] = [row.h("purchased"), row.h("date"), row.h("paidOn"), HouseholdRules.today].first { !$0.isEmpty }
                    if !row.h("category").isEmpty { row.fields["finance.category"] = row.h("category") }
                }
            } else {
                row.amount = nil; row.addToExpenses = false
            }
            var upserts = [row]
            var deletes: [NestRecord] = []
            if let parent = source.parent, row.householdKind == "stockBatch" {
                let movement = HouseholdRules.movement(product: parent, batch: row, date: row.h("received"),
                                                       delta: try HouseholdRules.quantity(row.h("quantity"), positive: true))
                upserts.append(movement)
            } else if let parent = source.parent, row.householdKind == "stockConsume" {
                upserts = try HouseholdRules.consume(parent, quantity: row.h("quantity"), date: row.h("date"), records: entries)
            } else if row.householdKind == "careMaterial", let parent = source.parent {
                let products = store.records(in: .stock)
                guard products.contains(where: { $0.id.uuidString == row.h("productID") && $0.householdKind == "record" }) else { throw HouseholdRules.Problem.missing }
                if let existing = HouseholdRules.children(of: parent, entries).first(where: {
                    $0.householdKind == "careMaterial" && $0.id != row.id && $0.h("productID") == row.h("productID")
                }) { deletes.append(existing) }
            }
            if let previous = source.completion {
                guard let current = entries.first(where: { $0.id == previous.id }),
                      current.updatedAt == previous.updatedAt else { throw HouseholdRules.Problem.missing }
                if row.householdKind == "vehicleLog" {
                    try completeVehicle(row, plan: current, upserts: &upserts, deletes: &deletes)
                } else if row.householdKind == "careLog" {
                    try completeCare(&row, plan: current, rows: entries, upserts: &upserts)
                }
            }
            try store.transact(upserting: upserts, deleting: deletes)
            for value in source.record.attachments where !row.attachments.contains(where: { $0.id == value.id }) {
                try? store.discardUnreferencedAttachment(value)
            }
            dismiss()
        } catch { failure(error) }
    }

    private func completeVehicle(_ row: NestRecord, plan: NestRecord, upserts: inout [NestRecord], deletes: inout [NestRecord]) throws {
        guard row.h("type") == plan.h("type") else { throw HouseholdRules.Problem.details }
        var next = plan
        next.fields["dueDate"] = Int(plan.h("repeatMonths")).flatMap { HouseholdRules.adding(.month, $0, to: row.h("date")) } ?? ""
        if let repeatKm = Int(plan.h("repeatKm")) {
            guard let km = Int(row.h("km")), (0...100_000_000).contains(km + repeatKm) else { throw HouseholdRules.Problem.odometer }
            next.fields["dueKm"] = String(km + repeatKm)
        } else { next.fields["dueKm"] = "" }
        if next.h("dueDate").isEmpty && next.h("dueKm").isEmpty { deletes.append(plan) }
        else { upserts.append(next) }
    }

    private func completeCare(_ row: inout NestRecord, plan: NestRecord, rows: [NestRecord], upserts: inout [NestRecord]) throws {
        guard plan.householdIsActive else { throw HouseholdRules.Problem.details }
        var next = plan
        if let days = Int(plan.h("repeatDays")), let date = HouseholdRules.adding(.day, days, to: row.h("date")) { next.fields["dueDate"] = date }
        else if let months = Int(plan.h("repeatMonths")), let date = HouseholdRules.adding(.month, months, to: row.h("date")) { next.fields["dueDate"] = date }
        else { next.fields["active"] = "false" }
        if consumeMaterials {
            var stock = store.records(in: .stock)
            var usage: [String] = []
            for material in HouseholdRules.children(of: plan, rows) where material.householdKind == "careMaterial" {
                guard let product = stock.first(where: { $0.id.uuidString == material.h("productID") }) else { throw HouseholdRules.Problem.missing }
                let changes = try HouseholdRules.consume(product, quantity: material.h("quantity"), date: row.h("date"), records: stock)
                for change in changes {
                    stock.removeAll { $0.id == change.id }
                    stock.append(change)
                    upserts.removeAll { $0.id == change.id }
                    upserts.append(change)
                }
                usage.append(product.title + " · " + material.h("quantity") + " " + product.h("unit"))
            }
            row.fields["materialsUsed"] = usage.joined(separator: "\n")
            upserts[0] = row
        }
        upserts.append(next)
    }

    private func failure(_ reason: Error) {
        if let typed = reason as? HouseholdRules.Problem { error = t(typed.rawValue) }
        else { error = t("The change could not be saved.") }
    }

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "Household") }
}

private struct HouseholdDocumentLinks: View {
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var IDs: Set<String>
    @State private var error = false
    @State private var loaded = false
    let record: NestRecord

    init(record: NestRecord) {
        self.record = record
        _IDs = State(initialValue: Set(record.h("documentIDs").split(separator: ",").map(String.init)))
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.records(in: .documents).filter { $0.householdKind == "record" }) { document in
                    Toggle(document.title, isOn: Binding(get: { IDs.contains(document.id.uuidString) }, set: {
                        if $0 { IDs.insert(document.id.uuidString) } else { IDs.remove(document.id.uuidString) }
                    }))
                }
            }.navigationTitle(t("Link documents"))
                .onAppear {
                    guard !loaded else { return }
                    loaded = true
                    if record.module == .belongings {
                        IDs.formUnion(store.records(in: .documents).filter {
                            HouseholdRules.documentLinkIDs($0).contains(record.id.uuidString)
                        }.map { $0.id.uuidString })
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(t("Cancel")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(t("Save")) {
                            guard var row = store.records(in: record.module).first(where: { $0.id == record.id }) else { error = true; return }
                            do {
                                if row.module == .belongings {
                                    row.fields.removeValue(forKey: "documentIDs")
                                    let changes = store.records(in: .documents).compactMap { document -> NestRecord? in
                                        var related = HouseholdRules.documentLinkIDs(document)
                                        let wasLinked = related.contains(row.id.uuidString)
                                        let shouldLink = IDs.contains(document.id.uuidString)
                                        guard wasLinked != shouldLink else { return nil }
                                        if shouldLink { related.insert(row.id.uuidString) } else { related.remove(row.id.uuidString) }
                                        var updated = document
                                        updated.fields["linkedItems"] = related.sorted().joined(separator: ",")
                                        return updated
                                    }
                                    try store.transact(upserting: changes + [row], deleting: [])
                                } else {
                                    row.fields["documentIDs"] = IDs.sorted().joined(separator: ",")
                                    try store.upsert(row)
                                }
                                dismiss()
                            } catch { self.error = true }
                        }
                    }
                }
                .alert(t("Could not save"), isPresented: $error) { Button(t("OK")) {} }
        }
    }

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "Household") }
}

private struct HouseholdCategoriesView: View {
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var editing: String?
    @State private var deleting: String?
    @State private var name = ""
    @State private var showEditor = false
    @State private var error: String?

    private var rows: [NestRecord] { store.records(in: .belongings) }
    private var names: [String] { Set(rows.map { $0.householdKind == "assetCategory" ? $0.title : $0.h("category") }).filter { !$0.isEmpty }.sorted() }

    var body: some View {
        NavigationStack {
            List(names, id: \.self) { category in
                Button(category) { editing = category; name = category; showEditor = true }
                    .swipeActions { Button(role: .destructive) { deleting = category } label: { Label(t("Delete"), systemImage: "trash") } }
            }
            .navigationTitle(t("Categories"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("Close")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button(t("Add")) { editing = nil; name = ""; showEditor = true } }
            }
            .alert(t("Category"), isPresented: $showEditor) {
                TextField(t("Name"), text: $name)
                Button(t("Cancel"), role: .cancel) {}
                Button(t("Save")) { update(old: editing, new: name) }
            }
            .confirmationDialog(t("Delete this category?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { old in
                Button(t("Delete"), role: .destructive) { update(old: old, new: nil); deleting = nil }
            } message: { _ in Text(t("The items in this category will not be deleted.")) }
            .alert(t("Could not save"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(t("OK")) { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private func update(old: String?, new: String?) {
        let revised = new?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let revised, revised.isEmpty || revised.count > 100 || names.contains(where: {
            $0 != old && $0.caseInsensitiveCompare(revised) == .orderedSame
        }) { error = t("Enter a unique category name."); return }
        let existing = rows.filter { $0.householdKind == "assetCategory" && $0.title == old }
        var changes: [NestRecord] = []
        if let revised {
            var category = existing.first ?? NestRecord(module: .belongings, title: revised)
            category.title = revised
            category.fields["kind"] = "assetCategory"
            changes.append(category)
        }
        if let old {
            changes += rows.filter { $0.householdKind == "record" && $0.h("category") == old }.map { row in
                var changed = row; changed.fields["category"] = revised ?? ""; return changed
            }
        }
        do { try store.transact(upserting: changes, deleting: revised == nil ? existing : []) }
        catch { self.error = t("The change could not be saved.") }
    }

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "Household") }
}
