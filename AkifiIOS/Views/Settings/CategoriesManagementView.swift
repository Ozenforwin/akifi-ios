import SwiftUI

struct CategoriesManagementView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var categories: [Category] = []
    @State private var isLoading = true
    @State private var showAddCategory = false
    @State private var editingCategory: Category?
    @State private var error: String?
    @State private var deletingCategory: Category?
    @State private var deletingTxCount = 0
    @State private var selectedTab: CategoryType = .expense

    private let categoryRepo = CategoryRepository()
    private let maxActive = 40
    private var dataStore: DataStore { appViewModel.dataStore }

    /// The loaded rows — or, until the first fetch is back, the data
    /// store's copy (it holds the hidden ones too), not an empty list.
    private var shownCategories: [Category] {
        isLoading && categories.isEmpty ? dataStore.categories : categories
    }

    /// Deduplicated categories — shared account categories with same name are merged
    private var uniqueCategories: [Category] {
        var seen: Set<String> = []
        return shownCategories.filter { cat in
            let key = "\(cat.name.lowercased())_\(cat.type.rawValue)"
            if seen.contains(key) { return false }
            seen.insert(key)
            return true
        }
    }

    /// Only user's own categories (not from shared accounts)
    private var ownCategories: [Category] {
        let currentUserId = dataStore.profile?.id ?? ""
        return uniqueCategories.filter { $0.userId == currentUserId || $0.accountId == nil }
    }

    private var activeExpense: [Category] {
        uniqueCategories.filter { $0.type == .expense && $0.isActive }
    }

    private var activeIncome: [Category] {
        uniqueCategories.filter { $0.type == .income && $0.isActive }
    }

    private var hiddenCategories: [Category] {
        uniqueCategories.filter { !$0.isActive && $0.type == selectedTab }
    }

    private var visibleCategories: [Category] {
        selectedTab == .expense ? activeExpense : activeIncome
    }

    /// Count transactions per category for subtitle
    private var txCountByCategory: [String: Int] {
        var counts: [String: Int] = [:]
        for tx in dataStore.transactions {
            if let catId = tx.categoryId {
                counts[catId, default: 0] += 1
            }
        }
        return counts
    }

    private var activeCount: Int {
        ownCategories.count
    }

    /// Nothing in memory and the first fetch still runs: rows in the
    /// list's shape, not an empty list with «0/40».
    private var isSkeleton: Bool {
        AkifiLoadState.showsSkeleton(hasLoaded: !isLoading, hasData: !shownCategories.isEmpty)
    }

    var body: some View {
        let counts = txCountByCategory
        List {
            // Expense / income switch scrolls with the list (no sticky
            // header under the bar).
            Section {
                Picker(String(localized: "common.type"), selection: $selectedTab.withHaptic()) {
                    Text(String(localized: "common.expenses")).tag(CategoryType.expense)
                    Text(String(localized: "common.incomes")).tag(CategoryType.income)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                if isSkeleton {
                    ForEach(0..<6, id: \.self) { _ in
                        AkifiSkeletonRows(count: 1)
                    }
                } else {
                    ForEach(visibleCategories) { cat in
                        categoryRow(cat, count: counts[cat.id] ?? 0)
                    }
                }
            } footer: {
                Text(verbatim: "\(activeCount)/\(maxActive)")
                    .monospacedDigit()
                    .akifiSkeleton(isSkeleton)
            }

            if !hiddenCategories.isEmpty {
                Section(String(localized: "categories.hidden")) {
                    ForEach(hiddenCategories) { cat in
                        categoryRow(cat, count: counts[cat.id] ?? 0)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "budgets.categories"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddCategory = true
                } label: {
                    Image(systemName: "plus")
                }
                // The 40 limit is counted on the loaded list.
                .disabled(isSkeleton || activeCount >= maxActive)
                .accessibilityLabel(String(localized: "categories.new"))
            }
        }
        .task {
            await reloadCategories()
        }
        .sheet(isPresented: $showAddCategory) {
            AddCategoryView { name, icon, color, type in
                do {
                    let cat = try await categoryRepo.create(
                        name: name, icon: icon, color: color, type: type
                    )
                    categories.append(cat)
                    await dataStore.loadAll()
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
        .sheet(item: $editingCategory) { cat in
            EditCategoryView(category: cat) { name, icon, color in
                do {
                    let updated = try await categoryRepo.update(
                        id: cat.id, name: name, icon: icon, color: color
                    )
                    if let idx = categories.firstIndex(where: { $0.id == cat.id }) {
                        categories[idx] = updated
                    }
                    await dataStore.loadAll()
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
        .alert(String(localized: "categories.deleteConfirm"), isPresented: .init(
            get: { deletingCategory != nil },
            set: { if !$0 { deletingCategory = nil } }
        )) {
            Button(String(localized: "common.cancel"), role: .cancel) { deletingCategory = nil }
            Button(String(localized: "common.delete"), role: .destructive) {
                if let cat = deletingCategory {
                    Task { await performDelete(cat) }
                }
            }
        } message: {
            if let cat = deletingCategory {
                Text(String(localized: "categories.deleteWarning \(cat.name) \(deletingTxCount)"))
            }
        }
    }

    /// The row opens the editor (a button — VoiceOver and keyboards reach
    /// it); the switch beside it shows or hides the category and says which.
    @ViewBuilder
    private func categoryRow(_ cat: Category, count: Int) -> some View {
        HStack(spacing: 12) {
            Button {
                editingCategory = cat
            } label: {
                HStack(spacing: 12) {
                    Text(cat.icon)
                        .font(.title3)
                        .frame(width: 40, height: 40)
                        .background(Color(hex: cat.color).opacity(0.15), in: Circle())
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(cat.name)
                            .foregroundStyle(Color.primary)
                        Text(String(localized: "categories.operationsCount \(count)"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(String(localized: "categories.edit")))

            Toggle(isOn: Binding(
                get: { cat.isActive },
                set: { newVal in
                    HapticManager.light()
                    Task {
                        try? await categoryRepo.toggleActive(id: cat.id, isActive: newVal)
                        await reloadCategories()
                    }
                }
            )) {
                Text(String(localized: "categories.active.toggle \(cat.name)"))
            }
            .labelsHidden()
        }
    }

    private func reloadCategories() async {
        do {
            categories = try await categoryRepo.fetchAllIncludingHidden()
        } catch {
            categories = dataStore.categories
        }
        isLoading = false
    }

    private func confirmDelete(_ category: Category) async {
        do {
            let count = try await categoryRepo.transactionCount(categoryId: category.id)
            deletingTxCount = count
            deletingCategory = category
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func performDelete(_ category: Category) async {
        do {
            try await categoryRepo.delete(id: category.id)
            categories.removeAll { $0.id == category.id }
            await dataStore.loadAll()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Row

struct CategoryManagementRow: View {
    let category: Category

    var body: some View {
        HStack(spacing: 12) {
            Text(category.icon)
                .font(.title2)
                .frame(width: 36, height: 36)
                .background(Color(hex: category.color).opacity(0.15))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(.subheadline)
                if category.accountId != nil {
                    Text(String(localized: "categories.shared"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(.tertiarySystemBackground))
                        .clipShape(Capsule())
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Edit Category View

struct EditCategoryView: View {
    @Environment(\.dismiss) private var dismiss
    let category: Category
    let onSave: (String, String, String) async throws -> Void

    @State private var name: String
    @State private var selectedIcon: String
    @State private var selectedColor: String
    @State private var isSaving = false

    init(category: Category, onSave: @escaping (String, String, String) async throws -> Void) {
        self.category = category
        self.onSave = onSave
        _name = State(initialValue: category.name)
        _selectedIcon = State(initialValue: category.icon)
        _selectedColor = State(initialValue: category.color)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "common.name"), text: $name)
                }

                Section(String(localized: "categories.icon")) {
                    CategoryIconGrid(selection: $selectedIcon, tintHex: selectedColor)
                }

                Section(String(localized: "categories.color")) {
                    CategoryColorGrid(selection: $selectedColor)
                }
            }
            .navigationTitle(String(localized: "categories.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save")) {
                        Task {
                            isSaving = true
                            try? await onSave(name, selectedIcon, selectedColor)
                            dismiss()
                        }
                    }
                    .disabled(name.isEmpty || isSaving)
                }
            }
        }
    }
}

// MARK: - Add Category (updated with expanded emojis)

struct AddCategoryView: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (String, String, String, CategoryType) async throws -> Void

    @State private var name = ""
    @State private var selectedIcon = "🛒"
    @State private var selectedColor = "#60A5FA"
    @State private var type: CategoryType = .expense
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "common.name"), text: $name)

                    Picker(String(localized: "common.type"), selection: $type.withHaptic()) {
                        Text(String(localized: "common.expense")).tag(CategoryType.expense)
                        Text(String(localized: "common.income")).tag(CategoryType.income)
                    }
                    .pickerStyle(.segmented)
                }

                Section(String(localized: "categories.icon")) {
                    CategoryIconGrid(selection: $selectedIcon, tintHex: selectedColor)
                }

                Section(String(localized: "categories.color")) {
                    CategoryColorGrid(selection: $selectedColor)
                }
            }
            .navigationTitle(String(localized: "categories.new"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.create")) {
                        Task {
                            isSaving = true
                            try? await onSave(name, selectedIcon, selectedColor, type)
                            dismiss()
                        }
                    }
                    .disabled(name.isEmpty || isSaving)
                }
            }
        }
    }
}

// MARK: - Icon and colour pickers

/// The icons and colours a category can have, with a spoken name for each
/// colour (VoiceOver could not pick a colour: the swatches had no labels).
enum CategoryPalette {
    static let icons = ["🛒", "🍽️", "🏠", "🚗", "💊", "🎮", "👕", "📚", "✈️", "💰", "💻", "🎁", "📱", "🏋️", "🎵", "☕",
                        "🍕", "🎬", "🏥", "🚌", "💼", "🎓", "🐕", "👶", "💇", "🔧", "📦", "🎨", "🏖️", "🎯", "🛠️", "🏦",
                        "🌿", "🔌", "🎶", "🏡"]

    /// Hex → catalog key of its name, in grid order.
    static let colors: [(hex: String, nameKey: String)] = [
        ("#60A5FA", "color.name.blue"),
        ("#4ADE80", "color.name.green"),
        ("#F472B6", "color.name.pink"),
        ("#FBBF24", "color.name.yellow"),
        ("#A78BFA", "color.name.violet"),
        ("#FB923C", "color.name.orange"),
        ("#F87171", "color.name.red"),
        ("#34D399", "color.name.mint"),
        ("#38BDF8", "color.name.sky"),
        ("#C084FC", "color.name.lilac"),
    ]

    /// The colour's spoken name; a colour from elsewhere (set on the web, an
    /// older palette) reads as its hex.
    static func nameKey(forHex hex: String) -> String? {
        colors.first { $0.hex.caseInsensitiveCompare(hex) == .orderedSame }?.nameKey
    }
}

/// Emoji icons as buttons: 44 pt targets, the selected one marked for
/// VoiceOver too.
struct CategoryIconGrid: View {
    @Binding var selection: String
    let tintHex: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
            ForEach(CategoryPalette.icons, id: \.self) { icon in
                let isSelected = selection == icon
                Button {
                    guard !isSelected else { return }
                    HapticManager.selection()
                    selection = icon
                } label: {
                    Text(icon)
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .background(isSelected ? Color(hex: tintHex).opacity(0.3) : .clear, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// Colour swatches as buttons with their names.
struct CategoryColorGrid: View {
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
            ForEach(CategoryPalette.colors, id: \.hex) { color in
                let isSelected = selection == color.hex
                Button {
                    guard !isSelected else { return }
                    HapticManager.selection()
                    selection = color.hex
                } label: {
                    Circle()
                        .fill(Color(hex: color.hex))
                        .frame(width: 36, height: 36)
                        .overlay {
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(2)
                        .overlay {
                            if isSelected {
                                Circle().strokeBorder(Color(hex: color.hex), lineWidth: 2)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(localized: String.LocalizationValue(color.nameKey))))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
