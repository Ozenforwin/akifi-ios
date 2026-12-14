import SwiftUI
import UniformTypeIdentifiers

/// Settings → «Где хранятся финансы», for a person who keeps them on this
/// iPhone: a copy, bringing one back, moving to the server.
struct FinanceStorageView: View {
    @Environment(AppViewModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var copies = FinanceCopies.shared
    @State private var document: FinanceCopyDocument?
    @State private var isExporting = false
    @State private var isMaking = false
    @State private var isPickingFolder = false
    @State private var isRestoring = false
    @State private var isMoving = false
    @State private var isStoppingCopies = false
    @State private var error: String?

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 32

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "iphone")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: iconSize * 2.1, height: iconSize * 2.1)
                        .background(Color.accent.gradient, in: Circle())
                        .accessibilityHidden(true)
                    Text(String(localized: "financeStorage.device.title"))
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(String(localized: "financeStorage.device.body"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section {
                Button {
                    if copies.folderName == nil { isPickingFolder = true } else { isStoppingCopies = true }
                } label: {
                    SettingsRow(
                        icon: "arrow.triangle.2.circlepath.icloud.fill", color: .blue,
                        title: String(localized: "financeStorage.copy.auto"),
                        value: copies.folderName ?? String(localized: "financeStorage.copy.off")
                    )
                }
                Button { Task { await export() } } label: {
                    SettingsRow(icon: "square.and.arrow.up", color: .green, title: String(localized: "financeStorage.copy.save"))
                }
                .disabled(isMaking)
                Button { isRestoring = true } label: {
                    SettingsRow(icon: "arrow.counterclockwise", color: .orange, title: String(localized: "financeStorage.copy.restore"))
                }
            } header: {
                Text(String(localized: "financeStorage.copy.header"))
            } footer: {
                Text(copyStatus)
            }

            Section {
                Button { isMoving = true } label: {
                    SettingsRow(icon: "icloud.and.arrow.up.fill", color: .indigo, title: String(localized: "financeStorage.move"))
                }
            } footer: {
                Text(String(localized: "financeStorage.move.footer"))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(String(localized: "financeStorage.title"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { copies.load() }
        .fileExporter(
            isPresented: $isExporting, document: document, contentType: .json,
            defaultFilename: FinanceCopies.fileName(Date())
        ) { result in
            document = nil
            switch result {
            case .success: HapticManager.success()
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        // Two importers on one view: the second never opens.
        .background {
            Color.clear.fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
                guard case .success(let folder) = result else { return }
                Task { await copies.keep(in: folder) }
            }
        }
        .modifier(FinanceRestore(isPresented: $isRestoring) {
            await app.dataStore.loadAll()
        })
        .confirmationDialog(
            String(localized: "financeStorage.copy.auto"), isPresented: $isStoppingCopies, titleVisibility: .visible
        ) {
            Button(String(localized: "financeStorage.copy.changeFolder")) { isPickingFolder = true }
            Button(String(localized: "financeStorage.copy.turnOff"), role: .destructive) { copies.stopKeeping() }
            Button(String(localized: "common.cancel"), role: .cancel) {}
        }
        .sheet(isPresented: $isMoving) {
            FinanceConsentView(feature: .settings) {
                isMoving = false
                dismiss()
            }
        }
        .alert(String(localized: "common.error"), isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(String(localized: "common.ok")) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private var copyStatus: String {
        if copies.folderIsLost { return String(localized: "financeStorage.copy.lost") }
        if copies.folderIsHere { return String(localized: "financeStorage.copy.here") }
        if let date = copies.lastCopy {
            return String(format: String(localized: "financeStorage.copy.last"), AppDateFormatters.displayDateTime.string(from: date))
        }
        return String(localized: "financeStorage.copy.none")
    }

    private func export() async {
        isMaking = true
        defer { isMaking = false }
        do {
            document = FinanceCopyDocument(data: try await FinanceCopies.make())
            isExporting = true
        } catch {
            self.error = FormErrorMessage.text(for: error)
        }
    }
}

/// «Восстановить из копии»: pick the file, see what is in it, agree.
struct FinanceRestore: ViewModifier {
    @Binding var isPresented: Bool
    let onDone: () async -> Void

    @State private var contents: LocalFinanceBackup.Contents?
    @State private var error: String?

    init(isPresented: Binding<Bool>, onDone: @escaping () async -> Void) {
        _isPresented = isPresented
        self.onDone = onDone
    }

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.json]) { result in
                Task { await read(result) }
            }
            .alert(
                String(localized: "financeStorage.restore.title"),
                isPresented: .init(get: { contents != nil }, set: { if !$0 { contents = nil } }),
                presenting: contents
            ) { found in
                Button(String(localized: "common.cancel"), role: .cancel) {}
                Button(String(localized: "financeStorage.restore.replace"), role: .destructive) {
                    Task { await restore(found) }
                }
            } message: { found in
                Text(String(
                    format: String(localized: "financeStorage.restore.message"),
                    AppDateFormatters.displayDate.string(from: found.summary.created ?? Date()),
                    found.summary.accounts, found.summary.transactions
                ))
            }
            .alert(String(localized: "common.error"), isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(String(localized: "common.ok")) { error = nil }
            } message: {
                Text(error ?? "")
            }
    }

    private func read(_ result: Result<URL, Error>) async {
        do {
            contents = try await FinanceCopies.read(try result.get())
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func restore(_ found: LocalFinanceBackup.Contents) async {
        do {
            try await FinanceCopies.restore(found)
            HapticManager.success()
            await onDone()
        } catch {
            HapticManager.error()
            self.error = FormErrorMessage.text(for: error)
        }
    }
}
