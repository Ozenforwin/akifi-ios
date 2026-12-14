import SwiftUI
import UIKit

struct AssistantView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var viewModel: AssistantViewModel
    @State private var showFeedbackSheet = false
    @State private var feedbackMessage: ChatMessage?
    @State private var feedbackReason: FeedbackReason = .notHelpful
    @State private var feedbackCustomText = ""
    @State private var showShareSheet = false
    /// The end of the chat is on screen; otherwise «К последнему» shows.
    @State private var isNearBottom = true

    /// The close (×) button — only when presented modally. As the Assistant
    /// tab (1.6) there is nothing to dismiss.
    var showsCloseButton = true

    /// Callback for navigation actions from the assistant
    var onNavigate: ((NavigationTarget) -> Void)?

    private static let typingId = "typing"
    private static let endId = "chat-end"

    var body: some View {
        FinanceServerGate(feature: .assistant) { screen }
    }

    @ViewBuilder
    private var screen: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    // A plain VStack: a chat is short, and exact heights keep
                    // `scrollTo` and «К последнему» honest — the lazy stack's
                    // estimates left a blank screen after an animated scroll
                    // at accessibility text sizes.
                    VStack(spacing: 12) {
                        if viewModel.chatMessages.isEmpty && !viewModel.isProcessing {
                            AssistantWelcomeView(
                                onPromptSelected: { prompt in
                                    Task { await viewModel.sendFollowUp(prompt) }
                                },
                                dataStore: viewModel.dataStore,
                                lastConversation: viewModel.lastConversationPreview,
                                onResume: {
                                    Task { await viewModel.resumeLastConversation() }
                                }
                            )
                            .padding(.top, 16)
                            .task { await viewModel.loadLastConversationPreview() }
                        }

                        ForEach(viewModel.chatMessages) { message in
                            bubble(for: message)
                                .id(message.id)
                                .transition(reduceMotion ? .opacity : .asymmetric(
                                    insertion: .move(edge: .bottom).combined(with: .opacity),
                                    removal: .opacity
                                ))
                        }

                        if viewModel.isProcessing {
                            HStack {
                                TypingIndicatorView()
                                Spacer()
                            }
                            .id(Self.typingId)
                        }

                        // The end of the chat, always there: a stable
                        // target for «scroll to the latest».
                        Color.clear
                            .frame(height: 1)
                            .id(Self.endId)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                .scrollDismissesKeyboard(.interactively)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    // The viewport in content coordinates, minus what the
                    // composer and the tab bar cover.
                    let visibleBottom = geometry.visibleRect.maxY - geometry.contentInsets.bottom
                    return visibleBottom >= geometry.contentSize.height - 80
                } action: { _, nearBottom in
                    // Only the «К последнему» button animates, not the list.
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        isNearBottom = nearBottom
                    }
                }
                // Bubbles and cards are content on the grouped background;
                // the composer floats over it (Messages-style, 1.6).
                .background(Color(.systemGroupedBackground))
                .overlay(alignment: .bottom) {
                    if !isNearBottom && !viewModel.chatMessages.isEmpty {
                        jumpToLatestButton(proxy)
                            .padding(.bottom, 8)
                            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    }
                }
                .akifiSafeAreaBar(edge: .bottom) { composer }
                // A new answer opens at its first line (long answers read
                // top-down); the user's own question scrolls into view.
                .onChange(of: viewModel.chatMessages.last?.id) {
                    guard let last = viewModel.chatMessages.last else { return }
                    // A question on its way: the typing indicator below it
                    // is the target (one scroll, not two racing ones).
                    if last.role == .user && viewModel.isProcessing { return }
                    let anchor: UnitPoint = last.role == .assistant ? .top : .bottom
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
                        proxy.scrollTo(last.id, anchor: anchor)
                    }
                }
                .onChange(of: viewModel.isProcessing) {
                    guard viewModel.isProcessing else { return }
                    // Next run-loop turn: the typing row inserted by this
                    // very change is laid out by then.
                    Task { @MainActor in
                        scrollToLatest(proxy, onlyIfFollowing: false)
                    }
                }
                // «Остановлено» / the failure with «Повторить» grows the
                // last question: keep it in view.
                .onChange(of: viewModel.chatMessages.last?.sendState) {
                    scrollToLatest(proxy, onlyIfFollowing: false)
                }
                // A hint or an error makes the composer taller: someone
                // reading the end keeps seeing it.
                .onChange(of: viewModel.error) { scrollToLatest(proxy, onlyIfFollowing: true) }
                .onChange(of: viewModel.microphoneDenied) { scrollToLatest(proxy, onlyIfFollowing: true) }
            }
            .navigationTitle(String(localized: "assistant.title"))
            // A tab root gets the large title; the modal sheet stays inline.
            .navigationBarTitleDisplayMode(showsCloseButton ? .inline : .large)
            .toolbar {
                if showsCloseButton {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await viewModel.startNewConversation() }
                        } label: {
                            Label(String(localized: "assistant.newChat"), systemImage: "plus.message")
                        }
                        Button {
                            viewModel.showConversations = true
                        } label: {
                            Label(String(localized: "assistant.history"), systemImage: "clock")
                        }
                        if viewModel.currentConversation != nil {
                            // Invites another Akifi user by email — not the
                            // system share sheet, so not its icon.
                            Button {
                                showShareSheet = true
                            } label: {
                                Label(String(localized: "assistant.share"), systemImage: "person.badge.plus")
                            }
                        }
                    } label: {
                        // The glass toolbar plate (iOS 26) already draws the circle.
                        Image(systemName: AkifiGlassRendering.current == .liquidGlass ? "ellipsis" : "ellipsis.circle")
                    }
                    .accessibilityLabel(String(localized: "assistant.chatMenu"))
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let conv = viewModel.currentConversation {
                    ShareConversationSheet(conversation: conv)
                }
            }
            .sheet(isPresented: $viewModel.showConversations) {
                ConversationListView(viewModel: viewModel)
            }
            // R8: consent before anything is sent to the AI providers.
            // Swiping the sheet away is a decline.
            .sheet(isPresented: $viewModel.showAIConsent, onDismiss: {
                viewModel.declineAIConsent()
            }) {
                AIConsentSheet(
                    onAccept: { Task { await viewModel.acceptAIConsent() } },
                    onDecline: { viewModel.declineAIConsent() }
                )
            }
            .sheet(isPresented: $viewModel.showActionPreview, onDismiss: {
                viewModel.cancelAction()
            }) {
                if let action = viewModel.pendingAction,
                   let preview = viewModel.pendingActionPreview {
                    ActionPreviewSheet(
                        action: action,
                        preview: preview,
                        isProcessing: viewModel.actionProcessing,
                        onConfirm: {
                            Task { await viewModel.confirmAction() }
                        },
                        onCancel: {
                            viewModel.cancelAction()
                        }
                    )
                    // The sheet stays until the confirm has its answer.
                    .interactiveDismissDisabled(viewModel.actionProcessing)
                }
            }
            .sheet(isPresented: $showFeedbackSheet) {
                FeedbackSheet(
                    reason: $feedbackReason,
                    customText: $feedbackCustomText,
                    onSubmit: {
                        if let message = feedbackMessage {
                            Task {
                                await viewModel.submitNegativeFeedback(
                                    for: message,
                                    reason: feedbackReason,
                                    customText: feedbackReason == .other ? feedbackCustomText : nil
                                )
                            }
                        }
                        showFeedbackSheet = false
                    },
                    onCancel: {
                        showFeedbackSheet = false
                    }
                )
            }
        }
    }

    private func bubble(for message: ChatMessage) -> some View {
        MessageBubbleView(
            message: message,
            selectedBudgets: viewModel.selectedBudgets(for: message),
            isActionBusy: viewModel.isActionBusy(for: message),
            canRetry: !viewModel.isProcessing,
            onAction: { action in
                Task {
                    await viewModel.requestActionPreview(action, messageId: message.messageId)
                }
            },
            onRecommendedAction: { rec in
                handleRecommendedAction(rec)
            },
            onThumbsUp: {
                Task { await viewModel.submitPositiveFeedback(for: message) }
            },
            onThumbsDown: {
                feedbackMessage = message
                feedbackReason = .notHelpful
                feedbackCustomText = ""
                showFeedbackSheet = true
            },
            onToggleBudget: { index in
                viewModel.toggleBudget(index, in: message)
            },
            onRetry: {
                Task { await viewModel.retry(messageId: message.id) }
            }
        )
    }

    /// The end of the chat (below the typing indicator / last message).
    private func scrollToLatest(_ proxy: ScrollViewProxy, onlyIfFollowing: Bool) {
        guard !onlyIfFollowing || isNearBottom else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
            proxy.scrollTo(Self.endId, anchor: .bottom)
        }
    }

    /// «К последнему»: back to the end of the chat after scrolling up.
    private func jumpToLatestButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            scrollToLatest(proxy, onlyIfFollowing: false)
        } label: {
            Image(systemName: "arrow.down")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.akifiSecondary)
        .buttonBorderShape(.circle)
        .accessibilityLabel(String(localized: "assistant.jumpToLatest"))
    }

    /// Follow-up suggestions, the last error and the input capsule — the
    /// floating controls layer at the bottom of the chat.
    private var composer: some View {
        VStack(spacing: 8) {
            if !viewModel.followUps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.followUps, id: \.self) { followUp in
                            Button {
                                Task { await viewModel.sendFollowUp(followUp) }
                            } label: {
                                Text(followUp)
                                    .font(.subheadline)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.akifiSecondary)
                            .buttonBorderShape(.capsule)
                            // One question at a time.
                            .disabled(viewModel.isProcessing)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 2)
                }
            }

            if viewModel.microphoneDenied {
                microphoneDeniedBanner
            }

            if let error = viewModel.error {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .akifiGlassBanner()
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }

            AssistantInputBar(
                text: $viewModel.inputText,
                isProcessing: viewModel.isProcessing,
                isRecording: viewModel.isRecording,
                isTranscribing: viewModel.isTranscribing,
                recordingDuration: viewModel.recordingDuration,
                onSend: { Task { await viewModel.send() } },
                onStop: { viewModel.stopReply() },
                onStartRecording: { Task { await viewModel.startRecording() } },
                onStopRecording: { Task { await viewModel.stopRecordingAndTranscribe() } },
                onCancelRecording: { viewModel.cancelRecording() }
            )
        }
        .padding(.top, 8)
    }

    /// Voice needs the microphone: say so and offer the way to turn it on.
    /// Stacked at accessibility text sizes.
    private var microphoneDeniedBanner: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return layout {
            Label {
                Text(String(localized: "quickEntry.sheet.voice.deniedMicrophone"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "mic.slash")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.warning)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "assistant.voice.openSettings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
        }
        .akifiGlassBanner()
    }

    private func handleRecommendedAction(_ rec: RecommendedAction) {
        let action = AssistantAction(
            type: AssistantActionType(rawValue: rec.actionType.rawValue) ?? .openTransactions,
            label: rec.label,
            payload: rec.payload.map {
                ActionPayload(
                    txIds: $0.txIds, category: $0.category,
                    merchant: $0.merchant, minAmount: $0.minAmount,
                    amount: nil, type: nil, categoryId: nil,
                    accountId: nil, description: nil, date: nil,
                    budgetId: nil, categoryIds: nil, accountIds: nil,
                    periodType: nil, budgetType: nil,
                    goalId: nil, goalName: nil, targetAmount: nil
                )
            }
        )
        if let target = viewModel.handleNavigationAction(action) {
            // Modal: close first. As a tab: the target switches tabs itself.
            if showsCloseButton { dismiss() }
            onNavigate?(target)
        }
    }
}

