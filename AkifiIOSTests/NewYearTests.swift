import XCTest
@testable import AkifiIOS

/// New Year (2026-12-06): when Аки wears the hat, what the «Новый год»
/// widget counts and says, the icon choice.
final class NewYearTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Moscow")!
        return c
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: Season

    func test_hat_firstOfDecemberToTenthOfJanuary() {
        XCTAssertFalse(AkiSeason.wearsHat(on: date(2026, 11, 30, 23, 59), calendar: cal))
        XCTAssertTrue(AkiSeason.wearsHat(on: date(2026, 12, 1, 0, 0), calendar: cal))
        XCTAssertTrue(AkiSeason.wearsHat(on: date(2026, 12, 31, 23, 59), calendar: cal))
        XCTAssertTrue(AkiSeason.wearsHat(on: date(2027, 1, 10, 23, 59), calendar: cal))
        XCTAssertFalse(AkiSeason.wearsHat(on: date(2027, 1, 11, 0, 0), calendar: cal))
        XCTAssertFalse(AkiSeason.wearsHat(on: date(2027, 7, 1), calendar: cal))
    }

    func test_hat_partyThrowsTheCrossbarUpThere() {
        XCTAssertTrue(AkiMascotPainter(mood: .calm, mono: false, hat: true).wearsHat)
        XCTAssertTrue(AkiMascotPainter(mood: .fire, mono: true, hat: true).wearsHat)
        XCTAssertFalse(AkiMascotPainter(mood: .party, mono: false, hat: true).wearsHat)
        XCTAssertFalse(AkiMascotPainter(mood: .calm, mono: false, hat: false).wearsHat)
    }

    // MARK: Countdown

    func test_phase_countsWholeDaysByTheLocalCalendar() {
        XCTAssertEqual(AkiNewYear.phase(on: date(2026, 12, 6, 0, 5), calendar: cal), .countdown(days: 26))
        XCTAssertEqual(AkiNewYear.phase(on: date(2026, 12, 6, 23, 55), calendar: cal), .countdown(days: 26))
        XCTAssertEqual(AkiNewYear.phase(on: date(2026, 12, 30), calendar: cal), .countdown(days: 2))
        XCTAssertEqual(AkiNewYear.phase(on: date(2026, 12, 31, 0, 0), calendar: cal), .eve)
        XCTAssertEqual(AkiNewYear.phase(on: date(2027, 1, 1, 0, 0), calendar: cal), .holidays(year: 2027))
        XCTAssertEqual(AkiNewYear.phase(on: date(2027, 1, 10), calendar: cal), .holidays(year: 2027))
        XCTAssertEqual(AkiNewYear.phase(on: date(2027, 1, 11), calendar: cal), .countdown(days: 355))
        XCTAssertEqual(AkiNewYear.phase(on: date(2028, 1, 11), calendar: cal), .countdown(days: 356), "2028 is a leap year")
    }

    func test_card_moodAndWordsFollowThePhase() {
        let far = AkiNewYear.card(on: date(2026, 12, 6), calendar: cal)
        XCTAssertEqual(far.mood, .calm)
        XCTAssertEqual(far.big, AkiCopy.days(26))
        XCTAssertEqual(far.caption, AkiNewYear.caption(days: 26))
        XCTAssertTrue(far.inline.contains(AkiCopy.days(26)))

        XCTAssertEqual(AkiNewYear.card(on: date(2026, 12, 25), calendar: cal).mood, .happy, "the last week")

        let eve = AkiNewYear.card(on: date(2026, 12, 31), calendar: cal)
        XCTAssertEqual(eve.phase, .eve)
        XCTAssertEqual(eve.mood, .happy)
        XCTAssertFalse(eve.big.isEmpty)

        let holidays = AkiNewYear.card(on: date(2027, 1, 2), calendar: cal)
        XCTAssertEqual(holidays.big, "2027", "the year, never «2 027»")
        XCTAssertEqual(holidays.label, holidays.inline)
    }

    func test_caption_changesAtSevenThirtyAndSixtyDays() {
        let final = AkiNewYear.caption(days: 7)
        let gifts = AkiNewYear.caption(days: 8)
        let save = AkiNewYear.caption(days: 31)
        let far = AkiNewYear.caption(days: 61)
        XCTAssertEqual(Set([final, gifts, save, far]).count, 4)
        XCTAssertEqual(AkiNewYear.caption(days: 2), final)
        XCTAssertEqual(AkiNewYear.caption(days: 30), gifts)
        XCTAssertEqual(AkiNewYear.caption(days: 60), save)
        XCTAssertEqual(AkiNewYear.caption(days: 355), far)
    }

    func test_midnights_forTheTimeline() {
        let now = date(2026, 12, 30, 21, 40)
        let next = AkiNewYear.midnights(after: now, count: 3, calendar: cal)
        XCTAssertEqual(next, [date(2026, 12, 31, 0, 0), date(2027, 1, 1, 0, 0), date(2027, 1, 2, 0, 0)])
        XCTAssertEqual(AkiNewYear.phase(on: next[0], calendar: cal), .eve)
        XCTAssertEqual(AkiNewYear.phase(on: next[1], calendar: cal), .holidays(year: 2027))
    }

    // MARK: App icon

    func test_iconChoice_nilIsWhicheverIconThisBuildMadePrimary() {
        // The holidays build: the New Year icon is primary.
        XCTAssertEqual(AppIconChoice(alternateIconName: nil, primary: "AppIcon-NewYear"), .newYear)
        XCTAssertEqual(AppIconChoice(alternateIconName: "AppIcon", primary: "AppIcon-NewYear"), .standard)
        XCTAssertNil(AppIconChoice.newYear.alternateIconName(primary: "AppIcon-NewYear"))
        XCTAssertEqual(AppIconChoice.standard.alternateIconName(primary: "AppIcon-NewYear"), "AppIcon")
        // January: swapped back in project.yml, nothing else changes.
        XCTAssertEqual(AppIconChoice(alternateIconName: nil, primary: "AppIcon"), .standard)
        XCTAssertEqual(AppIconChoice(alternateIconName: "AppIcon-NewYear", primary: "AppIcon"), .newYear)
        XCTAssertEqual(AppIconChoice.newYear.alternateIconName(primary: "AppIcon"), "AppIcon-NewYear")
        // An alternate a later build dropped reads as the primary icon.
        XCTAssertEqual(AppIconChoice(alternateIconName: "AppIcon-Gone", primary: "AppIcon"), .standard)
        for choice in AppIconChoice.allCases {
            XCTAssertNotNil(UIImage(named: choice.previewAsset), choice.previewAsset)
            XCTAssertFalse(choice.title.isEmpty)
        }
    }

    /// Every icon really ships: the primary one in CFBundlePrimaryIcon,
    /// each other one in CFBundleAlternateIcons (actool writes them only
    /// for the names `project.yml` gives).
    func test_iconChoice_everyIconIsInTheBundle() throws {
        let icons = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let primary = try XCTUnwrap((icons["CFBundlePrimaryIcon"] as? [String: Any])?["CFBundleIconName"] as? String)
        XCTAssertEqual(primary, AppIconChoice.primaryAssetName)
        XCTAssertEqual(primary, AppIconChoice.newYear.assetName, "the holidays build ships the New Year icon as primary")
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any], "no alternate icons in Info.plist")
        for choice in AppIconChoice.allCases where choice.assetName != primary {
            XCTAssertNotNil(alternates[choice.assetName], choice.assetName)
        }
    }
}
