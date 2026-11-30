import XCTest
@testable import AkifiIOS

/// The language switches while the app runs (no restart).
@MainActor
final class AppLanguageTests: XCTestCase {

    override func tearDown() {
        // Back to the language the test host launched in.
        AppLanguage.apply(setting: nil, persist: false)
        super.tearDown()
    }

    func testASettingMeansItselfAndSystemMeansThePhone() {
        XCTAssertEqual(AppLanguage.resolvedCode(setting: "en", preferred: ["ru-RU"]), "en")
        XCTAssertEqual(AppLanguage.resolvedCode(setting: "system", preferred: ["es-MX", "en-US"]), "es")
        XCTAssertEqual(AppLanguage.resolvedCode(setting: nil, preferred: ["de-DE", "en-GB"]), "en")
        XCTAssertEqual(AppLanguage.resolvedCode(setting: nil, preferred: ["de-DE"]), "ru", "nothing supported: the source language")
        XCTAssertEqual(AppLanguage.resolvedCode(setting: "xx", preferred: ["en"]), "en", "an unknown setting is «system»")
    }

    func testStringsFollowTheLanguageAtOnce() {
        AppLanguage.apply(setting: "en", persist: false)
        XCTAssertEqual(AppLanguage.code, "en")
        XCTAssertEqual(String(localized: "date.today"), "Today")
        AppLanguage.apply(setting: "es", persist: false)
        XCTAssertEqual(String(localized: "date.today"), "Hoy")
        AppLanguage.apply(setting: "ru", persist: false)
        XCTAssertEqual(String(localized: "date.today"), "Сегодня")
    }

    func testPluralsFollowTheLanguageToo() {
        AppLanguage.apply(setting: "ru", persist: false)
        XCTAssertEqual(String(localized: "payments.home.title \(2)"), "2 новые оплаты")
        XCTAssertEqual(String(localized: "payments.home.title \(5)"), "5 новых оплат")
        AppLanguage.apply(setting: "en", persist: false)
        XCTAssertEqual(String(localized: "payments.home.title \(1)"), "1 new payment")
        XCTAssertEqual(String(localized: "payments.home.title \(2)"), "2 new payments")
    }

    func testDatesFollowTheLanguage() {
        let november = AppDateFormatters.localCalendar.date(from: DateComponents(year: 2026, month: 11, day: 27))!
        AppLanguage.apply(setting: "en", persist: false)
        XCTAssertEqual(AppDateFormatters.monthName.string(from: november), "November")
        XCTAssertTrue(TransactionDayGrouping.title(for: "2026-11-27", now: november.addingTimeInterval(86_400 * 5)).contains("Friday"))
        AppLanguage.apply(setting: "ru", persist: false)
        XCTAssertEqual(AppDateFormatters.monthName.string(from: november), "ноябрь")
        AppLanguage.apply(setting: "es", persist: false)
        XCTAssertEqual(AppDateFormatters.monthName.string(from: november), "noviembre")
    }
}
