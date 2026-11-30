import SwiftUI

/// Settings → «Обучение» (1.6.1, after another app's onboarding Vladimir
/// liked): how far the tour was gone through, the whole tour again, and
/// every lesson on its own. A lesson runs on Home's tabs, so asking for
/// one closes Settings first (`SpotlightManager.request`).
struct TutorialView: View {
    /// Optional: the UI harness shows Settings without the app's root.
    @Environment(SpotlightManager.self) private var spotlight: SpotlightManager?
    /// The Apple Pay lesson is a page, not a tour (`ApplePaySetupView`).
    @AppStorage("tutorial_applePay_seen") private var applePaySeen = false

    private var done: Set<TutorialLesson> { spotlight?.completedLessons ?? [] }

    var body: some View {
        List {
            Section {
                progressCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                Button {
                    run(TutorialLesson.allCases)
                } label: {
                    Text(String(localized: "tutorial.replay"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)
                .controlSize(.large)
                .disabled(spotlight == nil)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section(String(localized: "tutorial.byFeature")) {
                ForEach(TutorialLesson.allCases) { lesson in
                    lessonRow(lesson)
                }
                NavigationLink {
                    ApplePaySetupView()
                } label: {
                    HStack(spacing: 12) {
                        SettingsIconTile(systemName: "wave.3.right", color: .indigo)
                        Text(String(localized: "tutorial.lesson.applePay"))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        if applePaySeen {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color.income)
                                .accessibilityLabel(String(localized: "tutorial.done"))
                        }
                    }
                }
            }
        }
        .navigationTitle(String(localized: "settings.tutorial"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// «Обучение · Как пользоваться Akifi · Пройдено уроков N из M» on a
    /// card in the app's colour.
    private var progressCard: some View {
        let total = TutorialLesson.allCases.count + 1
        let count = done.count + (applePaySeen ? 1 : 0)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "graduationcap.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "settings.tutorial"))
                        .font(.headline)
                    Text(String(localized: "tutorial.subtitle"))
                        .font(.subheadline)
                        .opacity(0.85)
                }
            }
            Spacer(minLength: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "tutorial.progress.title"))
                    .font(.subheadline)
                    .opacity(0.85)
                Text(String(localized: "tutorial.progress \(count) \(total)"))
                    .font(.largeTitle.weight(.bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            ProgressView(value: Double(count), total: Double(max(total, 1)))
                .tint(.white)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.white)
        .frame(minHeight: 180, alignment: .topLeading)
        .accountColorCard(AccountCardLook(colorHex: "#3B82F6", tint: 100, texture: "waves"))
        .accessibilityElement(children: .combine)
    }

    private func lessonRow(_ lesson: TutorialLesson) -> some View {
        let isDone = done.contains(lesson)
        let title = String(localized: String.LocalizationValue(lesson.titleKey))
        return Button {
            run([lesson])
        } label: {
            HStack(spacing: 12) {
                SettingsIconTile(systemName: lesson.systemImage, color: Self.tint(lesson))
                Text(title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.income)
                        .accessibilityLabel(String(localized: "tutorial.done"))
                } else {
                    Text(String(localized: "tutorial.steps \(lesson.targets.count)"))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(spotlight == nil)
    }

    private func run(_ lessons: [TutorialLesson]) {
        HapticManager.light()
        spotlight?.request(lessons)
    }

    static func tint(_ lesson: TutorialLesson) -> Color {
        switch lesson {
        case .accounts: .green
        case .firstEntry: .blue
        case .insights: .orange
        case .debts: .teal
        case .history: .indigo
        case .analytics: .purple
        case .budgets: .pink
        case .profile: .gray
        }
    }
}

/// «Знакомство с Akifi»: the invitation a new user gets instead of the
/// tour starting by itself — «Показать» runs it, «Позже» leaves it to
/// Settings → «Обучение». Three cards fan in above the text.
struct TutorialIntroCard: View {
    let onShow: () -> Void
    let onLater: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fanned = false

    private let samples: [(key: String, icon: String, hex: String)] = [
        ("tutorial.intro.card.cash", "💵", "#64748B"),
        ("tutorial.intro.card.card", "💳", "#22C55E"),
        ("tutorial.intro.card.deposit", "🏦", "#F59E0B"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            illustration
                .frame(maxWidth: .infinity)
                .frame(height: 150, alignment: .top)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "tutorial.intro.title"))
                    .font(.title2.weight(.bold))
                Text(String(localized: "tutorial.intro.body"))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                Button(action: onShow) {
                    Text(String(localized: "tutorial.intro.show"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)
                .controlSize(.large)

                Button(action: onLater) {
                    Text(String(localized: "tutorial.intro.later"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiSecondary)
                .controlSize(.large)

                Text(String(localized: "tutorial.intro.footer"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .akifiCard()
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.3).delay(0.15)) {
                fanned = true
            }
        }
    }

    /// Three small account cards that slide out of one another.
    private var illustration: some View {
        ZStack(alignment: .top) {
            ForEach(Array(samples.enumerated()), id: \.offset) { index, sample in
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                HStack(spacing: 8) {
                    Text(sample.icon)
                    Text(String(localized: String.LocalizationValue(sample.key)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                // Two fanned steps (2 × 30) + the front card fit the
                // 150 pt illustration exactly.
                .frame(width: 230, height: 90, alignment: .topLeading)
                .background { AccountCardColorFill(look: AccountCardLook(colorHex: sample.hex, tint: 100, texture: nil), shape: shape) }
                .offset(y: fanned ? CGFloat(index) * 30 : 0)
                .scaleEffect(fanned ? 1 : 0.92 + 0.04 * CGFloat(index))
                .zIndex(Double(index))
            }
        }
    }
}
