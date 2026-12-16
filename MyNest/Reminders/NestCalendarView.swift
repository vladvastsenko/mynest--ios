import SwiftUI

struct NestCalendarView: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @State private var date = Date()
    @State private var module: NestModule?
    @State private var edit: Draft?
    @State private var deletion: NestRecord?
    @State private var saveFailed = false
    @State private var authorizationError = false

    init(initialDate: Date = Date()) { _date = State(initialValue: initialDate) }

    private enum Draft: Identifiable {
        case fresh(Date)
        case existing(NestRecord)
        case source(NestAgendaEvent)
        var id: String {
            switch self {
            case .fresh: "new"
            case .existing(let record): record.id.uuidString
            case .source(let event): event.id
            }
        }
    }

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "NestAgenda") }
    private func moduleTitle(_ module: NestModule) -> String { t("agenda_module_" + module.rawValue) }
    private var events: [NestAgendaEvent] {
        let all = NestAgenda.events(from: store.records)
        guard let module else { return all }
        return all.filter { $0.module == module }
    }
    private var day: [NestAgendaEvent] { NestAgenda.agenda(events, on: date) }

    var body: some View {
        List {
            if commerce.canWork {
            Section {
                NestMonthPicker(selection: $date, events: events)
                Picker(t("all_modules"), selection: $module) {
                    Text(t("all_modules")).tag(NestModule?.none)
                    ForEach(NestModule.allCases.filter { $0 != .calendar }, id: \.self) {
                        Text(moduleTitle($0)).tag(Optional($0))
                    }
                }
            }
            Section {
                if day.isEmpty { Text(t("agenda_none")).foregroundStyle(.secondary) }
                ForEach(day) { event in
                    Button { open(event) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(event.title).foregroundStyle(.primary)
                            Text(timed(event)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        if !event.projected, let record = item(event) {
                            Button(role: .destructive) { deletion = record } label: { Label(t("delete"), systemImage: "trash") }
                        }
                    }
                }
            } header: {
                Text(date, format: .dateTime.weekday().day().month(.wide).year().locale(locale))
            }
            Section {
                Button(t("agenda_enable_notifications")) {
                    Task {
                        do {
                            if try await NestReminderScheduler.shared.requestAuthorization() {
                                await NestReminderScheduler.shared.reconcile(
                                    NestReminder.build(from: store.reminderRecords),
                                    message: t("calendar_reminder"),
                                    stockMessage: t("stock_alert")
                                )
                            } else { authorizationError = true }
                        } catch { authorizationError = true }
                    }
                }
            }
            } else {
                Section { Label(NestText.value("free_needs_internet", locale: locale), systemImage: "wifi.slash") }
            }
        }
        .navigationTitle(t("agenda_module_calendar"))
        .toolbar {
            Button { edit = .fresh(date) } label: { Label(t("add_event"), systemImage: "plus") }
                .accessibilityIdentifier("calendar.add")
                .disabled(!commerce.canWork)
        }
        .onChange(of: commerce.canWork) { _, allowed in
            if !allowed { edit = nil; deletion = nil }
        }
        .sheet(item: $edit) { draft in
            switch draft {
            case .fresh(let date): NestEventEditor(date: date)
            case .existing(let record): NestEventEditor(record: record)
            case .source(let event): NestEventEditor(source: event)
            }
        }
        .confirmationDialog(t("confirm_delete"), isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                            titleVisibility: .visible, presenting: deletion) { record in
            Button(t("delete"), role: .destructive) {
                guard commerce.canWork else { return }
                do { try store.delete(record); deletion = nil } catch { saveFailed = true }
            }.disabled(!commerce.canWork)
            Button(t("cancel"), role: .cancel) { deletion = nil }
        }
        .alert(t("agenda_save_failed"), isPresented: $saveFailed) { Button("OK", role: .cancel) {} }
        .alert(t("agenda_notifications_disabled"), isPresented: $authorizationError) { Button("OK", role: .cancel) {} }
    }

    private func item(_ event: NestAgendaEvent) -> NestRecord? {
        store.records.first { $0.module == .calendar && $0.id.uuidString == event.id }
    }
    private func open(_ event: NestAgendaEvent) {
        if event.projected { edit = .source(event) }
        else if let record = item(event) { edit = .existing(record) }
    }
    private func timed(_ event: NestAgendaEvent) -> String {
        let formatted = NestCivilTime.combine(date, clock: event.clock)?.formatted(.dateTime.hour().minute().locale(locale)) ?? event.clock
        let label = event.module.map(moduleTitle) ?? t("event_personal")
        return formatted + " · " + label
    }
}

