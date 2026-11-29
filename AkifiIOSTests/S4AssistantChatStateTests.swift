import XCTest
@testable import AkifiIOS

/// UX audit 2026-11-29, stream S4 — the assistant chat's state machine:
/// one question at a time, a real «Остановить», «Повторить» on a failed or
/// stopped question, voice into the composer (microphone asked first), an
/// action that runs once and reloads the data, and smart budgets that
/// create only the ticked ones.
@MainActor
final class S4AssistantChatStateTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var originalSink: ((String, [String: Any]?) -> Void)!

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "S4AssistantChatStateTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        originalSink = AnalyticsService.sink
        AnalyticsService.sink = { _, _ in }
    }

    override func tearDown() async throws {
        AnalyticsService.sink = originalSink
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        try await super.tearDown()
    }

    // MARK: - Fixture

    private final class Box: @unchecked Sendable { var reloads = 0; var clock = Date(timeIntervalSince1970: 1_800_000_000) }

    private func makeViewModel(
        _ backend: FakeAssistantBackend,
        permissions: FakeMicPermissions = FakeMicPermissions(granted: true),
        box: Box = Box()
    ) -> AssistantViewModel {
        let vm = AssistantViewModel()
        vm.repo = backend
        vm.micPermissions = permissions
        let store = AIConsentStore(defaults: defaults)
        store.recordConsent(userId: "user-a")
        vm.consentStore = store
        vm.currentUserId = { "user-a" }
        vm.now = { box.clock }
        vm.reloadData = { box.reloads += 1 }
        return vm
    }

    /// Lets the send task start and reach the backend.
    private func settle(until condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() {
            await Task.yield()
        }
    }

    // MARK: - Send

    func test_send_appendsQuestionAndAnswer_andClearsComposer() async {
        let backend = FakeAssistantBackend()
        backend.sendBehaviors = [.reply(.answer("Вы потратили 12 000 ₽"))]
        let vm = makeViewModel(backend)
        vm.inputText = "Сколько я потратил?"

        await vm.send()

        XCTAssertEqual(backend.sentQueries, ["Сколько я потратил?"])
        XCTAssertEqual(vm.chatMessages.map(\.role), [.user, .assistant])
        XCTAssertEqual(vm.chatMessages.last?.content, "Вы потратили 12 000 ₽")
        XCTAssertEqual(vm.inputText, "")
        XCTAssertFalse(vm.isProcessing)
        XCTAssertEqual(vm.currentConversation?.id, "conv-1")
    }

    func test_secondSend_andFollowUp_whileWaiting_doNothing() async {
        let backend = FakeAssistantBackend()
        backend.sendBehaviors = [.gate]
        let vm = makeViewModel(backend)
        vm.inputText = "Первый вопрос"
        let first = Task { await vm.send() }
        await settle { backend.pendingGates == 1 }
        XCTAssertTrue(vm.isProcessing)

        vm.inputText = "Второй вопрос"
        await vm.send()
        await vm.sendFollowUp("А что с транспортом?")

        XCTAssertEqual(backend.sentQueries, ["Первый вопрос"], "no parallel request")
        XCTAssertEqual(vm.inputText, "Второй вопрос", "the draft stays for later")
        XCTAssertEqual(vm.chatMessages.count, 1)

        backend.releaseGate(with: .answer("Ответ"))
        await first.value
        XCTAssertFalse(vm.isProcessing)
        XCTAssertEqual(vm.chatMessages.map(\.content), ["Первый вопрос", "Ответ"])
    }

    func test_stop_cancelsTheRequest_andMarksTheQuestionStopped() async {
        let backend = FakeAssistantBackend()
        backend.sendBehaviors = [.hang]
        let vm = makeViewModel(backend)
        vm.inputText = "Долгий вопрос"
        let sending = Task { await vm.send() }
        await settle { backend.sentQueries.count == 1 }

        vm.stopReply()

        XCTAssertFalse(vm.isProcessing, "the composer is free at once")
        XCTAssertEqual(vm.chatMessages.count, 1)
        XCTAssertEqual(vm.chatMessages.first?.sendState, .stopped)
        await sending.value   // the cancelled request unwinds
        XCTAssertTrue(backend.sawCancellation, "the request itself was cancelled")
        XCTAssertNil(vm.error, "a stop is not an error")
        XCTAssertEqual(vm.chatMessages.count, 1)
    }

    func test_answerArrivingAfterStop_isDropped() async {
        let backend = FakeAssistantBackend()
        backend.sendBehaviors = [.gate]
        let vm = makeViewModel(backend)
        vm.inputText = "Вопрос"
        let sending = Task { await vm.send() }
        await settle { backend.pendingGates == 1 }

        vm.stopReply()
        backend.releaseGate(with: .answer("Поздний ответ"))
        await sending.value

        XCTAssertEqual(vm.chatMessages.map(\.content), ["Вопрос"])
        XCTAssertEqual(vm.chatMessages.first?.sendState, .stopped)
        XCTAssertTrue(vm.followUps.isEmpty)
    }

    func test_failure_marksTheQuestion_retryResendsIt_andTheErrorGoes() async {
        let backend = FakeAssistantBackend()
        backend.sendBehaviors = [.fail(URLError(.notConnectedToInternet)), .reply(.answer("Готово"))]
        let vm = makeViewModel(backend)
        vm.inputText = "Бюджет на еду?"

        await vm.send()

        let failed = try? XCTUnwrap(vm.chatMessages.first)
        guard case .failed(let reason) = failed?.sendState else {
            return XCTFail("expected a failed question, got \(String(describing: failed?.sendState))")
        }
        XCTAssertEqual(reason, String(localized: "error.noInternet"))
        XCTAssertEqual(vm.chatMessages.count, 1)
        XCTAssertFalse(vm.isProcessing)

        // Right away — a failed request doesn't count against the rate limit.
        await vm.retry(messageId: failed!.id)

        XCTAssertEqual(backend.sentQueries, ["Бюджет на еду?", "Бюджет на еду?"])
        XCTAssertEqual(vm.chatMessages.map(\.content), ["Бюджет на еду?", "Готово"])
        XCTAssertEqual(vm.chatMessages.first?.sendState, .sent, "the failed bubble was replaced")
        XCTAssertNil(vm.error)
    }

    func test_retry_afterStop_sendsAgain() async {
        let backend = FakeAssistantBackend()
        backend.sendBehaviors = [.hang, .reply(.answer("Ответ"))]
        let vm = makeViewModel(backend)
        vm.inputText = "Вопрос"
        let sending = Task { await vm.send() }
        await settle { backend.sentQueries.count == 1 }
        vm.stopReply()
        await sending.value

        await vm.retry(messageId: vm.chatMessages[0].id)

        XCTAssertEqual(vm.chatMessages.map(\.content), ["Вопрос", "Ответ"])
        XCTAssertEqual(vm.chatMessages.map(\.sendState), [.sent, .sent])
    }

    func test_retry_ignoresAnsweredQuestions() async {
        let backend = FakeAssistantBackend()
        let vm = makeViewModel(backend)
        vm.inputText = "Вопрос"
        await vm.send()

        await vm.retry(messageId: vm.chatMessages[0].id)

        XCTAssertEqual(backend.sentQueries.count, 1)
    }

    func test_history_leavesOutQuestionsThatGotNoAnswer() async {
        let box = Box()
        let backend = FakeAssistantBackend()
        backend.sendBehaviors = [.fail(URLError(.timedOut)), .reply(.answer("Ответ"))]
        let vm = makeViewModel(backend, box: box)
        vm.inputText = "Упавший вопрос"
        await vm.send()
        vm.inputText = "Новый вопрос"
        await vm.send()

        let history = backend.sentHistories.last??.map { $0["content"] ?? "" }
        XCTAssertEqual(history, ["Новый вопрос"])
    }

    func test_followUp_isSentAsIs_andKeepsTheDraft() async {
        let backend = FakeAssistantBackend()
        let vm = makeViewModel(backend)
        vm.inputText = "черновик"

        await vm.sendFollowUp("Сравни с прошлым месяцем")

        XCTAssertEqual(backend.sentQueries, ["Сравни с прошлым месяцем"])
        XCTAssertEqual(vm.inputText, "черновик")
    }

    func test_tooFast_keepsTheText() async {
        let box = Box()
        let backend = FakeAssistantBackend()
        let vm = makeViewModel(backend, box: box)
        vm.inputText = "Первый"
        await vm.send()
        vm.inputText = "Второй"
        await vm.send()

        XCTAssertEqual(vm.error, String(localized: "assistant.tooFast"))
        XCTAssertEqual(vm.inputText, "Второй")
        box.clock.addTimeInterval(3)
        await vm.send()
        XCTAssertEqual(backend.sentQueries, ["Первый", "Второй"])
    }

    // MARK: - Voice

    func test_voice_deniedMicrophone_offersSettings_andDoesNotRecord() async {
        let permissions = FakeMicPermissions(granted: false)
        let vm = makeViewModel(FakeAssistantBackend(), permissions: permissions)

        await vm.startRecording()

        XCTAssertTrue(vm.microphoneDenied)
        XCTAssertFalse(vm.isRecording)
        XCTAssertEqual(permissions.requests, 0, "a refused permission is not asked again")
    }

    func test_voice_asksForTheMicrophoneBeforeRecording() async {
        let permissions = FakeMicPermissions(granted: nil, answer: false)
        let vm = makeViewModel(FakeAssistantBackend(), permissions: permissions)

        await vm.startRecording()

        XCTAssertEqual(permissions.requests, 1)
        XCTAssertTrue(vm.microphoneDenied)
        XCTAssertFalse(vm.isRecording)
    }

    func test_transcript_goesIntoTheComposer_notSent() {
        let backend = FakeAssistantBackend()
        let vm = makeViewModel(backend)

        vm.applyTranscript("  Сколько я потратил на кафе  ")

        XCTAssertEqual(vm.inputText, "Сколько я потратил на кафе")
        XCTAssertTrue(backend.sentQueries.isEmpty)
        XCTAssertTrue(vm.chatMessages.isEmpty)
    }

    func test_emptyTranscript_showsAHint() {
        let vm = makeViewModel(FakeAssistantBackend())
        vm.inputText = ""

        vm.applyTranscript("   ")

        XCTAssertEqual(vm.error, String(localized: "assistant.voice.empty"))
        XCTAssertEqual(vm.inputText, "")
    }

    // MARK: - Actions

    private func chatWithAction(_ vm: AssistantViewModel, action: AssistantAction, facts: [String]? = nil) {
        vm.currentConversation = AiConversation(
            id: "conv-1", userId: "user-a", title: nil, source: nil,
            isArchived: false, createdAt: nil, updatedAt: nil
        )
        var answer = ChatMessage(id: "m1", role: .assistant, content: "Предлагаю")
        answer.messageId = "m1"
        answer.actions = [action]
        answer.facts = facts
        vm.chatMessages = [ChatMessage(id: "u1", role: .user, content: "Сделай"), answer]
    }

    private static let createTx = AssistantAction(type: .createTransaction, label: "Записать кофе", payload: nil)

    func test_confirmedAction_showsResult_reloadsData_andCannotRunAgain() async {
        let box = Box()
        let backend = FakeAssistantBackend()
        backend.previewResponse = .preview(runId: "run-1")
        backend.confirmResponse = .ok
        let vm = makeViewModel(backend, box: box)
        chatWithAction(vm, action: Self.createTx)

        await vm.requestActionPreview(Self.createTx, messageId: "m1")
        XCTAssertTrue(vm.showActionPreview)
        await vm.confirmAction()

        XCTAssertEqual(vm.chatMessages[1].actionResult?.success, true)
        XCTAssertFalse(vm.showActionPreview)
        XCTAssertFalse(vm.actionProcessing)
        XCTAssertEqual(box.reloads, 1, "Home and Операции get the new data")

        await vm.requestActionPreview(Self.createTx, messageId: "m1")
        XCTAssertEqual(backend.previewCalls, 1, "an answer with a result never runs its action again")
        await vm.confirmAction()
        XCTAssertEqual(backend.confirmCalls, 1)
    }

    func test_actionWithUnknownOutcome_showsFailure_andReloads() async {
        let box = Box()
        let backend = FakeAssistantBackend()
        backend.previewResponse = .preview(runId: "run-1")
        backend.confirmError = URLError(.networkConnectionLost)
        let vm = makeViewModel(backend, box: box)
        chatWithAction(vm, action: Self.createTx)

        await vm.requestActionPreview(Self.createTx, messageId: "m1")
        await vm.confirmAction()

        XCTAssertEqual(vm.chatMessages[1].actionResult?.success, false, "no button left to run it twice")
        XCTAssertEqual(box.reloads, 1, "the server may have run it — show what is true")
    }

    func test_actionRefusedByServer_doesNotReload() async {
        let box = Box()
        let backend = FakeAssistantBackend()
        backend.previewResponse = .preview(runId: "run-1")
        backend.confirmResponse = .refused("Предпросмотр устарел")
        let vm = makeViewModel(backend, box: box)
        chatWithAction(vm, action: Self.createTx)

        await vm.requestActionPreview(Self.createTx, messageId: "m1")
        await vm.confirmAction()

        XCTAssertEqual(vm.chatMessages[1].actionResult?.message, "Предпросмотр устарел")
        XCTAssertEqual(box.reloads, 0)
    }

    func test_cancelWhileConfirming_isIgnored() async {
        let backend = FakeAssistantBackend()
        backend.previewResponse = .preview(runId: "run-1")
        let vm = makeViewModel(backend)
        chatWithAction(vm, action: Self.createTx)
        await vm.requestActionPreview(Self.createTx, messageId: "m1")
        vm.actionProcessing = true

        vm.cancelAction()

        XCTAssertNotNil(vm.pendingAction)
        XCTAssertTrue(vm.showActionPreview)
    }

    // MARK: - Smart budgets

    private static let budgets = [
        SmartBudgetItem(categoryId: "c-food", categoryName: "Еда", amount: 15_000),
        SmartBudgetItem(categoryId: "c-cafe", categoryName: "Кафе", amount: 6_000),
        SmartBudgetItem(categoryId: "c-taxi", categoryName: "Такси", amount: 3_000)
    ]

    private static var smartAction: AssistantAction {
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

    private static let smartFacts = [
        "Еда: ~13 600 ₽/мес → бюджет 15 000 ₽",
        "Кафе: ~5 400 ₽/мес → бюджет 6 000 ₽",
        "Такси: ~2 700 ₽/мес → бюджет 3 000 ₽",
        "Итого бюджетов: 24 000 ₽/мес"
    ]

    func test_smartBudgets_onlyTheTickedOnesGoToThePreview() async {
        let backend = FakeAssistantBackend()
        backend.previewResponse = .preview(runId: "run-1")
        let vm = makeViewModel(backend)
        chatWithAction(vm, action: Self.smartAction, facts: Self.smartFacts)
        let message = vm.chatMessages[1]
        XCTAssertEqual(vm.selectedBudgets(for: message), [0, 1, 2], "everything starts ticked")

        vm.toggleBudget(1, in: message)
        await vm.requestActionPreview(Self.smartAction, messageId: "m1")

        XCTAssertEqual(backend.previewPayloads.count, 1)
        XCTAssertEqual(backend.previewPayloads[0]?.budgets, [Self.budgets[0], Self.budgets[2]])
        XCTAssertEqual(vm.pendingAction?.label, String(localized: "assistant.createBudgets \(2)"))
    }

    func test_smartBudgets_allTicked_sendsNoOverride() async {
        let backend = FakeAssistantBackend()
        backend.previewResponse = .preview(runId: "run-1")
        let vm = makeViewModel(backend)
        chatWithAction(vm, action: Self.smartAction, facts: Self.smartFacts)

        await vm.requestActionPreview(Self.smartAction, messageId: "m1")

        XCTAssertEqual(backend.previewCalls, 1)
        XCTAssertNil(backend.previewPayloads[0], "the server's own payload is every budget")
    }

    func test_smartBudgets_nothingTicked_previewsNothing() async {
        let backend = FakeAssistantBackend()
        backend.previewResponse = .preview(runId: "run-1")
        let vm = makeViewModel(backend)
        chatWithAction(vm, action: Self.smartAction, facts: Self.smartFacts)
        for index in 0..<3 { vm.toggleBudget(index, in: vm.chatMessages[1]) }

        await vm.requestActionPreview(Self.smartAction, messageId: "m1")

        XCTAssertEqual(backend.previewCalls, 0)
        XCTAssertFalse(vm.showActionPreview)
    }
}

