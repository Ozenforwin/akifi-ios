import SwiftUI
import UserNotifications
import XCTest
@testable import AkifiIOS

// UX audit 2026-11-29, stream S5: push / assistant routing to the Beta
// screens, Settings helpers (notifications, export, categories), the Аки
// widgets' type and privacy, and the Russian / English plural strings.

// MARK: - Routing

@MainActor
final class AppScreenRoutingTests: XCTestCase {

    func test_pushTargets_journalAndSavingsOpenTheirScreens() {
        // The weekly digest (NotificationManager) and the savings-milestone
        // push (smart-notifications) used to be ignored.
        XCTAssertEqual(PushRoute(pushTarget: "journal"), .screen(.journal))
        XCTAssertEqual(PushRoute(pushTarget: "savings"), .screen(.savings))
        XCTAssertEqual(PushRoute(pushTarget: "goals"), .screen(.savings))
        XCTAssertEqual(PushRoute(pushTarget: AppScreen.journal.rawValue), .screen(.journal),
                       "the digest's payload is the journal screen's raw value")
    }

    func test_pushTargets_tabsUnchanged() {
        XCTAssertEqual(PushRoute(pushTarget: "home"), .tab(.home))
        XCTAssertEqual(PushRoute(pushTarget: "transactions"), .tab(.transactions))
        XCTAssertEqual(PushRoute(pushTarget: "budget"), .tab(.budgets))
        XCTAssertEqual(PushRoute(pushTarget: "budgets"), .tab(.budgets))
        XCTAssertEqual(PushRoute(pushTarget: "analytics"), .tab(.analytics))
        XCTAssertNil(PushRoute(pushTarget: "assistant"))
        XCTAssertNil(PushRoute(pushTarget: ""))
        XCTAssertNil(PushRoute(pushTarget: "Journal"), "payloads are lower-case keys")
    }

    func test_inbox_keepsTheRouteUntilTakenOnce() {
        let inbox = PushRouteInbox()
        XCTAssertNil(inbox.take())
        inbox.receive("nonsense")
        XCTAssertNil(inbox.pending, "an unknown payload is dropped")
        inbox.receive("journal")
        XCTAssertEqual(inbox.pending, .screen(.journal), "waits for the signed-in UI (cold start)")
        XCTAssertEqual(inbox.take(), .screen(.journal))
        XCTAssertNil(inbox.take(), "taken once")
        inbox.receive("budget")
        inbox.receive("savings")
        XCTAssertEqual(inbox.take(), .screen(.savings), "the latest tap wins")
    }

    func test_assistant_savingsOpensTheGoalsListNotBudgets() {
        XCTAssertEqual(AssistantRoute(.savings), .openScreen(.savings))
        XCTAssertEqual(AssistantRoute(.journal), .openScreen(.journal))
        XCTAssertEqual(AssistantRoute(.budgets), .selectTab(.budgets))
    }

    func test_screens_haveAnalyticsNames() {
        XCTAssertEqual(AppScreen.journal.screenName, "Journal")
        XCTAssertEqual(AppScreen.savings.screenName, "Savings")
        XCTAssertEqual(Set(AppScreen.allCases.map(\.id)).count, AppScreen.allCases.count)
    }

    /// «Смотреть достижения» on the milestone widget opened Home
    /// (2026-12-09): its link must lead to the achievements screen.
    func test_milestoneWidgetButton_opensAchievements() {
        let url = URL(string: AkiCopy.achievementsLink)!
        XCTAssertEqual(DeepLink.parse(url), .screen(.achievements))
        XCTAssertEqual(AppScreen.achievements.screenName, "Achievements")
    }
}

// MARK: - Notification settings

@MainActor
final class NotificationPermissionAndLoadTests: XCTestCase {

