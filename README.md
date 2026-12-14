# Akifi iOS

Нативное iOS-приложение для управления личными финансами. Построено на SwiftUI с бэкендом Supabase и Firebase. Работает параллельно с Telegram Mini App версией Akifi.

**В App Store:** 1.5.6 (с 2026-09-16) · **В разработке:** 1.5.7 (`project.yml`) · **Кодовая база:** 258 Swift-файлов приложения (305 с тестами и виджетом) / ~53K Swift LOC · **Тесты:** 411 XCTest + 16 Deno (edge functions)

## Tech Stack

| Компонент | Технология |
|-----------|-----------|
| Язык | Swift 6 (strict concurrency) |
| UI | SwiftUI (iOS 18+) |
| Widgets | WidgetKit extension + App Groups snapshot |
| Min Deployment | iOS 18.0 |
| IDE | Xcode 16+ |
| Backend | Supabase Auth/DB/Storage/Edge Functions (supabase-swift v2.43+) |
| Analytics & Push | Firebase (Analytics, Crashlytics, FCM, Performance) |
| Графики | Swift Charts (нативный) |
| Auth | Sign in with Apple, Google Sign-In, Email/Password, Telegram migration |
| Локализация | 3 языка: Русский, English, Español (1586 ключей) |
| Project Gen | XcodeGen (project.yml) |
| CI/CD | Codemagic (TestFlight) |

## Архитектура

### MVVM + Repository + DataStore

```
┌─────────────────────────────────────────────┐
│                   Views                      │
│  (SwiftUI, @Environment для зависимостей)    │
├─────────────────────────────────────────────┤
│                ViewModels                    │
│  (@Observable @MainActor, бизнес-логика)     │
├─────────────────────────────────────────────┤
│    DataStore          │    Repositories      │
│  (shared state,       │  (Supabase CRUD,     │
│   кэш balance/cat)    │   Sendable)          │
├─────────────────────────────────────────────┤
│  SupabaseManager  │  Firebase  │  Services   │
│  (Singleton)      │  (FCM,     │  (Analytics │
│                   │   Crash)   │   Haptics)  │
└─────────────────────────────────────────────┘
```

### Data Flow

`AppViewModel` (root) владеет:
- `AuthManager` — аутентификация (Apple, Google, Email, Telegram migration) + auto-refresh при foreground
- `CurrencyManager` — курсы валют, форматирование, конвертация
- `PaymentManager` — проверка Premium статуса
- `DataStore` — shared хранилище с параллельной загрузкой (`async let`), предвычисленными кэшами (balance, income/expense по счетам, category index), `displayCategories` для UI-пикеров
- `ThemeManager` — тема оформления
- `JournalViewModel` — shared state журнала (переживает tab switches, 60s TTL кэш)

Инжектируется через `.environment(appViewModel)` из `AkifiApp.swift`.

### Ключевые паттерны

- **Типизированная навигация** — `AppTab` enum вместо raw Int для tab bar и Spotlight
- **Sheet Coordinator** — единый `SheetDestination` enum для управления модальными экранами
- **Единый декодер** — `KeyedDecodingContainer.decodeKopecks(forKey:)` для числовых сумм из БД
- **Кэшированные форматтеры** — `AppDateFormatters` со static lazy свойствами
- **Структурированное логирование** — `AppLogger` через `os.Logger` с категориями (data, ai, auth, network)
- **Concurrency** — Task-based таймеры, async/await повсюду, Sendable репозитории
- **Shared account category merging** — ID-based dedup в DataStore, name-based grouping в Reports
- **SessionCoordinator** — actor в `SupabaseManager` дедуплицирует concurrent refresh'ы (single-use refresh_token protection)
- **RPC encode(to:)** — custom encoder emit'ит JSON null для optional ключей чтобы PostgREST матчил сигнатуру функции (иначе argument-name dropping ломает routing)
- **Offline-first DataStore** — мгновенный старт из JSON-кэша, `OfflineQueue` для транзакций, overlay pending-операций поверх свежих server rows
- **Widget snapshot bridge** — `SharedSnapshotWriter` пишет агрегаты в App Group, WidgetKit extension не ходит в сеть и читает только snapshot
- **Postgres functions для атомарных multi-row операций** — `create/update/delete_expense_with_auto_transfer`, invite RPC, budget-sharing RPC и external-spend RPC; edge functions — для AI/voice/OCR/import/quotes/notifications
- **Complete-set reads (ADR-003)** — все списочные чтения из Supabase идут через `SupabasePaging.all(...)`: пагинация до серверного `count=exact`, tiebreak по PK, self-check с retry; `Scripts/lint-unbounded-fetch.py --strict` в CI запрещает голые `.select()…execute()` — PostgREST молча режет ответ на `max-rows`
- **Multi-currency (ADR-001)** — `transactions.amount_native` в валюте счёта как single source of truth; `foreign_amount`/`foreign_currency`/`fx_rate` для оригинального ввода; trigger `transactions_fill_amount_native` обеспечивает обратную совместимость с legacy клиентами
- **TransactionMath.amountInBase** — единая утилита FX-нормализации для cross-account aggregations (InsightEngine / CashFlowEngine / Analytics / Reports), чтобы USD и RUB суммы не складывались сырыми
- **Portfolio / FIRE beta layer** — holdings поверх `Asset`, price cache через edge functions, no-sell rebalance, FIRE projection и impact крупных трат

## Структура проекта

