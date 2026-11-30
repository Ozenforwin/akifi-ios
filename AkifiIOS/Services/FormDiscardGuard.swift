import Foundation

/// When closing a form has to ask «Отменить изменения?»: the form's values
/// differ from what it opened with (prefill included). Until the form has
/// captured its opening values there is nothing to lose.
enum FormDiscardGuard {
    static func isDirty<Snapshot: Equatable>(baseline: Snapshot?, current: Snapshot) -> Bool {
        guard let baseline else { return false }
        return baseline != current
    }
}
