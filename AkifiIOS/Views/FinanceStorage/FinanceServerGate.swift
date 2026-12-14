import SwiftUI

/// What can't work while the finances are only on this iPhone (ADR-004).
enum FinanceServerFeature: String, CaseIterable, Identifiable {
    case sharedAccount, sharedBudget, invite, bankImport, assistant
    /// Settings → «Перенести на сервер».
    case settings

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .sharedAccount: "person.2.fill"
        case .sharedBudget: "chart.pie.fill"
        case .invite: "person.badge.plus"
        case .bankImport: "doc.text.magnifyingglass"
        case .assistant: "sparkles"
        case .settings: "icloud.fill"
        }
    }

    /// A plain key: interpolated into the literal, it would be a format.
    var titleKey: String { "financeStorage.consent.title." + rawValue }
    var title: String { String(localized: String.LocalizationValue(titleKey)) }
}

/// A screen that needs the server: itself, or — with the finances on this
/// iPhone — the question whether to move them. Nothing is sent before the
/// answer.
struct FinanceServerGate<Content: View>: View {
    let feature: FinanceServerFeature
    @ViewBuilder let content: () -> Content

    @State private var isOnDevice = FinanceStorage.shared.isOnDevice

    var body: some View {
        if isOnDevice {
            FinanceConsentView(feature: feature) { withAnimation { isOnDevice = false } }
        } else {
            content()
        }
    }
}

/// «Перенести финансы на сервер?»
struct FinanceConsentView: View {
    @Environment(AppViewModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let feature: FinanceServerFeature
    let onMoved: () -> Void

    @State private var mover = FinanceMover()
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 34

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: feature.icon)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: iconSize * 2.2, height: iconSize * 2.2)
                    .background(Color.accent.gradient, in: Circle())
                    .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text(feature.title)
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(String(localized: "financeStorage.consent.body"))
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 14) {
                    row("tray.and.arrow.up", "financeStorage.consent.what")
                    row("person.2", "financeStorage.consent.who")
                    row("arrow.uturn.backward", "financeStorage.consent.back")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .akifiCard()

                if case .failed(let message) = mover.state {
                    Label(message, systemImage: "exclamationmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(.systemGroupedBackground))
        .akifiSafeAreaBar(edge: .bottom, hardEdge: true) { buttons }
        .interactiveDismissDisabled(mover.isMoving)
        .navigationBarBackButtonHidden(mover.isMoving)
        .onAppear { AnalyticsService.logEvent("finance_server_asked", params: ["target": feature.rawValue]) }
    }

    @ViewBuilder
    private var buttons: some View {
        VStack(spacing: 8) {
            if case .moving(let done) = mover.state {
                ProgressView(value: done) {
                    Text(String(localized: "financeStorage.consent.moving"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            } else {
                Button {
                    Task {
                        guard await mover.move(app) else { return HapticManager.error() }
                        HapticManager.success()
                        AnalyticsService.logEvent("finance_server_accepted", params: ["target": feature.rawValue])
                        onMoved()
                    }
                } label: {
                    Text(String(localized: "financeStorage.consent.accept"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)
                .controlSize(.large)

                Button { dismiss() } label: {
                    Text(String(localized: "financeStorage.consent.decline"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiSecondary)
                .controlSize(.large)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private func row(_ icon: String, _ key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Color.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(String(localized: String.LocalizationValue(key)))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