```
AkifiIOS/
├── AkifiApp.swift                    # Entry point, Firebase init, scenePhase auth refresh
├── AppConstants.swift                # Config из Info.plist (Supabase URL/Key)
├── Info.plist                        # Permissions, URL schemes
├── AkifiIOS.entitlements             # Apple Sign In, APNs
├── PrivacyInfo.xcprivacy             # Privacy manifest
│
├── Models/
│   ├── Transaction.swift             # Транзакции + paymentSourceAccountId + autoTransferGroupId
│   ├── Account.swift                 # Банковские счета + AccountMember.splitWeight
│   ├── Budget.swift                  # Бюджеты (weekly/monthly/custom)
│   ├── Category.swift                # Категории расходов/доходов
│   ├── SavingsGoal.swift             # Цели накоплений + проценты
│   ├── SavingsChallenge.swift        # Челленджи (30-day, no-cafe, round-up, category-limit)
│   ├── Subscription.swift            # Трекер подписок
│   ├── SubscriptionPayment.swift     # Платежи подписок
│   ├── FinancialNote.swift           # Журнал: заметки + рефлексии (NoteType, NoteMood)
│   ├── Achievement.swift             # Достижения (9 категорий, 4 тира)
│   ├── SkillNode.swift               # Дерево навыков (15 узлов в 5 треках)
│   ├── Asset.swift                   # Активы (real_estate/vehicle/crypto/investment/...)
│   ├── InvestmentHolding.swift       # Позиции инвест-портфеля + current value / ROI / CAGR
│   ├── Deposit.swift                 # Депозиты / вклады с immutable rate и compound frequency
│   ├── DepositContribution.swift     # Пополнения депозитов
│   ├── Liability.swift               # Долги (mortgage/loan/credit_card/...)
│   ├── NetWorthSnapshot.swift        # Дневные snapshots чистой стоимости
│   ├── Settlement.swift              # Закрытые расчёты между участниками shared-счёта
│   ├── BudgetMember.swift            # Участники shared budget
│   ├── TransactionMemberSettlement.swift # Per-transaction settlement attribution
│   ├── UserAccountDefault.swift      # Per-user дефолтный source для каждого счёта
│   ├── AssistantModels.swift         # AI request/response + AnyCodableValue + error classification
│   ├── AiConversation.swift          # AI чат-сессии
│   ├── Profile.swift                 # Профиль пользователя
│   ├── ReceiptScan.swift             # Данные OCR чека
│   ├── ExchangeRates.swift           # Курсы валют
│   ├── NotificationSettings.swift    # Настройки уведомлений
│   └── UserSubscription.swift        # Premium статус
│
├── Services/
│   ├── AuthManager.swift             # Auth: Apple/Google/Email/Telegram + refreshSessionIfNeeded()
│   ├── SupabaseManager.swift         # Singleton + SessionCoordinator actor (dedup refresh)
│   ├── DataStore.swift               # Shared state + offline cache/queue + budget sharing + widget snapshot
│   ├── CurrencyManager.swift         # Мультивалюта, курсы, форматирование, formatInCurrency
│   ├── TransactionMath.swift         # ADR-001 FX-нормализация в base (cross-account aggregations)
│   ├── PaymentManager.swift          # Premium-подписка (заглушка, StoreKit отключён)
│   ├── ThemeManager.swift            # Тема (light/dark)
│   ├── BudgetMath.swift              # Вычисление метрик бюджетов
│   ├── CashFlowEngine.swift          # Прогноз денежного потока
│   ├── InsightEngine.swift           # Умные финансовые инсайты + weekly digest
│   ├── SettlementCalculator.swift    # «Кто кому должен» для shared-счетов (weighted split + FX)
│   ├── ChallengeProgressEngine.swift # Расчёт прогресса челленджей (pure, idempotent)
│   ├── NetWorthCalculator.swift      # sum(accounts) + sum(assets) − sum(liabilities) с FX
│   ├── PortfolioCalculator.swift     # Aggregation / ROI / allocation / rebalance for holdings
│   ├── PriceFeedService.swift        # fetch-price edge function wrapper
│   ├── InterestCalculator.swift      # Deposit interest accrual
│   ├── SavingsRateCalculator.swift   # Savings rate поверх cashflow
│   ├── FIREProjector.swift           # FIRE projection scenarios
│   ├── FIREImpactCalculator.swift    # Impact крупных трат на FIRE date
│   ├── StreakTracker.swift           # Streak + milestone-dedup в UserDefaults
│   ├── SkillTreeEngine.swift         # Multi-pass evaluator для дерева навыков
│   ├── PDFReportGenerator.swift      # A4 многосекционный PDF через UIGraphicsPDFRenderer
│   ├── CalculatorState.swift         # Калькулятор (locale-aware)
│   ├── ExchangeRateService.swift     # API курсов с retry + fallback
│   ├── AnalyticsService.swift        # Firebase Analytics (20+ типов событий)
│   ├── NotificationManager.swift     # Push-уведомления + weekly digest scheduling
│   ├── HapticManager.swift           # Тактильная обратная связь
│   ├── CSVExporter.swift             # Экспорт в CSV
│   ├── KeychainService.swift         # Secure storage (токены, FCM)
│   ├── AppLogger.swift               # os.Logger (data/ai/auth/network)
│   ├── DateFormatters.swift          # Кэш статических DateFormatter (перестраиваются при смене языка)
│   ├── AppLanguage.swift             # Язык приложения без перезапуска: bootstrap, apply, String(localized:) через bundle языка
│   ├── TransactionDayGrouping.swift  # Операции по дням: группы, «Сегодня / Вчера / ср, 25 нояб.», итог дня, скрытие ног автоперевода
│   ├── UndoToastSchedule.swift       # Правила тоста «Записано / Удалено · Отменить»: удаление откладывается до ухода тоста (как в Почте), отмена — без пересоздания (тесты UndoToastTests)
│   ├── UndoToastCenter.swift         # Один тост на всё приложение: сохранения форм, быстрого ввода, чека, Apple Pay и свайп-удаления; фон → отложенные удаления уходят сразу
│   ├── TransactionFilterState.swift  # Фильтры «Операций» (применяются сразу, пресет периода хранится как пресет, чипы с ✕)
│   ├── TransferFormPrefill.swift     # «Перевод» из быстрого ввода: сумма и счёт; FormAccountDefaults — новая форма открывается на основном счёте
│   ├── CalculatorDisplay.swift       # Разряды в сумме клавиатуры и полей («412 350»)
│   ├── FormDiscardGuard.swift        # Когда закрытие формы спрашивает «Отменить изменения?»
│   ├── NetworkMonitor.swift          # Мониторинг подключения к сети
│   ├── OfflineQueue.swift            # Очередь операций при отсутствии сети
│   ├── PersistenceManager.swift      # Локальное хранение (JSON encode/decode)
│   ├── SharedSnapshotWriter.swift    # Main app → App Group snapshot для виджетов
│   ├── SubscriptionDateEngine.swift  # Расчёт дат подписок (billing period, next payment)
│   ├── SubscriptionMatcher.swift     # Авто-сопоставление транзакций с подписками
│   ├── JournalPhotoUploader.swift    # Загрузка фото в Supabase Storage (resize, JPEG)
│   ├── AppDelegate.swift             # Firebase init, Google Sign-In, FCM
│   ├── ApplePay/                     # 1.6.1 «Новые оплаты» (тесты PendingPaymentsTests, ApplePaySetupGuideTests)
│   │   ├── PendingPayments.swift     # PendingPayment, разбор суммы, очередь на устройстве (JSON, чистится при выходе), карта → счёт, черновик операции
│   │   └── ApplePaySetupGuide.swift  # Инструкция «Быстрые кнопки»: iOS 18–26 (вкладка «Автоматизация») или iOS 27+ (триггер внутри команды)
│   ├── Totals/
│   │   └── TotalsRules.swift         # 1.6.1 Настройки → «Итоги»: TotalsRules, роль строки в итогах (переводы / долги), срезы donut (тесты TotalsRulesTests)
│   └── QuickEntry/                   # 1.6.0 быстрый ввод — движок (pure, тесты QuickEntry*Tests)
│       ├── QuickEntryParser.swift    # «кофе 300», «+5000 подарок», «две тысячи пятьсот», даты, счёт, валюта (ru/en/es)
│       ├── QuickEntryPredictor.swift # Категория из истории (тот же текст → имя → похожий → частота) + «повторить»
│       ├── QuickEntryDefaults.swift  # Счёт по умолчанию (последний для типа, не вклад), дата, валюта счёта
│       ├── QuickEntryEngine.swift    # Фраза + режим + ручные правки → QuickEntryDraft
│       ├── QuickEntrySubmitter.swift # Единственный путь записи (DataStore.addTransaction, ADR-001)
│       ├── QuickEntryInbox.swift     # akifi://quick-add, quick actions, Siri → ожидающий запрос для UI
│       └── SpeechQuickEntry.swift    # SFSpeechRecognizer on-device, автостоп по тишине, seams для тестов
│
├── Intents/                          # App Intents: Siri / Shortcuts (AddExpense/AddIncome/Voice), quick actions,
│                                     # RecordPaymentIntent «Записать оплату» (Wallet → Команды; только ставит в очередь «Новые оплаты»)
│
├── Repositories/                     # Data access (все Sendable)
│   ├── TransactionRepository.swift   # CRUD + RPC роутинг для auto-transfer триплетов
│   ├── AccountRepository.swift
│   ├── BudgetRepository.swift
│   ├── CategoryRepository.swift
│   ├── SavingsGoalRepository.swift
│   ├── SavingsChallengeRepository.swift
│   ├── SubscriptionTrackerRepository.swift
│   ├── AchievementRepository.swift
│   ├── AssetRepository.swift         # Активы
│   ├── InvestmentHoldingRepository.swift # Позиции инвест-портфеля
│   ├── DepositRepository.swift       # Депозиты
│   ├── DepositContributionRepository.swift
│   ├── LiabilityRepository.swift     # Долги
│   ├── NetWorthSnapshotRepository.swift # История net worth (UNIQUE по дате)
│   ├── SettlementRepository.swift    # Закрытые расчёты
│   ├── TransactionMemberSettlementRepository.swift
│   ├── UserAccountDefaultsRepository.swift # Дефолтный source per account
│   ├── AiRepository.swift            # AI edge functions + invokeWithAuthRetry
│   ├── FinancialNoteRepository.swift # Журнал CRUD + fetchAllTags
│   ├── ProfileRepository.swift
│   ├── NotificationRepository.swift
│   └── FeatureFlagRepository.swift
│
├── ViewModels/                       # @Observable @MainActor
│   ├── AppViewModel.swift            # Root state coordinator + journalViewModel
│   ├── AssistantViewModel.swift      # AI чат + голос + rate limiting
│   ├── AnalyticsViewModel.swift      # Аналитика по периодам
│   ├── BudgetsViewModel.swift        # Управление бюджетами
│   ├── SavingsViewModel.swift        # Цели накоплений
│   ├── SavingsChallengesViewModel.swift # Челленджи
│   ├── SubscriptionsViewModel.swift  # Подписки
│   ├── AchievementsViewModel.swift   # Достижения и уровни
│   ├── ReportsViewModel.swift        # Отчёты (name-based category merge для shared accounts)
│   ├── TransactionsViewModel.swift   # Фильтры, поиск
│   ├── JournalViewModel.swift        # Журнал: CRUD, tags, caching, hiddenTags
│   ├── SettlementViewModel.swift     # Facade над SettlementCalculator
│   ├── PaymentDefaultsViewModel.swift # Per-shared-account дефолтный source
│   ├── NetWorthViewModel.swift       # Net worth + snapshot auto-capture
│   ├── PortfolioViewModel.swift      # Investment holdings + price pulls + allocation
│   ├── DepositsViewModel.swift       # Депозиты, пополнения, закрытие
│   ├── FIREViewModel.swift           # FIRE projection state + manual overrides
│   ├── AnalyticsTabState.swift       # Memoized analytics panels
│   └── HomeViewModel.swift           # Home tab
│
├── Views/
│   ├── Root/
│   │   ├── ContentView.swift         # Auth router + MainTabView + AppTab enum
│   │   ├── OnboardingView.swift      # Онбординг новых пользователей
│   │   └── SplashView.swift          # Splash screen
│   ├── Home/
│   │   ├── HomeTabView.swift         # Счета, savings, инсайты, streak; закреплённая плашка счёта при прокрутке
│   │   ├── HomeQuickActions.swift    # 1.6.1 кнопки «Общий счёт» / «Долги» / «Оплаты N», MonthFlowCard, HomePinnedAccountBar, HomeScrollToTop
│   │   ├── AccountCarouselView.swift # Карусель с frosted glass
│   │   ├── AccountFormView.swift     # Создание/редактирование счёта
│   │   ├── ShareAccountView.swift    # Общие счета
│   │   ├── SummaryCardsView.swift    # Месяц: доход/расход одной карточкой (MonthFlowCard) по правилам «Итогов»
│   │   ├── InsightCardsView.swift    # Умные инсайты (swipeable)
│   │   ├── HomeSavingsSnapshotView.swift # Превью целей накоплений
│   │   ├── RecentTransactionsView.swift # Последние операции по дням (inset-grouped секции, системный свайп)
│   │   └── StreakBadgeView.swift      # Streak активности
│   ├── Transactions/
│   │   ├── TransactionsTabView.swift  # Список транзакций + фильтры
│   │   ├── TransactionFormView.swift  # Форма + «Оплачено с» picker + onboarding banner + cross-currency FX hint
│   │   ├── TransactionDetailView.swift # Детали + auto-transfer бейдж + edit/delete
│   │   ├── TransactionRowView.swift   # Строка в две линии (счёт, исходная валюта, метка), заголовок дня, .transactionSectionRow со swipeActions
│   │   ├── TransferFormView.swift     # Переводы между счетами
│   │   ├── CategoryPickerView.swift
│   │   ├── SearchView.swift           # Глобальный поиск
│   │   ├── TransactionSearchView.swift # Поиск транзакций
│   │   └── TransactionsMiniDashboardView.swift # Мини-дашборд
│   ├── Analytics/
│   │   ├── AnalyticsTabView.swift     # Портфель, тренды, категории
│   │   ├── CashflowTrendView.swift    # Тренд доходов/расходов (6 мес)
│   │   ├── CashflowChartView.swift    # Bar chart денежного потока
│   │   ├── CashFlowForecastView.swift # Прогноз денежного потока
│   │   ├── CategoryBreakdownView.swift # Donut chart по категориям
│   │   ├── PortfolioChartView.swift   # Портфель счетов
│   │   ├── MonthlySummaryView.swift
│   │   ├── DailyLimitWidgetView.swift # Рекомендуемый расход на день
│   │   └── WidgetFilterView.swift     # Фильтр по периодам
│   ├── Reports/
│   │   └── ReportsView.swift          # Отчёты: donut chart + category list + detail sheet
│   ├── Budgets/
│   │   ├── BudgetsTabView.swift       # Бюджеты + подписки
│   │   ├── BudgetFormView.swift       # Создание/редактирование
│   │   ├── BudgetCardView.swift       # Карточка с прогрессом
│   │   └── BudgetHealthSummaryView.swift # Сводка здоровья бюджетов
│   ├── Savings/
│   │   ├── SavingsGoalListView.swift
│   │   ├── SavingsGoalDetailView.swift
│   │   ├── SavingsGoalFormView.swift
│   │   ├── SavingsGoalCardView.swift
│   │   └── ContributionSheetView.swift
│   ├── Journal/ (BETA, скрыт из UI)
│   │   ├── JournalTabView.swift       # Список заметок + фильтры + pull-to-refresh
│   │   ├── JournalNoteFormView.swift   # Unified форма (Note + Reflection)
│   │   ├── JournalNoteDetailView.swift # Детали + ReflectionPeriodCard
│   │   ├── JournalNoteCardView.swift   # 3 варианта карточек
│   │   ├── JournalReflectionFormView.swift # Wrapper для Reflection
│   │   ├── JournalPhotoViewer.swift   # Full-screen photo viewer (pinch-zoom)
│   │   ├── JournalSharedComponents.swift # TypePill, TagFilterSheet, SuggestionChip
│   │   └── TransactionPickerSheet.swift  # Выбор транзакции для привязки
│   ├── Assistant/
│   │   ├── AssistantView.swift        # Полноэкранный AI чат
│   │   ├── MessageBubbleView.swift
│   │   ├── MarkdownBlockView.swift    # Рендеринг markdown в сообщениях
│   │   ├── QuickPromptsView.swift     # Быстрые подсказки
│   │   ├── ActionPreviewSheet.swift   # Preview→confirm действий
│   │   └── EvidenceCardView.swift     # Heatmap аномалий
│   ├── Auth/
│   │   ├── LoginView.swift            # Apple/Google/Email sign in
│   │   ├── EmailAuthView.swift        # Email регистрация/вход
│   │   ├── ForgotPasswordView.swift   # Сброс пароля
│   │   ├── AuthComponents.swift       # Shared auth UI components
│   │   └── MigrationCodeView.swift    # Миграция из Telegram
│   ├── Settings/
│   │   ├── SettingsView.swift         # Все настройки + BETA-бейджи для Reports/Challenges
│   │   ├── TotalsSettingsSection.swift # 1.6.1 «Итоги»: итог месяца, переводы, долги, без копеек
│   │   ├── BetaFeaturesView.swift     # BETA entrypoint: net worth, investing, planning, reports
│   │   ├── ProfileEditView.swift      # Редактирование профиля + аватар
│   │   ├── CategoriesManagementView.swift
│   │   ├── TagManagementView.swift    # Управление тегами журнала
│   │   ├── PaymentDefaultsView.swift  # Дефолт source per shared-account
│   │   ├── AISettingsView.swift       # Настройки AI ассистента
│   │   ├── NotificationSettingsView.swift # Настройки уведомлений
│   │   ├── BankImportView.swift       # Импорт PDF + dedup vs auto-transfer
│   │   ├── ExportView.swift           # CSV экспорт
│   │   ├── CurrencyReconciliationView.swift # ADR-001 Phase 4: audit legacy cross-currency rows
│   │   └── PremiumPaywallView.swift   # Paywall
│   ├── Subscriptions/
│   │   ├── SubscriptionFormView.swift # Создание/редактирование подписки
│   │   └── SubscriptionPaymentsHistoryView.swift # История платежей
│   ├── Payments/
│   │   └── PendingPaymentsView.swift  # 1.6.1 «Новые оплаты»: список, «Записать» / «Не записывать», экран «Быстрые кнопки · Apple Pay»
│   ├── QuickEntry/                    # 1.6.0 быстрый ввод — шторка поверх «+» (тесты QuickEntrySheetTests)
│   │   ├── QuickEntrySheet.swift      # Поле «сумма + слова», чипы категорий/счёта/даты, «Повторить», голос, «Сохранить»
│   │   ├── QuickEntrySheetModel.swift # Состояние шторки: фраза + overrides → QuickEntryEngine.draft, сохранение через QuickEntrySubmitter
│   │   └── QuickEntryCoordinator.swift # Роутинг «+», QuickEntryInbox, тост «Записано · Отменить» (UndoToastCenter), «Подробнее» → форма, «Перевод» → форма перевода с суммой
│   ├── Shared/
│   │   ├── FABView.swift              # «+»: тап — быстрый ввод, удержание — меню (доход, расход, перевод, чек, долги)
│   │   ├── FilterHeaderView.swift     # Переиспользуемые filter chips
│   │   ├── SwipeableRow.swift         # Swipe-to-action строки
│   │   ├── CachedAsyncImage.swift     # Image cache (NSCache + disk, 50 MB)
│   │   ├── CurrencyText.swift         # Форматированный текст суммы
│   │   ├── CalculatorKeyboardView.swift # Клавиатура суммы: «OK» фиксирует выражение и сворачивает клавиатуру (FoldedAmountRow)
│   │   ├── UndoToastView.swift        # Стеклянный тост «Записано / Удалено · Отменить»; undoToastHost() — для шторки, которая остаётся открытой
│   │   ├── HorizontalSwipeGesture.swift # UIKit pan gesture для swipe
│   │   ├── SubscriptionMatchBanner.swift # Баннер авто-привязки подписки
│   │   ├── AppHeaderView.swift
│   │   ├── LoadingView.swift
│   │   ├── ReceiptScannerView.swift
│   │   ├── WelcomeOverlayView.swift
│   │   └── EmptyStateView.swift
│   ├── Spotlight/
│   │   ├── SpotlightStep.swift        # Онбординг-подсветка элементов
│   │   ├── SpotlightOverlayView.swift
│   │   ├── SpotlightModifier.swift    # .spotlight() ViewModifier
│   │   └── SpotlightManager.swift
│   ├── Achievements/
│   │   ├── AchievementsView.swift     # Уровни и достижения
│   │   ├── AchievementBadgeView.swift # Бейдж с прогресс-кольцом
│   │   ├── StreakMilestoneView.swift  # Celebration на 7/14/30/60/100/180/365 дней
│   │   ├── SkillTreeView.swift        # Дерево навыков (MVP grid)
│   │   └── LevelUpView.swift          # Celebration popup
│   ├── Account/
│   │   ├── SharedAccountDetailView.swift     # Hero + settlement + transactions
│   │   └── AccountSettlementCardView.swift   # Карточка «Кто кому должен» с weights
│   ├── NetWorth/
│   │   ├── NetWorthDashboardView.swift # Hero + breakdown + history chart
│   │   ├── AssetListView.swift         # Sectioned by category, swipe-to-delete
│   │   ├── AssetFormView.swift         # Create/edit актива
│   │   ├── LiabilityListView.swift     # Sectioned by category
│   │   ├── LiabilityFormView.swift     # Create/edit долга
│   │   └── Investment/                 # Portfolio dashboard, holdings, target allocation, rebalance
│   ├── Deposits/
│   │   ├── DepositListView.swift
│   │   ├── DepositDetailView.swift
│   │   ├── DepositFormView.swift
│   │   ├── DepositCardView.swift
│   │   ├── DepositContributeSheet.swift
│   │   └── DepositsShortcutCard.swift
│   ├── Planning/
│   │   ├── FIREProjectionView.swift
│   │   ├── CompoundCalculatorView.swift
│   │   └── InfoTooltipButton.swift
│   └── Challenges/ (BETA, в Settings)
│       ├── ChallengesListView.swift    # Active/completed секции
│       ├── ChallengeDetailView.swift   # Прогресс + abandon/delete
│       ├── ChallengeFormView.swift     # 4 типа + target + duration
│       └── ChallengeCardView.swift     # Компакт-карточка
│
├── Extensions/
│   ├── Color+Hex.swift               # Hex → Color
│   ├── Color+Theme.swift             # Адаптивные цвета темы
│   ├── Date+Formatting.swift         # ISO, display, fromISO
│   ├── Decimal+Currency.swift        # Kopecks → display amount
│   ├── KeyedDecodingContainer+Amount.swift # Единый decodeKopecks()
│   └── String+Nonce.swift            # Nonce для Apple Sign In
│
├── Localization/
│   └── Localizable.xcstrings         # 2125 ключей, 3 языка (RU/EN/ES)
│
├── Assets.xcassets/
│   ├── AppIcon.appiconset
│   ├── AkifiLogo.imageset
│   └── GoogleLogo.imageset
│
└── Preview Content/
    ├── DemoData.swift                # Demo-данные для новых пользователей
    └── PreviewData.swift             # Preview fixtures
```

