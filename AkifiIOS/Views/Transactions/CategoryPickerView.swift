import SwiftUI

/// Settings → «Вид категорий»: how category pickers lay the categories out
/// (the full form's «Категория» and the «Все» picker of quick entry).
/// 1.6.0 removed the setting together with the old «+» flow; 1.6.1 brings
/// it back with all three layouts (Vladimir, 2026-11-28: «если нажать
/// „Подробнее“, категории видно всё равно», «круга не вижу»). The key is
/// the old one, so a choice made before 1.6 comes back.
enum CategoryLayout: String, CaseIterable, Identifiable, Sendable {
    case wheel, grid, list

    static let storageKey = "categoryLayout"

    var id: String { rawValue }

    var titleKey: String { "categoryLayout.\(rawValue)" }
}

/// «Кольцо»: up to `pageSize` categories around a circle, a page each,
/// swiped sideways — the pre-1.6 wheel. Pure, unit-tested.
enum CategoryWheelLayout {
    static let pageSize = 8
    static let radius: CGFloat = 124

    static func pageCount(_ count: Int) -> Int {
        max((count + pageSize - 1) / pageSize, 1)
    }

    /// The categories of page `page`.
    static func page<T>(_ page: Int, of items: [T]) -> ArraySlice<T> {
        let start = page * pageSize
        guard start < items.count else { return [] }
        return items[start..<min(start + pageSize, items.count)]
    }

    /// Offsets from the centre, the first at 12 o'clock, clockwise.
    static func positions(count: Int, radius: CGFloat = radius) -> [CGPoint] {
        guard count > 0 else { return [] }
        let start = -CGFloat.pi / 2
        return (0..<count).map { i in
            let angle = start + 2 * .pi * CGFloat(i) / CGFloat(count)
            return CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        }
    }
}

