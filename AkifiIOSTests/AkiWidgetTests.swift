import SwiftUI
import WidgetKit
import XCTest
@testable import AkifiIOS

/// Аки on the widgets (1.6.1): which mood, which words, on which day.
final class AkiWidgetTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Moscow")!
        return c
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func streak(run: Int, last: Int?, best: Int = 0, on day: Int, hour: Int = 12) -> AkiStreak {
        AkiStreak.resolve(run: run, lastDay: last.map { String(format: "2026-11-%02d", $0) }, best: best, on: date(day, hour), calendar: cal)
    }

    private func day(
        hour: Int = 12, streak: AkiStreak? = nil, limit: Int64? = 1_200_00, spent: Int64 = 450_00,
        income: Int64 = 0, expense: Int64 = 450_00, hidden: Bool = false
    ) -> AkiDay {
        AkiDay(hour: hour, streak: streak ?? self.streak(run: 12, last: 20, on: 20), limit: limit, spent: spent,
               income: income, expense: expense, balanceHidden: hidden)
    }

    // MARK: Streak by day

    func testTheStreakReadsRightOnLaterDaysWithoutTheApp() {
        let today = streak(run: 12, last: 20, on: 20)
        XCTAssertEqual(today.days, 12)
        XCTAssertTrue(today.recordedToday)
        XCTAssertFalse(today.atRisk)

        let nextDay = streak(run: 12, last: 20, on: 21)
        XCTAssertEqual(nextDay.days, 12, "still alive until tonight")
        XCTAssertTrue(nextDay.atRisk)
        XCTAssertFalse(nextDay.recordedToday)

        let broken = streak(run: 12, last: 20, on: 22)
        XCTAssertEqual(broken.days, 0)
        XCTAssertEqual(broken.brokenRun, 12, "«было 12 дней»")
        XCTAssertEqual(broken.best, 12)

        let later = streak(run: 12, last: 20, on: 25)
        XCTAssertEqual(later.days, 0)
        XCTAssertEqual(later.brokenRun, 0, "too long ago to return")

        XCTAssertEqual(streak(run: 0, last: nil, on: 20).days, 0)
    }

    func testMilestonesAndProgress() {
        let fourteen = streak(run: 14, last: 20, on: 20)
        XCTAssertEqual(fourteen.milestoneToday, 14)
        XCTAssertEqual(fourteen.nextMilestone, 30)
        XCTAssertNil(streak(run: 14, last: 19, on: 20).milestoneToday, "reached yesterday is not today's party")
        XCTAssertNil(streak(run: 12, last: 20, on: 20).milestoneToday)
        XCTAssertEqual(streak(run: 12, last: 20, on: 20).nextMilestone, 14)
        XCTAssertEqual(streak(run: 400, last: 20, on: 20).nextMilestone, 365)
    }

    func testTheWriterFindsTheRunEndingOnTheNewestDay() {
        func tx(_ day: String) -> AkifiIOS.Transaction {
            QE.tx(day, "x", amount: 100, category: nil, raw: "\(day)T10:00:00")
        }
        let rows = ["2026-11-20", "2026-11-19", "2026-11-18", "2026-11-15", "2026-11-25"].map(tx)
        let days = StreakTracker.countedDays(transactions: rows, userId: nil)
        let result = StreakHistory.compute(days: days, today: "2026-11-21", calendar: cal)
        XCTAssertEqual(result.lastDay, "2026-11-20", "a row dated after today doesn't count")
        XCTAssertEqual(result.run, 3)
        XCTAssertEqual(SharedSnapshotWriter.recentDays(days, today: "2026-11-21", calendar: cal),
                       ["2026-11-15", "2026-11-18", "2026-11-19", "2026-11-20"])
        XCTAssertNil(StreakHistory.compute(days: [], today: "2026-11-21", calendar: cal).lastDay)
    }

    // MARK: Mood — «первое совпадение сверху вниз»

    func testMoodRulesInOrder() {
        typealias R = AkiMoodResolver
        XCTAssertEqual(R.mood(for: day(), on: .limit), .calm)
        // 2. hidden balance — only on the balance widget.
        XCTAssertEqual(R.mood(for: day(hidden: true), on: .balance), .peek)
        XCTAssertEqual(R.mood(for: day(hidden: true), on: .limit), .calm)
        // 3. milestone beats everything else.
        XCTAssertEqual(R.mood(for: day(streak: streak(run: 14, last: 20, on: 20), spent: 2_000_00), on: .limit), .party)
        // 4. evening, nothing recorded, a streak to lose.
        let atRisk = streak(run: 12, last: 19, on: 20)
        XCTAssertEqual(R.mood(for: day(hour: 19, streak: atRisk, spent: 0, expense: 0), on: .limit), .nudge)
        XCTAssertEqual(R.mood(for: day(hour: 18, streak: atRisk, spent: 0, expense: 0), on: .limit), .happy, "not yet evening")
        XCTAssertEqual(R.mood(for: day(hour: 21, streak: streak(run: 0, last: nil, on: 20), spent: 0, expense: 0), on: .limit), .happy,
                       "no streak, nothing to burn")
        // 5–6. the limit.
        XCTAssertEqual(R.mood(for: day(spent: 1_200_00), on: .limit), .broke)
        XCTAssertEqual(R.mood(for: day(spent: 1_520_00), on: .limit), .broke)
        XCTAssertEqual(R.mood(for: day(spent: 840_00), on: .limit), .worried)
        XCTAssertEqual(R.mood(for: day(spent: 839_00), on: .limit), .calm)
        // 7. broke yesterday.
        // 1.6.5: a run that just ended is a pause to return, not a sad Аки.
        XCTAssertEqual(R.mood(for: day(streak: streak(run: 12, last: 18, on: 20)), on: .streak), .calm)
        // 8. night.
        XCTAssertEqual(R.mood(for: day(hour: 3), on: .limit), .sleepy)
        XCTAssertEqual(R.mood(for: day(hour: 6), on: .limit), .calm)
        // 9. income, or an untouched limit.
        XCTAssertEqual(R.mood(for: day(income: 5_000_00), on: .day), .happy)
        XCTAssertEqual(R.mood(for: day(spent: 0, expense: 0), on: .limit), .happy)
        // 10. the streak widget burns.
        XCTAssertEqual(R.mood(for: day(), on: .streak), .fire)
        XCTAssertEqual(R.mood(for: day(streak: streak(run: 2, last: 20, on: 20)), on: .streak), .calm)
        // No budget: the limit rules don't fire.
        XCTAssertEqual(R.mood(for: day(limit: nil, spent: 0), on: .limit), .calm)
    }

    func testTheTimelineWakesAkiAtEveryBoundary() {
        let dates = AkiMoodResolver.refreshDates(after: date(20, 14, 20), calendar: cal)
        XCTAssertEqual(dates.first, date(20, 19))
        XCTAssertEqual(dates.last, date(21, 0), "midnight: the day rolls over")
        XCTAssertEqual(dates.count, 6, "19, 20, 21, 22, 23, 24")
        XCTAssertEqual(AkiMoodResolver.refreshDates(after: date(20, 2), calendar: cal).first, date(20, 6))
    }

    // MARK: Copy

    func testCardsNeverShowASignOnZeroAndCountDown() {
        let s = SharedSnapshot.placeholder
        let limit = AkiCopy.limitCard(s, day: day(spent: 1_200_00))
        XCTAssertEqual(limit.mood, .broke)
        XCTAssertFalse(limit.big.hasPrefix("−"), "exactly at the limit is 0, not −0")
        XCTAssertTrue(AkiCopy.limitCard(s, day: day(spent: 1_520_00)).big.hasPrefix("−"))

        let risk = AkiCopy.streakCard(day: AkiDay(hour: 21, minutesLeft: 173, streak: streak(run: 12, last: 19, on: 20),
                                                  limit: nil, spent: 0, income: 0, expense: 0, balanceHidden: false))
        XCTAssertEqual(risk.mood, .nudge)
        XCTAssertEqual(AkiCopy.timeLeftLong(minutes: 173).filter(\.isNumber), "253", "2 h 53 min")
        XCTAssertEqual(AkiCopy.timeLeft(minutes: 173).filter(\.isNumber), "2")
        XCTAssertEqual(AkiCopy.timeLeft(minutes: 40).filter(\.isNumber), "40")

        let hidden = AkiCopy.balanceCard(s, day: day(hidden: true))
        XCTAssertEqual(hidden.big, WidgetMoney.hidden)
        XCTAssertEqual(hidden.mood, .peek)
        XCTAssertEqual(AkiCopy.emptyCard.mood, .sleepy)
    }

    func testTheWeekRowMarksRecordedDaysTodayAndTheRest() {
        var s = SharedSnapshot.placeholder
        // Friday 2026-11-20; entries Mon–Thu, nothing yet today.
        s.recentEntryDays = ["2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19"]
        s.streakRun = 4
        s.streakLastDay = "2026-11-19"
        let week = AkiCopy.week(s, on: date(20, 12), calendar: cal, locale: Locale(identifier: "ru_RU"))
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.map(\.state), [.done, .done, .done, .done, .today, .future, .future])
        XCTAssertEqual(week.first?.id, "2026-11-16", "the week starts on Monday")
    }

    func testEveryStringExistsInTheAppAndTheWidgetBundles() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let model = try String(contentsOf: root.appendingPathComponent("AkifiIOS/Shared/Widget/AkiWidgetModel.swift"), encoding: .utf8)
            + String(contentsOf: root.appendingPathComponent("AkifiIOS/Shared/Widget/AkiWidgetViews.swift"), encoding: .utf8)
            + String(contentsOf: root.appendingPathComponent("AkifiIOS/Shared/Widget/AkiNewYear.swift"), encoding: .utf8)
            + String(contentsOf: root.appendingPathComponent("AkifiIOS/Shared/Widget/AkiNewYearViews.swift"), encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"\"(aki\.[A-Za-z.]+)(?: \\\()?"#)
        let keys = Set(regex.matches(in: model, range: NSRange(model.startIndex..., in: model)).compactMap {
            Range($0.range(at: 1), in: model).map { String(model[$0]) }
        })
        XCTAssertGreaterThan(keys.count, 50)
        let catalog = try String(contentsOf: root.appendingPathComponent("AkifiIOS/Localization/Localizable.xcstrings"), encoding: .utf8)
        for lang in ["ru", "en", "es"] {
            let dir = root.appendingPathComponent("AkifiWidget/Resources/\(lang).lproj")
            let strings = try String(contentsOf: dir.appendingPathComponent("Localizable.strings"), encoding: .utf8)
                + String(contentsOf: dir.appendingPathComponent("Localizable.stringsdict"), encoding: .utf8)
            for key in keys {
                XCTAssertTrue(strings.contains("\"\(key)") || strings.contains("<key>\(key)"), "widget \(lang): \(key)")
                XCTAssertTrue(catalog.contains("\"\(key)"), "app: \(key)")
            }
        }
    }
}