// MARK: - Fakes

@MainActor
final class FakeAssistantBackend: AssistantBackend {
    enum SendBehavior {
        case reply(AssistantResponse)
        case fail(Error)
        /// Waits until the task is cancelled.
        case hang
        /// Waits for `releaseGate(with:)`, ignoring cancellation.
        case gate
    }

    var sendBehaviors: [SendBehavior] = []
    private(set) var sentQueries: [String] = []
    private(set) var sentHistories: [[[String: String]]?] = []
    private(set) var sawCancellation = false
    private var gates: [CheckedContinuation<AssistantResponse, Error>] = []
    var pendingGates: Int { gates.count }

    var previewResponse: ActionResponse?
    private(set) var previewCalls = 0
    private(set) var previewPayloads: [ActionPayload?] = []
    var confirmResponse: ActionResponse?
    var confirmError: Error?
    private(set) var confirmCalls = 0

    func releaseGate(with response: AssistantResponse) {
        gates.removeFirst().resume(returning: response)
    }

    func fetchConversations() async throws -> [AiConversation] { [] }
    func fetchLastConversationPreview(maxAgeHours: Int) async throws -> ConversationPreview? { nil }
    func archiveConversation(id: String) async throws {}
    func fetchMessages(conversationId: String) async throws -> [AiMessage] { [] }

