#if DEBUG
import SwiftUI
import UIKit

// DEBUG-only additions to the screenshot harness (`UIHarness.swift`):
//
// 1. `UIHarnessStubProtocol` answers every request to the Supabase host
//    from local fixtures — the harness makes no network calls at all, and
//    screens backed by their own repositories (savings, deposits,
//    challenges, achievements, categories) render populated.
// 2. `-AkifiUIHarnessScreen <name>` opens one screen directly: pushed
//    screens on a navigation stack with Settings as the root (so the back
//    button and inline title look as in the app), sheets presented over
//    Settings, overlays over the tabs. Names: `UIHarnessScreen.allCases`.
//
// Compiled out of Release together with the rest of `Debug/`.

// MARK: - Setup

enum UIHarnessScreens {
    /// Called by `UIHarness.makeAppViewModel()` before anything loads.
    @MainActor
    static func prepare(_ app: AppViewModel) {
        URLProtocol.registerClass(UIHarnessStubProtocol.self)
        let journal = app.journalViewModel
        journal.fetchPage = { _, after in
            after == nil ? UIHarnessFixtures.notes() : []
        }
        journal.fetchAllTags = { UIHarnessFixtures.journalTags }
    }
}

// MARK: - Network stub

/// Answers Supabase REST requests from `UIHarnessFixtures`; everything
/// else on the Supabase host (auth, functions, storage) gets an error.
/// Mirrors PostgREST closely enough for `SupabasePaging`: `eq.` filters,
/// `offset` / `limit`, `Content-Range` with the total count, and
/// `vnd.pgrst.object` for `.single()`.
final class UIHarnessStubProtocol: URLProtocol, @unchecked Sendable {
    private static let supabaseHost = URL(string: AppConstants.supabaseURL)?.host

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host, let supabaseHost else { return false }
        return host == supabaseHost
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// `-AkifiUIHarnessNetworkDelay <seconds>`: every answer comes that late
    /// — the screens' loading states (skeletons) stay up for a screenshot.
    private static let delay: TimeInterval = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-AkifiUIHarnessNetworkDelay"), index + 1 < args.count else { return 0 }
        return TimeInterval(args[index + 1]) ?? 0
    }()

    override func startLoading() {
        let reply = UIHarnessFixtures.reply(to: request)
        guard Self.delay > 0 else { deliver(reply); return }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.delay) { [self] in deliver(reply) }
    }

    private func deliver(_ reply: UIHarnessFixtures.Reply) {
        if let url = request.url,
           let response = HTTPURLResponse(url: url, statusCode: reply.status,
                                          httpVersion: "HTTP/1.1", headerFields: reply.headers) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Fixtures

enum UIHarnessFixtures {
    struct Reply {
        var status: Int
        var headers: [String: String]
        var body: Data
    }

    /// The stub's answer to `request`.
    static func reply(to request: URLRequest) -> Reply {
        let json = ["Content-Type": "application/json"]
        guard let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return Reply(status: 400, headers: json, body: Data("{}".utf8)) }

        // Account cover downloads (UIHarnessCovers.swift).
        if let cover = UIHarnessCovers.reply(to: request) { return cover }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0] == "rest", parts[1] == "v1" else {
            // Auth, edge functions, storage: no server in the harness.
            return Reply(status: 503, headers: json,
                         body: Data(#"{"error":"UI harness: no server"}"#.utf8))
        }
        // «День без трат» marks are kept for the run, so a mark survives the
        // screen's next refresh like it does against the server.
        if parts[2] == "no_spend_days", let reply = NoSpendDays.reply(to: request, components: components) {
            return reply
        }
        // Writes and RPCs succeed without doing anything.
        guard (request.httpMethod ?? "GET") == "GET", parts[2] != "rpc" else {
            return Reply(status: 200, headers: json, body: Data("[]".utf8))
        }

        let items = components.queryItems ?? []
        var rows = rows(for: parts[2])
        for item in items {
            guard let value = item.value, value.hasPrefix("eq.") else { continue }
            let wanted = String(value.dropFirst(3))
            rows = rows.filter { row in
                guard let field = row[item.name] else { return true }
                return "\(field)" == wanted
            }
        }
        let total = rows.count
        let offset = items.first { $0.name == "offset" }?.value.flatMap(Int.init) ?? 0
        let limit = items.first { $0.name == "limit" }?.value.flatMap(Int.init) ?? total
        let page = Array(rows.dropFirst(offset).prefix(limit))

        var headers = json
        headers["Content-Range"] = page.isEmpty
            ? "*/\(total)"
            : "\(offset)-\(offset + page.count - 1)/\(total)"

        let wantsObject = request.value(forHTTPHeaderField: "Accept")?.contains("vnd.pgrst.object") == true
        if wantsObject {
            guard let first = page.first,
                  let body = try? JSONSerialization.data(withJSONObject: first) else {
                return Reply(status: 406, headers: json, body: Data(#"{"code":"PGRST116"}"#.utf8))
            }
            return Reply(status: 200, headers: headers, body: body)
        }
        let body = (try? JSONSerialization.data(withJSONObject: page)) ?? Data("[]".utf8)
        return Reply(status: 200, headers: headers, body: body)
    }

    /// Decodes a fixture table into the app's model (for screens that take
    /// a model directly).
    static func decode<T: Decodable>(_ type: T.Type, table: String) -> [T] {
        guard let data = try? JSONSerialization.data(withJSONObject: rows(for: table)) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }

    // MARK: Dates

    private static func day(_ offset: Int) -> String {
        AppDateFormatters.isoDate.string(
            from: Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        )
    }

    private static func timestamp(_ offset: Int, _ time: String = "09:30:00") -> String {
        "\(day(offset))T\(time)+00:00"
    }

    // MARK: Tables

    /// The marks written in this run (`no_spend_days`).
    enum NoSpendDays {
        nonisolated(unsafe) private static var days: Set<String> = []
        private static let lock = NSLock()

        static func reply(to request: URLRequest, components: URLComponents) -> Reply? {
            let json = ["Content-Type": "application/json"]
            lock.lock(); defer { lock.unlock() }
            switch request.httpMethod ?? "GET" {
            case "POST":
                let body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
                let object = try? JSONSerialization.jsonObject(with: body)
                let rows = (object as? [[String: Any]]) ?? (object as? [String: Any]).map { [$0] } ?? []
                for row in rows { if let day = row["day"] as? String { days.insert(day) } }
                return Reply(status: 201, headers: json, body: Data("[]".utf8))
            case "DELETE":
                for item in components.queryItems ?? [] where item.name == "day" {
                    if let value = item.value, value.hasPrefix("eq.") { days.remove(String(value.dropFirst(3))) }
                }
                return Reply(status: 204, headers: json, body: Data())
            default:
                // Through the generic GET path below (paging headers).
                return nil
            }
        }

        static var rows: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return days.sorted().map { ["day": $0] } }

        private static func read(_ stream: InputStream) -> Data {
            stream.open(); defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                guard n > 0 else { break }
                data.append(buffer, count: n)
            }
            return data
        }
    }

    static func rows(for table: String) -> [[String: Any]] {
        switch table {
        case "no_spend_days": NoSpendDays.rows
        case "savings_goals": savingsGoals
        case "savings_contributions": savingsContributions
        case "deposits": deposits
        case "deposit_contributions": depositContributions
        case "savings_challenges": challenges
        case "achievements": achievements
        case "user_achievements": userAchievements
        case "categories": categories
        default: []
        }
    }

    private static var savingsGoals: [[String: Any]] {
        [
            ["id": "goal-1", "user_id": "demo", "name": "Vacation", "icon": "✈️", "color": "#60A5FA",
             "target_amount": 300000, "current_amount": 142500, "currency": "RUB",
             "deadline": day(140), "account_id": "demo-acc-2", "status": "active", "priority": 0,
             "reminder_enabled": false, "created_at": timestamp(-90)],
            ["id": "goal-2", "user_id": "demo", "name": "New laptop", "icon": "💻", "color": "#A78BFA",
             "target_amount": 120000, "current_amount": 84000, "currency": "RUB",
             "status": "active", "priority": 1, "reminder_enabled": false, "created_at": timestamp(-60)],
            ["id": "goal-3", "user_id": "demo", "name": "Emergency fund", "icon": "🏦", "color": "#4ADE80",
             "target_amount": 100000, "current_amount": 100000, "currency": "RUB",
             "status": "completed", "priority": 2, "reminder_enabled": false, "created_at": timestamp(-200)],
        ]
    }

    private static var savingsContributions: [[String: Any]] {
        [
            ["id": "contrib-1", "goal_id": "goal-1", "user_id": "demo", "amount": 50000,
             "type": "contribution", "note": "Bonus", "created_at": timestamp(-5)],
            ["id": "contrib-2", "goal_id": "goal-1", "user_id": "demo", "amount": 7500,
             "type": "withdrawal", "note": "Tickets deposit", "created_at": timestamp(-20)],
            ["id": "contrib-3", "goal_id": "goal-1", "user_id": "demo", "amount": 100000,
             "type": "contribution", "created_at": timestamp(-60)],
            ["id": "contrib-4", "goal_id": "goal-2", "user_id": "demo", "amount": 84000,
             "type": "contribution", "created_at": timestamp(-30)],
        ]
    }

    private static var deposits: [[String: Any]] {
        [
            ["id": "deposit-1", "user_id": "demo", "account_id": "demo-acc-2", "interest_rate": 14.5,
             "compound_frequency": "monthly", "start_date": day(-120), "end_date": day(245),
             "early_close_penalty_rate": 0, "status": "active", "return_to_account_id": "demo-acc-1",
             "created_at": timestamp(-120)],
            ["id": "deposit-2", "user_id": "demo", "account_id": "harness-deposit-2", "interest_rate": 12,
             "compound_frequency": "quarterly", "start_date": day(-400), "end_date": day(-35),
             "early_close_penalty_rate": 0, "status": "matured", "created_at": timestamp(-400)],
        ]
    }

    /// Amounts are minor units (bigint), like the table.
    private static var depositContributions: [[String: Any]] {
        [
            ["id": "dc-1", "deposit_id": "deposit-1", "user_id": "demo", "amount": 30_000_000,
             "contributed_at": day(-120), "source_account_id": "demo-acc-1", "created_at": timestamp(-120)],
            ["id": "dc-2", "deposit_id": "deposit-1", "user_id": "demo", "amount": 5_000_000,
             "contributed_at": day(-30), "source_account_id": "demo-acc-1", "created_at": timestamp(-30)],
            ["id": "dc-3", "deposit_id": "deposit-2", "user_id": "demo", "amount": 10_000_000,
             "contributed_at": day(-400), "created_at": timestamp(-400)],
        ]
    }

    private static var challenges: [[String: Any]] {
        [
            ["id": "ch-1", "user_id": "demo", "type": "no_cafe", "title": "No coffee shops",
             "duration_days": 30, "start_date": day(-10), "end_date": day(20),
             "status": "active", "progress_amount": 0, "created_at": timestamp(-10)],
            ["id": "ch-2", "user_id": "demo", "type": "weekly_amount", "title": "Save 5 000 a week",
             "target_amount": 20000, "duration_days": 30, "start_date": day(-18), "end_date": day(12),
             "status": "active", "progress_amount": 12500, "created_at": timestamp(-18)],
            ["id": "ch-3", "user_id": "demo", "type": "category_limit", "title": "Groceries under 15 000",
             "target_amount": 15000, "duration_days": 30, "start_date": day(-40), "end_date": day(-10),
             "status": "completed", "progress_amount": 11200, "category_id": "demo-cat-1",
             "created_at": timestamp(-40)],
        ]
    }

    /// Rows of the real catalogue (prod, 2026-12-07): key, category, tier,
    /// emoji, condition and names as they are there; descriptions written
    /// for the harness. Points by tier.
    private static func achievement(_ key: String, _ category: String, _ tier: String, _ icon: String,
                                     _ condition: String, _ value: Int, ru: String, en: String,
                                     about: (ru: String, en: String), secret: Bool = false,
                                     order: Int) -> [String: Any] {
        let points = ["bronze": 10, "silver": 25, "gold": 50, "diamond": 100][tier] ?? 10
        return ["id": "ach-\(key)", "key": key, "category": category, "name_ru": ru, "name_en": en,
                "description_ru": about.ru, "description_en": about.en, "icon": icon, "tier": tier,
                "points": points, "condition_type": condition, "condition_value": value,
                "is_secret": secret, "sort_order": order]
    }

    /// A spread for the badge wall: every category but «getting started»
    /// twice at most, all four tiers, earned and not, counting progress,
    /// a secret still hidden and one revealed.
    private static var achievements: [[String: Any]] {
        [
            achievement("first_transaction", "getting_started", "bronze", "📝", "count", 1,
                        ru: "Первая запись", en: "First entry",
                        about: ("Добавьте первую операцию", "Add your first transaction"), order: 1),
            achievement("first_account", "getting_started", "bronze", "💳", "count", 1,
                        ru: "Мой первый счёт", en: "My first account",
                        about: ("Создайте первый счёт", "Create your first account"), order: 2),
            achievement("streak_7", "streaks", "silver", "🔥", "streak", 7,
                        ru: "Неделя порядка", en: "A week of order",
                        about: ("Записывайте операции 7 дней подряд", "Log transactions 7 days in a row"), order: 3),
            achievement("streak_30", "streaks", "gold", "🔥", "streak", 30,
                        ru: "Месяц дисциплины", en: "A month of discipline",
                        about: ("Записывайте операции 30 дней подряд", "Log transactions 30 days in a row"), order: 4),
            achievement("streak_90", "streaks", "diamond", "🏆", "streak", 90,
                        ru: "Квартальный чемпион", en: "Quarter champion",
                        about: ("Записывайте операции 90 дней подряд", "Log transactions 90 days in a row"), order: 5),
            achievement("streak_365", "streaks", "diamond", "👑", "streak", 365,
                        ru: "Год учёта", en: "A year of tracking",
                        about: ("Записывайте операции 365 дней подряд", "Log transactions 365 days in a row"), order: 6),
            achievement("tx_10", "transactions", "bronze", "📝", "count", 10,
                        ru: "Десяточка", en: "Ten",
                        about: ("Запишите 10 операций", "Record 10 transactions"), order: 7),
            achievement("tx_100", "transactions", "silver", "📝", "count", 100,
                        ru: "Сотня", en: "A hundred",
                        about: ("Запишите 100 операций", "Record 100 transactions"), order: 8),
            achievement("tx_1000", "transactions", "diamond", "📝", "count", 1000,
                        ru: "Тысячник", en: "Thousander",
                        about: ("Запишите 1000 операций", "Record 1,000 transactions"), order: 9),
            achievement("budget_all_green", "budgets", "silver", "✅", "boolean", 1,
                        ru: "Всё под контролем", en: "All under control",
                        about: ("Все бюджеты месяца в зелёной зоне", "Every budget of the month stays green"), order: 10),
            achievement("budget_streak_3", "budgets", "gold", "🎯", "streak", 3,
                        ru: "Три в ряд", en: "Three in a row",
                        about: ("Уложитесь в бюджет 3 месяца подряд", "Stay within budget 3 months in a row"), order: 11),
            achievement("savings_25", "savings", "silver", "📈", "threshold", 25,
                        ru: "Четверть пути", en: "A quarter of the way",
                        about: ("Накопите 25% суммы цели", "Save 25% of a goal"), order: 12),
            achievement("savings_complete", "savings", "gold", "🎯", "threshold", 100,
                        ru: "Цель достигнута!", en: "Goal reached!",
                        about: ("Накопите всю сумму цели", "Save the full amount of a goal"), order: 13),
            achievement("ai_voice", "ai", "silver", "🎙️", "boolean", 1,
                        ru: "Голосовой контроль", en: "Voice control",
                        about: ("Добавьте операцию голосом", "Add a transaction by voice"), order: 14),
            achievement("ai_10_queries", "ai", "silver", "🤖", "count", 10,
                        ru: "Любопытный", en: "Curious",
                        about: ("Задайте ассистенту 10 вопросов", "Ask the assistant 10 questions"), order: 15),
            achievement("receipt_10", "advanced", "silver", "📸", "count", 10,
                        ru: "Чековый маньяк", en: "Receipt maniac",
                        about: ("Отсканируйте 10 чеков", "Scan 10 receipts"), order: 16),
            achievement("invite_friend", "advanced", "bronze", "🤝", "count", 1,
                        ru: "Пригласил друга", en: "Invited a friend",
                        about: ("Пригласите друга в Akifi", "Invite a friend to Akifi"), order: 17),
            achievement("savings_rate_20", "wisdom", "gold", "🐷", "percentage", 20,
                        ru: "Копилка 20%", en: "Piggy bank 20%",
                        about: ("Отложите 20% дохода за месяц", "Save 20% of a month's income"), order: 18),
            achievement("no_impulse_week", "wisdom", "silver", "🧘", "boolean", 1,
                        ru: "Без импульсов", en: "No impulses",
                        about: ("Неделя без импульсивных покупок", "A week without impulse buys"), order: 19),
            achievement("night_owl", "secret", "bronze", "🦉", "boolean", 1,
                        ru: "Сова", en: "Night owl",
                        about: ("Запишите операцию глубокой ночью", "Record a transaction deep in the night"),
                        secret: true, order: 20),
            achievement("premium_supporter", "secret", "gold", "👑", "boolean", 1,
                        ru: "Меценат", en: "Patron",
                        about: ("Поддержите Akifi подпиской", "Support Akifi with a subscription"),
                        secret: true, order: 21),
        ]
    }

    private static var userAchievements: [[String: Any]] {
        func row(_ key: String, unlocked: Bool, progress: Double) -> [String: Any] {
            var row: [String: Any] = ["id": "ua-\(key)", "user_id": "demo", "achievement_id": "ach-\(key)",
                                      "progress": progress, "notified": true]
            if unlocked { row["unlocked_at"] = timestamp(-7) }
            return row
        }
        return [
            row("first_transaction", unlocked: true, progress: 1),
            row("first_account", unlocked: true, progress: 1),
            row("streak_7", unlocked: true, progress: 1),
            row("streak_30", unlocked: true, progress: 1),
            row("streak_90", unlocked: true, progress: 1),
            row("streak_365", unlocked: false, progress: 120.0 / 365),
            row("tx_10", unlocked: true, progress: 1),
            row("tx_100", unlocked: true, progress: 1),
            row("tx_1000", unlocked: false, progress: 0.42),
            row("budget_all_green", unlocked: true, progress: 1),
            row("budget_streak_3", unlocked: false, progress: 1.0 / 3),
            row("savings_25", unlocked: true, progress: 1),
            row("savings_complete", unlocked: true, progress: 1),
            row("ai_voice", unlocked: true, progress: 1),
            row("ai_10_queries", unlocked: false, progress: 0.6),
            row("receipt_10", unlocked: false, progress: 0.3),
            row("savings_rate_20", unlocked: true, progress: 1),
            row("premium_supporter", unlocked: true, progress: 1),
        ]
    }

    private static var categories: [[String: Any]] {
        func row(_ id: String, _ name: String, _ icon: String, _ color: String, _ type: String,
                 active: Bool = true) -> [String: Any] {
            ["id": id, "user_id": "demo", "name": name, "icon": icon, "color": color,
             "type": type, "is_active": active, "created_at": "2025-01-01"]
        }
        return [
            row("demo-cat-1", "Groceries", "🛒", "#F472B6", "expense"),
            row("demo-cat-2", "Transport", "🚕", "#FBBF24", "expense"),
            row("demo-cat-3", "Coffee", "☕", "#FB923C", "expense"),
            row("demo-cat-4", "Entertainment", "🎬", "#A78BFA", "expense"),
            row("demo-cat-5", "Shopping", "👕", "#38BDF8", "expense"),
            row("demo-cat-6", "Salary", "💰", "#4ADE80", "income"),
            row("harness-cat-7", "Gym", "🏋️", "#34D399", "expense", active: false),
        ]
    }

    // MARK: Journal

    static let journalTags = ["food", "budget", "monthly", "subscriptions", "travel", "gifts", "health"]

    static func notes() -> [FinancialNote] {
        let monthStart = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
        let monthEnd = Calendar.current.date(byAdding: DateComponents(month: 1, day: -1), to: monthStart) ?? Date()
        return [
            FinancialNote(
                id: "note-1", userId: "demo", title: "Big grocery run",
                content: "Stocked up for the week — prices went up again, mostly dairy and fruit.",
                transactionId: "demo-tx-1", tags: ["food", "budget"], mood: .worried,
                noteType: .freeform, createdAt: timestamp(0, "09:15:00")
            ),
            FinancialNote(
                id: "note-2", userId: "demo", title: "Monthly check-in",
                content: "### What went well?\nStayed under the grocery budget.\n\n### What will I change?\nFewer taxis, more walking.",
                tags: ["monthly"], mood: .good, noteType: .reflection,
                periodStart: AppDateFormatters.isoDate.string(from: monthStart),
                periodEnd: AppDateFormatters.isoDate.string(from: monthEnd),
                createdAt: timestamp(-1, "21:40:00")
            ),
            FinancialNote(
                id: "note-3", userId: "demo",
                content: "Cancelled the unused gym subscription — 2 990 ₽ a month back.",
                tags: ["subscriptions", "health"], mood: .great,
                noteType: .freeform, createdAt: timestamp(-3, "18:05:00")
            ),
        ]
    }
}

// MARK: - Screen routes

/// `-AkifiUIHarnessScreen <rawValue>`.
enum UIHarnessScreen: String, CaseIterable, Hashable {
    // Settings and its pushes
    case settings, beta, profile, categories, notifications, ai, theme, language
    case baseCurrency, activeCurrencies, paymentDefaults, export, bankImport, reconciliation
    case premium, tags, widgets, icons
    // Beta features
    case savings, savingsDetail, savingsForm, contribution
    case deposits, depositDetail, depositForm
    case challenges, challengeDetail, challengeForm
    case achievements, achievementDetail, skillTree, levelUp, streak
    case fire, compound
    case netWorth, assets, debts
    case journal, journalDetail, journalForm
    // Shared components
    case components, receipt, currencyPicker

    static var current: UIHarnessScreen? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-AkifiUIHarnessScreen"), index + 1 < args.count else { return nil }
        return UIHarnessScreen(rawValue: args[index + 1])
    }

    enum Presentation { case root, push, sheet, overlay }

    var presentation: Presentation {
        switch self {
        case .settings, .components: .root
        case .savingsForm, .contribution, .depositForm, .challengeDetail, .challengeForm,
             .journalForm, .receipt, .currencyPicker, .achievementDetail: .sheet
        case .levelUp, .streak: .overlay
        default: .push
        }
    }
}

