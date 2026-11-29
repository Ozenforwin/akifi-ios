#if DEBUG
import SwiftUI

/// DEBUG-only «Пересчёт цен» for screenshots: the simulator has no camera,
/// so a drawn shelf of Vietnamese price tags stands in for it and says where
/// each line of text is — the real `PriceTagReader`, plates and panel run
/// on top.
///
/// | `-AkifiUIHarnessSweep` | State |
/// |---|---|
/// | `priceScan` | prices in view, nothing tapped |
/// | `priceScanSelected` | a price tapped: the panel with «Записать расход» |
/// | `priceScanDenied` | no camera permission |
enum UIHarnessPriceScan {
    struct Tag {
        let title: String
        let price: String
        let note: String
        /// Centre in fractions of the screen.
        let center: CGPoint
    }

    static let tags: [Tag] = [
        Tag(title: "Cà phê sữa đá", price: "29.000đ", note: "HSD 12/2026", center: CGPoint(x: 0.29, y: 0.2)),
        Tag(title: "Bánh mì thịt", price: "25K", note: "1 ổ", center: CGPoint(x: 0.72, y: 0.27)),
        Tag(title: "Phở bò tái", price: "45.000", note: "Tô lớn 500ml", center: CGPoint(x: 0.3, y: 0.45)),
        Tag(title: "Nước dừa", price: "15.000 ₫", note: "330ml", center: CGPoint(x: 0.71, y: 0.52)),
    ]

    static let tagSize = CGSize(width: 156, height: 100)

    static func tagRect(_ tag: Tag, in size: CGSize) -> CGRect {
        CGRect(
            x: tag.center.x * size.width - tagSize.width / 2,
            y: tag.center.y * size.height - tagSize.height / 2,
            width: tagSize.width,
            height: tagSize.height
        )
    }

    /// What the scanner would report: each tag's three lines.
    static func items(in size: CGSize) -> [PriceScanRawItem] {
        tags.enumerated().flatMap { index, tag -> [PriceScanRawItem] in
            let r = tagRect(tag, in: size)
            return [
                PriceScanRawItem(id: "tag\(index)-title", text: tag.title, rect: CGRect(x: r.minX + 12, y: r.minY + 10, width: 120, height: 16)),
                PriceScanRawItem(id: "tag\(index)-price", text: tag.price, rect: CGRect(x: r.minX + 12, y: r.minY + 30, width: 128, height: 38)),
                PriceScanRawItem(id: "tag\(index)-note", text: tag.note, rect: CGRect(x: r.minX + 12, y: r.minY + 74, width: 110, height: 14)),
            ]
        }
    }

    static func preview(for screen: UIHarnessSweepScreen) -> PriceScanPreview {
        PriceScanPreview(
            access: screen == .priceScanDenied ? .denied : .ready,
            scene: AnyView(Shelf()),
            items: items(in:),
            selectsFirst: screen == .priceScanSelected
        )
    }

    /// Rates of 2026-11-29, quoted now.
    static let rates: [String: Double] = ["USD": 1, "RUB": 81.6, "VND": 26_350, "EUR": 0.86, "THB": 32.4]

    /// A shelf with the tags, drawn where `items(in:)` says they are.
    private struct Shelf: View {
        var body: some View {
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    LinearGradient(
                        colors: [Color(red: 0.36, green: 0.27, blue: 0.2), Color(red: 0.16, green: 0.12, blue: 0.1)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    ForEach(Array(UIHarnessPriceScan.tags.enumerated()), id: \.offset) { _, tag in
                        let rect = UIHarnessPriceScan.tagRect(tag, in: proxy.size)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tag.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.black.opacity(0.7))
                            Text(tag.price)
                                .font(.system(size: 30, weight: .heavy))
                                .foregroundStyle(Color(red: 0.8, green: 0.1, blue: 0.1))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Text(tag.note)
                                .font(.system(size: 11))
                                .foregroundStyle(.black.opacity(0.5))
                        }
                        .padding(12)
                        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 1, green: 0.96, blue: 0.7)))
                        .offset(x: rect.minX, y: rect.minY)
                    }
                }
            }
        }
    }
}

/// A price camera state of `UIHarnessSweepScreen` over the tabs.
struct UIHarnessPriceScanScreen: View {
    let screen: UIHarnessSweepScreen
    @Environment(AppViewModel.self) private var app
    @State private var shown = false

    var body: some View {
        MainTabView()
            .fullScreenCover(isPresented: $shown) {
                PriceScanView(preview: UIHarnessPriceScan.preview(for: screen))
            }
            .task {
                let now = Date()
                app.currencyManager.apply(FXRateSnapshot(
                    rates: UIHarnessPriceScan.rates,
                    quotedAt: UIHarnessPriceScan.rates.mapValues { _ in now }
                ))
                UserDefaults.standard.set("VND", forKey: PriceScanDefaults.fromKey)
                UserDefaults.standard.set(TimeZone.current.identifier, forKey: PriceScanDefaults.fromZoneKey)
                UserDefaults.standard.removeObject(forKey: PriceScanDefaults.toKey)
                try? await Task.sleep(for: .seconds(0.8))
                shown = true
            }
    }
}
#endif