    func sendMessage(
        conversationId: String?,
        content: String,
        context: AssistantContext?,
        recentMessages: [[String: String]]?
    ) async throws -> AssistantResponse {
        sentQueries.append(content)
        sentHistories.append(recentMessages)
        let behavior = sendBehaviors.isEmpty ? .reply(.answer("Ответ")) : sendBehaviors.removeFirst()
        switch behavior {
        case .reply(let response):
            return response
        case .fail(let error):
            throw error
        case .hang:
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                sawCancellation = true
                throw error
            }
            throw URLError(.timedOut)
        case .gate:
            return try await withCheckedThrowingContinuation { gates.append($0) }
        }
    }

    func previewAction(
        conversationId: String,
        messageId: String,
        action: AssistantAction,
        payloadOverride: ActionPayload?
    ) async throws -> ActionResponse {
        previewCalls += 1
        previewPayloads.append(payloadOverride)
        guard let previewResponse else { throw URLError(.badServerResponse) }
        return previewResponse
    }

    func confirmAction(
        conversationId: String,
        messageId: String,
        actionRunId: String,
        action: AssistantAction
    ) async throws -> ActionResponse {
        confirmCalls += 1
        if let confirmError { throw confirmError }
        return confirmResponse ?? .ok
    }

    func transcribeAudio(data: Data, mimeType: String) async throws -> String { "" }
    func submitFeedback(requestId: String, score: Int, reason: String?) async throws {}
    func logAnalyticsEvent(event: String, metadata: [String: String]?) async {}
}

