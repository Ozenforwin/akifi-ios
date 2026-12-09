import SwiftUI

/// Collected entry point for features that haven't graduated to the
/// main app surfaces yet. Grouping them here keeps the primary Settings
/// screen calm and makes the BETA state explicit — user sees the badge
/// as they enter AND on each row.
///
/// Graduation criteria (informal): a feature leaves this screen when
/// (a) it has a dedicated Tab or Home shortcut, (b) its visual polish
/// matches the shipped surfaces, (c) there are zero known data bugs.
struct BetaFeaturesView: View {
    @Environment(AppViewModel.self) private var appViewModel

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        SettingsIconTile(systemName: "flask.fill", color: .orange)
                        Text(String(localized: "settings.beta.introTitle"))
                            .font(.headline)
                    }
                    Text(String(localized: "settings.beta.introBody"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }

            Section(String(localized: "settings.beta.section.netWorth")) {
                NavigationLink {
                    NetWorthDashboardView()
                } label: {
                    SettingsRow(
                        icon: "chart.line.uptrend.xyaxis",
                        color: .green,
                        title: String(localized: "netWorth.title"),
                        badge: "BETA"
                    )
                }

                NavigationLink {
                    NetWorthAssetsBetaEntry()
                } label: {
                    SettingsRow(
                        icon: "building.2.fill",
                        color: .green,
                        title: String(localized: "netWorth.assets.title"),
                        badge: "BETA"
                    )
                }

                NavigationLink {
                    NetWorthLiabilitiesBetaEntry()
                } label: {
                    SettingsRow(
                        icon: "creditcard.fill",
                        color: .red,
                        title: String(localized: "netWorth.liabilities.title"),
                        badge: "BETA"
                    )
                }
            }

            Section(String(localized: "settings.beta.section.investing")) {
                NavigationLink {
                    PortfolioDashboardView()
                } label: {
                    SettingsRow(
                        icon: "chart.pie.fill",
                        color: .accent,
                        title: String(localized: "portfolio.title"),
                        badge: "BETA"
                    )
                }

                NavigationLink {
                    FIREProjectionView()
                } label: {
                    SettingsRow(
                        icon: "flag.checkered",
                        color: .accent,
                        title: String(localized: "fire.title"),
                        badge: "BETA"
                    )
                }

                NavigationLink {
                    CompoundCalculatorView()
                } label: {
                    SettingsRow(
                        icon: "function",
                        color: .accent,
                        title: String(localized: "compound.title"),
                        badge: "BETA"
                    )
                }
            }

            Section(String(localized: "settings.beta.section.planning")) {
                NavigationLink {
                    SavingsGoalListView()
                } label: {
                    SettingsRow(
                        icon: "target",
                        color: .green,
                        title: String(localized: "home.savings"),
                        badge: "BETA"
                    )
                }

                NavigationLink {
                    DepositListView()
                } label: {
                    SettingsRow(
                        icon: "percent",
                        color: .purple,
                        title: String(localized: "deposit.title"),
                        badge: "BETA"
                    )
                }

                NavigationLink {
                    ChallengesListView()
                } label: {
                    SettingsRow(
                        icon: "flag.checkered",
                        color: .orange,
                        title: String(localized: "challenges.title"),
                        badge: "BETA"
                    )
                }
            }

            Section(String(localized: "settings.beta.section.insights")) {
                NavigationLink {
                    ReportsView()
                } label: {
                    SettingsRow(
                        icon: "doc.text.fill",
                        color: .purple,
                        title: String(localized: "reports.title"),
                        badge: "BETA"
                    )
                }

                // Notes and monthly reflections; the weekly-digest push
                // opens it too (`AppScreen.journal`).
                NavigationLink {
                    AppScreen.journal.destination
                } label: {
                    SettingsRow(
                        icon: "book.fill",
                        color: .indigo,
                        title: String(localized: "journal.title"),
                        badge: "BETA"
                    )
                }
            }
        }
        .listStyle(.insetGrouped)
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "settings.beta.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension AppScreen {
    /// The screen itself, without a navigation stack — pushed from Settings
    /// («Бета-функции», «Виджеты»), or wrapped by `AppScreenSheet`.
    @MainActor @ViewBuilder
    var destination: some View {
        switch self {
        case .journal: JournalView()
        case .savings: SavingsGoalListView()
        case .widgetSettings: WidgetSettingsView()
        case .achievements: AchievementsView()
        }
    }
}

/// A Beta screen opened from outside Settings (a tapped notification, the
/// assistant): over the current tab with its own stack and a close button,
/// so the user is not pulled out of where they were.
struct AppScreenSheet: View {
    let screen: AppScreen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            screen.destination
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(String(localized: "common.close"))
                    }
                }
        }
        .onAppear { AnalyticsService.logScreen(screen.screenName) }
    }
}

/// Same wrappers that Settings used — duplicated here so the beta
/// collection doesn't depend on symbols in `SettingsView.swift`.
private struct NetWorthAssetsBetaEntry: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = NetWorthViewModel()

    var body: some View {
        AssetListView(viewModel: viewModel)
            .task {
                await viewModel.load(
                    dataStore: appViewModel.dataStore,
                    currencyManager: appViewModel.currencyManager
                )
            }
    }
}

private struct NetWorthLiabilitiesBetaEntry: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = NetWorthViewModel()

    var body: some View {
        LiabilityListView(viewModel: viewModel)
            .task {
                await viewModel.load(
                    dataStore: appViewModel.dataStore,
                    currencyManager: appViewModel.currencyManager
                )
            }
    }
}
