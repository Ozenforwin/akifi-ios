import XCTest
@testable import AkifiIOS

/// UX audit 2026-11-29, stream S4 — pure rules behind the assistant chat:
/// which fact line is which proposed budget and what the preview sends,
/// how a percentage is drawn, the history date, the copied text.
final class S4AssistantPresentationTests: XCTestCase {

    private let budgets = [
        SmartBudgetItem(categoryId: "c-food", categoryName: "Еда", amount: 15_000),
        SmartBudgetItem(categoryId: "c-cafe", categoryName: "Кафе", amount: 6_000),
        SmartBudgetItem(categoryId: "c-taxi", categoryName: "Такси", amount: 3_000)
    ]

    private func smartAction(_ budgets: [SmartBudgetItem]?) -> AssistantAction {
        AssistantAction(
            type: .smartBudgetCreate,
            label: "Создать 3 бюджетов",
            payload: ActionPayload(
                txIds: nil, category: nil, merchant: nil, minAmount: nil, amount: nil, type: nil,
                categoryId: nil, accountId: nil, description: nil, date: nil, budgetId: nil,
                categoryIds: nil, accountIds: nil, periodType: nil, budgetType: nil,
                goalId: nil, goalName: nil, targetAmount: nil, budgets: budgets
            )
        )
    }

    // MARK: - Smart budgets: facts ↔ payload

    func test_rows_pairArrowLinesWithBudgetsInOrder_skippingTheTotal() {
        let facts = [
            "Еда: ~13 600 ₽/мес → бюджет 15 000 ₽",
            "Кафе: ~5 400 ₽/мес → бюджет 6 000 ₽",
            "Такси: ~2 700 ₽/мес → бюджет 3 000 ₽",
            "Итого бюджетов: 24 000 ₽/мес"
        ]
        let rows = SmartBudgetSelection.rows(facts: facts, budgets: budgets)
        XCTAssertEqual(rows.map(\.factIndex), [0, 1, 2])
        XCTAssertEqual(rows.map(\.budgetIndex), [0, 1, 2])
    }

    func test_rows_matchByNameWhenTheCountsDiffer() {
        let facts = [
            "📈 Транспорт: 1 000 ₽ → 2 000 ₽ (+100%)",
            "Такси: ~2 700 ₽/мес → бюджет 3 000 ₽",
            "Еда: ~13 600 ₽/мес → бюджет 15 000 ₽",
            "Кафе: ~5 400 ₽/мес → бюджет 6 000 ₽"
        ]
        let rows = SmartBudgetSelection.rows(facts: facts, budgets: budgets)
        XCTAssertEqual(rows, [
            .init(factIndex: 2, budgetIndex: 0),
            .init(factIndex: 3, budgetIndex: 1),
            .init(factIndex: 1, budgetIndex: 2)
        ])
    }

    func test_rows_emptyWhenABudgetHasNoLine_soNothingPretendsToBeSelectable() {
        let facts = ["Еда: ~13 600 ₽/мес → бюджет 15 000 ₽", "Что-то → другое"]
        XCTAssertEqual(SmartBudgetSelection.rows(facts: facts, budgets: budgets), [])
        XCTAssertEqual(SmartBudgetSelection.rows(facts: nil, budgets: budgets), [])
        XCTAssertEqual(SmartBudgetSelection.rows(facts: facts, budgets: []), [])
    }

    func test_payload_onlyTheTickedBudgets_nilWhenAllStay() {
        let action = smartAction(budgets)
        XCTAssertNil(SmartBudgetSelection.payloadOverride(for: action, selected: nil))
        XCTAssertNil(SmartBudgetSelection.payloadOverride(for: action, selected: [0, 1, 2]))
        XCTAssertEqual(SmartBudgetSelection.payloadOverride(for: action, selected: [2, 0])?.budgets,
                       [budgets[0], budgets[2]])
        XCTAssertEqual(SmartBudgetSelection.payloadOverride(for: action, selected: [1, 7])?.budgets,
                       [budgets[1]], "an index outside the list is ignored")
    }

    func test_payload_nilForOtherActions() {
        let other = AssistantAction(type: .createTransaction, label: "Записать", payload: nil)
        XCTAssertNil(SmartBudgetSelection.payloadOverride(for: other, selected: [0]))
        XCTAssertEqual(SmartBudgetSelection.narrowed(other, selected: [0]).label, "Записать")
    }

