import SwiftUI
import UIKit

/// The receipt being read: the photo, large, with a light beam sweeping
/// down and the lines Apple Vision found lighting up as real boxes, top to
/// bottom; beside it Аки and a checklist of the scan's real stages.
/// Reduce Motion: no beam, the boxes fade in together.
struct ReceiptAnalyzingView: View {
    let model: ReceiptScanViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isDone: Bool { model.visibleStages.last == .done }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    ReceiptScanPhoto(
                        image: model.image,
                        lines: model.lines,
                        linesArrivedAt: model.linesArrivedAt,
                        reduceMotion: reduceMotion
                    )
                    .frame(maxHeight: proxy.size.height * (typeSize.isAccessibilitySize ? 0.38 : 0.55))
                    .frame(maxWidth: .infinity)

                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                    layout {
                        ReceiptThinkingAki(isDone: isDone, didFail: model.details.serverFailed, reduceMotion: reduceMotion)
                            .frame(width: typeSize.isAccessibilitySize ? 56 : 72, height: typeSize.isAccessibilitySize ? 56 : 72)
                        ReceiptStageChecklist(model: model, reduceMotion: reduceMotion)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(.systemGroupedBackground))
    }
}

// MARK: - Photo with the beam and Vision's boxes

/// The photo with Vision's lines drawn where they are on it.
struct ReceiptScanPhoto: View {
    let image: UIImage?
    let lines: [ReceiptTextLine]
    let linesArrivedAt: Date?
    let reduceMotion: Bool
    /// The beam runs while the receipt is being read.
    var isScanning = true

    /// The boxes light up over this long, top to bottom.
    static let revealDuration: TimeInterval = 1.1
    private static let beamPeriod: TimeInterval = 2.2

    var body: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .overlay { overlay }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .accessibilityElement()
                .accessibilityLabel(String(localized: "receipt.photo.accessibility"))
        } else {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .aspectRatio(0.75, contentMode: .fit)
                .overlay { ProgressView() }
                .accessibilityHidden(true)
        }
    }

    private var overlay: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !needsFrames)) { context in
            Canvas { canvas, size in
                let time = context.date
                drawBoxes(in: &canvas, size: size, now: time)
                if isScanning, !reduceMotion {
                    drawBeam(in: &canvas, size: size, now: time)
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// Frames are needed for the beam, and until every box is in.
    private var needsFrames: Bool {
        if isScanning, !reduceMotion { return true }
        guard let linesArrivedAt else { return false }
        return Date().timeIntervalSince(linesArrivedAt) < Self.revealDuration + 0.5
    }

    private func drawBoxes(in canvas: inout GraphicsContext, size: CGSize, now: Date) {
        guard let arrived = linesArrivedAt else { return }
        let since = now.timeIntervalSince(arrived)
        let accent = Color.accent
        for line in lines {
            // Reduce Motion: one crossfade for all; else each line when the
            // sweep reaches it.
            let start = reduceMotion ? 0 : Double(line.box.minY) * Self.revealDuration
            let alpha = min(1, max(0, (since - start) / (reduceMotion ? 0.3 : 0.18)))
            guard alpha > 0 else { continue }
            let rect = CGRect(
                x: line.box.minX * size.width - 2,
                y: line.box.minY * size.height - 1.5,
                width: line.box.width * size.width + 4,
                height: line.box.height * size.height + 3
            )
            let path = Path(roundedRect: rect, cornerRadius: min(4, rect.height / 3))
            canvas.fill(path, with: .color(accent.opacity(0.16 * alpha)))
            canvas.stroke(path, with: .color(accent.opacity(0.85 * alpha)), lineWidth: 1.25)
        }
    }

    private func drawBeam(in canvas: inout GraphicsContext, size: CGSize, now: Date) {
        let phase = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.beamPeriod) / Self.beamPeriod
        let band = max(36, size.height * 0.16)
        let y = CGFloat(phase) * (size.height + band) - band
        let rect = CGRect(x: 0, y: y, width: size.width, height: band)
        canvas.fill(
            Path(rect),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: Color.accent.opacity(0.10), location: 0.55),
                    .init(color: Color.white.opacity(0.55), location: 0.97),
                    .init(color: .clear, location: 1),
                ]),
                startPoint: CGPoint(x: 0, y: rect.minY),
                endPoint: CGPoint(x: 0, y: rect.maxY)
            )
        )
        // The bright leading edge.
        let edge = CGRect(x: 0, y: rect.maxY - 2, width: size.width, height: 2)
        canvas.fill(Path(edge), with: .color(Color.accent.opacity(0.9)))
    }
}