/// Hosts the screen chosen with `-AkifiUIHarnessScreen`.
struct UIHarnessScreenHost: View {
    let screen: UIHarnessScreen
    @State private var path: [UIHarnessScreen]
    @State private var showSheet = true
    @State private var overlayRun = 0

    init(screen: UIHarnessScreen) {
        self.screen = screen
        _path = State(initialValue: screen.presentation == .push ? [screen] : [])
    }

    var body: some View {
        switch screen.presentation {
        case .root:
            rootScreen
        case .push:
            NavigationStack(path: $path) {
                SettingsView()
                    .navigationDestination(for: UIHarnessScreen.self) { UIHarnessPushedScreen(screen: $0) }
            }
        case .sheet:
            NavigationStack {
                SettingsView()
            }
            .sheet(isPresented: $showSheet) {
                UIHarnessSheetScreen(screen: screen)
            }
        case .overlay:
            ZStack {
                MainTabView()
                overlay
                    .id(overlayRun)
            }
        }
    }

    @ViewBuilder
    private var rootScreen: some View {
        switch screen {
        case .components:
            NavigationStack { UIHarnessComponentsGallery() }
        default:
            NavigationStack { SettingsView() }
        }
    }

    /// The celebration overlays dismiss themselves after a few seconds;
    /// the harness shows them again so a screenshot can't miss them.
    @ViewBuilder
    private var overlay: some View {
        if screen == .levelUp {
            if let achievement = UIHarnessFixtures.decode(Achievement.self, table: "achievements")
                .first(where: { $0.key == "streak_30" }) {
                LevelUpView(achievement: achievement) {
                    overlayRun += 1
                }
            }
        } else {
            StreakMilestoneView(info: StreakTracker.info(for: 30)) {
                overlayRun += 1
            }
        }
    }
}