Отдельный target:

```
AkifiWidget/
├── AkifiWidget.swift                 # WidgetBundle: Account, AllAccounts, QuickAdd, Balance, DailyLimit, Streak, DaySummary + Control Center control
├── Providers/                        # Timeline providers over SharedSnapshot
├── Views/                            # Widget declarations (AccountWidget = AppIntentConfiguration) and the older views
└── Shared/WidgetFormatters.swift     # Formatting without linking app services
```

`AkifiIOS/Shared/Widget/` компилируется в оба таргета: snapshot-модель и store,
`QuickEntryLaunchLink` (единый builder/parser `akifi://quick-add`), `AkifiWidgetKind`,
конфигурация «Счёт» (`AccountWidgetIntent` / entity / query), стрелки «Счёт»
(`AccountWidgetCarousel`, `AccountWidgetStepIntent`, `AccountWidgetOverrideStore`) и views
новых виджетов — тесты рендерят их в PNG (`WidgetScreenshotTests`).

## Основные функции

### Финансы
- **Мультисчета** — карусель с круговой прокруткой, frosted glass эффект, стек-подложки
- **Транзакции** — CRUD с категориями, описанием, датой+временем, мультивалютой
- **Переводы** между счетами с group tracking
- **Общие счета** — бейдж "Общая", аватары участников, роли (owner/editor/viewer), payment source, weighted settlement и корректный merge категорий в отчётах
- **Общие бюджеты** — budget members, invite links/short codes, fallback accept flow и external-spend RPC для расходов партнёров, невидимых через RLS
- **Депозиты** — вклад как отдельный account type, immutable ставка, compound/simple accrual, пополнения и закрытие
- **Мультивалюта (ADR-001)** — `amount_native` в валюте счёта как канон, `foreign_amount`/`foreign_currency`/`fx_rate` для оригинального ввода; FX-нормализация только на финальной агрегации
- **Операции по дням (1.6.1)** — «Операции», «Главная», поиск и бюджет группируют строки по дням: заголовок «Сегодня / Вчера / ср, 25 нояб.» с итогом дня, строка в две линии (категория и сумма; описание, счёт, исходная валюта). Списки — `.insetGrouped` с секцией на день и системным `swipeActions`, как в Почте (свой свайп мешал прокрутке). Ноги автоперевода, которые покрывает основная строка, скрыты (`hidingCoveredAutoTransferLegs`)
- **Новые оплаты · Apple Pay (1.6.1)** — автоматизация «Команд» на оплату в Wallet запускает `RecordPaymentIntent` («Записать оплату»: сумма, продавец, карта); интент только кладёт оплату в очередь на устройстве, без сети и без записи в базу. В приложении оплата открывается черновиком: счёт подбирается по запомненной карте, категория — по продавцу; «Записать» идёт через обычный путь записи. Инструкция «Настройки → Быстрые кнопки · Apple Pay» показывает шаги под версию iOS (до 26 — вкладка «Автоматизация», с 27 — триггер внутри команды). Готовой команды по ссылке пока нет (`ApplePaySetupGuide.readyShortcutURL == nil`)
- **Итоги (1.6.1, Настройки → Итоги)** — четыре переключателя, по умолчанию выключены: «Показывать итог месяца» (доход − расход под карточкой месяца), «Считать переводы» (для одного счёта перевод — его расход/доход; для всех счетов вместе — нет), «Считать долги» (заём — расход, возврат — доход), «Итоги без копеек» (скрыт для валют без копеек). Меняют только итоги — Главную, аналитику, «Обзор», виджеты; балансы, бюджеты и строки не трогают. Правило одно на всех читателей: `TotalsRules.role(of:scopeAccountId:…)`
- **Главная (1.6.1)** — вместо трёх карточек кнопки «Общий счёт», «Долги» (без сумм, точка при просрочке), «Оплаты N»; доход и расход месяца одной карточкой с полосой и анимацией заполнения при смене счёта; инсайты в цвете своего типа с ✕; при прокрутке под заголовком закрепляется плашка счёта, тап по ней — наверх без мигания заголовка