/// Renders every Аки widget state into contact sheets. Skipped unless
/// `AKIFI_SNAPSHOT_DIR` is set (see `WidgetScreenshotTests`).
@MainActor
final class AkiWidgetScreenshotTests: XCTestCase {
    private var outputDir: URL!

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["AKIFI_SNAPSHOT_DIR"], !dir.isEmpty else {
            throw XCTSkip("Set AKIFI_SNAPSHOT_DIR to render screenshots")
        }
        outputDir = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    }

    private var cal: Calendar { SharedSnapshot.dayCalendar }

    private func snapshot(spent: Int64 = 450_00, limit: Int64? = 1_200_00, income: Int64 = 0, expense: Int64? = nil,
                          run: Int = 12, lastOffset: Int? = 0, hidden: Bool = false, now: Date) -> SharedSnapshot {
        var s = SharedSnapshot.placeholder
        s.dailyLimit = limit
        s.dailySpentToday = spent
        s.todayIncome = income
        s.todayExpense = expense ?? spent
        s.dayKey = SharedSnapshot.dayKey(for: now)
        s.streakRun = run
        s.streakLastDay = lastOffset.map { SharedSnapshot.dayKey(for: cal.date(byAdding: .day, value: -$0, to: now)!) }
        s.bestStreak = max(run, 12)
        s.recentEntryDays = lastOffset.map { off in
            (0..<min(run, 14)).map { SharedSnapshot.dayKey(for: cal.date(byAdding: .day, value: -($0 + off), to: now)!) }
        }
        if hidden, let first = s.accounts?.first {
            s.accounts = [SharedSnapshot.AccountItem(
                id: first.id, name: first.name, icon: first.icon, colorHex: first.colorHex, currencyCode: first.currencyCode,
                currencySymbol: first.currencySymbol, currencyDecimals: first.currencyDecimals, balance: first.balance,
                monthIncome: first.monthIncome, monthExpense: first.monthExpense, isPrimary: true, isShared: false, isBalanceHidden: true
            )]
        }
        return s
    }

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }

    private func save<V: View>(_ name: String, size: CGSize, _ view: V) throws {
        let renderer = ImageRenderer(content: view
            .frame(width: size.width, height: size.height)
            .environment(\.locale, Locale(identifier: "ru_RU")))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, name)
        try XCTUnwrap(image.pngData()).write(to: outputDir.appendingPathComponent("\(name).png"))
    }

    private func tile<V: View>(_ palette: AkiPalette, size: CGSize, @ViewBuilder _ content: () -> V) -> some View {
        content()
            .frame(width: size.width, height: size.height)
            .background(AkiBackground(palette: palette))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    func testSmallSheet() throws {
        let noon = at(14, 20), evening = at(21, 7), night = at(2)
        var cards: [AkiCard] = []
        for spent in [450_00, 0, 1_020_00, 1_520_00] as [Int64] {
            let s = snapshot(spent: spent, now: noon)
            cards.append(AkiCopy.limitCard(s, day: AkiDay(snapshot: s, now: noon)))
        }
        let fire = snapshot(now: noon)
        cards.append(AkiCopy.streakCard(day: AkiDay(snapshot: fire, now: noon)))
        let risk = snapshot(spent: 0, run: 12, lastOffset: 1, now: evening)
        cards.append(AkiCopy.streakCard(day: AkiDay(snapshot: risk, now: evening)))
        let party = snapshot(run: 14, now: noon)
        cards.append(AkiCopy.streakCard(day: AkiDay(snapshot: party, now: noon)))
        let sad = snapshot(spent: 0, run: 12, lastOffset: 2, now: noon)
        cards.append(AkiCopy.streakCard(day: AkiDay(snapshot: sad, now: noon)))
        let hidden = snapshot(hidden: true, now: noon)
        cards.append(AkiCopy.balanceCard(hidden, day: AkiDay(snapshot: hidden, now: noon)))
        cards.append(AkiCopy.balanceCard(fire, day: AkiDay(snapshot: fire, now: noon)))
        let income = snapshot(spent: 1_250_00, limit: 3_000_00, income: 5_000_00, now: noon)
        cards.append(AkiCopy.dayCard(income, day: AkiDay(snapshot: income, now: noon)))
        cards.append(AkiCopy.emptyCard)
        let sleepy = snapshot(spent: 980_00, now: night)
        cards.append(AkiCopy.limitCard(sleepy, day: AkiDay(snapshot: sleepy, now: night)))
        let noBudget = snapshot(limit: nil, now: noon)
        cards.append(AkiCopy.limitCard(noBudget, day: AkiDay(snapshot: noBudget, now: noon)))
        let long = snapshot(spent: 12_345_00, limit: 1_234_567_00, now: noon)
        cards.append(AkiCopy.limitCard(long, day: AkiDay(snapshot: long, now: noon)))
        cards.append(AkiCopy.balanceCard(long, day: AkiDay(snapshot: long, now: noon)))

        let size = CGSize(width: 158, height: 158)
        let grid = LazyVGrid(columns: Array(repeating: GridItem(.fixed(158), spacing: 14), count: 4), spacing: 14) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                self.tile(card.palette, size: size) { AkiSmallCardView(card: card, renderingMode: .fullColor) }
            }
        }
        .padding(20)
        .background(Color(white: 0.92))
        try save("aki-small", size: CGSize(width: 4 * 158 + 3 * 14 + 40, height: 4 * 158 + 3 * 14 + 40), grid)
    }

    func testMediumSheet() throws {
        let noon = at(14, 20), evening = at(21, 7), night = at(2)
        let cases: [(SharedSnapshot, Date)] = [
            (snapshot(now: noon), noon),
            (snapshot(spent: 1_020_00, now: noon), noon),
            (snapshot(spent: 0, run: 12, lastOffset: 1, now: evening), evening),
            (snapshot(spent: 980_00, now: night), night),
            (snapshot(spent: 1_520_00, now: noon), noon),
            (snapshot(run: 14, now: noon), noon),
        ]
        let size = CGSize(width: 338, height: 158)
        let grid = LazyVGrid(columns: Array(repeating: GridItem(.fixed(338), spacing: 14), count: 2), spacing: 14) {
            ForEach(Array(cases.enumerated()), id: \.offset) { _, item in
                let day = AkiDay(snapshot: item.0, now: item.1)
                let view = AkiTodayMediumView(snapshot: item.0, day: day, renderingMode: .fullColor)
                self.tile(AkiPalette.palette(view.mood), size: size) { view }
            }
            self.tile(AkiPalette.palette(.sleepy), size: size) { AkiTodayEmptyView(renderingMode: .fullColor) }
        }
        .padding(20)
        .background(Color(white: 0.92))
        try save("aki-medium", size: CGSize(width: 2 * 338 + 14 + 40, height: 4 * 158 + 3 * 14 + 40), grid)
    }

    func testLargeSheet() throws {
        let noon = at(14, 20), evening = at(21, 7)
        var noRepeats = snapshot(spent: 1_020_00, now: noon)
        noRepeats.repeatItems = []
        let cases: [(SharedSnapshot, Date)] = [
            (snapshot(now: noon), noon),
            (snapshot(run: 14, now: noon), noon),
            (snapshot(spent: 0, run: 12, lastOffset: 1, now: evening), evening),
            (noRepeats, noon),
        ]
        let size = CGSize(width: 338, height: 354)
        let grid = LazyVGrid(columns: Array(repeating: GridItem(.fixed(338), spacing: 14), count: 2), spacing: 14) {
            ForEach(Array(cases.enumerated()), id: \.offset) { _, item in
                let day = AkiDay(snapshot: item.0, now: item.1)
                let view = AkiTodayLargeView(snapshot: item.0, day: day, date: item.1, renderingMode: .fullColor)
                self.tile(AkiPalette.palette(view.mood), size: size) { view }
            }
        }
        .padding(20)
        .background(Color(white: 0.92))
        try save("aki-large", size: CGSize(width: 2 * 338 + 14 + 40, height: 2 * 354 + 14 + 40), grid)
    }

    func testLockScreenSheet() throws {
        let noon = at(14, 20), evening = at(21, 7)
        let cases: [(SharedSnapshot, Date)] = [
            (snapshot(now: noon), noon),
            (snapshot(spent: 0, run: 12, lastOffset: 1, now: evening), evening),
            (snapshot(spent: 1_520_00, now: noon), noon),
        ]
        let sheet = VStack(spacing: 24) {
            ForEach(Array(cases.enumerated()), id: \.offset) { _, item in
                let day = AkiDay(snapshot: item.0, now: item.1)
                VStack(spacing: 10) {
                    AkiAccessoryView(kind: .limit, snapshot: item.0, day: day, family: .accessoryInline)
                        .font(.system(size: 15, weight: .semibold))
                    HStack(spacing: 14) {
                        AkiAccessoryView(kind: .limit, snapshot: item.0, day: day, family: .accessoryCircular)
                            .frame(width: 72, height: 72)
                            .background(Color.white.opacity(0.15), in: Circle())
                        AkiAccessoryView(kind: .limit, snapshot: item.0, day: day, family: .accessoryRectangular)
                            .padding(.horizontal, 6)
                            .frame(width: 160, height: 72)
                            .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        AkiAccessoryView(kind: .streak, snapshot: item.0, day: day, family: .accessoryCircular)
                            .frame(width: 72, height: 72)
                            .background(Color.white.opacity(0.15), in: Circle())
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(Color(red: 0.12, green: 0.23, blue: 0.37))
        try save("aki-lock", size: CGSize(width: 400, height: 420), sheet)
    }

    /// The daily norm's three states (2026-11-29): normal, a budget used up
    /// for the period (the owner's «Байк»), and not set — small, medium,
    /// large and the Lock Screen.
    func testDailyNormStatesSheet() throws {
        let noon = at(14, 20)
        let normal = snapshot(now: noon)
        var exhausted = snapshot(spent: 0, limit: 0, now: noon)
        var info = DailyNormInfo(source: .budget, basis: .budget)
        info.budgetName = "Байк"
        info.exhausted = true
        info.overspend = 338_480_00
        info.periodEnd = "2099-12-31"
        exhausted.dailyNorm = info
        var notSet = snapshot(limit: nil, now: noon)
        notSet.dailyNorm = DailyNormInfo(source: .auto, basis: .notSet)
        let states = [normal, exhausted, notSet]

        let small = CGSize(width: 158, height: 158), medium = CGSize(width: 338, height: 158), large = CGSize(width: 338, height: 354)
        let sheet = VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                    let card = AkiCopy.limitCard(s, day: AkiDay(snapshot: s, now: noon))
                    self.tile(card.palette, size: small) { AkiSmallCardView(card: card, renderingMode: .fullColor) }
                }
                VStack(spacing: 10) {
                    ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                        let day = AkiDay(snapshot: s, now: noon)
                        AkiAccessoryView(kind: .limit, snapshot: s, day: day, family: .accessoryRectangular)
                            .padding(.horizontal, 6)
                            .frame(width: 170, height: 52)
                            .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .foregroundStyle(.white)
                .padding(8)
                .background(Color(red: 0.12, green: 0.23, blue: 0.37), in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                    let day = AkiDay(snapshot: s, now: noon)
                    let view = AkiTodayMediumView(snapshot: s, day: day, renderingMode: .fullColor)
                    self.tile(AkiPalette.palette(view.mood), size: medium) { view }
                }
            }
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                    let day = AkiDay(snapshot: s, now: noon)
                    let view = AkiTodayLargeView(snapshot: s, day: day, date: noon, renderingMode: .fullColor)
                    self.tile(AkiPalette.palette(view.mood), size: large) { view }
                }
            }
        }
        .padding(20)
        .background(Color(white: 0.92))
        try save("aki-norm-states", size: CGSize(width: 3 * 338 + 2 * 14 + 40, height: 158 + 158 + 354 + 2 * 14 + 40), sheet)
    }
}