    func test_narrowed_saysHowManyAndCountsRight() {
        let narrowed = SmartBudgetSelection.narrowed(smartAction(budgets), selected: [1])
        XCTAssertEqual(narrowed.label, String(localized: "assistant.createBudgets \(1)"))
        XCTAssertEqual(narrowed.payload?.budgets, [budgets[1]])
        XCTAssertEqual(SmartBudgetSelection.count(budgets: budgets, selected: nil), 3)
        XCTAssertEqual(SmartBudgetSelection.count(budgets: budgets, selected: [0, 2]), 2)
    }

    func test_createBudgetsLabel_isPluralised() throws {
        let app = Bundle(for: AppViewModel.self)
        let ru = try XCTUnwrap(Bundle(path: try XCTUnwrap(app.path(forResource: "ru", ofType: "lproj"))))
        let locale = Locale(identifier: "ru")
        XCTAssertEqual(String(localized: "assistant.createBudgets \(1)", bundle: ru, locale: locale), "Создать 1 бюджет")
        XCTAssertEqual(String(localized: "assistant.createBudgets \(3)", bundle: ru, locale: locale), "Создать 3 бюджета")
        XCTAssertEqual(String(localized: "assistant.createBudgets \(5)", bundle: ru, locale: locale), "Создать 5 бюджетов")
    }

    // MARK: - Wire format

