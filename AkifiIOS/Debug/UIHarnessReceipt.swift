#if DEBUG
import SwiftUI
import UIKit

/// DEBUG-only receipt-scanner states for the screenshot harness (stream
/// S8, 2026-11-29). The photo is a SYNTHETIC receipt drawn here (a made-up
/// Đà Nẵng mini-mart, VND); Apple Vision really reads it in the simulator,
/// so the boxes on the photo and the on-device total are real. The server
/// is a fixture (`UIHarnessReceiptBackend`).
///
/// `-AkifiUIHarnessSweep <name>`:
///
/// | Name | State |
/// |---|---|
/// | `receiptStage2` | analysing: «Нашёл чек», «Читаю N строк», boxes lighting up |
/// | `receiptStage5` | analysing: up to «Раскладываю 6 позиций» |
/// | `receiptResult` | result: 6 items in 4 categories, discount and VAT, adds up |
/// | `receiptMismatch` | result whose total is 9 000 ₫ off the items |
/// | `receiptSplit` | the «Разделить по категориям» preview |
/// | `receiptFallback` | the server failed: the phone's own total |
/// | `receiptDetails` | an operation's form with «Чек · 6 позиций» |
/// | `receiptLive` / `receiptLiveOffline` | the real pipeline, server answers in 2.5 s / fails |
enum UIHarnessReceipt {
    /// A receipt state is on screen (`-AkifiUIHarnessSweep receipt…`).
    static var isRequested: Bool {
        guard UIHarness.isEnabled else { return false }
        if UIHarnessSweepScreen.requested?.rawValue.hasPrefix("receipt") == true { return true }
        return UIHarnessCapture.plan.contains { $0.screen.rawValue.hasPrefix("receipt") }
    }

    // MARK: Fixture

    static let categories: [Category] = [
        category("rc-food", "Продукты", "🛒"),
        category("rc-home", "Дом", "🏠"),
        category("rc-health", "Здоровье", "💊"),
        category("rc-cafe", "Кафе", "☕"),
        category("rc-taxi", "Такси", "🚕"),
        category("rc-salary", "Зарплата", "💰", .income),
    ]

    static let accounts: [Account] = [
        Account(id: "rc-acc-card", userId: "demo", name: "Тинькофф", icon: "💳", color: "#3B82F6",
                initialBalance: 84_250_00, isPrimary: true, currency: "RUB"),
        Account(id: "rc-acc-cash", userId: "demo", name: "Наличные", icon: "💵", color: "#10B981",
                initialBalance: 2_500_000_00, currency: "VND", accountType: .cash),
    ]

    private static func category(_ id: String, _ name: String, _ icon: String, _ type: CategoryType = .expense) -> Category {
        Category(id: id, userId: "demo", accountId: nil, name: name, icon: icon, color: "#3B82F6",
                 type: type, isActive: true, createdAt: "2026-01-01T00:00:00Z")
    }

    /// The receipt the server "reads": 210 000 ₫ of items, −10 000 discount,
    /// +16 000 VAT = 216 000 ₫.
    static let items: [ReceiptLineItem] = [
        ReceiptLineItem(name: "Sữa tươi 1L", qty: 1, unitPrice: 32_000, amount: 32_000, categoryName: "Продукты", categoryId: "rc-food"),
        ReceiptLineItem(name: "Bánh mì", qty: 1, unitPrice: 15_000, amount: 15_000, categoryName: "Продукты", categoryId: "rc-food"),
        ReceiptLineItem(name: "Trứng gà (10)", qty: 1, unitPrice: 38_000, amount: 38_000, categoryName: "Продукты", categoryId: "rc-food"),
        ReceiptLineItem(name: "Nước giặt 2L", qty: 1, unitPrice: 59_000, amount: 59_000, categoryName: "Дом", categoryId: "rc-home"),
        ReceiptLineItem(name: "Kem đánh răng", qty: 1, unitPrice: 42_000, amount: 42_000, categoryName: "Здоровье", categoryId: "rc-health"),
        ReceiptLineItem(name: "Cà phê lon", qty: 2, unitPrice: 12_000, amount: 24_000, categoryName: "Кафе", categoryId: "rc-cafe"),
    ]

    static func response(total: Double = 216_000) -> AnalyzeReceiptResponse {
        AnalyzeReceiptResponse(
            ok: true,
            analysis: ReceiptAnalysis(
                merchantName: "Green Mart",
                purchaseDate: AppDateFormatters.isoDate.string(from: Date()),
                totalAmount: total,
                totalAmountExact: total,
                currency: "VND",
                confidence: 0.94,
                subtotal: 210_000,
                tax: 16_000,
                discount: 10_000,
                items: items
            ),
            receiptScanId: "rc-scan-1",
            suggestedAccountId: "rc-acc-card",
            suggestedCategoryId: "rc-food",
            categorySource: "items"
        )
    }

