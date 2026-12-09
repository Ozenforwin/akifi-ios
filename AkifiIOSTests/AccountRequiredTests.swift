import XCTest
import Supabase
@testable import AkifiIOS

/// Every operation belongs to an account (prod, 2026-12-09: 175 rows saved
/// «без счёта» were in no balance — 309 585 ₽ on screen, 65 683 ₽ in fact).
/// `CreateTransactionInput.account_id` is non-optional; the server refuses a
/// row without one (`trg_transactions_account_required`).
final class AccountRequiredTests: XCTestCase {

    private func input(account: String) -> CreateTransactionInput {
        CreateTransactionInput(
            user_id: "u", account_id: account, amount: 100, currency: "RUB",
            type: "expense", date: "2026-12-09T10:00:00",
            description: nil, category_id: nil, merchant_name: nil
        )
    }

    /// The INSERT payload always names the account.
    func test_payloadAlwaysCarriesTheAccount() throws {
        let data = try JSONEncoder().encode(input(account: "acc-1"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["account_id"] as? String, "acc-1")
    }

    /// A create queued by a build before 1.6.5 without an account still
    /// decodes: the queue file loads as a whole (one bad entry must not drop
    /// the others) and the server then refuses that row.
    func test_legacyQueuedCreateWithoutAccount_decodes() throws {
        let legacy = Data("""
        {"user_id":"u","amount":100,"currency":"RUB","type":"expense","date":"2026-12-09T10:00:00"}
        """.utf8)
        let decoded = try JSONDecoder().decode(CreateTransactionInput.self, from: legacy)
        XCTAssertEqual(decoded.account_id, "")

        let roundTrip = try JSONDecoder().decode(
            CreateTransactionInput.self, from: JSONEncoder().encode(input(account: "acc-2")))
        XCTAssertEqual(roundTrip.account_id, "acc-2")
    }

    /// The server's refusal reads as «Выберите счёт», not a raw Postgres text.
    func test_serverRefusal_readsAsChooseAnAccount() {
        let refusal = PostgrestError(code: "23502", message: "account_required: a transaction must belong to an account")
        XCTAssertEqual(FormErrorMessage.text(for: refusal), String(localized: "tx.account.required"))
        // Another NOT NULL violation keeps its own text.
        let other = PostgrestError(code: "23502", message: "null value in column \"type\" violates not-null constraint")
        XCTAssertEqual(FormErrorMessage.text(for: other), other.localizedDescription)
    }
}
