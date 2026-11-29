import SwiftUI

/// The edit form for an operation opened from Analytics / Reports — the
/// same routing as the Operations list (`TransactionsTabView`): an
/// auto-transfer leg is edited through its main expense (M2), a transfer in
/// `TransferFormView`, everything else in `TransactionFormView`; saving
/// reloads the store like every other form.
struct TransactionEditSheet: View {
    @Environment(AppViewModel.self) private var appViewModel
    let transaction: Transaction

    private var dataStore: DataStore { appViewModel.dataStore }

    var body: some View {
        if transaction.isAutoTransferLeg, let main = dataStore.mainExpense(forAutoTransferLeg: transaction) {
            TransactionFormView(
                categories: dataStore.displayCategories,
                accounts: dataStore.accounts,
                editingTransaction: main
            ) {
                await dataStore.loadAll()
            }
        } else if transaction.isTransfer {
            TransferFormView(
                accounts: dataStore.accounts,
                editingTransaction: transaction
            ) {
                await dataStore.loadAll()
            }
        } else {
            TransactionFormView(
                categories: dataStore.displayCategories,
                accounts: dataStore.accounts,
                editingTransaction: transaction
            ) {
                await dataStore.loadAll()
            }
        }
    }
}
