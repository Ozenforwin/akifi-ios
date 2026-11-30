import SwiftUI

/// Period of the whole Analytics screen (tiles, cash flow, categories) —
/// the system segmented control (Liquid Glass on iOS 26). The periods are
/// calendar-based; see `AnalyticsPeriodMath`.
struct WidgetFilterView: View {
    @Binding var selectedPeriod: WidgetPeriod

    var body: some View {
        Picker(String(localized: "common.period"), selection: $selectedPeriod.withHaptic()) {
            ForEach(WidgetPeriod.allCases, id: \.self) { period in
                Text(period.label).tag(period)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}
