import SwiftUI
import WidgetKit

/// Settings → «Виджеты» (2026-11-29): the daily norm, which accounts it
/// counts, the widgets' currency and Lock Screen privacy — with a live
/// preview drawn by the widget's own views. Per device (App Group
/// defaults); every change rewrites the snapshot and reloads the widgets.
struct WidgetSettingsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var settings = WidgetSettings.load()
    @State private var previewSize: PreviewSize = .medium
    @State private var preview: SharedSnapshot?
    @State private var autoFooter = ""
    /// «Своя сумма» as typed (major units).
    @State private var customText = ""
    @FocusState private var amountFocused: Bool

    enum PreviewSize: String, CaseIterable, Identifiable {
        case medium, large
        var id: String { rawValue }
    }

    private enum Mode: String, CaseIterable, Identifiable {
        case auto, budget, custom
        var id: String { rawValue }
        var titleKey: String {
            switch self {
            case .auto: "widgets.norm.auto"
            case .budget: "widgets.norm.budget"
            case .custom: "widgets.norm.custom"
            }
        }
    }

    private var dataStore: DataStore { appViewModel.dataStore }
    private var baseCurrency: Currency { appViewModel.currencyManager.dataCurrency }
    private var activeBudgets: [Budget] { dataStore.budgets.filter(\.isActive) }

    /// The base currency first, then the user's active currencies.
    private var currencyChoices: [String] {
        var codes = [baseCurrency.code]
        for code in UserCurrencyPreferences.shared.activeCodes where !codes.contains(code) {
            codes.append(code)
        }
        return codes
    }

    var body: some View {
        Form {
            previewSection
            normSection
            accountsSection
            currencySection
            Section {
                Toggle(String(localized: "widgets.lock.hide"), isOn: $settings.hideAmountsOnLockScreen.withHaptic(.light))
            } footer: {
                Text(String(localized: "widgets.lock.footer"))
            }
        }
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "settings.widgets"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if amountFocused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(String(localized: "common.done")) { amountFocused = false }
                }
            }
        }
        .onAppear {
            if case .custom(let amount, _) = settings.norm {
                customText = Self.majorText(amount)
            }
            refresh()
        }
        .onChange(of: settings) { _, newValue in
            apply(newValue)
        }
    }

    // MARK: - Preview

    private var previewSection: some View {
        Section {
            Picker(String(localized: "widgets.preview"), selection: $previewSize.withHaptic()) {
                Text(String(localized: "widgets.preview.medium")).tag(PreviewSize.medium)
                Text(String(localized: "widgets.preview.large")).tag(PreviewSize.large)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if let preview {
                WidgetPreview(snapshot: preview, size: previewSize)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
        } header: {
            Text(String(localized: "widgets.preview"))
        }
    }

    // MARK: - Norm

    private var mode: Binding<Mode> {
        Binding(
            get: {
                switch settings.norm {
                case .auto: .auto
                case .budget: .budget
                case .custom: .custom
                }
            },
            set: { newMode in
                switch newMode {
                case .auto:
                    settings.norm = .auto
                case .budget:
                    if case .budget = settings.norm { return }
                    settings.norm = .budget(id: activeBudgets.first?.id ?? "")
                case .custom:
                    if case .custom = settings.norm { return }
                    let amount = Self.minor(from: customText) ?? 0
                    settings.norm = .custom(amount: amount, currency: settings.currency ?? baseCurrency.code)
                }
            }
        )
    }

    private var normSection: some View {
        Section {
            Picker(String(localized: "widgets.norm.title"), selection: mode.withHaptic()) {
                ForEach(Mode.allCases) { mode in
                    Text(String(localized: String.LocalizationValue(mode.titleKey))).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch settings.norm {
            case .auto:
                EmptyView()
            case .budget(let id):
                if activeBudgets.isEmpty {
                    Text(String(localized: "widgets.norm.budget.none"))
                        .foregroundStyle(.secondary)
                } else {
                    Picker(String(localized: "widgets.norm.budget"), selection: Binding(
                        get: { id },
                        set: { settings.norm = .budget(id: $0) }
                    )) {
                        ForEach(activeBudgets) { budget in
                            Text(verbatim: budgetTitle(budget)).tag(budget.id)
                        }
                    }
                    .pickerStyle(.menu)
                }
            case .custom(_, let currency):
                HStack {
                    Text(String(localized: "widgets.norm.custom.amount"))
                    Spacer(minLength: 12)
                    TextField("0", text: $customText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .focused($amountFocused)
                        .frame(maxWidth: 160)
                        .onChange(of: customText) { _, text in
                            settings.norm = .custom(amount: Self.minor(from: text) ?? 0, currency: currency)
                        }
                }
                Picker(String(localized: "widgets.currency.label"), selection: Binding(
                    get: { currency },
                    set: { settings.norm = .custom(amount: Self.minor(from: customText) ?? 0, currency: $0) }
                )) {
                    ForEach(currencyChoices, id: \.self) { code in
                        Text(verbatim: Self.currencyTitle(code)).tag(code)
                    }
                }
                .pickerStyle(.menu)
            }
        } header: {
            Text(String(localized: "widgets.norm.title"))
        } footer: {
            Text(normFooter)
        }
    }

    private var normFooter: String {
        switch settings.norm {
        case .auto: autoFooter
        case .budget: String(localized: "widgets.norm.footer.budget")
        case .custom: String(localized: "widgets.norm.footer.custom")
        }
    }

    private func budgetTitle(_ budget: Budget) -> String {
        let code = BudgetMath.budgetCurrency(for: budget, currencyContext: dataStore.currencyContext)
        let symbol = Currency(code: code)?.symbol ?? code
        return "\(budget.name) · \(symbol)"
    }

    // MARK: - Accounts

    private var accountsSection: some View {
        Section {
            Toggle(String(localized: "widgets.accounts.all"), isOn: Binding(
                get: { settings.accountIds == nil },
                set: { all in
                    HapticManager.light()
                    settings.accountIds = all ? nil : dataStore.accounts.map(\.id)
                }
            ))
            if let selected = settings.accountIds {
                ForEach(dataStore.accounts) { account in
                    let isOn = selected.contains(account.id)
                    Button {
                        HapticManager.selection()
                        var ids = selected
                        if isOn { ids.removeAll { $0 == account.id } } else { ids.append(account.id) }
                        settings.accountIds = ids
                    } label: {
                        HStack(spacing: 12) {
                            EntityIcon(account.icon, hex: account.color)
                                .accessibilityHidden(true)
                            Text(account.name)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            Text(Currency(code: account.currency)?.symbol ?? account.currency)
                                .foregroundStyle(.secondary)
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isOn ? Color.accent : .secondary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        } header: {
            Text(String(localized: "settings.section.accounts"))
        } footer: {
            Text(String(localized: "widgets.accounts.footer"))
        }
    }

    // MARK: - Currency

    private var currencySection: some View {
        Section {
            Picker(String(localized: "widgets.currency.title"), selection: Binding(
                get: { settings.currency ?? baseCurrency.code },
                set: { settings.currency = $0 == baseCurrency.code ? nil : $0 }
            ).withHaptic()) {
                ForEach(currencyChoices, id: \.self) { code in
                    Text(verbatim: code == baseCurrency.code
                         ? String(format: String(localized: "widgets.currency.base %@"), Self.currencyTitle(code))
                         : Self.currencyTitle(code))
                        .tag(code)
                }
            }
            .pickerStyle(.menu)
        } footer: {
            Text(String(localized: "widgets.currency.footer"))
        }
    }

    // MARK: - Apply

    private func apply(_ newValue: WidgetSettings) {
        newValue.save()
        SharedSnapshotWriter.write(dataStore: dataStore, currencyManager: appViewModel.currencyManager)
        WidgetCenter.shared.reloadAllTimelines()
        refresh()
    }

    /// The preview snapshot and «Авто»'s explanation for the current settings.
    private func refresh() {
        let currencyManager = appViewModel.currencyManager
        let snapshot = SharedSnapshotWriter.buildSnapshot(
            dataStore: dataStore, currencyManager: currencyManager, settings: settings
        )
        preview = snapshot
        autoFooter = Self.autoExplanation(
            dataStore: dataStore, settings: settings, snapshot: snapshot, fallbackCurrency: baseCurrency.code
        )
    }

    /// Where «Авто» gets its number right now.
    static func autoExplanation(
        dataStore: DataStore, settings: WidgetSettings, snapshot: SharedSnapshot, fallbackCurrency: String
    ) -> String {
        let rule = String(localized: "widgets.norm.footer.auto")
        let input = SharedSnapshotWriter.normInput(
            dataStore: dataStore, settings: settings, currency: snapshot.baseCurrency,
            fallbackCurrency: fallbackCurrency, now: Date()
        )
        if let overall = DailyNorm.overallBudget(input.budgets, context: input.currencyContext) {
            return rule + " " + String(format: String(localized: "widgets.norm.footer.auto.budget %@"), overall.budget.name)
        }
        if let average = DailyNorm.averageDaily(input) {
            let money = WidgetMoney.format(average, symbol: snapshot.baseCurrencySymbol, decimals: snapshot.baseCurrencyDecimals)
            return rule + " " + String(format: String(localized: "widgets.norm.footer.auto.average %@"), money)
        }
        return rule + " " + String(localized: "widgets.norm.footer.auto.none")
    }

    // MARK: - Amount text

    /// «12 500,50» → 1 250 050 (minor units ×100); nil for nothing / junk.
    static func minor(from text: String, locale: Locale = .current) -> Int64? {
        let cleaned = text
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")), value >= 0 else {
            return nil
        }
        var minor = value * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &minor, 0, .plain)
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    /// 1 250 050 → «12500.5».
    static func majorText(_ minor: Int64) -> String {
        let value = Decimal(minor) / 100
        return NSDecimalNumber(decimal: value).stringValue
    }

    static func currencyTitle(_ code: String) -> String {
        let currency = Currency(code: code)
        return "\(currency?.symbol ?? code) \(code)"
    }
}

/// The medium / large «Сегодня» widget as the Home Screen draws it, from
/// a snapshot — the widget's own views, not a mock.
struct WidgetPreview: View {
    let snapshot: SharedSnapshot
    let size: WidgetSettingsView.PreviewSize

    var body: some View {
        let now = Date()
        let day = AkiDay(snapshot: snapshot, now: now)
        let mood = AkiMoodResolver.mood(for: day, on: .limit)
        Group {
            switch size {
            case .medium:
                AkiTodayMediumView(snapshot: snapshot, day: day, renderingMode: .fullColor)
                    .frame(width: 338, height: 158)
            case .large:
                AkiTodayLargeView(snapshot: snapshot, day: day, date: now, renderingMode: .fullColor)
                    .frame(width: 338, height: 354)
            }
        }
        .background(AkiBackground(palette: AkiPalette.palette(mood)))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .akiPastelContent(.fullColor)
        // A picture of the widget: its links don't fire in here.
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(String(localized: "widgets.preview")))
    }
}