    private let suiteName = "NotificationPermissionAndLoadTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    func test_permission_fromSystemStatus() {
        XCTAssertEqual(NotificationPermission(.denied), .denied)
        XCTAssertEqual(NotificationPermission(.notDetermined), .notAsked)
        XCTAssertEqual(NotificationPermission(.authorized), .allowed)
        XCTAssertEqual(NotificationPermission(.provisional), .allowed)
        XCTAssertEqual(NotificationPermission(.ephemeral), .allowed)
    }

    func test_warningSlider_snapsToFivesWithinRange() {
        XCTAssertEqual(NotificationSettingsViewModel.snappedWarningPercent(52.4), 50)
        XCTAssertEqual(NotificationSettingsViewModel.snappedWarningPercent(52.6), 55)
        XCTAssertEqual(NotificationSettingsViewModel.snappedWarningPercent(80), 80)
        XCTAssertEqual(NotificationSettingsViewModel.snappedWarningPercent(97.6), 100)
        XCTAssertEqual(NotificationSettingsViewModel.snappedWarningPercent(130), 100)
        XCTAssertEqual(NotificationSettingsViewModel.snappedWarningPercent(10), 50)
    }

    func test_thresholds_autoIsLocalized_amountsCarryTheCurrency() {
        XCTAssertEqual(NotificationSettingsView.thresholdValues, [0, 5_000, 10_000, 20_000])
        AppLanguage.apply(setting: "ru", persist: false)
        defer { AppLanguage.apply(setting: nil, persist: false) }
        XCTAssertEqual(NotificationSettingsView.thresholdLabel(0) { _ in "x" }, "Авто")
        XCTAssertEqual(NotificationSettingsView.thresholdLabel(5_000) { "\($0) ₽" }, "5000 ₽")
    }

    private func model(fetch: @escaping @MainActor () async throws -> NotificationSettings?, user: String? = "u1") -> NotificationSettingsViewModel {
        NotificationSettingsViewModel(
            remote: .init(
                userId: { user },
                fetch: fetch,
                save: { _ in },
                createIfMissing: { _ in }
            ),
            defaults: defaults,
            debounce: .milliseconds(10)
        )
    }

    func test_offlineWithoutCache_showsAnErrorNotAnEndlessSpinner_thenRetryLoads() async {
        var online = false
        let m = model(fetch: {
            if !online { throw URLError(.notConnectedToInternet) }
            return .defaults
        })
        await m.load()
        XCTAssertTrue(m.showsLoadError, "nothing cached, no answer: «Повторить»")
        XCTAssertFalse(m.isLoaded)

        online = true
        await m.load()
        XCTAssertFalse(m.showsLoadError)
        XCTAssertTrue(m.isLoaded)
    }

    func test_offlineWithCache_showsTheCachedValuesNoError() async {
        var cached = NotificationSettings.defaults
        cached.enabled = false
        NotificationPreferencesCache.store(cached, userId: "u1", defaults: defaults)
        let m = model(fetch: { throw URLError(.notConnectedToInternet) })
        await m.load()
        XCTAssertFalse(m.showsLoadError)
        XCTAssertTrue(m.hasLocalValue)
        XCTAssertFalse(m.settings.enabled)
    }

    func test_noSession_isAFailureToo() async {
        let m = model(fetch: { .defaults }, user: nil)
        await m.load()
        XCTAssertTrue(m.showsLoadError)
    }
}

// MARK: - Export presets

final class ExportPeriodTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Moscow")!
        return c
    }

    private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))!
    }

    func test_presets_ranges() throws {
        let now = d(2026, 11, 29, 15)
        let month = try XCTUnwrap(ExportPeriod.thisMonth.range(now: now, calendar: cal, earliest: nil))
        XCTAssertEqual(month.start, d(2026, 11, 1))
        XCTAssertEqual(month.end, d(2026, 11, 29))

        let last = try XCTUnwrap(ExportPeriod.lastMonth.range(now: now, calendar: cal, earliest: nil))
        XCTAssertEqual(last.start, d(2026, 10, 1))
        XCTAssertEqual(last.end, d(2026, 10, 31))

        let year = try XCTUnwrap(ExportPeriod.thisYear.range(now: now, calendar: cal, earliest: nil))
        XCTAssertEqual(year.start, d(2026, 1, 1))
        XCTAssertEqual(year.end, d(2026, 11, 29))

        let all = try XCTUnwrap(ExportPeriod.all.range(now: now, calendar: cal, earliest: d(2025, 3, 5, 18)))
        XCTAssertEqual(all.start, d(2025, 3, 5))
        XCTAssertEqual(all.end, d(2026, 11, 29))

        let empty = try XCTUnwrap(ExportPeriod.all.range(now: now, calendar: cal, earliest: nil))
        XCTAssertEqual(empty.start, empty.end, "no operations: just today")

        XCTAssertNil(ExportPeriod.custom.range(now: now, calendar: cal, earliest: nil))
    }

    func test_lastMonth_inJanuary_isDecemberOfLastYear() throws {
        let last = try XCTUnwrap(ExportPeriod.lastMonth.range(now: d(2027, 1, 10, 9), calendar: cal, earliest: nil))
        XCTAssertEqual(last.start, d(2026, 12, 1))
        XCTAssertEqual(last.end, d(2026, 12, 31))
    }

    func test_matching_presetDays_andHandMovedDatesAreCustom() {
        let now = d(2026, 11, 29, 15)
        let earliest = d(2025, 3, 5)
        // Date pickers carry a time of day: only the days count.
        XCTAssertEqual(ExportPeriod.matching(start: d(2026, 11, 1, 13), end: d(2026, 11, 29, 9), now: now, calendar: cal, earliest: earliest), .thisMonth)
        XCTAssertEqual(ExportPeriod.matching(start: d(2026, 10, 1), end: d(2026, 10, 31), now: now, calendar: cal, earliest: earliest), .lastMonth)
        XCTAssertEqual(ExportPeriod.matching(start: d(2026, 1, 1), end: d(2026, 11, 29), now: now, calendar: cal, earliest: earliest), .thisYear)
        XCTAssertEqual(ExportPeriod.matching(start: d(2025, 3, 5), end: d(2026, 11, 29), now: now, calendar: cal, earliest: earliest), .all)
        XCTAssertEqual(ExportPeriod.matching(start: d(2026, 11, 2), end: d(2026, 11, 29), now: now, calendar: cal, earliest: earliest), .custom)
    }

    func test_presets_haveTitles() {
        AppLanguage.apply(setting: "ru", persist: false)
        defer { AppLanguage.apply(setting: nil, persist: false) }
        for preset in ExportPeriod.allCases {
            let title = String(localized: String.LocalizationValue(preset.titleKey))
            XCTAssertNotEqual(title, preset.titleKey, "\(preset) has no string")
        }
    }
}

