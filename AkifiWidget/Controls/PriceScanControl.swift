import AppIntents
import SwiftUI
import WidgetKit

/// Control Center / Lock Screen / Action button control: one tap opens
/// Akifi's price camera («Пересчёт цен»), which shows tag prices in the
/// user's currency — the button for a shop abroad.
struct PriceScanControl: ControlWidget {
    static let kind = "ru.akifi.app.widget.priceScan"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenPriceScanIntent()) {
                Label {
                    Text(LocalizedStringResource("control.priceScan.label", defaultValue: "Цены"))
                } icon: {
                    Image(systemName: "dollarsign.arrow.circlepath")
                }
            }
        }
        .displayName(LocalizedStringResource("control.priceScan.displayName", defaultValue: "Пересчёт цен"))
        .description(LocalizedStringResource("control.priceScan.description", defaultValue: "Камера показывает цены в вашей валюте"))
    }
}