### Multi-currency архитектура (ADR-001)

Core invariant: для каждой транзакции `amount_native` хранится **в валюте её счёта**. Аккумулирование по нескольким счетам с разными валютами (ByBit USD + Семейный RUB) проходит через `TransactionMath.amountInBase(tx, accountsById, fxRates, baseCode)`. Это единственный способ сравнивать USD-транзакции с рублёвыми в едином виде.

Ввод в чужой валюте:
- Юзер выбирает счёт Семейный (RUB), вводит 500 000 и переключает currency picker на VND
- `amount_native = 500 000 × FX(VND→RUB) = 1 900₽` (в валюте счёта)
- `foreign_amount = 500 000`, `foreign_currency = VND`, `fx_rate = 0.0038`
- Баланс счёта считается через `amount_native`; UI показывает оригинальный ввод через `foreign_*`

Отображение в формах:
- **Edit Account** — поле баланса всегда в валюте счёта, справа preview «≈ X base»
- **Transaction Form** — currency picker рядом с amount; при валюте ≠ account.currency создаётся foreign_* triplet
- **Reconciliation UI** (Settings → Проверка валют) — для легaсy TMA-rows где стояла кривая `currency` label; три действия: keep as account ccy / reinterpret as label / delete

DB layer:
- `transactions.amount_native` NUMERIC NOT NULL (CHECK)
- `transactions.foreign_amount` / `foreign_currency` / `fx_rate` NULLABLE
- Trigger `transactions_fill_amount_native` BEFORE INSERT/UPDATE — legacy клиенты без поля пишут amount_native = amount
- RPC overloads: `create_expense_with_auto_transfer` (8/10/13-arg), `update_expense_with_auto_transfer` (6/9-arg)
- Feature flag `multi_currency_v2` в UserDefaults + DEBUG toggle в Settings → Developer

