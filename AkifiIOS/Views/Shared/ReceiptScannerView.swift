import SwiftUI
import UIKit
import PhotosUI
import AVFoundation

struct ReceiptScannerView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    let onComplete: () async -> Void

    @State private var selectedPhoto: PhotosPickerItem?
    @State private var capturedImage: UIImage?
    @State private var isAnalyzing = false
    @State private var analysisResult: ReceiptAnalysis?
    @State private var error: String?

    // User editable fields
    @State private var editMerchant = ""
    @State private var editAmount = ""
    @State private var editDescription = ""
    @State private var editCurrency: CurrencyCode = .rub
    @State private var selectedAccountId: String?
    @State private var selectedCategoryId: String?
    @State private var transactionDate = Date()
    @State private var isFinalizing = false

    @State private var showCamera = false
    @State private var showDiscardConfirm = false

    private var dataStore: DataStore { appViewModel.dataStore }

    /// A parsed receipt is work the user would lose: closing asks first.
    private var hasParsedReceipt: Bool { analysisResult != nil }

    var body: some View {
        NavigationStack {
            Group {
                if isAnalyzing {
                    analyzeProgressView
                } else if let result = analysisResult {
                    resultView(result)
                } else {
                    captureView
                }
            }
            .navigationTitle(String(localized: "receipt.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) {
                        if hasParsedReceipt { showDiscardConfirm = true } else { dismiss() }
                    }
                    .confirmationDialog(
                        String(localized: "form.discard.title"),
                        isPresented: $showDiscardConfirm,
                        titleVisibility: .visible
                    ) {
                        Button(String(localized: "form.discard.confirm"), role: .destructive) { dismiss() }
                        Button(String(localized: "form.discard.keepEditing"), role: .cancel) {}
                    }
                }
            }
        }
        // A swipe down no longer throws away a recognised receipt.
        .interactiveDismissDisabled(hasParsedReceipt)
        .onChange(of: selectedPhoto) {
            Task { await loadSelectedPhoto() }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraView(
                onCapture: { image in
                    capturedImage = image
                    isAnalyzing = true
                    showCamera = false
                    Task { await analyzeImage(image) }
                },
                onCancel: {
                    showCamera = false
                }
            )
        }
    }

    // MARK: - Capture View

    private var captureView: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "doc.text.viewfinder")
                .font(.largeTitle)
                .imageScale(.large)
                .foregroundStyle(Color.accent)
                .accessibilityHidden(true)

            Text(String(localized: "receipt.instruction"))
                .font(.headline)
                .multilineTextAlignment(.center)

            Text(String(localized: "receipt.instructionDetail"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            Spacer()

            VStack(spacing: 12) {
                Button {
                    openCamera()
                } label: {
                    Label(String(localized: "receipt.takePhoto"), systemImage: "camera.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)

                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label(String(localized: "receipt.fromGallery"), systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiSecondary)
            }
            .controlSize(.large)
            .padding(.horizontal)

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
            }
        }
        .padding(.bottom, 40)
    }

    // MARK: - Progress View

    private var analyzeProgressView: some View {
        VStack(spacing: 20) {
            Spacer()
            if let img = capturedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            ProgressView()
                .controlSize(.large)
            Text(String(localized: "receipt.analyzing"))
                .font(.headline)
            Text(String(localized: "receipt.analyzingDetail"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
    }

    // MARK: - Result View

    private func resultView(_ result: ReceiptAnalysis) -> some View {
        Form {
            Section(String(localized: "receipt.merchant")) {
                TextField(String(localized: "receipt.merchant"), text: $editMerchant)
                    .font(.headline)
            }

            Section(String(localized: "common.amount")) {
                HStack {
                    TextField("0", text: $editAmount)
                        .keyboardType(.decimalPad)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        // «412350» → «412 350» as it is typed.
                        .onChange(of: editAmount) { _, typed in
                            let grouped = CalculatorDisplay.grouped(typed)
                            if grouped != typed { editAmount = grouped }
                        }
                    ActiveCurrencyPicker(selection: $editCurrency)
                    if let conf = result.confidence {
                        Text("\(Int(conf * 100))%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section(String(localized: "receipt.items")) {
                TextField(String(localized: "receipt.items"), text: $editDescription, axis: .vertical)
                    .lineLimit(2...5)
                    .font(.subheadline)
            }

            Section(String(localized: "common.account")) {
                Picker(String(localized: "common.account"), selection: $selectedAccountId) {
                    Text(String(localized: "budget.allAccounts")).tag(nil as String?)
                    ForEach(dataStore.accounts) { acc in
                        Text("\(acc.icon) \(acc.name)").tag(acc.id as String?)
                    }
                }
            }

            Section(String(localized: "common.category")) {
                Picker(String(localized: "common.category"), selection: $selectedCategoryId) {
                    Text(String(localized: "common.notSelected")).tag(nil as String?)
                    ForEach(dataStore.displayCategories.filter { $0.type == .expense }) { cat in
                        Text("\(cat.icon) \(cat.name)").tag(cat.id as String?)
                    }
                }
            }

            Section {
                DatePicker(String(localized: "common.date"), selection: $transactionDate, displayedComponents: .date)
            }

            if let error {
                Section {
                    Text(error).foregroundStyle(.red).font(.caption)
                }
            }

            Section {
                Button {
                    Task { await finalizeReceipt(result) }
                } label: {
                    Group {
                        if isFinalizing {
                            ProgressView()
                        } else {
                            Text(String(localized: "receipt.saveTransaction"))
                                .font(.headline)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .disabled(isFinalizing || editAmount.isEmpty)
            }
        }
    }

    // MARK: - Camera

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            error = String(localized: "receipt.cameraUnavailable")
            return
        }

        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            showCamera = true
        case .notDetermined:
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                if granted { showCamera = true }
                else { error = String(localized: "receipt.cameraPermissionDenied") }
            }
        case .denied, .restricted:
            error = String(localized: "receipt.cameraPermissionDenied")
        @unknown default:
            showCamera = true
        }
    }

    // MARK: - Logic

    private func loadSelectedPhoto() async {
        guard let item = selectedPhoto else { return }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            error = String(localized: "receipt.loadError")
            return
        }
        capturedImage = image
        await analyzeImage(image)
    }

    private func analyzeImage(_ image: UIImage) async {
        // 1800 px, not 1800 pt × screen scale (= 5400 px) — V5.
        let resized = image.downscaled(toMaxEdge: 1800)
        guard let jpegData = resized.jpegData(compressionQuality: 0.82) else {
            error = String(localized: "receipt.compressError")
            return
        }

        isAnalyzing = true
        error = nil

        do {
            let result = try await uploadAndAnalyze(imageData: jpegData)
            analysisResult = result
            AnalyticsService.logScanReceipt()

            // Pre-fill editable fields
            editMerchant = result.merchantName ?? ""
            editAmount = result.totalAmount > 0 ? CalculatorDisplay.fieldText(result.totalAmount) : ""
            editDescription = result.summary ?? ""
            if let cur = result.currency, let code = Currency(code: cur) {
                editCurrency = code
            } else {
                editCurrency = appViewModel.currencyManager.selectedCurrency
            }
            selectedAccountId = result.suggestedAccountId ?? dataStore.accounts.first(where: { $0.isPrimary })?.id
            selectedCategoryId = result.suggestedCategoryId ?? result.categoryId

            if let dateStr = result.purchaseDate {
                if let d = AppDateFormatters.isoDate.date(from: dateStr),
                   d.timeIntervalSinceNow > -365 * 24 * 3600 { // Not older than 1 year
                    transactionDate = d
                }
                // else keep today's date (default)
            }
        } catch {
            self.error = error.localizedDescription
        }

        isAnalyzing = false
    }

    private func uploadAndAnalyze(imageData: Data) async throws -> ReceiptAnalysis {
        let session = try await SupabaseManager.shared.currentSession()

        let boundary = UUID().uuidString
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"receipt.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(imageData)
        body.append("\r\n--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"create_transaction\"\r\n\r\n".data(using: .utf8)!)
        body.append("false".data(using: .utf8)!)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        let url = URL(string: "\(AppConstants.supabaseURL)/functions/v1/analyze-receipt")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(AppConstants.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)

        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode != 200 {
            let body = String(data: data, encoding: .utf8) ?? "no body"
            throw NSError(domain: "receipt", code: httpResponse.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "Server error \(httpResponse.statusCode): \(body.prefix(200))"])
        }

        let decoder = JSONDecoder()
        let result: AnalyzeReceiptResponse
        do {
            result = try decoder.decode(AnalyzeReceiptResponse.self, from: data)
        } catch {
            let body = String(data: data, encoding: .utf8) ?? "no body"
            throw NSError(domain: "receipt", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Decode error: \(error.localizedDescription). Response: \(body.prefix(300))"])
        }

        guard result.ok, let analysis = result.analysis else {
            throw NSError(domain: "receipt", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: result.error ?? "Analysis failed"])
        }

        return analysis
    }

    private func finalizeReceipt(_ result: ReceiptAnalysis) async {
        guard let amount = CalculatorDisplay.parseAmount(editAmount), amount > 0 else {
            error = String(localized: "receipt.enterAmount")
            return
        }

        isFinalizing = true
        error = nil

        do {
            // ADR-001: convert the entered receipt amount into the target
            // account's OWN currency (not the global display currency).
            // If the receipt was entered in the account's currency, no
            // foreign_* — it's a native write.
            let cm = appViewModel.currencyManager
            let account = appViewModel.dataStore.accounts.first { $0.id == selectedAccountId }
            let accountCode: CurrencyCode = account?.currencyCode ?? cm.dataCurrency

            // `amount` is the raw receipt value as Double (from the OCR
            // parser). Cross-account math in Double to keep the existing
            // rounding semantics; convert to Decimal only at the RPC boundary.
            let amountInAccountCurrencyDouble: Double
            let foreignAmountDouble: Double?
            let foreignCurrency: String?
            let fxRateDouble: Double?
            if editCurrency == accountCode {
                amountInAccountCurrencyDouble = amount
                foreignAmountDouble = nil
                foreignCurrency = nil
                fxRateDouble = nil
            } else {
                let baseRate = cm.rates[accountCode.code] ?? 1.0
                let srcRate = cm.rates[editCurrency.code] ?? 1.0
                amountInAccountCurrencyDouble = srcRate > 0 ? (amount / srcRate * baseRate) : amount
                foreignAmountDouble = amount
                foreignCurrency = editCurrency.code
                fxRateDouble = amount > 0 ? amountInAccountCurrencyDouble / amount : nil
            }

            let amountInAccountCurrency = Decimal(Int(amountInAccountCurrencyDouble.rounded()))
            let foreignAmount = foreignAmountDouble.map { Decimal($0) }
            let fxRate = fxRateDouble.map { Decimal($0) }

            let df = AppDateFormatters.isoDate

            let originalSuffix = editCurrency != accountCode
                ? " · \(editAmount) \(editCurrency.code)"
                : ""
            // «Чек: Пятёрочка» in the app's language (it was Russian for
            // every language).
            let description = [
                editMerchant.isEmpty ? nil : String(format: String(localized: "receipt.description.merchant"), editMerchant),
                editDescription.isEmpty ? nil : editDescription,
            ]
                .compactMap { $0 }
                .joined(separator: " · ") + originalSuffix

            let txRepo = TransactionRepository()
            let userId = try await txRepo.currentUserId()
            let created = try await txRepo.create(CreateTransactionInput(
                user_id: userId,
                account_id: selectedAccountId,
                amount: amountInAccountCurrency,
                amount_native: amountInAccountCurrency,
                currency: accountCode.code,
                foreign_amount: foreignAmount,
                foreign_currency: foreignCurrency,
                fx_rate: fxRate,
                type: "expense",
                date: df.string(from: transactionDate),
                description: description.isEmpty ? nil : description,
                category_id: selectedCategoryId,
                merchant_name: editMerchant.isEmpty ? nil : editMerchant
            ))

            HapticManager.success()
            await onComplete()
            // The same «Записано · Отменить» as every other way of adding.
            UndoToastCenter.shared.showSaved(
                label: UndoToastSchedule.label(
                    title: editMerchant.isEmpty ? String(localized: "receipt.title") : editMerchant,
                    amount: TransactionFormView.formatRawAmount(Decimal(amount), currency: editCurrency)
                ),
                transactionIds: [created.id],
                dataStore: dataStore
            )
            dismiss()
        } catch {
            HapticManager.error()
            self.error = error.localizedDescription
        }

        isFinalizing = false
    }

}

// MARK: - Response Models

struct AnalyzeReceiptResponse: Decodable {
    let ok: Bool
    let error: String?
    let analysis: ReceiptAnalysis?
}

struct ReceiptAnalysis: Decodable {
    let merchantName: String?
    let purchaseDate: String?
    let totalAmount: Double
    let totalAmountRub: Double?
    let currency: String?
    let categoryHint: String?
    let summary: String?
    let confidence: Double?
    let categoryId: String?
    let receiptScanId: String?
    let suggestedAccountId: String?
    let suggestedCategoryId: String?

    enum CodingKeys: String, CodingKey {
        case merchantName = "merchant_name"
        case purchaseDate = "purchase_date"
        case totalAmount = "total_amount"
        case totalAmountRub = "total_amount_rub"
        case currency
        case categoryHint = "category_hint"
        case summary, confidence
        case categoryId = "category_id"
        case receiptScanId = "receipt_scan_id"
        case suggestedAccountId = "suggested_account_id"
        case suggestedCategoryId = "suggested_category_id"
    }
}

struct FinalizeReceiptResponse: Decodable {
    let ok: Bool
    let receiptScanId: String?
    let duplicate: Bool?

    enum CodingKeys: String, CodingKey {
        case ok
        case receiptScanId = "receipt_scan_id"
        case duplicate
    }
}

// MARK: - Camera View

struct CameraView: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            }
            // Don't call picker.dismiss() — SwiftUI's showCamera=false handles it.
            // Explicit dismiss causes race condition that closes parent sheet too.
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            // Don't call picker.dismiss() — let SwiftUI handle via onCancel → showCamera=false
            onCancel()
        }
    }
}
