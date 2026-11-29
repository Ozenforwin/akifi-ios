import XCTest
@testable import AkifiIOS

/// Forms and filters of «Операции» (UX audit 2026-11-29): the transfer
/// prefill, the forms' default account, the discard guard, the live
/// filter state, the keypad display, the chart axis.
@MainActor
final class OperationsFormsTests: XCTestCase {

    // MARK: - Default account

    private let card = QE.account("acc-card", "Тинькофф", primary: true)
    private let cash = QE.account("acc-cash", "Кошелёк", type: .cash)
    private let usd = QE.account("acc-usd", "Доллары", currency: "USD")

    func testANewFormStartsOnTheRequestedAccountElseThePrimary() {
        XCTAssertEqual(FormAccountDefaults.accountId(requested: "acc-cash", accounts: [cash, card]), "acc-cash")
        XCTAssertEqual(FormAccountDefaults.accountId(requested: nil, accounts: [cash, card]), "acc-card",
                       "never «Без счёта» while there is an account")
        XCTAssertEqual(FormAccountDefaults.accountId(requested: "gone", accounts: [cash, card]), "acc-card",
                       "an unknown id (a debt account, a deleted one) falls back")
        XCTAssertEqual(FormAccountDefaults.accountId(requested: nil, accounts: [cash, usd]), "acc-cash", "no primary: the first")
        XCTAssertNil(FormAccountDefaults.accountId(requested: nil, accounts: []))
    }

    func testTransferEnds() {
        let two = FormAccountDefaults.transferEnds(fromRequested: nil, accounts: [card, cash])
        XCTAssertEqual(two.from, "acc-card")
        XCTAssertEqual(two.to, "acc-cash", "with two accounts «куда» can only be the other one")

        let pinned = FormAccountDefaults.transferEnds(fromRequested: "acc-cash", accounts: [card, cash])
        XCTAssertEqual(pinned.from, "acc-cash")
        XCTAssertEqual(pinned.to, "acc-card")

        let three = FormAccountDefaults.transferEnds(fromRequested: "acc-usd", accounts: [card, cash, usd])
        XCTAssertEqual(three.from, "acc-usd")
        XCTAssertNil(three.to, "a real choice: not guessed")

        let one = FormAccountDefaults.transferEnds(fromRequested: nil, accounts: [card])
        XCTAssertEqual(one.from, "acc-card")
        XCTAssertNil(one.to)
    }

    // MARK: - Transfer prefill

    private func draft(amount: Decimal?, currency: String = "RUB", account: String? = "acc-cash", description: String = "") -> QuickEntryDraft {
        QuickEntryEngine.draft(
            text: "",
            mode: .expense,
            overrides: QuickEntryOverrides(amount: amount, currencyCode: currency, accountId: account, description: description),
            context: QE.context(),
            now: QE.now
        )
    }

    func testTransferPrefillCarriesTheAmountAndTheAccount() {
        let prefill = TransferFormPrefill.from(draft: draft(amount: 5000, description: " на копилку "), accountCurrency: "RUB")
        XCTAssertEqual(prefill.amount, 5000)
        XCTAssertEqual(prefill.fromAccountId, "acc-cash")
        XCTAssertNil(prefill.currencyCode, "the account's own currency is not a pick")
        XCTAssertEqual(prefill.description, "на копилку")
        XCTAssertNotNil(prefill.date)
    }

    func testTransferPrefillKeepsAnotherCurrency() {
        let prefill = TransferFormPrefill.from(draft: draft(amount: 20, currency: "EUR"), accountCurrency: "rub")
        XCTAssertEqual(prefill.currencyCode, "EUR")
    }

    func testTransferPrefillWithNothingTyped() {
        let prefill = TransferFormPrefill.from(draft: draft(amount: nil), accountCurrency: "RUB")
        XCTAssertNil(prefill.amount)
        XCTAssertNil(prefill.description)
    }

    // MARK: - Discard guard

    func testDiscardGuard() {
        XCTAssertFalse(FormDiscardGuard.isDirty(baseline: nil as Int?, current: 5), "nothing captured yet")
        XCTAssertFalse(FormDiscardGuard.isDirty(baseline: 5, current: 5), "the prefill itself is not a change")
        XCTAssertTrue(FormDiscardGuard.isDirty(baseline: 5, current: 6))
    }