### Общие счета — Payment Source + Settlement (Phase 4.6)
- **«Оплачено с»** в форме транзакции — выбрать личную карту-источник при расходе на общем счёте. Система автоматически создаёт триплет (expense + transfer-out + transfer-in) через атомарную Postgres RPC
- **Cross-currency** — ByBit (USD) может быть источником для Семейный (RUB). Picker показывает FX-preview «(≈ 2,63 $)», transfer-out записывается в валюте source, expense + transfer-in в target
- **Per-user дефолты** — запоминаем выбранный source для каждого shared-счёта (`user_account_defaults`), ⭐ в picker'е для one-tap
- **Custom split weights** — `account_members.split_weight` задаёт долю каждого участника (60/40 вместо 50/50). Редактируется в экране редактирования счёта → «Участники и доли»
- **Settlement card** на детальной странице shared-счёта — «кто кому должен» с greedy min-cash-flow, period picker (этот месяц/прошлый/квартал/YTD), кнопка «Отметить выполненным» реально закрывает долг через `settlements` таблицу, история с undo
- **Direct-expense attribution** — прямой расход с общего счёта (без auto-transfer) кредитует создателя
- **Orphan cleanup** — кнопка «Очистить историю» когда balances пусты + есть закрытые settlements
- **Onboarding банн­ер** — gradient-подсказка при первом открытии формы с shared-счётом
- **Edit source reassignment** — при редактировании expense можно сменить source, триплет пересоздаётся client-side
- **Bank import dedup** — импорт выписки автоматически помечает коллизии с auto-transfer легами