private struct NestMonthPicker: View {
    @Environment(\.locale) private var locale
    @Binding var selection: Date
    let events: [NestAgendaEvent]
    private var cal: Calendar {
        var c = NestCivilTime.calendar()
        c.locale = locale
        return c
    }
    private var month: Date { cal.dateInterval(of: .month, for: selection)?.start ?? selection }
    private var leading: Int { (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7 }
    private var weekdays: [String] {
        (0..<7).map { cal.veryShortStandaloneWeekdaySymbols[($0 + cal.firstWeekday - 1) % 7] }
    }
    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "NestAgenda") }
    private func change(_ delta: Int) { if let next = cal.date(byAdding: .month, value: delta, to: month) { selection = next } }

    var body: some View {
        VStack {
            HStack {
                Button { change(-1) } label: { Image(systemName: "chevron.left").accessibilityLabel(t("previous_month")) }
                Spacer()
                Text(month, format: .dateTime.month(.wide).year().locale(locale)).font(.headline)
                Spacer()
                Button { change(1) } label: { Image(systemName: "chevron.right").accessibilityLabel(t("next_month")) }
            }
            .buttonStyle(.borderless)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 22), spacing: 2), count: 7), spacing: 6) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, value in Text(value).font(.caption).foregroundStyle(.secondary) }
                ForEach(0..<42, id: \.self) { i in
                    if let day = cal.date(byAdding: .day, value: i - leading, to: month), cal.isDate(day, equalTo: month, toGranularity: .month) {
                        let active = cal.isDate(day, inSameDayAs: selection)
                        let marked = !NestAgenda.agenda(events, on: day, in: cal).isEmpty
                        Button {
                            selection = day
                        } label: {
                            VStack(spacing: 2) {
                                Text(cal.component(.day, from: day).formatted(.number.locale(locale)))
                                Circle().frame(width: 4, height: 4).opacity(marked ? 1 : 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .background(active ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(day.formatted(.dateTime.weekday().day().month(.wide).year().locale(locale)))
                        .accessibilityAddTraits(active ? .isSelected : [])
                    } else { Color.clear.frame(height: 40).accessibilityHidden(true) }
                }
            }
        }
    }
}

