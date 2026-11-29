import SwiftUI

/// Settings → «Экспорт»: the period's presets (UX audit 2026-11-29: two
/// bare date pickers, one month back by default).
enum ExportPeriod: String, CaseIterable, Identifiable, Sendable {
    case thisMonth, lastMonth, thisYear, all, custom

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .thisMonth: "export.preset.thisMonth"
        case .lastMonth: "export.preset.lastMonth"
        case .thisYear: "export.preset.thisYear"
        case .all: "export.preset.all"
        case .custom: "export.preset.custom"
        }
    }

    /// First and last day of the preset (both included), nil for «Свои
    /// даты». «Всё время» starts at the oldest operation (today without
    /// any).
    func range(now: Date, calendar: Calendar, earliest: Date?) -> (start: Date, end: Date)? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .thisMonth:
            guard let start = calendar.dateInterval(of: .month, for: today)?.start else { return nil }
            return (start, today)
        case .lastMonth:
            guard let thisMonth = calendar.dateInterval(of: .month, for: today),
                  let previous = calendar.dateInterval(of: .month, for: thisMonth.start.addingTimeInterval(-1)),
                  let lastDay = calendar.date(byAdding: .day, value: -1, to: previous.end) else { return nil }
            return (previous.start, lastDay)
        case .thisYear:
            guard let start = calendar.dateInterval(of: .year, for: today)?.start else { return nil }
            return (start, today)
        case .all:
            return (min(earliest.map(calendar.startOfDay) ?? today, today), today)
        case .custom:
            return nil
        }
    }

    /// The preset these days are, else `.custom` (the user moved a date).
    static func matching(start: Date, end: Date, now: Date, calendar: Calendar, earliest: Date?) -> ExportPeriod {
        let day = { (date: Date) in calendar.dateComponents([.year, .month, .day], from: date) }
        for preset in allCases where preset != .custom {
            if let range = preset.range(now: now, calendar: calendar, earliest: earliest),
               day(range.start) == day(start), day(range.end) == day(end) {
                return preset
            }
        }
        return .custom
    }
}

struct ExportView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var period: ExportPeriod = .thisMonth
    @State private var startDate = Date()
    @State private var endDate = Date()
    @State private var didSetInitialRange = false
    @State private var selectedAccountId: String?
    @State private var exportURL: URL?
    @State private var showShareSheet = false
    @State private var isExporting = false
    @State private var exportError: String?

    private var dataStore: DataStore { appViewModel.dataStore }

    private var filteredTransactions: [Transaction] {
        Self.filter(dataStore.transactions, from: startDate, to: endDate, accountId: selectedAccountId)
    }

    /// The oldest operation's day — where «Всё время» starts.
    private var earliestDate: Date? {
        dataStore.transactions
            .map { String($0.date.prefix(10)) }
            .min()
            .flatMap { AppDateFormatters.isoDate.date(from: $0) }
    }

    /// Transactions whose local day lies in the picked days, both ends
    /// included. Compared as `yyyy-MM-dd` strings: the pickers return the
    /// current time of day, so `txMidnight < startDate` used to drop the
    /// whole "From" day.
    static func filter(
        _ transactions: [Transaction],
        from start: Date,
        to end: Date,
        accountId: String?
    ) -> [Transaction] {
        let fromDay = AppDateFormatters.isoDate.string(from: min(start, end))
        let toDay = AppDateFormatters.isoDate.string(from: max(start, end))
        return transactions.filter { tx in
            let day = String(tx.date.prefix(10))
            guard day >= fromDay, day <= toDay else { return false }
            if let accountId, tx.accountId != accountId { return false }
            return true
        }
    }

    var body: some View {
        Form {
            Section(String(localized: "export.period")) {
                Picker(String(localized: "export.preset"), selection: $period.withHaptic()) {
                    ForEach(ExportPeriod.allCases) { preset in
                        Text(String(localized: String.LocalizationValue(preset.titleKey))).tag(preset)
                    }
                }
                .pickerStyle(.menu)
                DatePicker(String(localized: "export.from"), selection: $startDate, displayedComponents: .date)
                DatePicker(String(localized: "export.to"), selection: $endDate, displayedComponents: .date)
            }

            Section(String(localized: "export.account")) {
                Picker(String(localized: "export.account"), selection: $selectedAccountId) {
                    Text(String(localized: "export.allAccounts")).tag(nil as String?)
                    ForEach(dataStore.accounts) { account in
                        Text("\(account.icon) \(account.name)").tag(account.id as String?)
                    }
                }
            }

            Section {
                LabeledContent(String(localized: "export.transactionsToExport")) {
                    Text("\(filteredTransactions.count)")
                        .monospacedDigit()
                }
            }

            Section {
                Button {
                    exportCSV()
                } label: {
                    Group {
                        if isExporting {
                            ProgressView()
                        } else {
                            Label(String(localized: "export.exportCSV"), systemImage: "square.and.arrow.up")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(filteredTransactions.isEmpty || isExporting)
            }
        }
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "settings.export"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !didSetInitialRange else { return }
            didSetInitialRange = true
            applyPreset(period)
        }
        .onChange(of: period) { _, preset in
            applyPreset(preset)
        }
        // A date moved by hand turns the preset into «Свои даты».
        .onChange(of: [startDate, endDate]) { _, dates in
            period = ExportPeriod.matching(
                start: dates[0], end: dates[1], now: Date(), calendar: .current, earliest: earliestDate
            )
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = exportURL {
                ShareSheet(activityItems: [url])
            }
        }
        .alert(
            String(localized: "export.error.title"),
            isPresented: .init(get: { exportError != nil }, set: { if !$0 { exportError = nil } })
        ) {
            Button(String(localized: "common.ok")) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private func applyPreset(_ preset: ExportPeriod) {
        guard let range = preset.range(now: Date(), calendar: .current, earliest: earliestDate) else { return }
        startDate = range.start
        endDate = range.end
    }

    private func exportCSV() {
        isExporting = true
        defer { isExporting = false }

        let csv = CSVExporter.export(
            transactions: filteredTransactions,
            categories: dataStore.categories,
            accounts: dataStore.allAccounts  // names every row's account, debts included
        )

        let fileName = "akifi_export_\(AppDateFormatters.isoDate.string(from: Date())).csv"
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        do {
            try csv.write(to: tempURL, atomically: true, encoding: .utf8)
            exportURL = tempURL
            showShareSheet = true
            AnalyticsService.logExportCSV()
        } catch {
            // The file could not be written (no space, sandbox): say so
            // instead of doing nothing.
            AppLogger.data.error("CSV export write failed: \(error.localizedDescription)")
            HapticManager.error()
            exportError = error.localizedDescription
        }
    }
}

// MARK: - Share Sheet

struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