### Net Worth трекер (Phase 5.2)
- **Активы** — real_estate / vehicle / crypto / investment / collectible / cash / other с иконкой, цветом, notes, acquired_date
- **Долги** — mortgage / loan / credit_card / personal_debt / other с interest_rate, monthly_payment, end_date
- **Dashboard** — hero 32pt (net worth цвет зелёный/красный), breakdown (счета / активы / долги), Swift Charts история за 30/90/180/365 дней
- **Multi-currency** — `NetWorthCalculator` нормализует активы/долги в валюту через FX rates
- **Snapshots** — ежедневный авто-capture net worth в `net_worth_snapshots`, UNIQUE по (user, date)
- **Shortcut на Home** — gradient-карточка с текущим net worth

### Инвест-инструмент (BETA, Settings → Бета-функции → Инвестиции)
Полноценная инвестиционная надстройка над `Asset` категорий `investment` и `crypto`. Скрыта за beta-флагом, развёрнута в 7 спринтов + manual override + FIRE-impact + CAGR + daily cron.
- **Investment Holdings** — таблица `investment_holdings` (тикер × `quantity` NUMERIC(28,8) × `last_price` NUMERIC(20,8) + `cost_basis` BIGINT), AFTER STATEMENT триггер `recompute_asset_value_on_holding_change` пересчитывает `assets.current_value` по позициям одним UPDATE (O(1) на bulk-импорт). 7 видов: stock / etf / bond / crypto / metal / fund / other.
- **Portfolio Dashboard** — total value, ROI, два donut chart'а (allocation by kind + currency exposure), список holdings cross-asset, "stale price" badge при `last_price_date > 30 дней`.
- **Auto price feed** — edge functions `fetch-price` (on-demand с 30-минутным кешем `price_cache`) и `refresh-portfolio-prices` (daily cron 06:00 UTC, x-cron-secret-gated). Источники: CoinGecko (free, без ключа, top-20 крипто-mapping) и Twelve Data (free 800/day, 4-часовая задержка).
- **CAGR per holding** — annualized return из `acquired_date` parent Asset'а (≥30 дней). Не TWR/IRR — настоящие требуют истории cash flows (см. `.claude/prd/portfolio-phase-3.md`).
- **Target allocation + Rebalance** — пользователь задаёт долю по `kind` (60/30/10), `PortfolioCalculator.rebalance` выдаёт no-sell действия "докупи X на $Y". Persist в UserDefaults.
- **FIRE projection** — `FIREProjector` считает «лет до FIRE» по правилу 4% из реальной savings rate (`SavingsRateCalculator` поверх `CashFlowEngine`). Slider 0-100% инвестируемой доли, toggle "включить недвижимость", сценарии 0/25/50/75/100%, accumulation chart.
- **FIRE manual override** — два поля (расход + взнос) для пользователей с общими счетами, у которых auto-savings rate искажён (groceries за всю семью оседают на одном счёте). Persist в UserDefaults, auto-режим возвращается кнопкой "Сбросить".
- **FIRE-impact на крупных тратах** — `FIREImpactCalculator` показывает «эта трата отодвигает FIRE на ~N мес.» в `TransactionDetailView`, только при tx ≥ 5% от monthly income и ≥ 1 целого месяца сдвига.
- **Compound interest calculator** — standalone-калькулятор (principal / monthly / rate / years), Swift Charts area+line. Дефолты SP500-style: 100k / 10k/мес / 7% / 20 лет → ~$5.6M.
- **Tooltips** — `InfoTooltipButton` (info-circle → medium sheet) на 4% rule, savings rate, investable, expected return.

### Бюджеты
- **Гибкие периоды** — недельные, месячные, квартальные, годовые, произвольные
- **Шаринг бюджетов** — участники, короткие invite-коды и учёт spending всех участников
- **Прогресс-бар** с цветовой индикацией (зелёный → оранжевый → красный)
- **Статусы** — В норме → Внимание → Близко к лимиту → Превышен
- **Rollover** — перенос остатка на следующий период
- **Alert thresholds** — настраиваемые пороги 80%/100%
- **По категориям или счетам**
- **Health summary** — общая сводка здоровья бюджетов

### Цели накоплений
- **Прогресс-кольцо** с визуальным индикатором
- **Процентная ставка** — простой/сложный процент
- **Пополнения/снятия** как внутренние транзакции
- **Дедлайн и напоминания**
- **Pace tracking** — on_track / falling_behind / completed
- **Home snapshot** — компактное превью на главном экране

### Подписки
- **Трекер** с прогресс-баром обратного отсчёта до списания
- **Reminder days** — уведомления за N дней
- **Авто-транзакции** при списании
- **Quarterly billing** — quarterly-период поддержан в модели/миграции
- **Мультивалюта**
- **Авто-сопоставление** — банковские транзакции привязываются к подпискам (SubscriptionMatcher)
- **История платежей** — отдельный экран с хронологией

### Аналитика
- **Портфель счетов** — цветная полоса-прогресс, список с процентами
- **Тренд доходов/расходов** — 6 месяцев, две кривые, тап-для-тултипа
- **Денежный поток** — bar chart по периодам
- **Прогноз** — CashFlowEngine предсказывает будущие расходы
- **По категориям** — donut chart, сворачиваемый список, тап→sheet с транзакциями
- **Дневной лимит** — рекомендуемый расход на сегодня
- **Summary карточки** — доходы/расходы за текущий месяц