private struct NestEventEditor: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let record: NestRecord?
    let source: NestAgendaEvent?
    @State private var title: String
    @State private var note: String
    @State private var date: Date
    @State private var time: Date
    @State private var module: NestModule?
    @State private var linkedID: UUID?
    @State private var recurrence: NestRecurrence
    @State private var offsets: String
    @State private var saveFailed = false

    init(date: Date = Date(), record: NestRecord? = nil, source: NestAgendaEvent? = nil) {
        self.record = record
        self.source = source
        let fields = record?.fields ?? [:]
        let day = (source?.day ?? fields["eventDate"]).flatMap { NestCivilTime.day($0) } ?? date
        _title = State(initialValue: source?.title ?? record?.title ?? "")
        _note = State(initialValue: record?.notes ?? "")
        _date = State(initialValue: day)
        _time = State(initialValue: NestCivilTime.combine(day, clock: source?.clock ?? fields["eventTime"] ?? "09:00") ?? day)
        _module = State(initialValue: fields["categoryModule"].flatMap(NestModule.init(rawValue:)))
        _linkedID = State(initialValue: fields["linkedID"].flatMap(UUID.init(uuidString:)))
        _recurrence = State(initialValue: fields["recurrence"].flatMap(NestRecurrence.init(rawValue:)) ?? .none)
        _offsets = State(initialValue: source?.offsets.map(String.init).joined(separator: ",") ?? fields["offsets"] ?? "0")
    }

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "NestAgenda") }
    private var links: [NestRecord] {
        guard let module else { return [] }
        return store.records.filter { $0.module == module && $0.fields["parentID"] == nil }
    }
    private var valid: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && NestCivilTime.offsets(offsets) != nil }

    var body: some View {
        NavigationStack {
            Form {
                if source != nil {
                    Text(title).font(.headline)
                    Text(t("source_event_hint")).font(.footnote)
                    if let sourceID = source?.sourceID, let selected = store.records.first(where: { $0.id == sourceID }) {
                        LabeledContent(t("link_record"), value: selected.title)
                    }
                } else {
                    TextField(t("agenda_title"), text: $title).accessibilityIdentifier("calendar.editor.title")
                    DatePicker(t("event_date"), selection: $date, displayedComponents: .date)
                    Picker(t("all_modules"), selection: $module) {
                        Text(t("event_personal")).tag(NestModule?.none)
                        ForEach(NestModule.allCases.filter { $0 != .calendar }, id: \.self) {
                            Text(t("agenda_module_" + $0.rawValue)).tag(Optional($0))
                        }
                    }
                    .onChange(of: module) { _ in linkedID = nil }
                    if !links.isEmpty {
                        Picker(t("link_record"), selection: $linkedID) {
                            Text(t("no_link")).tag(UUID?.none)
                            ForEach(links) { Text($0.title).tag(Optional($0.id)) }
                        }
                    }
                    Picker(t("agenda_repeat"), selection: $recurrence) {
                        ForEach(NestRecurrence.allCases, id: \.self) { Text(t($0.titleKey)).tag($0) }
                    }
                    TextField(t("agenda_notes"), text: $note, axis: .vertical)
                }
                DatePicker(t("event_time"), selection: $time, displayedComponents: .hourAndMinute)
                TextField(t("reminder_minutes"), text: $offsets).keyboardType(.numbersAndPunctuation)
                Text(t("reminder_hint")).font(.caption).foregroundStyle(.secondary)
                if let source, let override = store.records.first(where: { $0.fields["sourceID"] == source.id }) {
                    Button(t("agenda_reset_reminders"), role: .destructive) {
                        guard commerce.canWork else { return }
                        do { try store.delete(override); dismiss() } catch { saveFailed = true }
                    }.disabled(!commerce.canWork)
                }
            }
            .disabled(!commerce.canWork)
            .navigationTitle(t("agenda_module_calendar"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(t("save"), action: save).disabled(!valid || !commerce.canWork).accessibilityIdentifier("calendar.editor.save") }
            }
            .alert(t("agenda_save_failed"), isPresented: $saveFailed) { Button("OK", role: .cancel) {} }
        }
    }

    private func save() {
        guard commerce.canWork, let values = NestCivilTime.offsets(offsets) else { return }
        let existingOverride = source.flatMap { event in store.records.first { $0.fields["sourceID"] == event.id } }
        var result = record ?? existingOverride ?? NestRecord(module: .calendar, title: title)
        result.title = source == nil ? title.trimmingCharacters(in: .whitespacesAndNewlines) : "sourceOverride"
        result.notes = note
        result.fields["eventTime"] = NestCivilTime.clock(time)
        result.fields["offsets"] = values.map(String.init).joined(separator: ",")
        if let source {
            result.fields["kind"] = "sourceOverride"
            result.fields["sourceID"] = source.id
        } else {
            result.fields["eventDate"] = NestCivilTime.key(date)
            result.fields["categoryModule"] = module?.rawValue
            result.fields["linkedID"] = linkedID?.uuidString
            result.fields["recurrence"] = recurrence.rawValue
        }
        do { try store.upsert(result); dismiss() } catch { saveFailed = true }
    }
}

struct NestTodayAgenda: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    var body: some View {
        let now = Date()
        let agenda = NestAgenda.agenda(NestAgenda.events(from: store.records), on: now)
        if !agenda.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(NestText.value("event_today", locale: locale, table: "NestAgenda")).font(.headline)
                ForEach(agenda) { event in
                    HStack {
                        Text(NestCivilTime.combine(now, clock: event.clock)?.formatted(.dateTime.hour().minute().locale(locale)) ?? event.clock)
                            .foregroundStyle(.secondary)
                        Text(event.title)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


struct NestCalendarRoute: Hashable { let date: Date }

struct NestHomeCalendar: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @State private var date = Date()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: NestCalendarRoute(date: date)) {
                Label(NestText.value("agenda_module_calendar", locale: locale, table: "NestAgenda"), systemImage: "calendar")
                    .font(.headline)
            }
            .accessibilityIdentifier("calendar.home.open")
            if commerce.canWork {
                NestTodayAgenda()
                NestMonthPicker(selection: $date, events: NestAgenda.events(from: store.records))
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
