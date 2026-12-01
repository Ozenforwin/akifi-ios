import XCTest
@testable import AkifiIOS

/// The operation lists: day groups, their totals, one row per «Оплачено с».
final class TransactionDayGroupingTests: XCTestCase {

    private func tx(
        _ id: String, day: String, type: TransactionType = .expense, amount: Int64 = 100_00,
        account: String = "acc-a", group: String? = nil, auto: String? = nil, source: String? = nil
    ) -> Transaction {
        Transaction(
            id: id, userId: "u1", accountId: account, amount: amount, amountNative: amount, currency: "RUB",
            description: nil, categoryId: nil, type: type, date: day, merchantName: nil, merchantFuzzy: nil,
            transferGroupId: group, paymentSourceAccountId: source, autoTransferGroupId: auto,
            status: nil, createdAt: nil, updatedAt: nil
        )
    }

    func testRowsGroupByDayInTheOrderGiven() {
        let rows = [tx("1", day: "2026-11-28"), tx("2", day: "2026-11-28"), tx("3", day: "2026-11-27"), tx("4", day: "2026-11-25")]
        let groups = TransactionDayGrouping.groups(rows)
        XCTAssertEqual(groups.map(\.day), ["2026-11-28", "2026-11-27", "2026-11-25"])
        XCTAssertEqual(groups.map { $0.transactions.map(\.id) }, [["1", "2"], ["3"], ["4"]])
        XCTAssertTrue(TransactionDayGrouping.groups([]).isEmpty)
    }

    func testAPaymentFromAnotherAccountIsOneRow() {
        let expense = tx("e", day: "2026-11-27", account: "family", auto: "a1", source: "card")
        let out = tx("out", day: "2026-11-27", account: "card", group: "g1", auto: "a1")
        let into = tx("in", day: "2026-11-27", type: .income, account: "family", group: "g1", auto: "a1")
        let plain = tx("t", day: "2026-11-27", group: "g2")
        XCTAssertEqual(TransactionDayGrouping.hidingCoveredAutoTransferLegs([expense, out, into, plain]).map(\.id), ["e", "t"],
                       "«Доставка · из IBT BANK» says it; a plain transfer stays")
        XCTAssertEqual(TransactionDayGrouping.hidingCoveredAutoTransferLegs([out]).map(\.id), ["out"],
                       "the card's own list: the leg is the only trace of the payment")
    }

    func testTheDayTotalIsIncomeMinusExpenseAsCounted() {
        let rows = [tx("1", day: "d", amount: 1_200_00), tx("2", day: "d", type: .income, amount: 500_00), tx("3", day: "d", amount: 300_00, group: "g")]
        let regular: (Transaction) -> TotalsRole? = { $0.isTransfer ? nil : ($0.type == .income ? .income : .expense) }
        XCTAssertEqual(TransactionDayGrouping.dayNet(rows, amountInBase: { $0.amountNative }, role: regular), -700_00)
        let all: (Transaction) -> TotalsRole? = { $0.type == .income ? .income : .expense }
        XCTAssertEqual(TransactionDayGrouping.dayNet(rows, amountInBase: { $0.amountNative }, role: all), -1_000_00)
    }

    func testDayTitles() {
        let calendar = AppDateFormatters.localCalendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
        XCTAssertEqual(TransactionDayGrouping.title(for: "2026-11-29", now: now), String(localized: "date.today"))
        XCTAssertEqual(TransactionDayGrouping.title(for: "2026-11-28", now: now), String(localized: "date.yesterday"))
        let friday = TransactionDayGrouping.title(for: "2026-11-27", now: now)
        XCTAssertEqual(friday.first.map { String($0) }, friday.first.map { String($0).uppercased() }, "capitalised: \(friday)")
        XCTAssertTrue(friday.contains("27"), friday)
        XCTAssertFalse(friday.contains("2026"), "this year needs no year: \(friday)")
        XCTAssertTrue(TransactionDayGrouping.title(for: "2025-12-31", now: now).contains("2025"))
        XCTAssertEqual(TransactionDayGrouping.title(for: "bad", now: now), "bad")
    }

    func testGroupPositions() {
        XCTAssertEqual(TransactionGroupPosition.at(0, of: 1), .single)
        XCTAssertEqual(TransactionGroupPosition.at(0, of: 3), .first)
        XCTAssertEqual(TransactionGroupPosition.at(1, of: 3), .middle)
        XCTAssertEqual(TransactionGroupPosition.at(2, of: 3), .last)
        XCTAssertTrue(TransactionGroupPosition.first.hasDivider)
        XCTAssertFalse(TransactionGroupPosition.last.hasDivider)
        XCTAssertFalse(TransactionGroupPosition.single.hasDivider)
    }
}

final class TransactionSwipeTests: XCTestCase {
    func testHomeListHeightIsItsMeasuredContent() {
        XCTAssertEqual(RecentTransactionsView.fittedHeight(measured: 612.2, rows: 10, groups: 4), 613)
        let guess = RecentTransactionsView.fittedHeight(measured: 0, rows: 10, groups: 4)
        XCTAssertGreaterThan(guess, 10 * 64, "before the first measurement every row must fit")
        XCTAssertEqual(RecentTransactionsView.fittedHeight(measured: -300, rows: 10, groups: 4), guess)
        XCTAssertEqual(RecentTransactionsView.fittedHeight(measured: 2, rows: 10, groups: 4), guess, "an unmeasured list must not collapse")
        XCTAssertEqual(RecentTransactionsView.fittedHeight(measured: 90_000, rows: 10, groups: 4), guess, "a nonsense reading is ignored")
    }

