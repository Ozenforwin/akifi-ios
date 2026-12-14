import Foundation
import AVFoundation

@Observable @MainActor
final class AssistantViewModel {
    var conversations: [AiConversation] = []
    /// «История»: where the list load stands — a spinner until the first
    /// answer instead of a flash of «Нет бесед».
    var conversationsState: LoadState = .idle
    var currentConversation: AiConversation?
    var chatMessages: [ChatMessage] = []
    /// Set when the welcome screen should offer to resume the last chat.
    /// Loaded lazily on appear; cleared when the user resumes or starts new.
    var lastConversationPreview: ConversationPreview?
    var inputText = ""
    /// A question is on its way: the send button turns into «Остановить»,
    /// follow-ups and a second send wait.
    var isProcessing = false
    var error: String?
    var followUps: [String] = []
    var showConversations = false

    enum LoadState: Equatable, Sendable {
        case idle, loading, loaded, failed
    }

    // Action system
    var showActionPreview = false
    var pendingAction: AssistantAction?
    var pendingActionPreview: ActionPreview?
    var pendingActionRunId: String?
    var pendingMessageId: String?
    var actionProcessing = false
    /// Ticked smart budgets per chat message id; a missing entry means every
    /// proposed budget is ticked.
    var budgetSelections: [String: Set<Int>] = [:]

    // Feedback
    var showFeedbackSheet = false
    var feedbackMessageId: String?
    var feedbackRequestId: String?

    // Latest response metadata
    var lastEvidence: [AnomalyEvidence]?
    var lastConfidence: Double?
    var lastRecommendedActions: [RecommendedAction]?

    // DataStore for financial context
    var dataStore: DataStore?

    // Voice recording
    var isRecording = false
    var recordingDuration: TimeInterval = 0
    var isTranscribing = false
    /// Akifi has no microphone access: the composer offers «Настройки».
    var microphoneDenied = false
    private var audioRecorder: AVAudioRecorder?
    private var recordingTask: Task<Void, Never>?
    private var recordingURL: URL?

    // MARK: - Seams (tests replace them)

    @ObservationIgnored var repo: any AssistantBackend = AiRepository()
    /// Microphone permission — the same seam as quick entry's voice input.
    @ObservationIgnored var micPermissions: (any QuickEntrySpeechPermissions)?
    @ObservationIgnored var now: () -> Date = { Date() }
    /// Reloads the app's data after an action changed it; nil = `dataStore.loadAll()`.
    @ObservationIgnored var reloadData: (@MainActor () async -> Void)?

    // MARK: - Sending state

    @ObservationIgnored private var lastSendTime: Date = .distantPast
    private static let minSendInterval: TimeInterval = 2.0
    /// The request in flight — «Остановить» cancels it.
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    /// Bumped by every send and every stop: an answer that comes back for
    /// an older generation is dropped.
    @ObservationIgnored private var sendGeneration = 0
    /// The user bubble waiting for its answer.
    @ObservationIgnored private var pendingUserMessageId: String?

    // MARK: - AI data consent (R8)

    /// Presents `AIConsentSheet`. Set when a request would send data to
    /// the AI providers before the user agreed.
    var showAIConsent = false
    /// The question to send once the user agrees (nil for voice: recording
    /// never starts on its own).
    @ObservationIgnored private var sendAfterConsent: PendingSend?
    @ObservationIgnored var consentStore = AIConsentStore()
    @ObservationIgnored var currentUserId: @MainActor () -> String? = {
        SupabaseManager.shared.client.auth.currentUser?.id.uuidString.lowercased()
    }

    var hasAIConsent: Bool {
        consentStore.hasConsented(userId: currentUserId())
    }

    /// True when the request may go out now; otherwise asks for consent.
    private func ensureAIConsent(resume: PendingSend?) -> Bool {
        if hasAIConsent { return true }
        sendAfterConsent = resume
        showAIConsent = true
        return false
    }

