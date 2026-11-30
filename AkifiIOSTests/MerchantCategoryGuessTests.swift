import XCTest
@testable import AkifiIOS

/// A Wallet merchant never filed before gets the category its kind of place
/// means (device feedback 2026-11-29: «Lotte Mart Da Nang» → «Без категории»).
final class MerchantCategoryGuessTests: XCTestCase {

    private func category(_ id: String, _ name: String, _ icon: String = "🏷", _ type: CategoryType = .expense) -> AkifiIOS.Category {
        AkifiIOS.Category(id: id, userId: QE.me, accountId: nil, name: name, icon: icon, color: "#000000",
                          type: type, isActive: true, createdAt: "2026-01-01T00:00:00Z")
    }

    /// The set a new account starts with (prod, 2026-11-29).
    private var starterSet: [AkifiIOS.Category] {
        [
            category("transport", "Транспорт", "🚗"), category("utilities", "Коммуналка", "💡"),
            category("fun", "Развлечения", "🎬"), category("health", "Здоровье", "💊"),
            category("other", "Другое", "📦"), category("home", "Жильё", "🏠"),
            category("food", "Еда", "🍔"), category("study", "Образование", "📚"),
            category("shopping", "Покупки", "🛍️"),
        ]
    }

    func testTheMerchantsNameTellsTheKindOfPlace() {
        let cases: [(String, MerchantCategoryGuess.Kind?)] = [
            ("Lotte Mart Da Nang", .groceries),
            ("WinMart+ Hai Chau", .groceries),
            ("Bách Hóa Xanh", .groceries),
            ("Circle K", .groceries),
            ("7-Eleven", .groceries),
            ("Пятёрочка", .groceries),
            ("Highlands Coffee", .cafe),
            ("Phúc Long Coffee & Tea", .cafe),
            ("Coffee Mart", .cafe),               // a café first
            ("GrabFood", .cafe),                  // food, not a ride
            ("Grab", .transport),
            ("Xanh SM", .transport),
            ("Smart Parking", .transport),        // «smart» is not a mart
            ("Pharmacity", .pharmacy),
            ("Nhà thuốc Long Châu", .pharmacy),
            ("Apple.com/bill", .subscriptions),
            ("Netflix.com", .subscriptions),
            ("Nguyen Van A", nil),
            ("", nil),
            (" ", nil),
        ]
        for (merchant, kind) in cases {
            XCTAssertEqual(MerchantCategoryGuess.kind(of: merchant), kind, merchant)
        }
        XCTAssertNil(MerchantCategoryGuess.kind(of: nil))
    }

    func testTheKindPicksTheUsersOwnCategory() {
        // Vladimir's set: «Продукты» beats a broad «Еда».
        let mine = [category("cafe", "Кафе", "🍽️"), category("food", "Еда", "🍔"), category("groceries", "Продукты", "🛒"),
                    category("taxi", "Такси", "🚕")]
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Lotte Mart Da Nang", categories: mine), "groceries")
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Highlands Coffee", categories: mine), "cafe")
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Grab", categories: mine), "taxi")

        // The starter set has no «Продукты»: a supermarket is «Еда», a café too.
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Lotte Mart", categories: starterSet), "food")
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Starbucks", categories: starterSet), "food")
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Grab", categories: starterSet), "transport")
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Pharmacity", categories: starterSet), "health")
        // No subscriptions category: nothing is forced.
        XCTAssertNil(MerchantCategoryGuess.categoryId(merchant: "Netflix", categories: starterSet))
    }

    func testANameThatMeansSomethingElseIsNotTaken() {
        // «Еда в кафе» is not where groceries go; «Cards» is not a car.
        let set = [category("eatout", "Еда в кафе", "🍽️"), category("cards", "Cards", "💳")]
        XCTAssertNil(MerchantCategoryGuess.categoryId(merchant: "Lotte Mart", categories: set))
        XCTAssertNil(MerchantCategoryGuess.categoryId(merchant: "Shell", categories: set))
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Starbucks", categories: set), "eatout")
    }

    func testTheIconSpeaksWhenTheNameDoesNot() {
        let set = [category("weekly", "Закупка на неделю", "🛒"), category("misc", "Всякое", "🚌")]
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Lotte Mart", categories: set), "weekly")
        XCTAssertEqual(MerchantCategoryGuess.categoryId(merchant: "Grab", categories: set), "misc")
    }

    func testIncomeCategoriesAreNeverPicked() {
        let set = [category("food-income", "Продукты", "🛒", .income)]
        XCTAssertNil(MerchantCategoryGuess.categoryId(merchant: "Lotte Mart", categories: set))
    }
}