    func testHomeHidesTheLegsOfAnExpenseItShows() {
        func tx(_ id: String, account: String, type: TransactionType = .expense, group: String? = nil, auto: String? = nil) -> Transaction {
            Transaction(id: id, userId: "u", accountId: account, amount: 1, amountNative: 1, currency: "RUB", description: nil,
                        categoryId: nil, type: type, date: "2026-11-27", merchantName: nil, merchantFuzzy: nil,
                        transferGroupId: group, autoTransferGroupId: auto, status: nil, createdAt: nil, updatedAt: nil)
        }
        let rows = [tx("e", account: "family", auto: "a"), tx("out", account: "card", group: "g", auto: "a"),
                    tx("in", account: "family", type: .income, group: "g", auto: "a")]
        XCTAssertEqual(DerivedDataCache.recent(rows, accountId: nil, limit: 10).map(\.id), ["e"])
        XCTAssertEqual(DerivedDataCache.recent(rows, accountId: "card", limit: 10).map(\.id), ["out"], "the card's own list keeps its leg")
    }
}

@MainActor
final class HomeBlocksTests: XCTestCase {
    func testTheMonthBarSplitsByIncomeShare() {
        XCTAssertNil(MonthFlowCard.share(income: 0, expense: 0))
        XCTAssertEqual(MonthFlowCard.share(income: 0, expense: 225_930_00), 0)
        XCTAssertEqual(MonthFlowCard.share(income: 300, expense: 100), 0.75)
        XCTAssertEqual(MonthFlowCard.share(income: 100, expense: 0), 1)
    }
}

final class HomePinnedAccountBarTests: XCTestCase {
    func testTheAccountPinsOnlyAfterItsCardHasScrolledAway() {
        XCTAssertFalse(HomePinnedAccountBar.isPinned(offset: 0))
        XCTAssertFalse(HomePinnedAccountBar.isPinned(offset: HomePinnedAccountBar.threshold))
        XCTAssertTrue(HomePinnedAccountBar.isPinned(offset: HomePinnedAccountBar.threshold + 1))
        XCTAssertFalse(HomePinnedAccountBar.isPinned(offset: -80), "a pull to refresh pins nothing")
    }
}

final class ImageDownsamplerTests: XCTestCase {
    func testABigPictureIsDecodedSmall() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 1500, height: 1000), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 2; return f
        }()).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 1500, height: 1000))
        }
        let data = try XCTUnwrap(big.jpegData(compressionQuality: 0.8))
        let small = try XCTUnwrap(ImageDownsampler.image(from: data))
        let cg = try XCTUnwrap(small.cgImage)
        XCTAssertEqual(max(cg.width, cg.height), ImageDownsampler.maxPixel)
        XCTAssertEqual(Double(cg.width) / Double(cg.height), 1.5, accuracy: 0.02, "proportions kept")
        XCTAssertNil(ImageDownsampler.image(from: Data("not an image".utf8)))
    }
}

@MainActor
final class HomeScrollToTopTests: XCTestCase {
    func testTheTopIsWhereTheLargeTitleIsOpen() {
        XCTAssertEqual(HomeScrollToTop.targetOffset(inset: 100, barHeight: 44, largeTitles: true), -152, "collapsed bar: open the title too")
        XCTAssertEqual(HomeScrollToTop.targetOffset(inset: 152, barHeight: 96, largeTitles: true), -152, "already open: just the inset")
        XCTAssertEqual(HomeScrollToTop.targetOffset(inset: 100, barHeight: 44, largeTitles: false), -100)
    }
}

final class AddAccountCardGlowTests: XCTestCase {
    func testTheGlowRunsOnlyWhileTheCardIsInView() {
        XCTAssertTrue(AddAccountCard.showsGlow(peeking: false, glows: true))
        XCTAssertFalse(AddAccountCard.showsGlow(peeking: false, glows: false), "a hidden neighbour must not animate")
        XCTAssertFalse(AddAccountCard.showsGlow(peeking: true, glows: true))
    }
}

/// Home's recent-rows list measures itself while Home scrolls: one wait
/// per scroll, one report per new height.
final class ListHeightProbeTests: XCTestCase {
    @MainActor
    func testReportsOnceAfterTheMovesStop() async throws {
        let probe = ListHeightProbe()
        var reports: [CGFloat] = []
        // A scroll: both ends move together, the height stays 500.
        for step in 0..<10 {
            probe.top = CGFloat(100 - step * 7)
            probe.bottom = CGFloat(600 - step * 7)
            probe.settle { reports.append($0) }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(reports, [500])

        // The same height again: nothing new to report.
        probe.settle { reports.append($0) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(reports, [500])

        // Other rows: reported again, even at the same height.
        probe.reset()
        probe.settle { reports.append($0) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(reports, [500, 500])
    }
}