    func acceptAIConsent() async {
        if let userId = currentUserId() {
            consentStore.recordConsent(userId: userId)
        }
        showAIConsent = false
        let resume = sendAfterConsent
        sendAfterConsent = nil
        // A text request continues; a voice request waits for the next
        // tap on the mic — recording must never start on its own.
        if let resume { await submit(resume.text, origin: resume.origin) }
    }

    func declineAIConsent() {
        showAIConsent = false
        sendAfterConsent = nil
    }

    // MARK: - Voice Recording

    private var permissions: any QuickEntrySpeechPermissions {
        if let micPermissions { return micPermissions }
        let live = LiveQuickEntrySpeechPermissions()
        micPermissions = live
        return live
    }

    /// Mic tap: consent, then the microphone permission (asked before the
    /// timer starts; when it is off the composer offers «Настройки»), then
    /// recording.
    func startRecording() async {
        guard !isRecording, !isTranscribing, !isProcessing else { return }
        // The recording is sent for transcription and then to the model.
        guard ensureAIConsent(resume: nil) else { return }
        microphoneDenied = false
        var granted = permissions.microphoneGranted()
        if granted == nil { granted = await permissions.requestMicrophone() }
        guard granted == true else {
            microphoneDenied = true
            return
        }
        beginRecording()
    }

