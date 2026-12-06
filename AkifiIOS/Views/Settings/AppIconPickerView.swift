import SwiftUI
import UIKit

/// Settings → «Значок приложения»: the standard icon or the New Year one.
/// iOS confirms the change with its own alert — there is no silent way.
struct AppIconPickerView: View {
    @State private var current = AppIconChoice(alternateIconName: UIApplication.shared.alternateIconName)
    @State private var failed = false
    @AppStorage(AppIconRow.storageKey) private var stored = AppIconChoice(alternateIconName: nil).rawValue

    var body: some View {
        List {
            Section {
                ForEach(AppIconChoice.allCases) { choice in
                    Button {
                        select(choice)
                    } label: {
                        HStack(spacing: 14) {
                            AppIconPreview(choice: choice, size: 60)
                            Text(choice.title)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if choice == current {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.accent)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(choice == current ? .isSelected : [])
                }
            } footer: {
                Text(String(localized: "settings.appIcon.footer"))
            }
        }
        .navigationTitle(String(localized: "settings.appIcon"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { stored = current.rawValue }
        .alert(String(localized: "settings.appIcon.error"), isPresented: $failed) {
            Button(String(localized: "common.ok"), role: .cancel) {}
        }
    }

    private func select(_ choice: AppIconChoice) {
        guard choice != current, UIApplication.shared.supportsAlternateIcons else { return }
        HapticManager.play(.selection)
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(choice.alternateIconName())
                current = choice
                stored = choice.rawValue
            } catch {
                failed = true
            }
        }
    }
}

/// The icon's picture with the Home Screen's corner shape.
struct AppIconPreview: View {
    let choice: AppIconChoice
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Image(choice.previewAsset)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// The Settings row; shows the icon in use (kept by the picker; until
/// the picker opens, the primary one).
struct AppIconRow: View {
    static let storageKey = "settings.appIcon"

    @AppStorage(storageKey) private var stored = AppIconChoice(alternateIconName: nil).rawValue

    var body: some View {
        NavigationLink {
            AppIconPickerView()
        } label: {
            SettingsRow(
                icon: "app.gift.fill",
                color: .red,
                title: String(localized: "settings.appIcon"),
                value: (AppIconChoice(rawValue: stored) ?? AppIconChoice(alternateIconName: nil)).title
            )
        }
    }
}