// MARK: - Settings helpers

@MainActor
final class SettingsHelpersTests: XCTestCase {

    func test_categoryColours_allHaveSpokenNames() {
        AppLanguage.apply(setting: "ru", persist: false)
        defer { AppLanguage.apply(setting: nil, persist: false) }
        XCTAssertEqual(Set(CategoryPalette.colors.map(\.hex)).count, CategoryPalette.colors.count)
        for color in CategoryPalette.colors {
            let name = String(localized: String.LocalizationValue(color.nameKey))
            XCTAssertNotEqual(name, color.nameKey, "\(color.hex) has no name")
        }
        XCTAssertEqual(String(localized: "color.name.blue"), "Синий")
        XCTAssertEqual(CategoryPalette.nameKey(forHex: "#60a5fa"), "color.name.blue")
        XCTAssertNil(CategoryPalette.nameKey(forHex: "#000000"))
        XCTAssertEqual(Set(CategoryPalette.icons).count, CategoryPalette.icons.count)
    }

    func test_contactUs_isAMailToThePublishedAddressWithVersionsOnly() throws {
        let url = SupportContact.mailURL(appVersion: "1.6.1", systemVersion: "26.5", language: "ru")
        XCTAssertEqual(url.scheme, "mailto")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "info@devrush.ru")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["subject"], "Akifi 1.6.1")
        XCTAssertTrue(items["body"]?.contains("iOS 26.5") == true)
        XCTAssertEqual(Set(items.keys), ["subject", "body"])
    }
}

// MARK: - Аки widgets

final class AkiWidgetTypeAndPrivacyTests: XCTestCase {

    func test_designSizes_scaleLikeTheNearestTextStyle() {
        XCTAssertEqual(AkiType.textStyle(for: 8.5), .caption2)
        XCTAssertEqual(AkiType.textStyle(for: 10.5), .caption2)
        XCTAssertEqual(AkiType.textStyle(for: 12.5), .caption)
        XCTAssertEqual(AkiType.textStyle(for: 13), .footnote)
        XCTAssertEqual(AkiType.textStyle(for: 16), .callout)
        XCTAssertEqual(AkiType.textStyle(for: 19), .title3)
        XCTAssertEqual(AkiType.textStyle(for: 27), .title)
        XCTAssertEqual(AkiType.textStyle(for: 60), .largeTitle)
    }

    private func streak(atRisk: Bool) -> AkiStreak {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let today = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
        // Last entry yesterday = at risk today; today = safe.
        return AkiStreak.resolve(run: 12, lastDay: atRisk ? "2026-11-19" : "2026-11-20", best: 12, on: today, calendar: cal)
    }