// MARK: - Аки

/// Аки thinking (a thought bubble with dots) while the receipt is read,
/// happy when it's done.
struct ReceiptThinkingAki: View {
    let isDone: Bool
    /// The server failed: done, but not cheering.
    var didFail = false
    let reduceMotion: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            AkiMascotView(mood: isDone && !didFail ? .happy : .calm)
                .id(isDone)
                .transition(.opacity)
            if !isDone {
                ThoughtDots(animates: !reduceMotion)
                    .offset(x: 6, y: -6)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isDone)
        .accessibilityHidden(true)
    }

    private struct ThoughtDots: View {
        let animates: Bool

        var body: some View {
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animates)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: 3) {
                    ForEach(0..<3) { index in
                        Circle()
                            .fill(Color.secondary)
                            .frame(width: 4, height: 4)
                            .opacity(animates ? 0.35 + 0.65 * max(0, sin((t * 4) - Double(index) * 0.9)) : 0.7)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            }
        }
    }
}

// MARK: - Checklist

/// The scan's stages as they happen: ticked rows, then one row with a
/// spinner for what is being done now.
struct ReceiptStageChecklist: View {
    let model: ReceiptScanViewModel
    let reduceMotion: Bool
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 20

    private var isDone: Bool { model.visibleStages.last == .done }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.visibleStages, id: \.self) { stage in
                row(icon: icon(for: stage), tint: tint(for: stage), text: title(for: stage), isCurrent: false)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
            if !isDone {
                row(icon: nil, tint: .secondary, text: workingTitle, isCurrent: true)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.35, dampingFraction: 0.85), value: model.visibleStages)
        .accessibilityElement(children: .combine)
    }

    private func row(icon: String?, tint: Color, text: String, isCurrent: Bool) -> some View {
        HStack(alignment: isCurrent ? .center : .firstTextBaseline, spacing: 10) {
            Group {
                if let icon {
                    Image(systemName: icon).foregroundStyle(tint)
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
            .frame(width: iconWidth)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(isCurrent ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func icon(for stage: ReceiptScanStage) -> String {
        if stage == .parsed, model.details.serverFailed { return "exclamationmark.triangle.fill" }
        return stage == .done ? "checkmark.seal.fill" : "checkmark.circle.fill"
    }

    private func tint(for stage: ReceiptScanStage) -> Color {
        if stage == .parsed, model.details.serverFailed { return .orange }
        return stage == .done ? Color.accent : Color.income
    }

    private func title(for stage: ReceiptScanStage) -> String {
        let details = model.details
        switch stage {
        case .prepared:
            return String(localized: "receipt.stage.found")
        case .read:
            return String(localized: "receipt.stage.read \(details.lineCount)")
        case .total:
            guard let total = details.total else { return String(localized: "receipt.stage.found") }
            let currency = total.currencyCode.flatMap { Currency(code: $0) }
            let text = currency.map { ReceiptMoney.format(total.amount, currency: $0) }
                ?? ReceiptMoney.number(total.amount, currency: .vnd)
            return String(format: String(localized: "receipt.stage.total"), text)
        case .sent:
            return String(localized: "receipt.stage.sent")
        case .parsed:
            if details.serverFailed {
                return details.total == nil
                    ? String(localized: "receipt.stage.failedNoTotal")
                    : String(localized: "receipt.stage.failedOnDevice")
            }
            return details.itemCount > 0
                ? String(localized: "receipt.stage.items \(details.itemCount)")
                : String(localized: "receipt.stage.noItems")
        case .categories:
            return String(localized: "receipt.stage.categories")
        case .done:
            return String(localized: "receipt.stage.done")
        }
    }

    /// What is being done now: the next stage still to come.
    private var workingTitle: String {
        let next = ReceiptScanStage.allCases.first { stage in
            stage > (model.visibleStages.last ?? .prepared) || model.visibleStages.isEmpty
        } ?? .done
        if model.visibleStages.isEmpty { return String(localized: "receipt.working.preparing") }
        if model.details.serverFailed, next > .parsed { return String(localized: "receipt.working.finishing") }
        switch next {
        case .prepared, .read: return String(localized: "receipt.working.reading")
        case .total: return String(localized: "receipt.working.total")
        case .sent, .parsed: return String(localized: "receipt.working.parsing")
        case .categories: return String(localized: "receipt.working.categories")
        case .done: return String(localized: "receipt.working.finishing")
        }
    }
}
