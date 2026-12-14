import Foundation
import UIKit

/// The receipt scanner: the photo is read twice at once — on the phone
/// (Apple Vision: the line boxes on the photo, a total to fall back on)
/// and by `analyze-receipt` (items, extras, categories) — while a checklist
/// of real stages runs beside it (`ReceiptStagePacer`). The result is a
/// `ReceiptDraft` saved as one operation or one per category.
@Observable @MainActor
final class ReceiptScanViewModel {
    enum Phase: Equatable { case capture, analyzing, result }

    /// What the app knows when a scan starts.
    struct Context: Sendable {
        var fallbackCurrency: Currency
        /// The user's expense categories (an item's server pick must be one).
        var categoryIds: Set<String>
        /// Money accounts a receipt may go to.
        var accountIds: Set<String>
        var defaultAccountId: String?
    }

    /// What the stage rows say.
    struct StageDetails: Equatable {
        var lineCount = 0
        var total: ReceiptOnDeviceTotal?
        var itemCount = 0
        var serverFailed = false
    }

    private(set) var phase: Phase = .capture
    private(set) var image: UIImage?
    /// Vision's lines (boxes on the photo).
    private(set) var lines: [ReceiptTextLine] = []
    /// When Vision answered — the boxes light up top to bottom from here.
    private(set) var linesArrivedAt: Date?
    /// The checklist rows on screen, in order.
    private(set) var visibleStages: [ReceiptScanStage] = []
    private(set) var details = StageDetails()
    /// The server's error when the result came from the phone instead.
    private(set) var serverError: String?
    private(set) var isSaving = false

    var draft: ReceiptDraft?
    /// The user's overall category; nil = «Авто».
    var overallCategoryOverride: String?
    var selectedAccountId: String?
    var date = Date()
    var captureError: String?
    var saveError: String?
    /// The result screen's items fly in from the photo once.
    var playsItemsFlyIn = false

    let backend: ReceiptScanBackend
    let recognizer: ReceiptTextRecognizing
    private var pacer = ReceiptStagePacer()
    private var startedAt = Date()
    private var scanTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var serverTask: Task<AnalyzeReceiptResponse, Error>?

    init(backend: ReceiptScanBackend = ReceiptScanRepository(), recognizer: ReceiptTextRecognizing = ReceiptTextRecognizer()) {
        self.backend = backend
        self.recognizer = recognizer
    }

    // MARK: - Result helpers

    /// «Авто»: the merchant's last category, else the items' dominant one,
    /// else the server's pick (unless it is only «Другое» by default).
    var autoCategoryId: String? {
        guard let draft else { return nil }
        return ReceiptCategoryRules.autoCategory(
            items: draft.items,
            serverCategoryId: draft.serverCategoryId,
            serverSource: draft.serverCategorySource
        )
    }

    var overallCategoryId: String? { overallCategoryOverride ?? autoCategoryId }

    /// The operations «Разделить по категориям» would make (empty under 2
    /// categories).
    var splitPieces: [ReceiptSplitPiece] {
        guard let draft,
              ReceiptCategoryRules.distinctCategoryCount(draft.items, overall: overallCategoryId) >= 2
        else { return [] }
        let pieces = ReceiptSplitPlanner.plan(
            items: draft.items,
            overallCategoryId: overallCategoryId,
            total: draft.total,
            currency: draft.currency
        )
        return pieces.count >= 2 ? pieces : []
    }

    // MARK: - Scanning

    func start(_ original: UIImage, context: Context) {
        cancel()
        phase = .analyzing
        image = nil
        lines = []
        linesArrivedAt = nil
        visibleStages = []
        details = StageDetails()
        serverError = nil
        draft = nil
        overallCategoryOverride = nil
        captureError = nil
        saveError = nil
        playsItemsFlyIn = false
        pacer = ReceiptStagePacer()
        startedAt = Date()
        scanTask = Task { await run(original, context: context) }
        tickTask = Task { await tick() }
    }

    func cancel() {
        scanTask?.cancel()
        tickTask?.cancel()
        serverTask?.cancel()
        scanTask = nil
        tickTask = nil
        serverTask = nil
    }

