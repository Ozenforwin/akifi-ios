import Foundation

/// Who sees «Бета-функции» in Settings. Unfinished screens stay with the
/// owner until they graduate (2026-12-14): everyone else gets Settings
/// without half-done features.
enum BetaAccess {
    /// Auth user ids, lowercased.
    static let userIds: Set<String> = [
        "2ebaaa87-1e23-46f7-a66e-c85d2bb8227c", // the app's owner
    ]

    /// `userId` in any case, as `UUID.uuidString` (uppercase) or lowercased.
    static func isAllowed(userId: String?) -> Bool {
        guard let userId else { return false }
        return userIds.contains(userId.lowercased())
    }

    /// The assistant's buttons this user may see. Savings goals live under
    /// «Бета-функции», so the buttons that open, create or top up a goal
    /// go with them.
    static func assistantActions(_ actions: [AssistantAction]?, userId: String?) -> [AssistantAction]? {
        guard let actions, !isAllowed(userId: userId) else { return actions }
        return actions.filter { !$0.type.isBeta }
    }
}