    func test_lockScreen_moneyIsRedacted_theNudgeIsNot() {
        let limitDay = AkiDay(hour: 12, streak: streak(atRisk: false), limit: 1_200_00, spent: 450_00,
                              income: 0, expense: 450_00, balanceHidden: false)
        XCTAssertTrue(AkiCopy.lockScreenShowsMoney(day: limitDay), "«Можно ещё 750 ₽»")

        let nudge = AkiDay(hour: 21, streak: streak(atRisk: true), limit: 1_200_00, spent: 0,
                           income: 0, expense: 0, balanceHidden: false)
        XCTAssertFalse(AkiCopy.lockScreenShowsMoney(day: nudge), "«Стрик сгорит в 23:59» stays readable")

        let noLimit = AkiDay(hour: 12, streak: streak(atRisk: false), limit: nil, spent: 450_00,
                             income: 0, expense: 450_00, balanceHidden: false)
        XCTAssertFalse(AkiCopy.lockScreenShowsMoney(day: noLimit), "the inline line is the streak then")
    }
}

// MARK: - Strings: plurals and terms

@MainActor
final class LocalizationSweepTests: XCTestCase {

    override func tearDown() {
        AppLanguage.apply(setting: nil, persist: false)
        super.tearDown()
    }

    private func use(_ code: String) {
        AppLanguage.apply(setting: code, persist: false)
    }

    func test_ru_countsAgreeWithTheNumber() {
        use("ru")
        XCTAssertEqual(String(localized: "categories.operationsCount \(1)"), "1 операция")
        XCTAssertEqual(String(localized: "categories.operationsCount \(3)"), "3 операции")
        XCTAssertEqual(String(localized: "categories.operationsCount \(5)"), "5 операций")
        XCTAssertEqual(String(localized: "categories.operationsCount \(21)"), "21 операция")
        XCTAssertEqual(String(localized: "assistant.createBudgets \(1)"), "Создать 1 бюджет")
        XCTAssertEqual(String(localized: "assistant.createBudgets \(2)"), "Создать 2 бюджета")
        XCTAssertEqual(String(localized: "assistant.createBudgets \(11)"), "Создать 11 бюджетов")
        XCTAssertEqual(String(localized: "budget.daysRemaining.\(1)"), "Остался 1 день")
        XCTAssertEqual(String(localized: "budget.daysRemaining.\(4)"), "Осталось 4 дня")
        XCTAssertEqual(String(localized: "journal.tags.moreButton \(5)"), "Ещё 5 тегов")
        // `%d` keys read through String(format:) keep their plural forms; the
        // plural rule follows the format's locale (the phone's language in
        // the app — the test simulator runs in English, hence `locale:`).
        let ru = AppLanguage.locale
        XCTAssertEqual(String(format: String(localized: "compound.years.format"), locale: ru, 1), "1 год")
        XCTAssertEqual(String(format: String(localized: "compound.years.format"), locale: ru, 3), "3 года")
        XCTAssertEqual(String(format: String(localized: "compound.years.format"), locale: ru, 10), "10 лет")
        XCTAssertEqual(String(format: String(localized: "rebalance.teaser.actionsFormat"), locale: ru, 1), "1 рекомендация к покупке")
        XCTAssertEqual(String(format: String(localized: "import.duplicate.summary"), locale: ru, 2), "Пропущено 2 строки — возможные дубли авто-перевода")
    }

    func test_en_es_singularIsSingular() {
        use("en")
        XCTAssertEqual(String(localized: "categories.operationsCount \(1)"), "1 transaction")
        XCTAssertEqual(String(localized: "subscriptions.inDays.\(1)"), "in 1 day")
        XCTAssertEqual(String(localized: "subscriptions.inDays.\(3)"), "in 3 days")
        XCTAssertEqual(String(format: String(localized: "deposit.daysLeft"), 1), "1 day left")
        use("es")
        XCTAssertEqual(String(localized: "categories.operationsCount \(1)"), "1 operación")
        XCTAssertEqual(String(localized: "report.filter.categories.\(1)"), "1 categoría")
        XCTAssertEqual(String(localized: "settings.about"), "Acerca de")
        XCTAssertEqual(String(localized: "notifications.threshold.auto"), "Auto")
    }

    func test_ru_sectionHeadersInSentenceCase() {
        use("ru")
        for key in ["settings.section.finance", "settings.section.data", "settings.section.appearance",
                    "settings.section.notificationsAI", "settings.section.progress", "settings.section.help",
                    "settings.beta.section.netWorth", "settings.beta.section.planning", "settings.beta.section.insights"] {
            let value = String(localized: String.LocalizationValue(key))
            XCTAssertNotEqual(value, key, "\(key) missing")
            XCTAssertNotEqual(value, value.uppercased(), "\(key) is ALL CAPS: \(value)")
        }
    }

