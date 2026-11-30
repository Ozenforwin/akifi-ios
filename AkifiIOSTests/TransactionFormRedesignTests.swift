import XCTest
@testable import AkifiIOS

/// The one-screen operation form (2026-11-30): the date shortcuts in its
/// header and the keypad's opening state.
final class FormDateShortcutTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    func testShortcutsKeepTheTimeOfDay() {
        let now = date(30, 4, 3)
        let time = date(30, 14, 25)
        XCTAssertEqual(FormDateShortcut.date(dayOffset: 0, keepingTimeOf: time, now: now, calendar: calendar), date(30, 14, 25))
        XCTAssertEqual(FormDateShortcut.date(dayOffset: -1, keepingTimeOf: time, now: now, calendar: calendar), date(29, 14, 25))
        XCTAssertEqual(FormDateShortcut.date(dayOffset: -2, keepingTimeOf: time, now: now, calendar: calendar), date(28, 14, 25))
    }

    func testShortcutsCrossTheMonth() {
        let now = date(1, 9, 0)
        let shifted = FormDateShortcut.date(dayOffset: -2, keepingTimeOf: now, now: now, calendar: calendar)
        XCTAssertEqual(calendar.component(.month, from: shifted), 10)
        XCTAssertEqual(calendar.component(.day, from: shifted), 30)
        XCTAssertEqual(calendar.component(.hour, from: shifted), 9)
    }

    func testChipSaysNothingForTodayAndYesterdayInWords() {
        let now = date(30, 4, 3)
        XCTAssertNil(FormDateShortcut.chipTitle(for: date(30, 23, 0), now: now, calendar: calendar))
        XCTAssertEqual(FormDateShortcut.chipTitle(for: date(29, 12, 0), now: now, calendar: calendar), String(localized: "date.yesterday"))
        let older = FormDateShortcut.chipTitle(for: date(27, 12, 0), now: now, calendar: calendar)
        XCTAssertEqual(older, AppDateFormatters.dayMonth.string(from: date(27, 12, 0)))
    }
}

/// The transfer form's «Останется» / «Станет» and the cards' balance line.
@MainActor
final class TransferFormNumbersTests: XCTestCase {
    func testRemainingAndBecoming() {
        XCTAssertEqual(TransferFormNumbers.after(balance: 5_350, moved: 500, incoming: false), 4_850)
        XCTAssertEqual(TransferFormNumbers.after(balance: 40_000, moved: Decimal(string: "1051.08")!, incoming: true), Decimal(string: "41051.08"))
        // A transfer bigger than the balance shows the overdraft.
        XCTAssertEqual(TransferFormNumbers.after(balance: 100, moved: 250, incoming: false), -150)
    }

    private func account(_ id: String, _ currency: String) -> Account {
        Account(id: id, userId: "u", name: id, icon: "💳", color: "#000000", initialBalance: 0, currency: currency)
    }

    func testCardBalanceIsInTheAccountsOwnCurrency() {
        let cm = CurrencyManager()
        let usd = account("usd", "usd")
        let text = FormAccountBalance.text(Decimal(string: "1874.42"), account: usd, hidden: [], currencyManager: cm)
        XCTAssertTrue(text.hasSuffix("$"), text)
        XCTAssertTrue(text.contains("874"), text)
    }

    func testHiddenOrUnknownBalanceShowsDots() {
        let cm = CurrencyManager()
        let rub = account("rub", "rub")
        XCTAssertEqual(FormAccountBalance.text(100, account: rub, hidden: ["rub"], currencyManager: cm), "•••")
        XCTAssertEqual(FormAccountBalance.text(nil, account: rub, hidden: [], currencyManager: cm), "•••")
    }

    func testNegativeBalanceKeepsItsSign() {
        let cm = CurrencyManager()
        let rub = account("rub", "rub")
        XCTAssertTrue(FormAccountBalance.text(-1_500, account: rub, hidden: [], currencyManager: cm).hasPrefix("-"))
    }
}
