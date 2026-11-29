import SwiftUI

/// Empty state of a list or screen: Аки (the app's mascot, Vladimir's
/// decision on the UX audit, 2026-11-29 — instead of a generic symbol),
/// title, description and an optional primary action, in the system
/// `ContentUnavailableView` layout.
///
/// Source-compatible with the symbol-only version: `systemImage` still
/// names the subject, and Аки's mood follows from it unless `mood` says
/// otherwise (`EmptyStateView.mood(for:)`).
struct EmptyStateView: View {
    let title: String
    let systemImage: String
    var description: String?
    var actionTitle: String?
    /// Аки's face; nil picks one from `systemImage`.
    var mood: AkiMood?
    var action: (() -> Void)?

    init(
        title: String,
        systemImage: String,
        description: String? = nil,
        actionTitle: String? = nil,
        mood: AkiMood? = nil,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.actionTitle = actionTitle
        self.mood = mood
        self.action = action
    }

    var body: some View {
        ContentUnavailableView {
            VStack(spacing: 12) {
                AkiEmptyStateMascot(mood: mood ?? Self.mood(for: systemImage))
                Text(title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            // VoiceOver: the title (Аки is decoration).
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        } description: {
            if let description {
                Text(description)
            }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.akifiPrimary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Аки's mood for an empty state about `systemImage` — pure,
    /// unit-tested. Nothing found: he peeks; a goal or a challenge to start:
    /// glad / fired up; a problem: worried; nothing yet to do or remind:
    /// asleep; otherwise calm.
    static func mood(for systemImage: String) -> AkiMood {
        let name = systemImage.lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { name.contains($0) } }
        if has("magnifyingglass", "tray", "doc.text.magnifyingglass") { return .peek }
        if has("exclamationmark", "wifi.slash", "xmark.octagon", "bolt.horizontal") { return .worried }
        if has("target", "star", "gift", "sparkles", "trophy") { return .happy }
        if has("flag", "flame") { return .fire }
        if has("bell", "clock", "calendar", "moon") { return .sleepy }
        return .calm
    }
}

/// Аки in an empty state: about the size of a large symbol, growing with
/// Dynamic Type up to a cap. He comes in with a small rise once (no loop —
/// an empty state can stay on screen for long); Reduce Motion: a fade.
struct AkiEmptyStateMascot: View {
    let mood: AkiMood

    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    /// Big enough to read the face, small enough to leave the text room
    /// at accessibility sizes.
    static let maxSize: CGFloat = 150

    var body: some View {
        AkiMascotView(mood: mood)
            .frame(width: min(size, Self.maxSize), height: min(size, Self.maxSize))
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.85, anchor: .bottom)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .accessibilityHidden(true)
            .onAppear {
                withAkifiMotion(.reveal, reduceMotion: reduceMotion) { shown = true }
            }
    }
}
