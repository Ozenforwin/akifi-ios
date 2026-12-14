import XCTest
@testable import AkifiIOS

final class BetaAccessTests: XCTestCase {
    private let owner = "2ebaaa87-1e23-46f7-a66e-c85d2bb8227c"

    func testOwnerSeesBeta() {
        XCTAssertTrue(BetaAccess.isAllowed(userId: owner))
        // `UUID.uuidString` is uppercase; the list is lowercase.
        XCTAssertTrue(BetaAccess.isAllowed(userId: owner.uppercased()))
    }

    func testEveryoneElseDoesNot() {
        XCTAssertFalse(BetaAccess.isAllowed(userId: UUID().uuidString))
    }

    func testSignedOutDoesNot() {
        XCTAssertFalse(BetaAccess.isAllowed(userId: nil))
    }

    private func actions(_ types: [AssistantActionType]) -> [AssistantAction] {
        types.map { AssistantAction(type: $0, label: $0.rawValue, payload: nil) }
    }

    func testAssistantHidesSavingsButtonsFromEveryoneElse() {
        let all = actions([.createTransaction, .savingsContribute, .createSavingsGoal, .openSavings, .editBudget])
        let shown = BetaAccess.assistantActions(all, userId: UUID().uuidString)?.map(\.type)
        XCTAssertEqual(shown, [.createTransaction, .editBudget])
    }

    func testAssistantKeepsSavingsButtonsForOwner() {
        let all = actions([.savingsContribute, .createSavingsGoal, .createTransaction])
        let shown = BetaAccess.assistantActions(all, userId: owner)?.map(\.type)
        XCTAssertEqual(shown, [.savingsContribute, .createSavingsGoal, .createTransaction])
    }

    func testAssistantWithoutButtonsStaysWithout() {
        XCTAssertNil(BetaAccess.assistantActions(nil, userId: UUID().uuidString))
    }
}
