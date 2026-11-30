#if DEBUG
import SwiftUI

/// DEBUG-only assistant states for the screenshot harness (UX audit
/// 2026-11-29, stream S4): a failed and a stopped question with
/// «Повторить», smart-budget checkboxes, an action that already ran, the
/// pending answer with «Остановить», the microphone hint, «История» with
/// readable dates and «Настройки AI» with the consent row. Fixture data
/// only — `UIHarnessAssistantBackend` answers instead of the server.

/// Answers the assistant's calls with fixtures (no network).
@MainActor
final class UIHarnessAssistantBackend: AssistantBackend {
    func fetchConversations() async throws -> [AiConversation] { UIHarnessAssistantStates.conversations }
    func fetchLastConversationPreview(maxAgeHours: Int) async throws -> ConversationPreview? { nil }
    func archiveConversation(id: String) async throws {}
    func fetchMessages(conversationId: String) async throws -> [AiMessage] { [] }
    func sendMessage(
        conversationId: String?,
        content: String,
        context: AssistantContext?,
        recentMessages: [[String: String]]?
    ) async throws -> AssistantResponse {
        // The pending state stays pending.
        try await Task.sleep(for: .seconds(3600))
        throw URLError(.timedOut)
    }
    func previewAction(
        conversationId: String,
        messageId: String,
        action: AssistantAction,
        payloadOverride: ActionPayload?
    ) async throws -> ActionResponse { throw URLError(.notConnectedToInternet) }
    func confirmAction(
        conversationId: String,
        messageId: String,
        actionRunId: String,
        action: AssistantAction
    ) async throws -> ActionResponse { throw URLError(.notConnectedToInternet) }
    func transcribeAudio(data: Data, mimeType: String) async throws -> String { "" }
    func submitFeedback(requestId: String, score: Int, reason: String?) async throws {}
    func logAnalyticsEvent(event: String, metadata: [String: String]?) async {}
}

@MainActor
enum UIHarnessAssistantStates {
    static let budgets = [
        SmartBudgetItem(categoryId: "demo-cat-1", categoryName: "Продукты", amount: 18_000),
        SmartBudgetItem(categoryId: "demo-cat-2", categoryName: "Кафе и рестораны", amount: 9_000),
        SmartBudgetItem(categoryId: "demo-cat-3", categoryName: "Такси", amount: 4_000)
    ]

    static var smartBudgetAction: AssistantAction {
        AssistantAction(
            type: .smartBudgetCreate,
            label: "Создать 3 бюджетов",
            payload: ActionPayload(
                txIds: nil, category: nil, merchant: nil, minAmount: nil, amount: nil, type: nil,
                categoryId: nil, accountId: nil, description: nil, date: nil, budgetId: nil,
                categoryIds: nil, accountIds: nil, periodType: nil, budgetType: nil,
                goalId: nil, goalName: nil, targetAmount: nil, budgets: budgets
            )
        )
    }

    /// An answer, then a stopped and a failed question with «Повторить».
    static var sendStateMessages: [ChatMessage] {
        var answer = ChatMessage(id: "q2", role: .assistant, content: "В ноябре вы потратили **48 200 ₽** — на 6 % меньше, чем в октябре.")
        answer.facts = ["Еда: 16 300 ₽ (34% от всех расходов)", "Еда: осталось 1 700 ₽ из 18 000 ₽ (9%)"]
        answer.messageId = "q2"
        answer.requestId = "req-q2"

        var stopped = ChatMessage(id: "q3", role: .user, content: "Сравни с прошлым годом")
        stopped.sendState = .stopped

        var failed = ChatMessage(id: "q4", role: .user, content: "Сколько я потратил на кафе в ноябре?")
        failed.sendState = .failed(reason: String(localized: "error.noInternet"))

        return [
            ChatMessage(id: "q1", role: .user, content: "Сколько я потратил в ноябре?"),
            answer,
            stopped,
            failed
        ]
    }