    /// The operation `receiptDetails` opens.
    static let detailsTransaction = Transaction(
        id: "rc-tx-1", userId: "demo", accountId: "rc-acc-card",
        amount: 750_00, amountNative: 750_00, currency: "RUB",
        description: "Green Mart", categoryId: "rc-food", type: .expense,
        date: AppDateFormatters.isoDate.string(from: Date()),
        merchantName: "Green Mart", merchantFuzzy: nil, transferGroupId: nil,
        status: nil, createdAt: nil, updatedAt: nil
    )

    /// `ReceiptScanRepository.scan(forTransaction:)` in the harness.
    static func scan(forTransaction id: String) -> ReceiptScanRecord? {
        guard id == detailsTransaction.id else { return nil }
        return ReceiptScanRecord(
            id: "rc-scan-1", transactionId: id, merchantName: "Green Mart", currency: "VND",
            analysis: .init(items: items, final: .init(items: items, currency: "VND", split: nil), transactionIds: [id])
        )
    }

    @MainActor
    static func install(in app: AppViewModel) {
        let store = app.dataStore
        store.isConnectedProvider = { false }
        // The accounts are set by `UIHarness` (the one Debug file that
        // writes every account; `DebtExclusionGuardTests`).
        store.categories = categories
        store.transactions = [detailsTransaction] + store.transactions
        store.rebuildCaches()
        store.currencyContextDidChange()
        app.currencyManager.rates = ["USD": 1, "RUB": 92.5, "EUR": 0.92, "VND": 26_200]
    }

    // MARK: Synthetic photo

    /// A receipt drawn in text on paper over a dark table: what Vision reads.
    static func syntheticPhoto() -> UIImage {
        let size = CGSize(width: 1000, height: 970)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 0.30, green: 0.22, blue: 0.16, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            let paper = CGRect(x: 170, y: 70, width: 660, height: 830)
            cg.setShadow(offset: CGSize(width: 0, height: 10), blur: 30, color: UIColor.black.withAlphaComponent(0.45).cgColor)
            UIColor(white: 0.98, alpha: 1).setFill()
            cg.fill(paper)
            cg.setShadow(offset: .zero, blur: 0)

            let mono = UIFont.monospacedSystemFont(ofSize: 25, weight: .regular)
            let bold = UIFont.monospacedSystemFont(ofSize: 27, weight: .bold)
            let title = UIFont.systemFont(ofSize: 46, weight: .heavy)
            let ink = UIColor(white: 0.12, alpha: 1)
            var y: CGFloat = paper.minY + 50
            func center(_ text: String, _ font: UIFont) {
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
                let width = (text as NSString).size(withAttributes: attributes).width
                (text as NSString).draw(at: CGPoint(x: paper.midX - width / 2, y: y), withAttributes: attributes)
                y += font.lineHeight + 10
            }
            func row(_ left: String, _ right: String, _ font: UIFont = mono) {
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
                (left as NSString).draw(at: CGPoint(x: paper.minX + 40, y: y), withAttributes: attributes)
                let width = (right as NSString).size(withAttributes: attributes).width
                (right as NSString).draw(at: CGPoint(x: paper.maxX - 40 - width, y: y), withAttributes: attributes)
                y += font.lineHeight + 12
            }
            func rule() {
                cg.setStrokeColor(ink.withAlphaComponent(0.5).cgColor)
                cg.setLineDash(phase: 0, lengths: [8, 6])
                cg.setLineWidth(2)
                cg.move(to: CGPoint(x: paper.minX + 40, y: y + 8))
                cg.addLine(to: CGPoint(x: paper.maxX - 40, y: y + 8))
                cg.strokePath()
                y += 30
            }

            center("GREEN MART", title)
            center("12 Bạch Đằng, Hải Châu, Đà Nẵng", UIFont.systemFont(ofSize: 22))
            center("HÓA ĐƠN BÁN HÀNG", UIFont.systemFont(ofSize: 28, weight: .semibold))
            row("Ngày: 29/11/2026", "14:24")
            rule()
            row("Sữa tươi 1L", "32.000")
            row("Bánh mì", "15.000")
            row("Trứng gà (10)", "38.000")
            row("Nước giặt 2L", "59.000")
            row("Kem đánh răng", "42.000")
            row("Cà phê lon  2 x 12.000", "24.000")
            rule()
            row("Tạm tính", "210.000")
            row("Giảm giá", "-10.000")
            row("VAT 8%", "16.000")
            row("TỔNG CỘNG", "216.000 đ", bold)
            rule()
            center("Cảm ơn quý khách!", UIFont.systemFont(ofSize: 24, weight: .medium))
        }
    }
}

