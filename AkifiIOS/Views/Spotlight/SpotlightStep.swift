import Foundation

// MARK: - Spotlight Targets

enum SpotlightTarget: String, CaseIterable {
    case profileAvatar
    case accountCard
    case summaryCards
    case insightCards
    case debtsCard
    case fabButton
    case transactionsList
    case analyticsChart
    case budgetCard
    case subscriptions
}

// MARK: - Tooltip Position

enum TooltipPosition {
    case above, below
}

// MARK: - Step Definition

/// One stop of the tour. Every target must be anchored with
/// `.spotlight(_:)` on its `tab`; a step whose target isn't on screen is
/// skipped after `SpotlightManager.anchorGracePeriod`.
struct SpotlightStep {
    let target: SpotlightTarget
    let tab: AppTab
    let titleKey: String
    let descriptionKey: String
    let tooltipPosition: TooltipPosition
    let cornerRadius: CGFloat
    let padding: CGFloat

    /// The whole tour: every lesson's steps, lesson by lesson.
    static var allSteps: [SpotlightStep] {
        TutorialLesson.allCases.flatMap(\.steps)
    }

    /// The step that points at `target`.
    static func step(for target: SpotlightTarget) -> SpotlightStep {
        switch target {
        case .profileAvatar:
            SpotlightStep(target: target, tab: .home,
                          titleKey: "spotlight.profile.title", descriptionKey: "spotlight.profile.description",
                          tooltipPosition: .below, cornerRadius: 20, padding: 6)
        case .accountCard:
            SpotlightStep(target: target, tab: .home,
                          titleKey: "spotlight.accountCard.title", descriptionKey: "spotlight.accountCard.description",
                          tooltipPosition: .below, cornerRadius: 20, padding: 8)
        case .summaryCards:
            SpotlightStep(target: target, tab: .home,
                          titleKey: "spotlight.summary.title", descriptionKey: "spotlight.summary.description",
                          tooltipPosition: .above, cornerRadius: 16, padding: 6)
        case .insightCards:
            SpotlightStep(target: target, tab: .home,
                          titleKey: "spotlight.insights.title", descriptionKey: "spotlight.insights.description",
                          tooltipPosition: .below, cornerRadius: 16, padding: 6)
        case .debtsCard:
            SpotlightStep(target: target, tab: .home,
                          titleKey: "spotlight.debts.title", descriptionKey: "spotlight.debts.description",
                          tooltipPosition: .below, cornerRadius: 20, padding: 6)
        case .fabButton:
            SpotlightStep(target: target, tab: .home,
                          titleKey: "spotlight.fab.title", descriptionKey: "spotlight.fab.description",
                          tooltipPosition: .above, cornerRadius: 28, padding: 8)
        // 1.6: no Assistant step. The Assistant is a system tab item now
        // (the trailing round tab) and UIKit offers no public way to get a
        // tab item's frame, so the step would point at nothing. The
        // `spotlight.ai.*` strings stay in the catalog for a future anchor.
        case .transactionsList:
            SpotlightStep(target: target, tab: .transactions,
                          titleKey: "spotlight.transactions.title", descriptionKey: "spotlight.transactions.description",
                          tooltipPosition: .below, cornerRadius: 16, padding: 6)
        case .analyticsChart:
            SpotlightStep(target: target, tab: .analytics,
                          titleKey: "spotlight.analytics.title", descriptionKey: "spotlight.analytics.description",
                          tooltipPosition: .below, cornerRadius: 16, padding: 6)
        case .budgetCard:
            SpotlightStep(target: target, tab: .budgets,
                          titleKey: "spotlight.budgets.title", descriptionKey: "spotlight.budgets.description",
                          tooltipPosition: .below, cornerRadius: 16, padding: 6)
        case .subscriptions:
            SpotlightStep(target: target, tab: .budgets,
                          titleKey: "spotlight.subscriptions.title", descriptionKey: "spotlight.subscriptions.description",
                          tooltipPosition: .above, cornerRadius: 16, padding: 6)
        }
    }
}

// MARK: - Lessons

/// The tour cut into lessons, one per feature (Settings → «Обучение»:
/// «Пройдено уроков N из M», each lesson runs on its own — Vladimir,
/// 2026-11-28, after another app's onboarding). The full tour is every
/// lesson in this order. Pure, unit-tested.
enum TutorialLesson: String, CaseIterable, Identifiable, Sendable {
    case accounts, firstEntry, insights, debts, history, analytics, budgets, profile

    var id: String { rawValue }

    var titleKey: String { "tutorial.lesson.\(rawValue)" }

    var targets: [SpotlightTarget] {
        switch self {
        case .accounts: [.accountCard, .summaryCards]
        case .firstEntry: [.fabButton]
        case .insights: [.insightCards]
        case .debts: [.debtsCard]
        case .history: [.transactionsList]
        case .analytics: [.analyticsChart]
        case .budgets: [.budgetCard, .subscriptions]
        case .profile: [.profileAvatar]
        }
    }

    var steps: [SpotlightStep] { targets.map(SpotlightStep.step(for:)) }

    /// SF Symbol of the lesson's row.
    var systemImage: String {
        switch self {
        case .accounts: "creditcard.fill"
        case .firstEntry: "plus.circle.fill"
        case .insights: "sparkles"
        case .debts: "arrow.left.arrow.right"
        case .history: "list.bullet.rectangle.fill"
        case .analytics: "chart.bar.fill"
        case .budgets: "wallet.bifold.fill"
        case .profile: "person.crop.circle.fill"
        }
    }

    /// The lesson a step belongs to.
    static func lesson(for target: SpotlightTarget) -> TutorialLesson? {
        allCases.first { $0.targets.contains(target) }
    }
}

/// Which lessons were gone through (this device).
enum TutorialProgress {
    static let key = "tutorial_lessons_done"

    static func load(_ defaults: UserDefaults) -> Set<TutorialLesson> {
        Set((defaults.stringArray(forKey: key) ?? []).compactMap(TutorialLesson.init(rawValue:)))
    }

    static func save(_ lessons: Set<TutorialLesson>, to defaults: UserDefaults) {
        defaults.set(lessons.map(\.rawValue).sorted(), forKey: key)
    }
}
