import SwiftUI

/// Settings → «Финансы» → «Итоги»: the switches on their own screen.
struct TotalsSettingsView: View {
    var body: some View {
        List {
            TotalsSettingsSection(showsHeader: false)
        }
        .listStyle(.insetGrouped)
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "totals.section"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings → «Итоги»: what the totals add up and how they read. Each switch
/// is applied at once — the store rebuilds its month totals, the formatter
/// rounds — and changes only totals, never a balance, budget or row.
struct TotalsSettingsSection: View {
    @Environment(AppViewModel.self) private var appViewModel
    @AppStorage(TotalsRules.roundKey) private var roundTotals = false
    @AppStorage(TotalsRules.netKey) private var showNet = false
    @AppStorage(TotalsRules.transfersKey) private var transfersCount = false
    @AppStorage(TotalsRules.debtsKey) private var debtsCount = false
    /// Off on the screen of its own, whose title already says «Итоги».
    var showsHeader = true

    var body: some View {
        // Each switch says what it does in its own second line — no footer
        // (Vladimir: a note about «как раньше» is noise for a new user).
        Section {
            toggle($showNet, icon: "sum", title: "totals.setting.net", hint: "totals.setting.net.hint")
            toggle($transfersCount, icon: "arrow.left.arrow.right", title: "totals.setting.transfers", hint: "totals.setting.transfers.hint")
            toggle($debtsCount, icon: "person.2.fill", title: "totals.setting.debts", hint: "totals.setting.debts.hint")
            // ₽, ₫, ฿… are already whole everywhere: only a currency with
            // cents has anything to round.
            if appViewModel.currencyManager.selectedCurrency.decimals > 0 {
                toggle($roundTotals, icon: "equal.circle.fill", title: "totals.setting.round", hint: "totals.setting.round.hint")
            }
        } header: {
            if showsHeader {
                Text(String(localized: "totals.section"))
            }
        }
        .onChange(of: [roundTotals, showNet, transfersCount, debtsCount]) {
            apply()
        }
    }

    private func toggle(_ value: Binding<Bool>, icon: String, title: String, hint: String) -> some View {
        Toggle(isOn: value.withHaptic(.light)) {
            HStack(spacing: 12) {
                SettingsIconTile(systemName: icon, color: .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: String.LocalizationValue(title)))
                    Text(String(localized: String.LocalizationValue(hint)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func apply() {
        let rules = TotalsRules.load()
        appViewModel.currencyManager.roundTotals = rules.roundTotals
        appViewModel.dataStore.totalsRules = rules
    }
}
