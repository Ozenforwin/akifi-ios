import SwiftUI
import UIKit
import PhotosUI
import AVFoundation

struct ReceiptScannerView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onComplete: () async -> Void

    @State private var model: ReceiptScanViewModel
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showDiscardConfirm = false
    /// «Пересчитать цены камерой»: the live price camera, from the same
    /// place the receipt camera is.
    @State private var showPriceScan = false

    init(model: ReceiptScanViewModel = ReceiptScanViewModel(), onComplete: @escaping () async -> Void) {
        _model = State(initialValue: model)
        self.onComplete = onComplete
    }

    private var dataStore: DataStore { appViewModel.dataStore }

    /// A parsed receipt is work the user would lose: closing asks first.
    private var hasParsedReceipt: Bool { model.phase == .result }

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .capture:
                    captureView
                case .analyzing:
                    ReceiptAnalyzingView(model: model)
                case .result:
                    ReceiptResultView(model: model) {
                        await onComplete()
                        dismiss()
                    }
                }
            }
            .transition(.opacity)
            .animation(.easeInOut(duration: reduceMotion ? 0.2 : 0.3), value: model.phase)
            .navigationTitle(String(localized: "receipt.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) {
                        if hasParsedReceipt { showDiscardConfirm = true } else { close() }
                    }
                    .confirmationDialog(
                        String(localized: "form.discard.title"),
                        isPresented: $showDiscardConfirm,
                        titleVisibility: .visible
                    ) {
                        Button(String(localized: "form.discard.confirm"), role: .destructive) { close() }
                        Button(String(localized: "form.discard.keepEditing"), role: .cancel) {}
                    }
                }
            }
        }
        // A swipe down no longer throws away a recognised receipt.
        .interactiveDismissDisabled(hasParsedReceipt)
        .onChange(of: selectedPhoto) {
            Task { await loadSelectedPhoto() }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraView(
                onCapture: { image in
                    showCamera = false
                    model.start(image, context: scanContext)
                },
                onCancel: {
                    showCamera = false
                }
            )
        }
        .onDisappear { model.cancel() }
    }

    private func close() {
        model.cancel()
        dismiss()
    }

    /// What the scan needs to know about the user.
    private var scanContext: ReceiptScanViewModel.Context {
        let accounts = dataStore.accounts
        return ReceiptScanViewModel.Context(
            fallbackCurrency: appViewModel.currencyManager.selectedCurrency,
            categoryIds: Set(dataStore.displayCategories.filter { $0.type == .expense }.map(\.id)),
            accountIds: Set(accounts.map(\.id)),
            defaultAccountId: accounts.first(where: { $0.isPrimary })?.id ?? accounts.first?.id
        )
    }

    // MARK: - Capture View

    private var captureView: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "doc.text.viewfinder")
                .font(.largeTitle)
                .imageScale(.large)
                .foregroundStyle(Color.accent)
                .accessibilityHidden(true)

            Text(String(localized: "receipt.instruction"))
                .font(.headline)
                .multilineTextAlignment(.center)

            Text(String(localized: "receipt.instructionDetail"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            Spacer()

            VStack(spacing: 12) {
                Button {
                    openCamera()
                } label: {
                    Label(String(localized: "receipt.takePhoto"), systemImage: "camera.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)

                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label(String(localized: "receipt.fromGallery"), systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiSecondary)

                Button {
                    AnalyticsService.logEvent("price_scan_opened", params: ["source": "receipt"])
                    showPriceScan = true
                } label: {
                    Label(String(localized: "priceScan.entry.button"), systemImage: "dollarsign.arrow.circlepath")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .tint(Color.accent)
            }
            .controlSize(.large)
            .padding(.horizontal)

            if let error = model.captureError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
            }
        }
        .padding(.bottom, 40)
        .fullScreenCover(isPresented: $showPriceScan) {
            PriceScanView()
        }
    }

    // MARK: - Camera

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            model.captureError = String(localized: "receipt.cameraUnavailable")
            return
        }

        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            showCamera = true
        case .notDetermined:
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                if granted { showCamera = true }
                else { model.captureError = String(localized: "receipt.cameraPermissionDenied") }
            }
        case .denied, .restricted:
            model.captureError = String(localized: "receipt.cameraPermissionDenied")
        @unknown default:
            showCamera = true
        }
    }

    // MARK: - Logic

    private func loadSelectedPhoto() async {
        guard let item = selectedPhoto else { return }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            model.captureError = String(localized: "receipt.loadError")
            return
        }
        selectedPhoto = nil
        model.start(image, context: scanContext)
    }
}

// MARK: - Camera View

struct CameraView: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            }
            // Don't call picker.dismiss() — SwiftUI's showCamera=false handles it.
            // Explicit dismiss causes race condition that closes parent sheet too.
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            // Don't call picker.dismiss() — let SwiftUI handle via onCancel → showCamera=false
            onCancel()
        }
    }
}