@MainActor
final class FakeMicPermissions: QuickEntrySpeechPermissions {
    var granted: Bool?
    let answer: Bool
    private(set) var requests = 0

    init(granted: Bool?, answer: Bool = true) {
        self.granted = granted
        self.answer = answer
    }

    func speechAuthorization() -> QuickEntrySpeechAuthorization { .authorized }
    func requestSpeechAuthorization() async -> QuickEntrySpeechAuthorization { .authorized }
    func microphoneGranted() -> Bool? { granted }
    func requestMicrophone() async -> Bool {
        requests += 1
        granted = answer
        return answer
    }
}

extension AssistantResponse {
    static func answer(_ text: String, conversationId: String = "conv-1") -> AssistantResponse {
        decode([
            "ok": true, "answer": text, "conversation_id": conversationId,
            "message_id": UUID().uuidString, "request_id": UUID().uuidString,
            "follow_ups": ["Ещё вопрос"]
        ])
    }

    private static func decode(_ json: [String: Any]) -> AssistantResponse {
        let data = try! JSONSerialization.data(withJSONObject: json)
        return try! JSONDecoder().decode(AssistantResponse.self, from: data)
    }
}

extension ActionResponse {
    static func preview(runId: String) -> ActionResponse {
        decode([
            "ok": true, "action_run_id": runId, "mode": "preview",
            "preview": ["plan": "План", "risk": "low", "changes": ["Изменение"], "reversible": true]
        ])
    }

    static var ok: ActionResponse {
        decode(["ok": true, "action_run_id": "run-1", "mode": "confirm"])
    }

    static func refused(_ message: String) -> ActionResponse {
        decode(["ok": false, "mode": "confirm", "error": message])
    }

    private static func decode(_ json: [String: Any]) -> ActionResponse {
        let data = try! JSONSerialization.data(withJSONObject: json)
        return try! JSONDecoder().decode(ActionResponse.self, from: data)
    }
}