private struct UIHarnessPushedScreen: View {
    let screen: UIHarnessScreen
    @Environment(AppViewModel.self) private var app

    var body: some View {
        switch screen {
        case .beta: BetaFeaturesView()
        case .profile: ProfileEditView()
        case .categories: CategoriesManagementView()
        case .icons: IconSetPickerView()
        case .notifications: NotificationSettingsView()
        case .ai: AISettingsView()
        case .theme: ThemePickerView()
        case .language: LanguagePickerView()
        case .baseCurrency: BaseCurrencyPickerView()
        case .activeCurrencies: ManageActiveCurrenciesView()
        case .paymentDefaults: PaymentDefaultsView()
        case .export: ExportView()
        case .bankImport: BankImportView()
        case .reconciliation: CurrencyReconciliationView()
        case .premium: PremiumPaywallView()
        case .tags: TagManagementView()
        case .widgets: WidgetSettingsView()
        case .savings: SavingsGoalListView()
        case .savingsDetail: savingsDetail
        case .deposits: DepositListView()
        case .depositDetail: UIHarnessDepositDetail()
        case .challenges: ChallengesListView()
        case .achievements: AchievementsView()
        case .skillTree: SkillTreeView()
        case .fire: FIREProjectionView()
        case .compound: CompoundCalculatorView()
        case .netWorth: NetWorthDashboardView()
        case .assets: AssetListView(viewModel: NetWorthViewModel())
        case .debts: DebtsListView()
        case .journal: JournalView()
        case .journalDetail:
            if let note = UIHarnessFixtures.notes().first(where: { $0.noteType == .reflection }) {
                JournalNoteDetailView(note: note, viewModel: app.journalViewModel, dataStore: app.dataStore)
            }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private var savingsDetail: some View {
        let goals = UIHarnessFixtures.decode(SavingsGoal.self, table: "savings_goals")
        let contributions = UIHarnessFixtures.decode(SavingsContribution.self, table: "savings_contributions")
        if let goal = goals.first {
            SavingsGoalDetailView(
                goal: goal,
                contributions: contributions.filter { $0.goalId == goal.id },
                progress: Double(goal.currentAmount) / Double(max(goal.targetAmount, 1)),
                daysRemaining: 140
            ) { _, _, _, _ in }
        }
    }
}

/// Deposit detail with a loaded view model (the list normally provides it).
private struct UIHarnessDepositDetail: View {
    @Environment(AppViewModel.self) private var app
    @State private var viewModel = DepositsViewModel()

    var body: some View {
        Group {
            if let deposit = viewModel.deposits.first {
                DepositDetailView(deposit: deposit, viewModel: viewModel)
            } else {
                ProgressView()
            }
        }
        .task { await viewModel.load(dataStore: app.dataStore) }
    }
}

private struct UIHarnessSheetScreen: View {
    let screen: UIHarnessScreen
    @Environment(AppViewModel.self) private var app
    @State private var currency: Currency = .rub

    var body: some View {
        switch screen {
        case .savingsForm:
            SavingsGoalFormView(accounts: app.dataStore.accounts) { _ in }
        case .contribution:
            if let goal = UIHarnessFixtures.decode(SavingsGoal.self, table: "savings_goals").first {
                ContributionSheetView(goal: goal) { _, _, _, _ in }
            }
        case .depositForm:
            DepositFormView(viewModel: DepositsViewModel())
        case .challengeDetail:
            if let challenge = UIHarnessFixtures.decode(SavingsChallenge.self, table: "savings_challenges")
                .first(where: { $0.type == .weeklyAmount }) {
                ChallengeDetailView(challenge: challenge, onAbandon: {}, onDelete: {})
            }
        case .challengeForm:
            ChallengeFormView { _ in }
        case .journalForm:
            JournalNoteFormView(viewModel: app.journalViewModel, initialType: .reflection)
        case .receipt:
            ReceiptScannerView {}
        case .currencyPicker:
            CurrencyPickerView(selection: $currency)
        case .achievementDetail:
            achievementDetail
        default:
            EmptyView()
        }
    }

    /// `-AkifiUIHarnessAchievement <key>` picks the badge (default
    /// `streak_30`); its fixture row decides earned / progress.
    @ViewBuilder
    private var achievementDetail: some View {
        let args = ProcessInfo.processInfo.arguments
        let key = args.firstIndex(of: "-AkifiUIHarnessAchievement")
            .flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } ?? "streak_30"
        let states = UIHarnessFixtures.decode(UserAchievement.self, table: "user_achievements")
        if let achievement = UIHarnessFixtures.decode(Achievement.self, table: "achievements")
            .first(where: { $0.key == key }) {
            let state = states.first { $0.achievementId == achievement.id }
            AchievementDetailSheet(
                achievement: achievement,
                isUnlocked: state?.unlockedAt != nil,
                progress: state?.progress ?? 0,
                unlockedAt: state?.unlockedAt
            )
            .presentationDetents([.medium, .large])
        }
    }
}

/// The shared components of `Views/Shared` on one screen.
private struct UIHarnessComponentsGallery: View {
    @State private var calculator: CalculatorState = {
        let state = CalculatorState()
        state.handleDigit("1")
        state.handleDigit("2")
        state.handleDigit("5")
        state.handleOperator(.add)
        state.handleDigit("4")
        state.handleDigit("0")
        return state
    }()
    @State private var selectedChip = 0
    @State private var currency: Currency = .rub