/// One category as a list row: icon, name, a checkmark when chosen.
struct CategoryListRow: View {
    let category: Category
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Text(category.icon)
                    .font(.title3)
                    .frame(width: 36, height: 36)
                    .background(Color(hex: category.color).opacity(isSelected ? 0.25 : 0.12), in: Circle())
                Text(category.name)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color(hex: category.color))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct CategoryPickerView: View {
    let categories: [Category]
    let transactionType: TransactionType
    @Binding var selectedCategoryId: String?
    @Environment(\.dismiss) private var dismiss
    @AppStorage(CategoryLayout.storageKey) private var layout: CategoryLayout = .grid
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var tileSize: CGFloat = 56
    @State private var wheelPage = 0
    /// Drives the wheel's staggered entrance.
    @State private var wheelShown = false

    /// The wheel's names don't fit accessibility text sizes around a
    /// circle — the list reads them in full.
    private var effectiveLayout: CategoryLayout {
        layout == .wheel && dynamicTypeSize.isAccessibilitySize ? .list : layout
    }

    private var filteredCategories: [Category] {
        categories.filter { $0.type.rawValue == transactionType.rawValue }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(String(localized: "category.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "common.close")) { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button(String(localized: "transaction.noCategory")) {
                            selectedCategoryId = nil
                            dismiss()
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch effectiveLayout {
        case .wheel:
            wheel
        case .list:
            List(filteredCategories) { category in
                CategoryListRow(category: category, isSelected: selectedCategoryId == category.id) {
                    HapticManager.selection()
                    selectedCategoryId = category.id
                    dismiss()
                }
            }
        case .grid:
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 16) {
                    ForEach(filteredCategories) { category in
                        Button {
                            HapticManager.selection()
                            selectedCategoryId = category.id
                            dismiss()
                        } label: {
                            VStack(spacing: 6) {
                                Text(category.icon)
                                    .font(.title)
                                    .frame(width: tileSize, height: tileSize)
                                    .background(
                                        selectedCategoryId == category.id
                                            ? Color(hex: category.color).opacity(0.25)
                                            : Color(hex: category.color).opacity(0.1)
                                    )
                                    .clipShape(Circle())
                                    .overlay {
                                        if selectedCategoryId == category.id {
                                            Circle().stroke(Color(hex: category.color), lineWidth: 2)
                                        }
                                    }

                                Text(category.name)
                                    .font(.caption2)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(category.name)
                        .accessibilityAddTraits(selectedCategoryId == category.id ? .isSelected : [])
                    }
                }
                .padding()
            }
        }
    }

    // MARK: Wheel

    /// «Кольцо» (Vladimir: «верни кольцо и добавь туда анимацию»): the
    /// categories fly out from the centre one after another around the
    /// circle on a spring; swiping to another page replays it.
    private var wheel: some View {
        let pages = CategoryWheelLayout.pageCount(filteredCategories.count)
        return VStack(spacing: 8) {
            Spacer(minLength: 0)
            // A tick per page the user swipes to (not when it opens on
            // the current category's page).
            TabView(selection: $wheelPage.withHaptic()) {
                ForEach(0..<pages, id: \.self) { page in
                    CategoryWheelPage(
                        categories: Array(CategoryWheelLayout.page(page, of: filteredCategories)),
                        selectedCategoryId: selectedCategoryId,
                        isShown: wheelShown && wheelPage == page,
                        reduceMotion: reduceMotion,
                        onClose: { dismiss() },
                        onSelect: { id in
                            HapticManager.selection()
                            selectedCategoryId = id
                            dismiss()
                        }
                    )
                    .tag(page)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: CategoryWheelLayout.radius * 2 + 110)

            if pages > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<pages, id: \.self) { i in
                        Capsule()
                            .fill(i == wheelPage ? Color.primary : Color.primary.opacity(0.3))
                            .frame(width: i == wheelPage ? 16 : 6, height: 6)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: wheelPage)
                .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        .onAppear {
            // Open on the page holding the current category.
            if let id = selectedCategoryId, let index = filteredCategories.firstIndex(where: { $0.id == id }) {
                wheelPage = index / CategoryWheelLayout.pageSize
            }
            wheelShown = true
        }
    }
}

/// One page of «Кольцо»: the close button in the centre, the categories
/// around it. Folded into the centre while `isShown` is false; flies out —
/// one after another, on a spring — when it turns true.
private struct CategoryWheelPage: View {
    let categories: [Category]
    let selectedCategoryId: String?
    let isShown: Bool
    let reduceMotion: Bool
    let onClose: () -> Void
    let onSelect: (String) -> Void

    @State private var spread = false

    var body: some View {
        let positions = CategoryWheelLayout.positions(count: categories.count)
        ZStack {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, height: 52)
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .rotationEffect(.degrees(spread || reduceMotion ? 0 : -90))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "common.close"))

            ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                let position = index < positions.count ? positions[index] : .zero
                let isSelected = selectedCategoryId == category.id
                Button {
                    onSelect(category.id)
                } label: {
                    VStack(spacing: 2) {
                        Text(category.icon)
                            .font(.system(size: 28))
                            .frame(width: 62, height: 62)
                            .background(Color(hex: category.color).opacity(isSelected ? 0.3 : 0.14), in: Circle())
                            .overlay {
                                if isSelected {
                                    Circle().stroke(Color(hex: category.color), lineWidth: 2)
                                }
                            }
                        Text(category.name)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(width: 76)
                    }
                }
                .buttonStyle(CategoryWheelButtonStyle())
                .accessibilityLabel(category.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .scaleEffect(spread || reduceMotion ? 1 : 0.2)
                .opacity(spread || reduceMotion ? 1 : 0)
                .offset(x: spread || reduceMotion ? position.x : 0, y: spread || reduceMotion ? position.y : 0)
                .rotationEffect(.degrees(spread || reduceMotion ? 0 : -40))
                .animation(
                    reduceMotion
                        ? nil
                        : .spring(duration: 0.45, bounce: 0.3).delay(Double(index) * 0.04),
                    value: spread
                )
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3), value: spread)
        .frame(width: CategoryWheelLayout.radius * 2 + 90, height: CategoryWheelLayout.radius * 2 + 100)
        // A frame folded first, so the spread is seen (also on a page
        // swiped to: the old page folds, the new one flies out).
        .task(id: isShown) {
            try? await Task.sleep(for: .milliseconds(30))
            spread = isShown
        }
    }
}

/// A category pressed in the wheel dips a little.
private struct CategoryWheelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}