    /// Smart budgets (one unticked) and an action that already ran.
    static var messages: [ChatMessage] {
        var proposal = ChatMessage(
            id: "s4", role: .assistant,
            content: "На основе ваших расходов за 60 дней предлагаю создать 3 бюджета с запасом +10%:"
        )
        proposal.facts = [
            "Продукты: ~16 300 ₽/мес → бюджет 18 000 ₽",
            "Кафе и рестораны: ~8 100 ₽/мес → бюджет 9 000 ₽",
            "Такси: ~3 600 ₽/мес → бюджет 4 000 ₽",
            "Итого бюджетов: 31 000 ₽/мес",
            "📈 «Кафе и рестораны» выросла на 42% (8 100 ₽/мес)",
            "Норма сбережений: 18%"
        ]
        proposal.actions = [smartBudgetAction]
        proposal.messageId = "s4"
        proposal.requestId = "req-s4"

        var done = ChatMessage(id: "s6", role: .assistant, content: "Записал расход **300 ₽** на кофе.")
        done.actions = [AssistantAction(type: .createTransaction, label: "Записать кофе — 300 ₽", payload: nil)]
        done.actionResult = .init(success: true, message: String(localized: "assistant.actionCompleted"))
        done.messageId = "s6"
        done.requestId = "req-s6"
        done.feedback = 1

        return [
            ChatMessage(id: "s3", role: .user, content: "Создай бюджеты по моим тратам"),
            proposal,
            ChatMessage(id: "s5", role: .user, content: "Запиши кофе 300"),
            done
        ]
    }

    static var conversations: [AiConversation] {
        let now = Date()
        func stamp(_ secondsAgo: TimeInterval) -> String {
            AppDateFormatters.utcTimestamp.string(from: now.addingTimeInterval(-secondsAgo))
        }
        return [
            AiConversation(id: "h1", userId: "demo", title: "Траты за месяц", source: "ios",
                           isArchived: false, createdAt: stamp(3_600), updatedAt: stamp(1_800)),
            AiConversation(id: "h2", userId: "demo", title: "Бюджет на кафе", source: "ios",
                           isArchived: false, createdAt: stamp(90_000), updatedAt: stamp(86_400)),
            AiConversation(id: "h3", userId: "demo", title: "Сколько я трачу на такси", source: "ios",
                           isArchived: false, createdAt: stamp(40 * 86_400), updatedAt: stamp(40 * 86_400)),
            AiConversation(id: "h4", userId: "demo", title: nil, source: "ios",
                           isArchived: false, createdAt: stamp(400 * 86_400), updatedAt: stamp(400 * 86_400))
        ]
    }

    static func prepareStates(_ vm: AssistantViewModel) {
        vm.chatMessages = sendStateMessages
        vm.followUps = []
        vm.microphoneDenied = true
    }

    static func prepareBudgets(_ vm: AssistantViewModel) {
        vm.chatMessages = messages
        vm.followUps = []
        vm.budgetSelections = ["s4": [0, 2]]
    }

    static func preparePending(_ vm: AssistantViewModel) {
        let store = AIConsentStore(defaults: UserDefaults(suiteName: "UIHarnessAssistant") ?? .standard)
        store.recordConsent(userId: "harness-user")
        vm.consentStore = store
        vm.currentUserId = { "harness-user" }
        vm.followUps = ["А что с транспортом?", "Где сэкономить?"]
        vm.inputText = "Сравни с прошлым годом"
        Task { await vm.send() }
    }
}

/// «Настройки AI» with server settings loaded and consent given.
struct UIHarnessAISettings: View {
    var body: some View {
        NavigationStack {
            AISettingsView(model: Self.model())
        }
    }

    private static func model() -> AISettingsViewModel {
        let settings = AIUserSettings(tone: .friendly, digestOptIn: true, quietHoursStart: 23,
                                      quietHoursEnd: 8, timezone: "Europe/Moscow")
        let model = AISettingsViewModel(
            fetch: { settings },
            upsert: { _ in },
            afterSave: { _ in }
        )
        let defaults = UserDefaults(suiteName: "UIHarnessAISettings") ?? .standard
        let store = AIConsentStore(defaults: defaults)
        store.recordConsent(userId: "harness-user", at: Date().addingTimeInterval(-12 * 86_400))
        model.consentStore = store
        model.currentUserId = { "harness-user" }
        return model
    }
}
#endif
