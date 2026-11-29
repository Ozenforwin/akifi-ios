import Foundation
import Observation

/// Loads all shared accounts the current user belongs to + any stored
/// `user_account_defaults` rows, so `PaymentDefaultsView` can render a
/// per-shared-account picker of "usual source card".
@MainActor
@Observable
final class PaymentDefaultsViewModel {
    var defaults: [String: String] = [:]   // accountId → defaultSourceId
    var isLoading = false
    var errorMessage: String?
    /// The first load came back (or failed). Until then the pickers are
    /// placeholders: «Без источника» would read as the user's choice, and
    /// a pick would be made against values not yet shown.
    private(set) var hasLoaded = false

    private let repo: UserAccountDefaultsRepository
    @ObservationIgnored private let fetchRows: @Sendable () async throws -> [UserAccountDefault]

    init(fetchRows: (@Sendable () async throws -> [UserAccountDefault])? = nil) {
        let repo = UserAccountDefaultsRepository()
        self.repo = repo
        self.fetchRows = fetchRows ?? { try await repo.fetchAll() }
    }

    /// Loads the current set of defaults from Supabase and repopulates the
    /// `defaults` dictionary.
    func load() async {
        isLoading = true
        errorMessage = nil
        do {
            let rows = try await fetchRows()
            var map: [String: String] = [:]
            for row in rows {
                if let src = row.defaultSourceId {
                    map[row.accountId] = src
                }
            }
            defaults = map
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
        hasLoaded = true
    }

    /// Stores the user's choice for a given target account. Passing `nil`
    /// for `sourceId` clears the default (target account becomes the source).
    func setDefault(accountId: String, sourceId: String?) async {
        // Not before the stored choices are known (the pickers are inert
        // then too).
        guard hasLoaded else { return }
        do {
            try await repo.upsert(accountId: accountId, defaultSourceId: sourceId)
            if let sourceId {
                defaults[accountId] = sourceId
            } else {
                defaults.removeValue(forKey: accountId)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