    /// Back to «Сфотографировать / Из галереи».
    func reset() {
        cancel()
        phase = .capture
        draft = nil
        image = nil
    }

    private var elapsed: TimeInterval { Date().timeIntervalSince(startedAt) }

    private func run(_ original: UIImage, context: Context) async {
        guard let prepared = await Self.prepare(original) else {
            captureError = String(localized: "receipt.compressError")
            phase = .capture
            tickTask?.cancel()
            return
        }
        guard !Task.isCancelled else { return }
        image = prepared.image
        pacer.record(.prepared, at: elapsed)

        let backend = self.backend
        let recognizer = self.recognizer
        let jpeg = prepared.jpeg
        let cgImage = prepared.cgImage
        let server = Task { try await backend.analyze(jpeg: jpeg) }
        serverTask = server
        // The request is on its way; its row is ticked after Vision's.
        // With the finances on this iPhone there is no request.
        if FinanceStorage.shared.isOnDevice { pacer.skip(.sent, at: elapsed) } else { pacer.record(.sent, at: elapsed) }

        enum Event: Sendable {
            case vision([ReceiptTextLine])
            case server(Result<AnalyzeReceiptResponse, Error>)
        }
        let (events, continuation) = AsyncStream<Event>.makeStream()
        let visionTask = Task { continuation.yield(.vision(await recognizer.recognize(cgImage.image))) }
        let serverWatch = Task { continuation.yield(.server(await server.result)) }

        var serverResult: Result<AnalyzeReceiptResponse, Error>?
        var visionDone = false
        loop: for await event in events {
            switch event {
            case .vision(let found):
                visionDone = true
                handleVision(found)
            case .server(let result):
                serverResult = result
            }
            guard let result = serverResult else { continue }
            if case .success = result {
                // The answer beats Vision: its rows step aside, the result
                // isn't held back.
                if !visionDone {
                    pacer.skip(.read, at: elapsed)
                    pacer.skip(.total, at: elapsed)
                }
                break loop
            }
            // A failure waits for Vision: its total is the fallback.
            if visionDone { break loop }
        }
        continuation.finish()
        _ = visionTask
        serverWatch.cancel()
        guard !Task.isCancelled, let serverResult else { return }

        switch serverResult {
        case .success(let response):
            handleAnswer(response, context: context)
        case .failure(let error):
            handleFailure(error, context: context)
        }
    }

    private func handleVision(_ found: [ReceiptTextLine]) {
        lines = found
        linesArrivedAt = Date()
        details.lineCount = found.count
        if found.isEmpty { pacer.skip(.read, at: elapsed) } else { pacer.record(.read, at: elapsed) }
        let total = ReceiptOnDeviceReader.total(in: found)
        details.total = total
        if total?.isConfident == true { pacer.record(.total, at: elapsed) } else { pacer.skip(.total, at: elapsed) }
    }

    private func handleAnswer(_ response: AnalyzeReceiptResponse, context: Context) {
        guard let made = ReceiptDraft.make(
            from: response,
            fallbackCurrency: details.total?.currencyCode.flatMap { Currency(code: $0) } ?? context.fallbackCurrency,
            knownCategoryIds: context.categoryIds
        ) else {
            handleFailure(ReceiptScanError.unreadable, context: context)
            return
        }
        AnalyticsService.logScanReceipt()
        draft = made
        details.itemCount = made.items.count
        selectedAccountId = made.suggestedAccountId.flatMap { context.accountIds.contains($0) ? $0 : nil }
            ?? context.defaultAccountId
        date = made.purchaseDate ?? Date()
        let now = elapsed
        pacer.record(.parsed, at: now)
        if made.items.isEmpty { pacer.skip(.categories, at: now) } else { pacer.record(.categories, at: now) }
        pacer.record(.done, at: now)
    }