    /// «Операции», never «транзакции», in Russian UI text. The Apple Pay
    /// set-up steps quote the Shortcuts app's own «Транзакция» type.
    func test_ru_noTransactionWordOutsideTheShortcutsSteps() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "ru"))
        let strings = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
        var plurals: [String: String] = [:]
        if let dictPath = Bundle.main.path(forResource: "Localizable", ofType: "stringsdict", inDirectory: nil, forLocalization: "ru"),
           let dict = NSDictionary(contentsOfFile: dictPath) as? [String: Any] {
            for (key, value) in dict {
                plurals[key] = "\(value)"
            }
        }
        let allowed: Set<String> = ["payments.setup26.build4", "payments.setup27.step4", "payments.setup27.step5"]
        let offenders = (strings.merging(plurals) { a, _ in a })
            .filter { !allowed.contains($0.key) && $0.value.range(of: "транзакц", options: .caseInsensitive) != nil }
            .map(\.key)
            .sorted()
        XCTAssertEqual(offenders, [])
    }
}

// MARK: - Аки widgets at large text sizes (contact sheet)

/// The Аки widgets at Large, xxLarge and AX3 (capped by the views). Skipped
/// unless `AKIFI_SNAPSHOT_DIR` is set (like `AkiWidgetScreenshotTests`).
@MainActor
final class AkiWidgetDynamicTypeScreenshotTests: XCTestCase {
    private var outputDir: URL!

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["AKIFI_SNAPSHOT_DIR"], !dir.isEmpty else {
            throw XCTSkip("Set AKIFI_SNAPSHOT_DIR to render screenshots")
        }
        outputDir = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    }

    private func snapshot(spent: Int64, limit: Int64?, now: Date) -> SharedSnapshot {
        var s = SharedSnapshot.placeholder
        s.dailyLimit = limit
        s.dailySpentToday = spent
        s.todayExpense = spent
        s.dayKey = SharedSnapshot.dayKey(for: now)
        s.streakRun = 12
        s.streakLastDay = SharedSnapshot.dayKey(for: now)
        return s
    }

    private func smallRow(_ cards: [AkiCard], lock: (SharedSnapshot, AkiDay)) -> some View {
        HStack(spacing: 14) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                AkiSmallCardView(card: card, renderingMode: .fullColor)
                    .frame(width: 158, height: 158)
                    .background(AkiBackground(palette: card.palette))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            VStack(spacing: 8) {
                AkiAccessoryView(kind: .limit, snapshot: lock.0, day: lock.1, family: .accessoryRectangular)
                    .padding(.horizontal, 6)
                    .frame(width: 160, height: 72)
                    .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                AkiAccessoryView(kind: .limit, snapshot: lock.0, day: lock.1, family: .accessoryInline)
                    .frame(width: 170)
            }
            .foregroundStyle(.white)
            .padding(6)
            .background(Color(red: 0.12, green: 0.23, blue: 0.37), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    func testLargeTextSheet() throws {
        let noon = SharedSnapshot.dayCalendar.date(bySettingHour: 14, minute: 20, second: 0, of: Date())!
        let normal = snapshot(spent: 450_00, limit: 1_200_00, now: noon)
        let long = snapshot(spent: 12_345_00, limit: 1_234_567_00, now: noon)
        let day = AkiDay(snapshot: normal, now: noon)
        let cards: [AkiCard] = [
            AkiCopy.limitCard(normal, day: day),
            AkiCopy.streakCard(day: day),
            AkiCopy.balanceCard(normal, day: day),
            AkiCopy.limitCard(long, day: AkiDay(snapshot: long, now: noon)),
        ]
        let medium = AkiTodayMediumView(snapshot: normal, day: day, renderingMode: .fullColor)
        let mediumTile = medium
            .frame(width: 338, height: 158)
            .background(AkiBackground(palette: AkiPalette.palette(medium.mood)))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        let sheet = VStack(alignment: .leading, spacing: 14) {
            smallRow(cards, lock: (normal, day)).environment(\.dynamicTypeSize, .large)
            smallRow(cards, lock: (normal, day)).environment(\.dynamicTypeSize, .xLarge)
            smallRow(cards, lock: (normal, day)).environment(\.dynamicTypeSize, .accessibility3)
            HStack(spacing: 14) {
                mediumTile.environment(\.dynamicTypeSize, .large)
                mediumTile.environment(\.dynamicTypeSize, .accessibility3)
            }
        }
        .padding(20)
        .background(Color(white: 0.92))
        let renderer = ImageRenderer(content: sheet
            .frame(width: 4 * 158 + 4 * 14 + 182 + 40, height: 4 * 158 + 3 * 14 + 40)
            .environment(\.locale, Locale(identifier: "ru_RU")))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        try XCTUnwrap(image.pngData()).write(to: outputDir.appendingPathComponent("aki-large-text.png"))
    }
}
