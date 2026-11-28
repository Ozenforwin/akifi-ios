import SwiftUI

/// Settings → «Вид категорий»: how category pickers lay the categories out
/// (the full form's «Категория» and the «Все» picker of quick entry).
/// 1.6.0 removed the setting together with the category wheel of the old
/// «+» flow; 1.6.1 brings it back with the two layouts that still exist
/// (Vladimir, 2026-11-28: «если нажать „Подробнее“, категории видно всё
/// равно»). The key is the old one, so a «grid» / «list» chosen before
/// 1.6 comes back; the retired «wheel» reads as the grid.
enum CategoryLayout: String, CaseIterable, Identifiable, Sendable {
    case grid, list

    static let storageKey = "categoryLayout"

    var id: String { rawValue }

    var titleKey: String { "categoryLayout.\(rawValue)" }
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
    @ScaledMetric(relativeTo: .title) private var tileSize: CGFloat = 56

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
        switch layout {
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
}
