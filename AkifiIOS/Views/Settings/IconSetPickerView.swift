import SwiftUI
import WidgetKit

/// Settings → «Иконки»: emoji or one of the drawn sets (`IconSet`), each
/// shown on the user's own categories.
struct IconSetPickerView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @AppStorage(IconSet.storageKey, store: WidgetSettings.defaults) private var selected: IconSet = .emoji
    @ScaledMetric(relativeTo: .body) private var tileSide: CGFloat = 40

    var body: some View {
        let samples = Self.samples(from: appViewModel.dataStore.displayCategories)
        List {
            Section {
                ForEach(IconSet.allCases) { set in
                    Button {
                        select(set)
                    } label: {
                        row(set, samples: samples)
                    }
                    .accessibilityAddTraits(set == selected ? .isSelected : [])
                }
            } footer: {
                Text(String(localized: "settings.icons.footer"))
            }
        }
        .navigationTitle(String(localized: "settings.icons"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ set: IconSet, samples: [Sample]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: String.LocalizationValue(set.titleKey)))
                    .foregroundStyle(Color.primary)
                Spacer()
                if set == selected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accent)
                }
            }
            // As many as the width takes, evenly — never a second line.
            ViewThatFits(in: .horizontal) {
                ForEach(Array(stride(from: samples.count, through: 2, by: -1)), id: \.self) { count in
                    tiles(samples.prefix(count))
                }
            }
            .environment(\.iconSet, set)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func tiles(_ samples: ArraySlice<Sample>) -> some View {
        HStack(spacing: 0) {
            ForEach(samples) { sample in
                if sample.id != samples.first?.id { Spacer(minLength: 8) }
                EntityIconTile(sample.icon, ink: .colored(sample.hex), side: tileSide)
            }
        }
    }

    private func select(_ set: IconSet) {
        guard set != selected else { return }
        HapticManager.selection()
        selected = set
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Samples

    struct Sample: Identifiable, Equatable {
        let icon: String
        let hex: String
        var id: String { icon }
    }

    /// The user's own categories — one per icon the sets can draw — then
    /// common ones up to `count`.
    nonisolated static func samples(from categories: [Category], count: Int = 6) -> [Sample] {
        let own = categories.filter { IconSet.key(for: $0.icon) != nil }.map { Sample(icon: $0.icon, hex: $0.color) }
        let common = [
            Sample(icon: "🛒", hex: "#F472B6"), Sample(icon: "☕", hex: "#FB923C"), Sample(icon: "🚗", hex: "#60A5FA"),
            Sample(icon: "🏠", hex: "#A78BFA"), Sample(icon: "💊", hex: "#4ADE80"), Sample(icon: "🎬", hex: "#FBBF24"),
        ]
        var seen = Set<String>()
        return Array((own + common).filter { seen.insert(IconSet.key(for: $0.icon) ?? $0.icon).inserted }.prefix(count))
    }
}

/// The Settings row; shows the set in use.
struct IconSetRow: View {
    @AppStorage(IconSet.storageKey, store: WidgetSettings.defaults) private var selected: IconSet = .emoji

    var body: some View {
        NavigationLink {
            IconSetPickerView()
        } label: {
            SettingsRow(
                icon: "paintpalette.fill", color: .purple, title: String(localized: "settings.icons"),
                value: String(localized: String.LocalizationValue(selected.titleKey))
            )
        }
    }
}

/// Gives every screen the chosen icon set — applied once, at the root.
struct IconSetRoot: ViewModifier {
    @AppStorage(IconSet.storageKey, store: WidgetSettings.defaults) private var selected: IconSet = .emoji

    func body(content: Content) -> some View {
        content.environment(\.iconSet, selected)
    }
}
