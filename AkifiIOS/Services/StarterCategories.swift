import Foundation

/// The categories a person starts with — the Telegram app's own set, in the
/// app's language. They come with the first account: on the server
/// (`DataStore`), and into an empty store when the finances are on this
/// iPhone (ADR-004).
enum StarterCategories {
    struct Item { let key: String.LocalizationValue; let icon: String; let color: String; let type: CategoryType }

    static let all: [Item] = [
        Item(key: "starterCategory.food", icon: "🍔", color: "#ef4444", type: .expense),
        Item(key: "starterCategory.transport", icon: "🚗", color: "#3b82f6", type: .expense),
        Item(key: "starterCategory.housing", icon: "🏠", color: "#8b5cf6", type: .expense),
        Item(key: "starterCategory.utilities", icon: "💡", color: "#f59e0b", type: .expense),
        Item(key: "starterCategory.health", icon: "💊", color: "#10b981", type: .expense),
        Item(key: "starterCategory.shopping", icon: "🛍️", color: "#14b8a6", type: .expense),
        Item(key: "starterCategory.entertainment", icon: "🎬", color: "#ec4899", type: .expense),
        Item(key: "starterCategory.education", icon: "📚", color: "#6366f1", type: .expense),
        Item(key: "starterCategory.savings", icon: "🏦", color: "#6366f1", type: .expense),
        Item(key: "starterCategory.other", icon: "📦", color: "#6b7280", type: .expense),
        Item(key: "starterCategory.salary", icon: "💰", color: "#22c55e", type: .income),
        Item(key: "starterCategory.sideJob", icon: "💵", color: "#84cc16", type: .income),
        Item(key: "starterCategory.gifts", icon: "🎁", color: "#f97316", type: .income),
        Item(key: "starterCategory.other", icon: "📦", color: "#6b7280", type: .income)
    ]

    static var subscriptionsName: String { String(localized: "starterCategory.subscriptions") }
    static var otherName: String { String(localized: "starterCategory.other") }

    // MARK: On the server

    /// What the server has just said about this person: an account to spend
    /// from, and not one category of their own — hidden ones count, so
    /// nothing comes back after it was put away. A partner's categories
    /// don't: they are visible only while a shared operation uses them.
    /// nil = not read this time, so nothing is known.
    static func areMissing(accounts: [Account]?, categories: [Category]?, userId: String?) -> Bool {
        guard let accounts, let categories, let userId, !accounts.isEmpty else { return false }
        return !categories.contains { $0.userId.caseInsensitiveCompare(userId) == .orderedSame }
    }

    struct Row: Encodable, Sendable, Equatable {
        let user_id: String
        let name: String
        let icon: String
        let color: String
        let type: String
        let created_at: String
    }

    static func rows(userId: String, now: Date = Date()) -> [Row] {
        all.enumerated().map { index, item in
            Row(user_id: userId, name: String(localized: item.key), icon: item.icon, color: item.color,
                type: item.type.rawValue, created_at: createdAt(index, now: now))
        }
    }

    // MARK: On this iPhone

    /// Only into an empty list.
    static func seed(in tx: inout LocalFinanceTransaction) throws {
        guard tx.rows("categories").isEmpty else { return }
        for (index, item) in all.enumerated() {
            try tx.insert("categories", [
                "name": .string(String(localized: item.key)), "icon": .string(item.icon),
                "color": .string(item.color), "type": .string(item.type.rawValue),
                "created_at": .string(createdAt(index, now: tx.now))
            ])
        }
    }

    /// The list is shown oldest first: in this order.
    private static func createdAt(_ index: Int, now: Date) -> String {
        LocalTimestamp.string(now.addingTimeInterval(Double(index) / 1000))
    }
}