    // MARK: - Filter state

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        return cal
    }

    func testFiltersAreInactiveByDefault() {
        let state = TransactionFilterState()
        XCTAssertFalse(state.isActive)
        XCTAssertTrue(state.chips(categoryOrder: [], accountOrder: []).isEmpty)
        let range = state.dateRange()
        XCTAssertNil(range.from)
        XCTAssertNil(range.to)
    }

    func testAPresetStaysAPresetAndIsReadNow() {
        var state = TransactionFilterState()
        state.period = .week
        XCTAssertTrue(state.isActive)
        XCTAssertEqual(state.period, .week, "reopening shows «Неделя», not «custom»")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let range = state.dateRange(now: now, calendar: calendar)
        XCTAssertEqual(range.to, now, "the last seven days as of now, never a stale range")
        XCTAssertEqual(range.from, calendar.date(byAdding: .day, value: -7, to: now))
    }

    func testCustomPeriodUsesTheCalendarRange() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = TransactionFilterState(now: now, calendar: calendar)
        XCTAssertEqual(state.customTo, now)
        XCTAssertEqual(state.customFrom, calendar.date(byAdding: .month, value: -1, to: now))
        state.period = .custom
        state.customFrom = now.addingTimeInterval(-86_400 * 3)
        let range = state.dateRange(now: now, calendar: calendar)
        XCTAssertEqual(range.from, state.customFrom)
        XCTAssertEqual(range.to, now)
    }

    func testChipsInTheSheetsOrderAndRemovable() {
        var state = TransactionFilterState()
        state.type = .expense
        state.period = .month
        state.categoryIds = ["cat-taxi", "cat-cafe"]
        state.accountIds = ["acc-cash", "acc-deleted"]
        let chips = state.chips(categoryOrder: ["cat-cafe", "cat-food", "cat-taxi"], accountOrder: ["acc-card", "acc-cash"])
        XCTAssertEqual(chips, [
            .type(.expense), .period(.month),
            .category("cat-cafe"), .category("cat-taxi"),
            .account("acc-cash"), .account("acc-deleted"),
        ], "a selected id no list has any more still gets a chip, so it can go")

        state.remove(.category("cat-cafe"))
        XCTAssertEqual(state.categoryIds, ["cat-taxi"])
        state.remove(.type(.expense))
        XCTAssertEqual(state.type, .all)
        state.remove(.period(.month))
        XCTAssertEqual(state.period, .all)
        state.remove(.account("acc-deleted"))
        XCTAssertEqual(state.accountIds, ["acc-cash"])
        XCTAssertTrue(state.isActive)

        state.reset()
        XCTAssertFalse(state.isActive)
    }

    func testResetKeepsTheCustomRange() {
        var state = TransactionFilterState()
        let from = Date(timeIntervalSince1970: 1_700_000_000)
        state.period = .custom
        state.customFrom = from
        state.reset()
        XCTAssertEqual(state.period, .all)
        XCTAssertEqual(state.customFrom, from)
    }

    func testFilterSheetKeepsItsPeriodName() {
        XCTAssertEqual(TransactionFilterSheet.FilterPeriod.allCases, TransactionFilterPeriod.allCases)
    }

    // MARK: - Keypad display

    func testKeypadGroupsDigitsInThrees() {
        XCTAssertEqual(CalculatorDisplay.grouped("412350"), "412 350")
        XCTAssertEqual(CalculatorDisplay.grouped("100000"), "100 000")
        XCTAssertEqual(CalculatorDisplay.grouped("999"), "999")
        XCTAssertEqual(CalculatorDisplay.grouped("1500,5+20000"), "1 500,5+20 000")
        XCTAssertEqual(CalculatorDisplay.grouped("1234.5678"), "1 234.5678", "the fraction is left alone")
        XCTAssertEqual(CalculatorDisplay.grouped("-12000×3"), "-12 000×3")
        XCTAssertEqual(CalculatorDisplay.grouped("1 750"), "1 750", "a formatted result stays as it is")
        XCTAssertEqual(CalculatorDisplay.grouped("1\u{00A0}750000"), "1 750 000")
        XCTAssertEqual(CalculatorDisplay.grouped(""), "")
    }

    func testAmountFieldTextRoundTrips() {
        XCTAssertEqual(CalculatorDisplay.fieldText(1234.5, decimalSeparator: ","), "1 234,5")
        XCTAssertEqual(CalculatorDisplay.fieldText(1234.05, decimalSeparator: ","), "1 234,05")
        XCTAssertEqual(CalculatorDisplay.fieldText(412350, decimalSeparator: ","), "412 350")
        XCTAssertEqual(CalculatorDisplay.fieldText(99.999, decimalSeparator: "."), "100")
        XCTAssertEqual(CalculatorDisplay.parseAmount("1 234,5"), 1234.5)
        XCTAssertEqual(CalculatorDisplay.parseAmount("1\u{00A0}234.50"), 1234.5)
        XCTAssertEqual(CalculatorDisplay.parseAmount("412 350"), 412_350)
        XCTAssertNil(CalculatorDisplay.parseAmount(""))
        XCTAssertNil(CalculatorDisplay.parseAmount("abc"))
    }

    // MARK: - Chart axis

    func testAxisSpeaksTheAppsLanguage() {
        let ru = TransactionsMiniDashboardView.axisLabel(150_000, locale: Locale(identifier: "ru_RU"))
        XCTAssertFalse(ru.contains("k"), "no English «k» in Russian: \(ru)")
        XCTAssertTrue(ru.hasPrefix("150"), ru)
        XCTAssertTrue(ru.contains("тыс"), ru)
        let en = TransactionsMiniDashboardView.axisLabel(150_000, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(en, "150K")
        XCTAssertEqual(TransactionsMiniDashboardView.axisLabel(0, locale: Locale(identifier: "en_US")), "0")
        XCTAssertEqual(TransactionsMiniDashboardView.axisLabel(2_500_000, locale: Locale(identifier: "en_US")), "2.5M")
    }
}
