import SwiftUI

/// «Записано: Кофе 300 ₽ · Отменить» / «Удалено: Кафе 300 ₽ · Отменить» —
/// the small glass banner of `UndoToastCenter`. Its timer lives in the
/// center (longer with VoiceOver on); the banner only shows the toast and
/// announces it.
struct UndoToastView: View {
    let toast: UndoToastSchedule.Toast
    let onUndo: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            Text(toast.text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if toast.offersUndo {
                Button {
                    HapticManager.light()
                    onUndo()
                } label: {
                    Text(String(localized: "common.undo"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accent)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: toast.kind == .deleted ? "toast.deleted.undo.hint" : "quickEntry.toast.undo.hint"))
            }
        }
        .akifiGlassBanner(contentInsets: EdgeInsets(
            top: toast.offersUndo ? 0 : 10, leading: 16,
            bottom: toast.offersUndo ? 0 : 10, trailing: toast.offersUndo ? 8 : 16
        ))
        .accessibilityElement(children: .contain)
        .transition(Self.transition(reduceMotion: reduceMotion))
        .onAppear {
            AccessibilityNotification.Announcement(toast.text).post()
        }
    }

    private var icon: String {
        toast.kind == .deleted ? "trash.circle.fill" : "checkmark.circle.fill"
    }

    private var iconColor: Color {
        toast.kind == .deleted ? .secondary : Color.income
    }

    /// Slides in from the top; only fades with Reduce Motion.
    static func transition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }
}

extension View {
    /// Shows the undo toast over this screen while it is the front one — a
    /// sheet that stays open after a save (the Apple Pay inbox), which would
    /// otherwise cover the shell's toast.
    func undoToastHost() -> some View {
        modifier(UndoToastHostModifier())
    }
}

private struct UndoToastHostModifier: ViewModifier {
    @State private var hostId = UUID()

    func body(content: Content) -> some View {
        let center = UndoToastCenter.shared
        let toast = center.toast(for: hostId)
        content
            .overlay(alignment: .top) {
                if let toast {
                    UndoToastView(toast: toast) { center.undo(toast.id) }
                        .id(toast.id)
                        .padding(.top, 8)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: toast)
            .onAppear { center.addHost(hostId) }
            .onDisappear { center.removeHost(hostId) }
    }
}