### iOS Виджеты
- **«Счёт» (AccountWidget, 1.6.0)** — один счёт на выбор (по умолчанию основной): иконка, название, баланс в валюте счёта, доход/расход за месяц; medium — кнопки «Расход», «Доход», «Голосом» открывают быстрый ввод на этом счёте; Lock Screen — rectangular и inline. Скрытый на Главной баланс — «••••». Small/medium: стрелки «‹ ›» переключают счёт прямо на экране «Домой», не открывая приложение (`AccountWidgetStepIntent` в extension → шаг в App Group defaults по ключу «настроенный счёт + размер» → провайдер, `AccountWidgetCarousel`), точки (≤ 7) или «3/9». Тап по виджету — Главная на этом счёте (`akifi://account?id=`)
- **«Все счета» (AllAccountsWidget, 1.6.0)** — medium: до 4 счетов сеткой 2 × 2; large: «Всего на счетах» (базовая валюта, то же число, что у «Баланса») + до 8 строк; больше — «+N ещё» (открывает Главную). Баланс каждого счёта в его валюте; скрытый баланс — «••••», и тогда итог тоже «••••». Тап по счёту — Главная на нём
- **«Быстрая запись» (QuickAddWidget, 1.6.0)** — «Расход», «Доход», микрофон; medium — до 3 «Повторить»; Lock Screen «+». Только открывает лист быстрого ввода, ничего не сохраняет сам
- **BalanceWidget** — общий баланс и количество счетов
- **DailyLimitWidget** — safe-to-spend today, потрачено сегодня и цветовой utilization ring
- **StreakWidget** — home-screen и accessory варианты с текущим streak и next milestone
- **DaySummaryWidget** — доход/расход/net за день
- **SharedSnapshot** — виджеты читают JSON из App Group `group.ru.akifi.app`; сеть и Supabase SDK в extension не линкуются. Schema v2 (1.6.0) добавила `accounts` / `monthKey` / `repeatItems` (опционально — файл v1 читается, новые виджеты показывают «Откройте Akifi»); приложение перезагружает только те kinds, чьи данные изменились (`SharedSnapshotWriter.kindsToReload`)

### Отчёты
- **Donut chart** по категориям с иконками на линиях
- **Фильтры** — по счёту, периоду (месяц/квартал/год)
- **Детализация** — тап на категорию → sheet со всеми транзакциями
- **Shared accounts** — категории с одинаковыми именами объединяются для корректных итогов

### Журнал (BETA, скрыт из UI)
- **Два типа записей** — Note (быстрая заметка) и Reflection (структурированная рефлексия с промптами)
- **Mood picker** — emoji-only 44pt circles, accessible
- **Tag system** — inline chip picker, autocomplete, удаление из истории
- **Фото** — upload в Supabase Storage, inline thumbnails, full-screen viewer с pinch-zoom
- **Transaction linking** — привязка заметки к транзакции через searchable picker
- **Reflection** — PeriodCard с income/expense/net/top categories + 4 guided prompts
- **Кэширование** — shared JournalViewModel с 60s TTL

### AI Ассистент
- **Полноэкранный чат** с Supabase Edge Function (assistant-query)
- **Голосовой ввод** — запись через AVAudioRecorder, транскрипция через Whisper
- **Умный fallback** — нераспознанные вопросы направляются в LLM coaching с финансовым контекстом
- **Действия** — создание транзакций, бюджетов, навигация с preview→confirm
- **Smart budget creation** — чекбоксы для выбора предложенных бюджетов
- **Evidence карточки** — аномалии с heatmap и delta bars
- **Обратная связь** — thumbs up/down с причинами
- **История бесед** — до 30 сохранённых, автоархивация
- **Rate limiting** — клиентская защита от спама (2 сек между сообщениями)
- **Сохранение контекста** при переходе между экранами
- **Auth retry** — автоматический refresh + retry при 401, JWT grace period на сервере
- **Quick prompts** — быстрые подсказки для начала диалога

### Умные инсайты
- **InsightEngine** — анализирует транзакции и генерирует персональные советы
- **Swipeable карточки** с UIKit pan gesture
- **Weekly digest** — еженедельная сводка через push-уведомление

### Сканер чеков
- **Камера или галерея** → сжатие до 1800px JPEG
- **AI OCR** через analyze-receipt edge function (OpenAI Vision)
- **Извлечение**: магазин, сумма, валюта, дата, товары
- **Умные подсказки**: история мерчанта, автоопределение категории
- **Подтверждение** → клиент создаёт транзакцию через `TransactionRepository` с ADR-001 foreign fields

### Импорт/Экспорт
- **Импорт банковских выписок** (PDF) — AI парсинг, превью транзакций с чекбоксами, дубликаты
- **Экспорт CSV** — фильтр по датам и счетам

### Геймификация
- **10 уровней**: Новичок → Ученик → Финансист → ... → Магнат
- **Достижения** — 9 категорий, 4 тира (bronze/silver/gold/diamond)
- **Celebration popup** — emoji-конфетти, tier-градиенты, count-up очков, haptic feedback
- **Прогресс-кольца** на бейджах

### Push-уведомления (серверные через FCM)
- **Budget warning** — при достижении 80%/100% лимита
- **Large expense** — крупный расход выше порога
- **Savings milestone** — 25/50/75/100% цели
- **Inactivity reminder** — нет транзакций >3 дня
- **Weekly pace** — темп расходов >120% бюджета
- **Subscription reminder** — N дней до списания
- **Weekly digest** — еженедельная сводка
- **Настройки** синхронизируются с сервером

### Другое
- **Аватар** — PhotosPicker, сжатие, Supabase Storage
- **Spotlight онбординг** — пошаговая подсветка UI-элементов для новых пользователей
- **Удаление аккаунта** — двухшаговое подтверждение, edge function (App Store compliance)
- **Тактильный отклик** — haptic на таббар, FAB, достижения (отключаемый)
- **Тёмная тема** — адаптивные цвета на всех экранах
- **Portrait** на iPhone, все ориентации на iPad
- **Offline indicator** — баннер при потере сети
- **Network monitor** — NWPathMonitor для отслеживания состояния сети

## Локализация

1586 ключей на 3 языка:
- Русский (основной)
- English
- Español

Выбор языка: Настройки → Язык (системный / ручной). С 1.6.1 язык меняется сразу, без перезапуска:
`AppLanguage` держит bundle выбранного языка, приложение использует свой `String.init(localized:)` с этим
bundle и locale (системный `String(localized:)` выбор языка внутри приложения не видит), корень пересобирается
по `.id(AppLanguageState.shared.code)`, а `AppDateFormatters` перестраивают форматтеры (`languageDidChange()`).

## Зависимости

Все пакеты через Swift Package Manager:

| Пакет | Версия | Назначение |
|-------|--------|-----------|
| supabase-swift | 2.43+ | REST/realtime клиент, auth, storage, functions |
| firebase-ios-sdk | 11.0.0+ | Analytics, Crashlytics, FCM, Performance |
| GoogleSignIn-iOS | 8.0.0+ | OAuth для Google Sign-In |

Встроенные фреймворки: SwiftUI, Swift Charts, AVFoundation, PhotosUI, AuthenticationServices, CoreHaptics, Network.

## Firebase

