import Foundation
import Supabase

/// The receipt scanner's server calls — a protocol so the UI harness and
/// tests answer without a network.
protocol ReceiptScanBackend: Sendable {
    /// `analyze-receipt` with the photo (no operation is created).
    func analyze(jpeg: Data) async throws -> AnalyzeReceiptResponse
    /// `finalize-receipt` in link mode.
    func finalize(_ request: FinalizeReceiptRequest) async throws -> FinalizeReceiptResponse
}

/// Why a scan failed, worded for the user.
enum ReceiptScanError: LocalizedError, Equatable {
    case dailyLimit
    case unreadable
    case offline
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .dailyLimit: String(localized: "receipt.error.dailyLimit")
        case .unreadable: String(localized: "receipt.error.unreadable")
        case .offline: String(localized: "receipt.error.offline")
        case .server: String(localized: "receipt.error.server")
        }
    }
}

struct ReceiptScanRepository: ReceiptScanBackend {
    /// The server reads the photo with OpenAI for up to 30 s
    /// (`OPENAI_RECEIPT_TIMEOUT_MS`); leave room for the upload.
    static let analyzeTimeout: TimeInterval = 45

    func analyze(jpeg: Data) async throws -> AnalyzeReceiptResponse {
        // The photo stays here too; the total is read on the phone.
        guard !FinanceStorage.shared.isOnDevice else { throw FinanceStorageError.onDevice }
        let session = try await SupabaseManager.shared.currentSession()

        let boundary = UUID().uuidString
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"receipt.jpg\"\r\n".utf8))
        body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpeg)
        body.append(Data("\r\n--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"create_transaction\"\r\n\r\n".utf8))
        body.append(Data("false".utf8))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: URL(string: "\(AppConstants.supabaseURL)/functions/v1/analyze-receipt")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(AppConstants.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = Self.analyzeTimeout

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where Self.isOffline(error) {
            throw ReceiptScanError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: break
        case 429: throw ReceiptScanError.dailyLimit
        case 422: throw ReceiptScanError.unreadable
        default:
            AppLogger.data.warning("analyze-receipt HTTP \(status)")
            throw ReceiptScanError.server(status)
        }
        let decoded = try JSONDecoder().decode(AnalyzeReceiptResponse.self, from: data)
        guard decoded.ok, decoded.analysis != nil else { throw ReceiptScanError.unreadable }
        return decoded
    }

    func finalize(_ payload: FinalizeReceiptRequest) async throws -> FinalizeReceiptResponse {
        try await SupabaseManager.shared.client.functions.invoke(
            "finalize-receipt",
            options: FunctionInvokeOptions(body: payload)
        )
    }

    /// The receipt an operation was made from, or nil. One row: by
    /// `transaction_id` (the only / first operation), else by
    /// `analysis.transaction_ids` (a later piece of a split receipt).
    func scan(forTransaction transactionId: String) async throws -> ReceiptScanRecord? {
        #if DEBUG
        if UIHarness.isEnabled { return UIHarnessReceipt.scan(forTransaction: transactionId) }
        #endif
        let client = SupabaseManager.shared.finances
        // bounded-fetch: one row by transaction id
        let direct: [ReceiptScanRecord] = try await client
            .from("receipt_scans")
            .select(ReceiptScanRecord.columns)
            .eq("transaction_id", value: transactionId)
            .order("created_at", ascending: false)
            .limit(1)
            .execute()
            .value
        if let row = direct.first { return row }
        // bounded-fetch: one row by transaction id (jsonb containment)
        let split: [ReceiptScanRecord] = try await client
            .from("receipt_scans")
            .select(ReceiptScanRecord.columns)
            .filter("analysis->transaction_ids", operator: "cs", value: "[\"\(transactionId.lowercased())\"]")
            .order("created_at", ascending: false)
            .limit(1)
            .execute()
            .value
        return split.first
    }

    private static func isOffline(_ error: URLError) -> Bool {
        [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
         .dataNotAllowed, .internationalRoamingOff, .timedOut].contains(error.code)
    }
}
