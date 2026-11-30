import AVFoundation
import SwiftUI
import VisionKit

/// The live camera of «Пересчёт цен»: VisionKit's text scanner, reporting
/// every line of text in view with its box. The prices are picked out of
/// it by `PriceTagReader`; this view draws nothing over the picture.
struct PriceScanCamera: UIViewControllerRepresentable {
    /// Off while a sheet covers the camera (saves battery, keeps the
    /// picture still behind the form).
    var isScanning: Bool
    let onItems: @MainActor ([PriceScanRawItem]) -> Void

    /// The device can scan text live (A12 and later — every iOS 18 phone,
    /// but not the simulator).
    static var isSupported: Bool { DataScannerViewController.isSupported }

    func makeCoordinator() -> Coordinator { Coordinator(onItems: onItems) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.text()],
            qualityLevel: .balanced,
            recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: true,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: false,
            isHighlightingEnabled: false
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onItems = onItems
        if isScanning {
            context.coordinator.start(scanner)
        } else if scanner.isScanning {
            scanner.stopScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
        PriceScanTorch.set(false)
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onItems: @MainActor ([PriceScanRawItem]) -> Void
        private var startAttempts = 0

        init(onItems: @escaping @MainActor ([PriceScanRawItem]) -> Void) {
            self.onItems = onItems
        }

        /// The scanner refuses to start before its view is on screen — try
        /// again a moment later, a few times.
        func start(_ scanner: DataScannerViewController) {
            guard !scanner.isScanning else { return }
            do {
                try scanner.startScanning()
                startAttempts = 0
            } catch {
                guard startAttempts < 5 else { return }
                startAttempts += 1
                Task { @MainActor [weak self, weak scanner] in
                    try? await Task.sleep(for: .milliseconds(300))
                    guard let self, let scanner else { return }
                    self.start(scanner)
                }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            publish(allItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            publish(allItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            publish(allItems)
        }

        private func publish(_ items: [RecognizedItem]) {
            let raw = items.compactMap { item -> PriceScanRawItem? in
                guard case .text(let text) = item else { return nil }
                let b = item.bounds
                let xs = [b.topLeft.x, b.topRight.x, b.bottomLeft.x, b.bottomRight.x]
                let ys = [b.topLeft.y, b.topRight.y, b.bottomLeft.y, b.bottomRight.y]
                guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
                return PriceScanRawItem(
                    id: item.id.uuidString,
                    text: text.transcript,
                    rect: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                )
            }
            onItems(raw)
        }
    }
}

/// The back camera's flashlight — for dim shelves.
enum PriceScanTorch {
    static var isAvailable: Bool {
        AVCaptureDevice.default(for: .video)?.hasTorch == true
    }

    static func set(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        if on, device.isTorchModeSupported(.on) {
            try? device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
        } else {
            device.torchMode = .off
        }
        device.unlockForConfiguration()
    }
}