| Сервис | Назначение |
|--------|-----------|
| Analytics | 20+ типов событий (auth, transactions, budgets, savings, AI, scanner, import/export, settings, screens) |
| Crashlytics | Автоматический сбор крашей |
| Cloud Messaging | Push-уведомления через FCM + APNs |
| Performance | Мониторинг скорости |

## Supabase

### Таблицы
`profiles`, `accounts`, `account_members`, `account_invites`, `transactions` (+ ADR-001: `amount_native`/`foreign_amount`/`foreign_currency`/`fx_rate`), `transaction_member_settlements`, `categories`, `budgets`, `budget_members`, `budget_invites`, `budget_rollovers`, `budget_alerts`, `savings_goals`, `savings_contributions`, `savings_challenges`, `subscriptions`, `subscription_payments`, `subscription_reminder_events`, `subscription_charge_events`, `achievements`, `user_achievements`, `ai_conversations`, `ai_conversation_shares`, `ai_messages`, `ai_feedback`, `ai_action_runs`, `ai_user_settings`, `notification_settings`, `notification_log`, `receipt_scans`, `migration_codes`, `financial_notes`, `assets`, `liabilities`, `net_worth_snapshots`, `deposits`, `deposit_contributions`, `settlements`, `user_account_defaults`, `investment_holdings`, `price_cache`

### RPC функции
- `create_expense_with_auto_transfer` (8/10/13-arg overloads) — атомарное создание expense + transfer triplet, с cross-currency source и foreign-entry поддержкой
- `update_expense_with_auto_transfer` (6/9/11-arg overloads) — синхронизированный update триплета + foreign/source fields
- `delete_expense_with_auto_transfer` — atomic delete всех трёх row'ов триплета
- `create_account_invite` / `accept_account_invite` — invite short codes для shared accounts; свежая версия умеет fallback в `accept_budget_invite`
- `create_budget_invite` / `accept_budget_invite` — invite short codes для shared budgets
- `get_budget_member_expenses` — partner spending, невидимый текущему user через RLS, для корректного progress shared budget
- `set_my_primary_account` — смена primary account

### Triggers
- `transactions_fill_amount_native` BEFORE INSERT/UPDATE — ADR-001 compat для legacy клиентов
- `subscriptions_sync_is_active` — синхронизация статуса подписки
- `recompute_asset_value_on_holding_change` AFTER STATEMENT (insert/update/delete на `investment_holdings`) — пересчитывает `assets.current_value = ROUND(SUM(quantity*last_price)*100)` для затронутых `asset_id` одним UPDATE; саттурируется при BIGINT max
- `set_*_updated_at` — updated_at для assets/liabilities/deposits/holdings/challenges/user defaults

### Storage Buckets
- `avatars` — аватары пользователей (public)
- `journal-photos` — фото журнала (public, 5MB limit, JPEG/PNG/HEIC/WebP, RLS по user_id)
- `account-covers` — обложки счетов (private, 2MB, JPEG; `<account_id>/<uuid>.jpg`; читают владелец и участники счёта, пишет только владелец; `accounts.cover_path`, миграция 20261128100000). Клиент: `AccountCoverRepository` / `AccountCoverStore` (кэш в памяти и на диске по имени объекта, скачивание только через authenticated Storage API, без signed URL)

### Edge Functions

Исходники в этом репозитории:

| Функция | Назначение |
|---------|-----------|
| `assistant-query` | AI-ассистент: `agent/` (одна модель + инструменты, ADR-005) за переключателем `ASSISTANT_AGENT_USERS`, старый путь — intent classification; --no-verify-jwt + JWT grace period |
| `smart-notifications` | Серверные push (FCM + Telegram) |
| `send-weekly-digest` | Еженедельная сводка |
| `fetch-price` | On-demand котировки для `InvestmentHolding` (CoinGecko + Twelve Data, 30-мин кеш через `price_cache`, JWT-gated) |
| `refresh-portfolio-prices` | Daily prefetch цен по всем holdings, x-cron-secret-gated (без JWT), 250ms throttle между запросами; вызывается через pg_cron в 06:00 UTC |

Клиент также ожидает деплой внешних/общих edge functions, исходников которых в этом iOS-репозитории нет: `assistant-action`, `transcribe-voice`, `analyze-receipt`, `parse-bank-statement`, `ios-migrate-auth`, `delete-account`.

### RLS
Все таблицы защищены Row Level Security. Данные фильтруются по `user_id`. Shared accounts имеют отдельные policies для чтения данных участников.

## Установка и запуск

### Требования
- macOS 15+ с Xcode 16+
- iOS 18.0+ симулятор или устройство
- XcodeGen (`brew install xcodegen`)
- Supabase проект
- Firebase проект с GoogleService-Info.plist

### Шаги

```bash
# 1. Клонировать
git clone https://github.com/Ozenforwin/akifi-ios.git
cd akifi-ios

# 2. Конфиг
cp Config/Config.xcconfig.template Config/Debug.xcconfig
cp Config/Config.xcconfig.template Config/Release.xcconfig
# Заполнить SUPABASE_URL и SUPABASE_ANON_KEY

# 3. Firebase
# Положить GoogleService-Info.plist в AkifiIOS/

# 4. Генерация проекта
xcodegen generate

# 5. Открыть и собрать
open AkifiIOS.xcodeproj
# Xcode подтянет SPM зависимости
# Cmd+R для запуска
```

## App Store Compliance

- Sign in with Apple
- Account deletion (двухшаговое подтверждение)
- Privacy Manifest (PrivacyInfo.xcprivacy)
- NSCameraUsageDescription, NSMicrophoneUsageDescription, NSPhotoLibraryUsageDescription
- Portrait-only iPhone + all orientations iPad
- Privacy Policy & Terms of Service ссылки
- Push Notifications (aps-environment, remote-notification background mode)
- ITSAppUsesNonExemptEncryption: false

## Безопасность

- TLS 1.2+ для всех сетевых запросов
- Keychain для токенов аутентификации и FCM
- API ключи через .xcconfig (не в коде)
- SHA256 nonce для Sign in with Apple
- RLS на всех таблицах Supabase
- Клиентский rate limiting для AI-чата
- Retry с exponential backoff для внешних API
- JWT grace period (2h) на edge functions для expired tokens
- Proactive session refresh при возврате из background

## Дизайн

- **Frosted glass** — `.ultraThinMaterial` на карточках счетов
- **SF Symbols** — нативные иконки повсюду
- **Tier градиенты** — bronze/silver/gold/diamond для достижений
- **Адаптивные цвета** — `secondarySystemGroupedBackground` для dark mode
- **Стек-карточки** — peek-эффект за активной карточкой
- **Emoji конфетти** — particle system для celebration popup
- **Скруглённый таббар** — 24pt radius, тень, 44pt touch targets
- **FAB** — «+»: тап открывает быстрый ввод (сумма → категория = готово), удержание — стеклянное меню (доход, расход, перевод, чек, «Дал/Взял в долг»)
- **TypePill** — inline capsule для типов записей (Note/Reflection)
- **CachedAsyncImage** — двухуровневый кэш (NSCache + disk SHA256)

## Лицензия

Proprietary. All rights reserved.