    private func handleFailure(_ error: Error, context: Context) {
        let staysOnDevice = error is FinanceStorageError
        details.serverFailed = !staysOnDevice
        serverError = staysOnDevice ? nil : error.localizedDescription
        let total = details.total
        let currency = total?.currencyCode.flatMap { Currency(code: $0) } ?? context.fallbackCurrency
        draft = .onDevice(total: total, currency: currency)
        selectedAccountId = context.defaultAccountId
        date = Date()
        let now = elapsed
        if staysOnDevice { pacer.skip(.parsed, at: now) } else { pacer.record(.parsed, at: now) }
        pacer.skip(.categories, at: now)
        pacer.record(.done, at: now)
    }

    /// Shows the stages as the pacer schedules them, one haptic tick each;
    /// «Готово» opens the result.
    private func tick() async {
        while !Task.isCancelled, phase == .analyzing {
            let now = elapsed
            let visible = pacer.schedule().filter { $0.time <= now + 1e-9 }.map(\.stage)
            if visible.count > visibleStages.count {
                for stage in visible.dropFirst(visibleStages.count) {
                    switch stage {
                    case .done: HapticManager.play(details.serverFailed ? .warning : .success)
                    default: HapticManager.play(.selection)
                    }
                }
                visibleStages = visible
            }
            if visible.last == .done {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                playsItemsFlyIn = !(draft?.items.isEmpty ?? true)
                phase = .result
                return
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    // MARK: - Preparing the photo

    /// `@unchecked`: a CGImage is immutable.
    struct SendableImage: @unchecked Sendable { let image: CGImage }

    struct Prepared: @unchecked Sendable {
        let image: UIImage
        let cgImage: SendableImage
        let jpeg: Data
    }

    /// 1800 px on the long edge (not 1800 pt × screen scale — V5), upright,
    /// as JPEG for the server and as a CGImage for Vision.
    nonisolated static func prepare(_ original: UIImage) async -> Prepared? {
        let box = SendableUIImage(image: original)
        return await Task.detached(priority: .userInitiated) { () -> Prepared? in
            var image = box.image.downscaled(toMaxEdge: 1800)
            if image.imageOrientation != .up || image.cgImage == nil {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
                let source = image
                image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    source.draw(in: CGRect(origin: .zero, size: size))
                }
            }
            guard let cg = image.cgImage, let jpeg = image.jpegData(compressionQuality: 0.82) else { return nil }
            return Prepared(image: image, cgImage: SendableImage(image: cg), jpeg: jpeg)
        }.value
    }

    private struct SendableUIImage: @unchecked Sendable { let image: UIImage }

    // MARK: - Editing the result

    func deleteItems(at offsets: IndexSet) {
        draft?.items.remove(atOffsets: offsets)
    }

    func upsert(_ item: ReceiptDraftItem) {
        guard draft != nil else { return }
        if let index = draft?.items.firstIndex(where: { $0.id == item.id }) {
            draft?.items[index] = item
        } else {
            draft?.items.append(item)
        }
    }

    func setCategory(_ categoryId: String?, forItem id: UUID) {
        guard let index = draft?.items.firstIndex(where: { $0.id == id }) else { return }
        draft?.items[index].categoryId = categoryId
    }

    func removeExtra(_ keyPath: WritableKeyPath<ReceiptExtras, Decimal?>) {
        draft?.extras[keyPath: keyPath] = nil
    }

    // MARK: - Saving

    /// Writes the receipt — one operation, or one per category — through
    /// the same path as the full form (`dataStore.addTransaction`, ADR-001
    /// conversion of `ReceiptSavePlanner`), links it to the scan and shows
    /// «Записано · Отменить» (undo deletes every piece). False when nothing
    /// was saved (`saveError` says why).
    func save(split: Bool, dataStore: DataStore, currencyManager: CurrencyManager) async -> Bool {
        guard let draft, !isSaving else { return false }
        saveError = nil
        isSaving = true
        defer { isSaving = false }

        // Every operation belongs to an account (a row without one is in no
        // balance). Nil only for a user who has no account yet.
        guard let accountId = selectedAccountId else {
            saveError = String(localized: "tx.account.createFirst")
            HapticManager.error()
            return false
        }
        let account = dataStore.accounts.first { $0.id == accountId }
        let accountCode = (account?.currencyCode ?? currencyManager.dataCurrency).code
        let rates = await currencyManager.ratesForWrite([draft.currency.code, accountCode])
        let operations: [ReceiptPlannedOperation]
        do {
            operations = try ReceiptSavePlanner.operations(
                draft: draft,
                overallCategoryId: overallCategoryId,
                split: split,
                accountCurrency: accountCode,
                rates: rates
            )
        } catch is ReceiptSavePlanner.EmptyAmountError {
            saveError = String(localized: "receipt.enterAmount")
            HapticManager.error()
            return false
        } catch {
            saveError = FormErrorMessage.text(for: error)
            HapticManager.error()
            return false
        }

        let merchant = draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let dateString = ReceiptSavePlanner.writeDate(day: date)
        var created: [Transaction] = []
        do {
            let userId = try await SupabaseManager.shared.currentUserId()
            for operation in operations {
                let input = CreateTransactionInput(
                    user_id: userId,
                    account_id: accountId,
                    amount: operation.nativeAmount,
                    amount_native: operation.nativeAmount,
                    currency: accountCode,
                    foreign_amount: operation.foreignAmount,
                    foreign_currency: operation.foreignCurrency,
                    fx_rate: operation.fxRate,
                    type: TransactionType.expense.rawValue,
                    date: dateString,
                    // The operation is the merchant; the items live with
                    // the receipt (finalize) and show in its form.
                    description: merchant.isEmpty ? nil : merchant,
                    category_id: operation.categoryId,
                    merchant_name: merchant.isEmpty ? nil : merchant
                )
                created.append(try await dataStore.addTransaction(input))
            }
        } catch {
            // All or nothing: the pieces already written go again.
            for transaction in created { _ = await dataStore.deleteTransaction(transaction) }
            saveError = FormErrorMessage.text(for: error)
            HapticManager.error()
            return false
        }

        if let scanId = draft.receiptScanId {
            let payload = ReceiptSavePlanner.finalizeRequest(
                receiptScanId: scanId,
                draft: draft,
                operations: operations,
                transactionIds: created.map(\.id),
                accountId: selectedAccountId,
                overallCategoryId: overallCategoryId,
                day: date
            )
            let backend = self.backend
            // Best effort: the operations are saved either way.
            Task.detached {
                do { _ = try await backend.finalize(payload) } catch {
                    AppLogger.data.warning("finalize-receipt failed: \(error.localizedDescription)")
                }
            }
        }

        HapticManager.success()
        let title = merchant.isEmpty ? String(localized: "receipt.description.default") : merchant
        let ids = created.map(\.id)
        if created.count > 1 {
            UndoToastCenter.shared.showSaved(
                text: String(format: String(localized: "receipt.toast.split"), title, String(localized: "receipt.operations \(created.count)")),
                transactionIds: ids,
                dataStore: dataStore
            )
        } else {
            UndoToastCenter.shared.showSaved(
                label: UndoToastSchedule.label(title: title, amount: ReceiptMoney.format(draft.total, currency: draft.currency)),
                transactionIds: ids,
                dataStore: dataStore
            )
        }
        return true
    }

    // MARK: - Harness / previews

    #if DEBUG
    /// The harness opens the split preview over the result.
    var harnessShowsSplitPreview = false

    /// A frozen state for the screenshot harness (no tasks run).
    func stage(
        phase: Phase,
        image: UIImage?,
        lines: [ReceiptTextLine],
        visibleStages: [ReceiptScanStage],
        details: StageDetails,
        draft: ReceiptDraft?,
        accountId: String?,
        serverError: String? = nil,
        linesArrivedAt: Date? = nil
    ) {
        cancel()
        self.phase = phase
        self.image = image
        self.lines = lines
        self.linesArrivedAt = lines.isEmpty ? nil : (linesArrivedAt ?? Date().addingTimeInterval(-10))
        self.visibleStages = visibleStages
        self.details = details
        self.draft = draft
        self.selectedAccountId = accountId
        self.serverError = serverError
        self.date = draft?.purchaseDate ?? Date()
    }
    #endif
}
