import SwiftUI

struct AISettingsView: View {
    @State private var model: AISettingsViewModel
    @State private var showSavedToast = false
    @State private var confirmRevoke = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AISettingsViewModel? = nil) {
        _model = State(initialValue: model ?? AISettingsViewModel())
    }

    var body: some View {
        Form {
            if model.loadState == .failed {
                Section {
                    Label(String(localized: "ai.settings.loadFailed"), systemImage: "exclamationmark.icloud")
                        .foregroundStyle(.secondary)
                    Button(String(localized: "assistant.retry")) {
                        Task { await model.load() }
                    }
                }
            }

            Group {
                toneSection
                digestSection
                quietHoursSection
            }
            // Nothing to edit until the server's values are here — defaults
            // must never overwrite settings we couldn't read.
            .disabled(!model.isEditable)

            consentSection
        }
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "ai.settings.title"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            // A reload over values on screen; the first load is the skeleton.
            if model.loadState == .loading && !model.showsSkeleton {
                ProgressView()
            }
        }
        // "Saved" / error toast: a small glass capsule under the bar (1.6 banners).
        .overlay(alignment: .top) {
            if showSavedToast {
                Label(String(localized: "common.saved"), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.income)
                    .fixedSize()
                    .akifiGlassBanner()
                    .padding(.top, 8)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            } else if let error = model.saveError {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.expense)
                    .akifiGlassBanner()
                    .padding(.top, 8)
                    .padding(.horizontal)
                    .transition(.opacity)
            }
        }
        .onChange(of: model.savedCount) {
            HapticManager.success()
            withAnimation(reduceMotion ? nil : .default) { showSavedToast = true }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(reduceMotion ? nil : .default) { showSavedToast = false }
            }
        }
        .onChange(of: model.saveError) {
            if model.saveError != nil { HapticManager.error() }
        }
        .confirmationDialog(
            String(localized: "ai.consent.revoke.title"),
            isPresented: $confirmRevoke,
            titleVisibility: .visible
        ) {
            Button(String(localized: "ai.consent.revoke.confirm"), role: .destructive) {
                model.revokeConsent()
                HapticManager.medium()
            }
            Button(String(localized: "common.cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "ai.consent.revoke.message"))
        }
        .task {
            model.refreshConsent()
            await model.load()
        }
    }

    // MARK: - Sections

    private var toneSection: some View {
        Section {
            ForEach(AITone.allCases, id: \.self) { tone in
                Button {
                    HapticManager.selection()
                    model.setTone(tone)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tone.displayName)
                                .foregroundStyle(.primary)
                            Text(tone.description)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.isEditable && model.settings.tone == tone {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.isEditable && model.settings.tone == tone ? .isSelected : [])
                // Placeholders until the server's values are in: the
                // defaults must not read as the user's (headers stay).
                .akifiSkeleton(model.showsSkeleton)
            }
        } header: {
            Text(String(localized: "ai.section.tone"))
        }
    }

    private var digestSection: some View {
        Section {
            // The binding saves on the user's tap only — not on the value
            // loaded from the server (the old onChange did both).
            Toggle(String(localized: "ai.weeklyDigest"), isOn: Binding(
                get: { model.settings.digestOptIn },
                set: { model.setDigest($0) }
            ))
            .akifiSkeleton(model.showsSkeleton)
        } header: {
            Text(String(localized: "ai.section.digest"))
        } footer: {
            Text(String(localized: "ai.digestDescription"))
        }
    }

    private var quietHoursSection: some View {
        Section {
            Toggle(String(localized: "ai.quietHours"), isOn: Binding(
                get: { model.quietHoursEnabled },
                set: { model.setQuietHours($0) }
            ))
            .akifiSkeleton(model.showsSkeleton)

            if model.quietHoursEnabled {
                Picker(String(localized: "ai.quietHours.start"), selection: Binding(
                    get: { model.settings.quietHoursStart ?? 23 },
                    set: { model.setQuietHoursStart($0) }
                )) {
                    ForEach(0..<24) { hour in
                        Text("\(hour):00").tag(hour)
                    }
                }

                Picker(String(localized: "ai.quietHours.end"), selection: Binding(
                    get: { model.settings.quietHoursEnd ?? 8 },
                    set: { model.setQuietHoursEnd($0) }
                )) {
                    ForEach(0..<24) { hour in
                        Text("\(hour):00").tag(hour)
                    }
                }
            }
        } header: {
            Text(String(localized: "ai.section.quietHours"))
        } footer: {
            Text(String(localized: "ai.quietHoursDescription"))
        }
    }

    /// R8: what the user agreed to, and the way to take it back.
    private var consentSection: some View {
        Section {
            if model.hasConsent {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "ai.consent.given"))
                    if let date = model.consentDate {
                        Text(AppDateFormatters.dayMonthYear.string(from: date))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Button(String(localized: "ai.consent.revoke"), role: .destructive) {
                    confirmRevoke = true
                }
            } else {
                Text(String(localized: "ai.consent.none"))
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(String(localized: "ai.section.consent"))
        } footer: {
            Text(String(localized: "ai.consent.footer \(AIConsentStore.providers.formatted(.list(type: .and)))"))
        }
    }
}