    var body: some View {
        List {
            Section(header: Text(verbatim: "FilterChip")) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<4) { index in
                            FilterChip(title: ["All", "#food", "#travel", "+3"][index],
                                       isSelected: selectedChip == index) { selectedChip = index }
                        }
                    }
                }
            }

            Section(header: Text(verbatim: "SettingsRow / ActiveCurrencyPicker")) {
                SettingsRow(icon: "bell.fill", color: .red, title: "Notifications")
                SettingsRow(icon: "flask.fill", color: .orange, title: "Beta features", badge: "BETA")
                SettingsRow(icon: "hand.raised.fill", color: .blue, title: "Privacy", isExternalLink: true)
                HStack {
                    Text(verbatim: "Currency")
                    Spacer()
                    ActiveCurrencyPicker(selection: $currency)
                }
            }

            Section(header: Text(verbatim: "EmptyStateView")) {
                EmptyStateView(
                    title: String(localized: "savings.noGoals"),
                    systemImage: "target",
                    description: String(localized: "savings.noGoals.description"),
                    actionTitle: String(localized: "common.create")
                ) {}
                .listRowBackground(Color.clear)
            }

            Section(header: Text(verbatim: "LoadingView")) {
                LoadingView()
                    .frame(height: 80)
            }

            Section(header: Text(verbatim: "CalculatorKeyboardView")) {
                CalculatorKeyboardView(state: calculator)
                    .listRowInsets(EdgeInsets())
            }

            Section(header: Text(verbatim: "demoBlur")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "Monthly budget").font(.headline)
                    ProgressView(value: 0.6)
                    Text(verbatim: "12 400 ₽ of 20 000 ₽").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(height: 150, alignment: .top)
                .demoBlur(hint: String(localized: "welcome.budgetHint"),
                          buttonTitle: String(localized: "common.create")) {}
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(Text(verbatim: "Views/Shared"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