    func test_previewBody_carriesOnlyTheTickedBudgets() throws {
        let override = SmartBudgetSelection.payloadOverride(for: smartAction(budgets), selected: [0])
        let body = AiRepository.PreviewActionBody(
            conversationId: "conv", messageId: "msg", actionType: "smart_budget_create", actionPayload: override
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any])
        XCTAssertEqual(json["mode"] as? String, "preview")
        XCTAssertEqual(json["action_type"] as? String, "smart_budget_create")
        let payload = try XCTUnwrap(json["action_payload"] as? [String: Any])
        XCTAssertEqual(Array(payload.keys), ["budgets"], "nothing else rides along")
        let items = try XCTUnwrap(payload["budgets"] as? [[String: Any]])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0]["category_id"] as? String, "c-food")
        XCTAssertEqual(items[0]["category_name"] as? String, "Еда")
        XCTAssertEqual(items[0]["amount"] as? Double, 15_000)
    }

    func test_previewBody_withoutOverride_leavesThePayloadOut() throws {
        let body = AiRepository.PreviewActionBody(
            conversationId: "conv", messageId: "msg", actionType: "create_transaction", actionPayload: nil
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any])
        XCTAssertNil(json["action_payload"], "the server then takes the message's own payload")
        XCTAssertEqual(json["message_id"] as? String, "msg")
    }

    func test_serverAction_decodesItsBudgets_andAMalformedItemDoesNotBreakTheAnswer() throws {
        let json = """
        {"answer": "Предлагаю", "actions": [{"type": "smart_budget_create", "label": "Создать 2 бюджетов",
          "payload": {"budgets": [
            {"category_id": "c-food", "category_name": "Еда", "amount": 15000},
            {"category_id": null, "category_name": "Без категории", "amount": "много"}
          ]}}]}
        """
        let response = try JSONDecoder().decode(AssistantResponse.self, from: Data(json.utf8))
        let budgets = try XCTUnwrap(response.actions?.first?.payload?.budgets)
        XCTAssertEqual(budgets[0], SmartBudgetItem(categoryId: "c-food", categoryName: "Еда", amount: 15_000))
        XCTAssertEqual(budgets[1], SmartBudgetItem(categoryId: nil, categoryName: "Без категории", amount: nil))
    }

    // MARK: - Percent in a fact

    func test_metric_aChangeWithoutASubjectIsNeutral() {
        XCTAssertEqual(AssistantFactMetric.classify("Кафе и рестораны: +42%"),
                       .change(percent: 42, isUp: true, tone: .neutral))
    }

    func test_metric_spendingUpIsBad_spendingDownIsGood() {
        XCTAssertEqual(AssistantFactMetric.classify("📈 «Кафе» выросла на 42% (14 200 ₽/мес)"),
                       .change(percent: 42, isUp: true, tone: .bad))
        XCTAssertEqual(AssistantFactMetric.classify("📉 Такси: 3 000 ₽ → 2 000 ₽ (-33%)"),
                       .change(percent: 33, isUp: false, tone: .good))
        XCTAssertEqual(AssistantFactMetric.classify("Обычно в ноябре расходы выше на 15%"),
                       .change(percent: 15, isUp: true, tone: .bad))
    }

    func test_metric_incomeUpIsGood() {
        XCTAssertEqual(AssistantFactMetric.classify("Доход вырос на 10%"),
                       .change(percent: 10, isUp: true, tone: .good))
    }

    func test_metric_savingsRateIsALevel_goodWhenPositive() {
        XCTAssertEqual(AssistantFactMetric.classify("Норма сбережений: 18%"), .level(percent: 18, tone: .good))
        XCTAssertEqual(AssistantFactMetric.classify("Норма сбережений: -5%"), .level(percent: 0, tone: .bad))
    }

    func test_metric_budgetUsedAndLeft() {
        XCTAssertEqual(AssistantFactMetric.classify("Еда: 8 500 ₽ из 10 000 ₽ (85%) — в зоне риска"),
                       .level(percent: 85, tone: .warning))
        XCTAssertEqual(AssistantFactMetric.classify("Еда: 12 000 ₽ из 10 000 ₽ (120%) — ПРЕВЫШЕН"),
                       .level(percent: 100, tone: .bad))
        XCTAssertEqual(AssistantFactMetric.classify("Еда: осталось 6 000 ₽ из 10 000 ₽ (60%)"),
                       .level(percent: 60, tone: .good))
        XCTAssertEqual(AssistantFactMetric.classify("Кафе: осталось 500 ₽ из 10 000 ₽ (5%)"),
                       .level(percent: 5, tone: .bad))
    }

    func test_metric_aShareIsNeutral_noPercentIsNothing() {
        XCTAssertEqual(AssistantFactMetric.classify("Еда: 12 000 ₽ (35% от всех расходов)"),
                       .level(percent: 35, tone: .neutral))
        XCTAssertNil(AssistantFactMetric.classify("Транспорт: без изменений"))
    }

    // MARK: - History date

    private let calendar = AppDateFormatters.localCalendar

    private func local(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func raw(_ date: Date) -> String {
        AppDateFormatters.utcTimestamp.string(from: date)
    }

    func test_historyDate_neverTheRawISOString() {
        let now = local(2026, 11, 29, 15)
        let today = local(2026, 11, 29, 9)
        XCTAssertEqual(AssistantHistoryDate.label(raw(today), now: now, calendar: calendar),
                       AppDateFormatters.shortTime.string(from: today))
        XCTAssertEqual(AssistantHistoryDate.label(raw(local(2026, 11, 28)), now: now, calendar: calendar),
                       String(localized: "date.yesterday"))
        let thisYear = local(2026, 3, 8)
        XCTAssertEqual(AssistantHistoryDate.label(raw(thisYear), now: now, calendar: calendar),
                       AppDateFormatters.dayMonth.string(from: thisYear))
        let lastYear = local(2025, 12, 31)
        XCTAssertEqual(AssistantHistoryDate.label(raw(lastYear), now: now, calendar: calendar),
                       AppDateFormatters.dayMonthYear.string(from: lastYear))
        XCTAssertNil(AssistantHistoryDate.label("not a date", now: now, calendar: calendar))
        XCTAssertNil(AssistantHistoryDate.label(nil, now: now, calendar: calendar))
    }

    func test_historyDate_readsPostgRESTFractions() {
        let now = local(2026, 11, 29, 15)
        let label = AssistantHistoryDate.label("2026-03-08T10:00:00.123456+00:00", now: now, calendar: calendar)
        XCTAssertNotNil(label)
        XCTAssertFalse(label!.contains("2026-03"))
    }

    // MARK: - Copy

    func test_copyText_dropsMarkdownMarkers() {
        let markdown = """
        ## Траты выросли на 18 %
        Основной рост — **кафе и рестораны**: в ноябре 14 200 ₽.

        - Чаще всего — по пятницам
        * Средний чек вырос
        """
        XCTAssertEqual(AssistantCopyText.plain(markdown), """
        Траты выросли на 18 %
        Основной рост — кафе и рестораны: в ноябре 14 200 ₽.

        • Чаще всего — по пятницам
        • Средний чек вырос
        """)
    }

    // MARK: - History sent to the server

    @MainActor func test_history_isTheLastTenAnsweredMessages() {
        var failed = ChatMessage(id: "f", role: .user, content: "упало")
        failed.sendState = .failed(reason: "нет сети")
        var stopped = ChatMessage(id: "s", role: .user, content: "стоп")
        stopped.sendState = .stopped
        let normal = (0..<12).map { ChatMessage(id: "\($0)", role: $0.isMultiple(of: 2) ? .user : .assistant, content: "\($0)") }
        let history = AssistantViewModel.history([failed] + normal + [stopped])
        XCTAssertEqual(history.count, 10)
        XCTAssertEqual(history.first?["content"], "2")
        XCTAssertEqual(history.last?["content"], "11")
        XCTAssertEqual(history.last?["role"], "assistant")
    }
}