    private func beginRecording() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default)
            try session.setActive(true)
        } catch {
            self.error = String(localized: "assistant.micError")
            return
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice_\(UUID().uuidString).m4a")
        recordingURL = url

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        do {
            audioRecorder = try AVAudioRecorder(url: url, settings: settings)
            audioRecorder?.record()
            error = nil
            isRecording = true
            recordingDuration = 0
            recordingTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, !Task.isCancelled else { return }
                    self.recordingDuration += 1
                    if self.recordingDuration >= 60 {
                        await self.stopRecordingAndTranscribe()
                        return
                    }
                }
            }
        } catch {
            self.error = String(localized: "assistant.recordingError")
        }
    }

    func cancelRecording() {
        audioRecorder?.stop()
        audioRecorder = nil
        recordingTask?.cancel()
        recordingTask = nil
        isRecording = false
        recordingDuration = 0
        if let url = recordingURL { try? FileManager.default.removeItem(at: url) }
        recordingURL = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    /// Stops recording and puts the transcript into the composer — the
    /// user checks it and sends it themselves.
    func stopRecordingAndTranscribe() async {
        audioRecorder?.stop()
        recordingTask?.cancel()
        recordingTask = nil
        isRecording = false

        guard let url = recordingURL,
              let data = try? Data(contentsOf: url),
              data.count > 1000 else {
            recordingDuration = 0
            recordingURL = nil
            self.error = String(localized: "assistant.recordingTooShort")
            return
        }

        isTranscribing = true
        do {
            let text = try await repo.transcribeAudio(data: data, mimeType: "audio/mp4")
            AnalyticsService.logAIVoice()
            applyTranscript(text)
        } catch {
            switch AssistantErrorType.classify(error) {
            case .network, .timeout, .auth, .rateLimit:
                self.error = AssistantErrorType.classify(error).userMessage
            default:
                self.error = String(localized: "assistant.voice.failed")
            }
        }
        isTranscribing = false
        recordingDuration = 0
        try? FileManager.default.removeItem(at: url)
        recordingURL = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    /// The transcript goes into the composer for review (appended to what
    /// is there). Nothing heard → a hint instead of silence.
    func applyTranscript(_ text: String) {
        let heard = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty else {
            error = String(localized: "assistant.voice.empty")
            return
        }
        error = nil
        let typed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        inputText = typed.isEmpty ? heard : typed + " " + heard
    }

    /// Max conversations to keep (oldest auto-archived beyond this)
    private static let maxConversations = 30

    // MARK: - Conversations

    func loadConversations() async {
        conversationsState = .loading
        do {
            conversations = try await repo.fetchConversations()
            // Auto-archive old conversations beyond limit
            if conversations.count > Self.maxConversations {
                let toArchive = conversations.suffix(from: Self.maxConversations)
                for conv in toArchive {
                    try? await repo.archiveConversation(id: conv.id)
                }
                conversations = Array(conversations.prefix(Self.maxConversations))
            }
            conversationsState = .loaded
        } catch {
            conversationsState = .failed
        }
    }

    func startNewConversation() async {
        // Don't create conversation in DB — backend creates it on first message
        abandonPendingSend()
        currentConversation = nil
        chatMessages = []
        followUps = []
        budgetSelections = [:]
        lastEvidence = nil
        lastConfidence = nil
        lastRecommendedActions = nil
        lastConversationPreview = nil
        error = nil
    }

    /// Lazy-load the most recent chat so the welcome screen can offer to
    /// resume it. Silently no-ops on error — this is a UX hint, not a
    /// blocking requirement.
    func loadLastConversationPreview() async {
        guard chatMessages.isEmpty, currentConversation == nil else { return }
        do {
            lastConversationPreview = try await repo.fetchLastConversationPreview()
        } catch {
            lastConversationPreview = nil
        }
    }

    func resumeLastConversation() async {
        guard let preview = lastConversationPreview else { return }
        lastConversationPreview = nil
        await selectConversation(preview.conversation)
    }

    func selectConversation(_ conversation: AiConversation) async {
        abandonPendingSend()
        currentConversation = conversation
        do {
            let messages = try await repo.fetchMessages(conversationId: conversation.id)
            chatMessages = messages.map { ChatMessage.fromAiMessage($0) }
            followUps = []
            error = nil
        } catch {
            self.error = AssistantErrorType.classify(error).userMessage
        }
    }

    func archiveConversation(_ conversation: AiConversation) async {
        do {
            try await repo.archiveConversation(id: conversation.id)
            conversations.removeAll { $0.id == conversation.id }
            if currentConversation?.id == conversation.id {
                abandonPendingSend()
                currentConversation = nil
                chatMessages = []
            }
        } catch {
            self.error = AssistantErrorType.classify(error).userMessage
        }
    }

    // MARK: - Send Message

    /// Where a question comes from. Only the composer's own text is cleared
    /// from it; a retry replaces the failed bubble.
    enum SendOrigin: Equatable, Sendable {
        case composer
        case suggestion
        case retry(messageId: String)
    }

    private struct PendingSend {
        let text: String
        let origin: SendOrigin
    }

    func send() async {
        await submit(inputText, origin: .composer)
    }

    /// A follow-up chip or a quick prompt: sent as is, the composer keeps
    /// whatever the user is typing.
    func sendFollowUp(_ text: String) async {
        guard !isProcessing else { return }
        log("ai_followup_clicked")
        await submit(text, origin: .suggestion)
    }

    /// «Повторить» under a question that failed or was stopped.
    func retry(messageId: String) async {
        guard !isProcessing,
              let message = chatMessages.first(where: { $0.id == messageId }),
              message.role == .user, message.sendState.canRetry else { return }
        error = nil
        await submit(message.content, origin: .retry(messageId: messageId))
    }

    /// «Остановить»: the answer on its way is dropped (the request is
    /// cancelled; anything that still arrives is ignored). The question
    /// stays, marked «Остановлено», with «Повторить».
    func stopReply() {
        guard isProcessing else { return }
        let stoppedId = pendingUserMessageId
        abandonPendingSend()
        if let stoppedId, let index = chatMessages.firstIndex(where: { $0.id == stoppedId }) {
            chatMessages[index].sendState = .stopped
        }
    }

    /// Cancels the request in flight without touching the bubbles (a new
    /// chat or another conversation replaces them anyway).
    private func abandonPendingSend() {
        sendTask?.cancel()
        sendTask = nil
        sendGeneration += 1
        pendingUserMessageId = nil
        isProcessing = false
        // Stopping isn't spamming: the next question may go at once.
        lastSendTime = .distantPast
    }

    private func submit(_ raw: String, origin: SendOrigin) async {
        // One question at a time: typing, a chip or a retry while an
        // answer is pending does nothing.
        guard !isProcessing else { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        // Nothing leaves the device before the user agreed to the AI
        // providers processing it (R8). The text stays in the input.
        guard ensureAIConsent(resume: PendingSend(text: text, origin: origin)) else { return }

        // Validate length
        guard text.count >= 2 else {
            self.error = String(localized: "assistant.minChars")
            return
        }
        guard text.count <= 500 else {
            self.error = String(localized: "assistant.maxChars")
            return
        }

        // Client-side rate limiting
        let start = now()
        guard start.timeIntervalSince(lastSendTime) >= Self.minSendInterval else {
            self.error = String(localized: "assistant.tooFast")
            return
        }
        lastSendTime = start

        if origin == .composer { inputText = "" }
        if case .retry(let failedId) = origin {
            chatMessages.removeAll { $0.id == failedId }
        }

        // Use existing conversation_id or nil (backend creates conversation)
        let conversationId = currentConversation?.id

        // Add user message optimistically
        let userMessage = ChatMessage.fromUser(text: text, conversationId: conversationId ?? "")
        chatMessages.append(userMessage)
        pendingUserMessageId = userMessage.id
        isProcessing = true
        error = nil
        microphoneDenied = false
        sendGeneration += 1
        let generation = sendGeneration

        log("ai_prompt_sent")
        AnalyticsService.logAIChat()

        // Build financial context and recent message history
        let context = dataStore?.buildAssistantContext()
        let recent = Self.history(chatMessages)
        let repo = self.repo

        let task = Task { [weak self] in
            let result: Result<AssistantResponse, Error>
            do {
                result = .success(try await repo.sendMessage(
                    conversationId: conversationId,
                    content: text,
                    context: context,
                    recentMessages: recent.isEmpty ? nil : recent
                ))
            } catch {
                result = .failure(error)
            }
            self?.finishSend(result, generation: generation, userMessageId: userMessage.id)
        }
        sendTask = task
        await task.value
    }

    private func finishSend(_ result: Result<AssistantResponse, Error>, generation: Int, userMessageId: String) {
        // Stopped, or the chat moved on: this answer is not wanted.
        guard generation == sendGeneration else { return }
        sendTask = nil
        pendingUserMessageId = nil
        isProcessing = false

        switch result {
        case .success(let response):
            // If backend created a new conversation, save it
            if currentConversation == nil, let newConvId = response.conversationId {
                let conv = AiConversation(
                    id: newConvId,
                    userId: "",
                    title: nil,
                    source: "ios",
                    isArchived: false,
                    createdAt: nil,
                    updatedAt: nil
                )
                currentConversation = conv
                conversations.insert(conv, at: 0)
            }

            var message = ChatMessage.fromResponse(response)
            message.actions = BetaAccess.assistantActions(message.actions, userId: currentUserId())
            chatMessages.append(message)
            followUps = response.followUps ?? []
            lastEvidence = response.evidence
            lastConfidence = response.confidence
            lastRecommendedActions = response.recommendedActions
            log("ai_response_ok")

        case .failure(let failure):
            // The question stays with «Повторить» and the reason under it.
            if let index = chatMessages.firstIndex(where: { $0.id == userMessageId }) {
                chatMessages[index].sendState = .failed(reason: AssistantErrorType.classify(failure).userMessage)
            }
            // A failed request doesn't count against the rate limit.
            lastSendTime = .distantPast
            log("ai_response_error")
        }
    }

    /// The last ten messages that went through, as `recent_messages_json`.
    static func history(_ messages: [ChatMessage]) -> [[String: String]] {
        messages.filter { $0.sendState == .sent }.suffix(10).map {
            ["role": $0.role == .user ? "user" : "assistant", "content": $0.content]
        }
    }

    // MARK: - Smart budgets

    func selectedBudgets(for message: ChatMessage) -> Set<Int> {
        if let selected = budgetSelections[message.id] { return selected }
        let budgets = SmartBudgetSelection.budgets(of: SmartBudgetSelection.action(in: message.actions))
        return SmartBudgetSelection.defaultSelection(budgets)
    }

    func toggleBudget(_ budgetIndex: Int, in message: ChatMessage) {
        var selected = selectedBudgets(for: message)
        if selected.contains(budgetIndex) {
            selected.remove(budgetIndex)
        } else {
            selected.insert(budgetIndex)
        }
        budgetSelections[message.id] = selected
    }

    // MARK: - Actions

    /// The answer whose action is being previewed or confirmed: its button
    /// shows progress and can't be tapped again.
    func isActionBusy(for message: ChatMessage) -> Bool {
        actionProcessing && message.messageId != nil && pendingMessageId == message.messageId
    }

    func requestActionPreview(_ action: AssistantAction, messageId: String?) async {
        // One action at a time.
        guard !actionProcessing else { return }
        guard let conversationId = currentConversation?.id else {
            self.error = String(localized: "assistant.noActiveConversation")
            return
        }
        let msgId = messageId ?? chatMessages.last(where: { $0.role == .assistant })?.messageId ?? ""
        guard !msgId.isEmpty else {
            self.error = String(localized: "assistant.cannotIdentifyMessage")
            return
        }
        let message = chatMessages.last(where: { $0.messageId == msgId })
        // An answer that already shows a result never runs its action again.
        guard message?.actionResult == nil else { return }

        // Smart budgets: only the ticked ones go to the preview.
        let selection = message.flatMap { budgetSelections[$0.id] }
        if action.type == .smartBudgetCreate,
           SmartBudgetSelection.count(budgets: SmartBudgetSelection.budgets(of: action), selected: selection) == 0,
           !SmartBudgetSelection.budgets(of: action).isEmpty {
            return
        }
        let narrowed = SmartBudgetSelection.narrowed(action, selected: selection)
        let payloadOverride = SmartBudgetSelection.payloadOverride(for: action, selected: selection)

        pendingAction = narrowed
        pendingMessageId = msgId
        actionProcessing = true
        error = nil

        log("ai_action_clicked")

        do {
            let response = try await repo.previewAction(
                conversationId: conversationId,
                messageId: msgId,
                action: narrowed,
                payloadOverride: payloadOverride
            )

            if let preview = response.preview {
                pendingActionPreview = preview
                pendingActionRunId = response.actionRunId
                showActionPreview = true
                log("ai_action_previewed")
            } else {
                self.error = response.error ?? String(localized: "assistant.actionFailed")
                HapticManager.error()
                clearPendingAction()
            }
        } catch {
            self.error = AssistantErrorType.classify(error).userMessage
            HapticManager.error()
            clearPendingAction()
        }

        actionProcessing = false
    }

    func confirmAction() async {
        guard !actionProcessing,
              let action = pendingAction,
              let conversationId = currentConversation?.id,
              let msgId = pendingMessageId,
              let runId = pendingActionRunId else { return }

        actionProcessing = true
        var dataMayHaveChanged = false

        do {
            let response = try await repo.confirmAction(
                conversationId: conversationId,
                messageId: msgId,
                actionRunId: runId,
                action: action
            )
            setActionResult(
                messageId: msgId,
                success: response.ok,
                message: response.ok
                    ? String(localized: "assistant.actionCompleted")
                    : (response.error ?? String(localized: "assistant.actionFailed"))
            )
            dataMayHaveChanged = response.ok
            if response.ok { HapticManager.success() } else { HapticManager.error() }
            log(response.ok ? "ai_action_executed" : "ai_action_failed")
        } catch {
            // The outcome is unknown — the server may have run it. Show the
            // failure instead of the button (a second tap could run it
            // twice) and reload, so the screens show what really happened.
            setActionResult(messageId: msgId, success: false, message: AssistantErrorType.classify(error).userMessage)
            dataMayHaveChanged = true
            HapticManager.error()
            log("ai_action_failed")
        }

        showActionPreview = false
        clearPendingAction()
        actionProcessing = false

        // Home, Операции, Бюджеты and the next question see the change.
        if dataMayHaveChanged { await reloadAfterAction() }
    }

    func cancelAction() {
        guard !actionProcessing else { return }
        showActionPreview = false
        clearPendingAction()
    }

    private func clearPendingAction() {
        pendingAction = nil
        pendingActionPreview = nil
        pendingActionRunId = nil
        pendingMessageId = nil
    }

    private func setActionResult(messageId: String, success: Bool, message: String) {
        guard let index = chatMessages.lastIndex(where: { $0.messageId == messageId }) else { return }
        chatMessages[index].actionResult = ChatMessage.ActionResultState(success: success, message: message)
    }

    private func reloadAfterAction() async {
        if let reloadData {
            await reloadData()
        } else {
            await dataStore?.loadAll()
        }
    }

    // MARK: - Feedback

    func submitPositiveFeedback(for message: ChatMessage) async {
        guard let requestId = message.requestId else { return }
        do {
            try await repo.submitFeedback(requestId: requestId, score: 1, reason: nil)
            if let index = chatMessages.firstIndex(where: { $0.id == message.id }) {
                chatMessages[index].feedback = 1
            }
            log("ai_feedback_sent", metadata: ["score": "1"])
        } catch {
            // Non-critical
        }
    }

    func submitNegativeFeedback(for message: ChatMessage, reason: FeedbackReason, customText: String?) async {
        guard let requestId = message.requestId else { return }
        let reasonText = reason == .other ? (customText ?? reason.rawValue) : reason.rawValue
        do {
            try await repo.submitFeedback(requestId: requestId, score: -1, reason: reasonText)
            if let index = chatMessages.firstIndex(where: { $0.id == message.id }) {
                chatMessages[index].feedback = -1
            }
            log("ai_feedback_sent", metadata: ["score": "-1", "reason": reason.rawValue])
        } catch {
            // Non-critical
        }
    }

    // MARK: - Analytics

    /// Server-side analytics row, fire-and-forget: it never delays a request.
    private func log(_ event: String, metadata: [String: String]? = nil) {
        let repo = self.repo
        Task { await repo.logAnalyticsEvent(event: event, metadata: metadata) }
    }

    // MARK: - Navigation Actions

    /// Returns the tab to navigate to, or nil if action is not a navigation action
    func tabForAction(_ action: AssistantAction) -> AppTab? {
        switch action.type {
        case .openTransactions: return .transactions
        case .openBudgetTab: return .budgets
        case .openSavings: return .budgets
        case .openAddExpense, .openAddIncome: return nil
        default: return nil
        }
    }

    func handleNavigationAction(_ action: AssistantAction) -> NavigationTarget? {
        switch action.type {
        case .openTransactions:
            return .transactions(
                categoryFilter: action.payload?.category,
                merchantFilter: action.payload?.merchant,
                highlightTxIds: action.payload?.txIds
            )
        case .openBudgetTab:
            return .budgets
        case .openSavings:
            return .savings
        case .openAddExpense:
            return .addExpense
        case .openAddIncome:
            return .addIncome
        default:
            return nil
        }
    }
}

// MARK: - Navigation Target

enum NavigationTarget {
    case transactions(categoryFilter: String?, merchantFilter: String?, highlightTxIds: [String]?)
    case budgets
    case savings
    case journal
    case addExpense
    case addIncome
}