// MARK: - Feedback Sheet

struct FeedbackSheet: View {
    @Binding var reason: FeedbackReason
    @Binding var customText: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Picker(selection: $reason) {
                    ForEach(FeedbackReason.allCases, id: \.self) { r in
                        Text(r.displayName).tag(r)
                    }
                } label: {
                    Text(String(localized: "feedback.whatWentWrong"))
                }
                .pickerStyle(.inline)

                if reason == .other {
                    Section {
                        TextField(String(localized: "feedback.describeProblem"), text: $customText, axis: .vertical)
                            .lineLimit(2...4)
                    }
                }
            }
            .navigationTitle(String(localized: "feedback.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.send")) { onSubmit() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Welcome

struct AssistantWelcomeView: View {
    let onPromptSelected: (String) -> Void
    var dataStore: DataStore?
    var lastConversation: ConversationPreview?
    var onResume: (() -> Void)?

    @ScaledMetric(relativeTo: .largeTitle) private var avatarSize: CGFloat = 48

    var body: some View {
        VStack(spacing: 20) {
            // The Assistant's own avatar keeps the AI gradient (1.6 rule).
            Image(systemName: "sparkles")
                .font(.system(size: avatarSize))
                .foregroundStyle(
                    LinearGradient(colors: [.aiGradientStart, .aiGradientEnd], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(String(localized: "assistant.welcome"))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)

                Text(String(localized: "assistant.welcomeSubtitle"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }

            if let preview = lastConversation, let onResume {
                ContinueLastChatCard(preview: preview, onTap: onResume)
            }

            QuickPromptsView(onSelect: onPromptSelected, dataStore: dataStore)
        }
    }
}

/// Surfaces the most recent unfinished chat at the top of the welcome
/// screen so the user can pick up where they left off without scrolling
/// through the conversations sheet.
struct ContinueLastChatCard: View {
    let preview: ConversationPreview
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(String(localized: "assistant.continueLast"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        if let updated = preview.conversation.updatedAt,
                           let date = AppDateFormatters.parseTimestamp(updated) {
                            Text(date, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let title = preview.conversation.title, !title.isEmpty {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let answer = preview.lastAnswer, !answer.isEmpty {
                        Text(answer)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .akifiCard(padding: 14)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Input Bar

/// The composer: one glass capsule floating at the bottom of the chat
/// (like Messages on iOS 26) holding the text field and the send / voice
/// button; while an answer is pending that button is «Остановить»; while
/// recording it shows the timer between cancel and «done».
struct AssistantInputBar: View {
    @Binding var text: String
    let isProcessing: Bool
    let isRecording: Bool
    let isTranscribing: Bool
    let recordingDuration: TimeInterval
    let onSend: () -> Void
    var onStop: () -> Void = {}
    let onStartRecording: () -> Void
    let onStopRecording: () -> Void
    let onCancelRecording: () -> Void

    /// Half the single-line height: a capsule for one line, rounded
    /// corners once the text wraps.
    private static let cornerRadius: CGFloat = 22

    private var hasText: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            if isRecording {
                recordingContent
            } else if isTranscribing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(String(localized: "assistant.transcribing"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                TextField(String(localized: "assistant.askSomething"), text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .padding(.leading, 16)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if isProcessing {
                    // A real stop: cancels the request (the next question
                    // can be typed meanwhile and sent after).
                    Button(action: onStop) {
                        Image(systemName: "stop.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accent)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(String(localized: "assistant.stop"))
                } else if hasText {
                    Button(action: onSend) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accent)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(String(localized: "common.send"))
                } else {
                    Button(action: onStartRecording) {
                        Image(systemName: "mic.fill")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(String(localized: "assistant.voiceInput"))
                }
            }
        }
        .padding(.trailing, 2)
        .frame(minHeight: 44)
        .akifiGlass(in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var recordingContent: some View {
        HStack(spacing: 8) {
            Button(action: onCancelRecording) {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.red)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(String(localized: "common.cancel"))

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(.red)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(formatDuration(recordingDuration))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .frame(minHeight: 44)

            Spacer()

            // Ends the recording; the transcript lands in the field for review.
            Button(action: onStopRecording) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accent)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(String(localized: "assistant.voice.done"))
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        let s = Int(seconds) % 60
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - Typing Indicator

struct TypingIndicatorView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animating = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { index in
                Circle()
                    .fill(.secondary)
                    .frame(width: 6, height: 6)
                    // Reduce Motion: three still dots, fading left to right.
                    .scaleEffect(reduceMotion ? 1 : (animating ? 1.0 : 0.5))
                    .opacity(reduceMotion ? 1 - Double(index) * 0.3 : 1)
                    .animation(
                        reduceMotion ? nil : .easeInOut(duration: 0.6)
                            .repeatForever()
                            .delay(Double(index) * 0.2),
                        value: animating
                    )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(String(localized: "common.loading"))
        .onAppear { animating = !reduceMotion }
        .onChange(of: reduceMotion) { animating = !reduceMotion }
    }
}

// MARK: - Conversation List

struct ConversationListView: View {
    let viewModel: AssistantViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if viewModel.conversations.isEmpty {
                    emptyState
                } else {
                    ForEach(viewModel.conversations) { conversation in
                        Button {
                            Task {
                                await viewModel.selectConversation(conversation)
                                dismiss()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(conversation.title ?? String(localized: "assistant.newConversation"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                if let date = AssistantHistoryDate.label(conversation.updatedAt ?? conversation.createdAt) {
                                    Text(date)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { await viewModel.archiveConversation(conversation) }
                            } label: {
                                Label(String(localized: "common.archive"), systemImage: "archivebox")
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "assistant.history"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                }
            }
            .task {
                await viewModel.loadConversations()
            }
        }
    }

    /// No list yet: rows in their real shape while loading (no flash of
    /// «Нет бесед»), the failure with «Повторить», or the real empty state.
    @ViewBuilder
    private var emptyState: some View {
        switch viewModel.conversationsState {
        case .idle, .loading:
            ForEach(0..<4, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "assistant.newConversation"))
                        .font(.subheadline.weight(.medium))
                    Text(String(localized: "date.yesterday"))
                        .font(.caption)
                }
                .akifiSkeleton(true)
            }
        case .failed:
            ContentUnavailableView {
                Label(String(localized: "assistant.history.loadFailed"), systemImage: "exclamationmark.icloud")
            } actions: {
                Button(String(localized: "assistant.retry")) {
                    Task { await viewModel.loadConversations() }
                }
                .buttonStyle(.akifiSecondary)
            }
            .listRowBackground(Color.clear)
        case .loaded:
            ContentUnavailableView(String(localized: "assistant.noConversations"), systemImage: "bubble.left.and.bubble.right")
                .listRowBackground(Color.clear)
        }
    }
}