/// The server in the harness: the fixture after `delay`, or a failure.
struct UIHarnessReceiptBackend: ReceiptScanBackend {
    var delay: Duration = .seconds(2.5)
    var fails = false

    func analyze(jpeg: Data) async throws -> AnalyzeReceiptResponse {
        try await Task.sleep(for: delay)
        if fails { throw ReceiptScanError.offline }
        return UIHarnessReceipt.response()
    }

    func finalize(_ request: FinalizeReceiptRequest) async throws -> FinalizeReceiptResponse {
        FinalizeReceiptResponse(ok: true, receiptScanId: request.receipt_scan_id, duplicate: nil, linked: true)
    }
}

/// A receipt state of `UIHarnessSweepScreen` over the tabs.
struct UIHarnessReceiptScreen: View {
    let screen: UIHarnessSweepScreen
    @Environment(AppViewModel.self) private var app
    @State private var model: ReceiptScanViewModel
    @State private var shown = false

    init(screen: UIHarnessSweepScreen) {
        self.screen = screen
        let backend = UIHarnessReceiptBackend(fails: screen == .receiptLiveOffline)
        _model = State(initialValue: ReceiptScanViewModel(backend: backend))
    }

    var body: some View {
        MainTabView()
            .sheet(isPresented: $shown) {
                if screen == .receiptDetails {
                    TransactionFormView(
                        categories: app.dataStore.displayCategories,
                        accounts: app.dataStore.accounts,
                        editingTransaction: UIHarnessReceipt.detailsTransaction
                    ) {}
                    .task {
                        // The receipt section is at the end of the form.
                        try? await Task.sleep(for: .seconds(2.6))
                        UIHarness.scrollVisibleList(by: 10_000)
                        // Once more: the section loads after the first scroll.
                        try? await Task.sleep(for: .seconds(0.8))
                        UIHarness.scrollVisibleList(by: 10_000)
                    }
                } else {
                    ReceiptScannerView(model: model) {}
                        .task { await prepare() }
                }
            }
            .task {
                UIHarnessReceipt.install(in: app)
                try? await Task.sleep(for: .seconds(0.8))
                shown = true
            }
    }

    private var context: ReceiptScanViewModel.Context {
        ReceiptScanViewModel.Context(
            fallbackCurrency: .rub,
            categoryIds: Set(UIHarnessReceipt.categories.map(\.id)),
            accountIds: Set(UIHarnessReceipt.accounts.map(\.id)),
            defaultAccountId: "rc-acc-card"
        )
    }

    /// Reads the synthetic photo with Vision, then freezes the state.
    private func prepare() async {
        let photo = UIHarnessReceipt.syntheticPhoto()
        if screen == .receiptLive || screen == .receiptLiveOffline {
            model.start(photo, context: context)
            return
        }
        guard let prepared = await ReceiptScanViewModel.prepare(photo) else { return }
        let lines = await ReceiptTextRecognizer().recognize(prepared.cgImage.image)
        let total = ReceiptOnDeviceReader.total(in: lines)
        var details = ReceiptScanViewModel.StageDetails(lineCount: lines.count, total: total, itemCount: 6, serverFailed: false)
        let made = ReceiptDraft.make(
            from: UIHarnessReceipt.response(total: screen == .receiptMismatch ? 225_000 : 216_000),
            fallbackCurrency: .rub,
            knownCategoryIds: context.categoryIds
        )
        switch screen {
        case .receiptStage2:
            model.stage(phase: .analyzing, image: prepared.image, lines: lines, visibleStages: [.prepared, .read],
                        details: details, draft: nil, accountId: nil,
                        linesArrivedAt: Date().addingTimeInterval(1.5))
        case .receiptStage5:
            model.stage(phase: .analyzing, image: prepared.image, lines: lines,
                        visibleStages: [.prepared, .read, .total, .sent, .parsed],
                        details: details, draft: nil, accountId: nil)
        case .receiptFallback:
            details.serverFailed = true
            model.stage(phase: .result, image: prepared.image, lines: lines, visibleStages: ReceiptScanStage.allCases,
                        details: details,
                        draft: .onDevice(total: total, currency: total?.currencyCode.flatMap { Currency(code: $0) } ?? .rub),
                        accountId: "rc-acc-card",
                        serverError: ReceiptScanError.offline.localizedDescription)
        default:
            model.stage(phase: .result, image: prepared.image, lines: lines, visibleStages: ReceiptScanStage.allCases,
                        details: details, draft: made, accountId: "rc-acc-card")
            model.harnessShowsSplitPreview = screen == .receiptSplit
        }
    }
}
#endif
