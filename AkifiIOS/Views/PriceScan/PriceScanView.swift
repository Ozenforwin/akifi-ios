import AVFoundation
import SwiftUI
import UIKit

/// Whether the camera can be used.
enum PriceScanAccess: Equatable, Sendable {
    case checking, ready, denied, unsupported
}

/// A stand-in for the live camera — the DEBUG screenshot harness draws
/// price tags and says where their prices are.
struct PriceScanPreview {
    var access: PriceScanAccess = .ready
    var scene: AnyView = AnyView(Color.black)
    /// The recognised lines for a canvas of this size.
    var items: (CGSize) -> [PriceScanRawItem] = { _ in [] }
    /// Opens with the first price tapped.
    var selectsFirst = false
}

/// «Пересчёт цен»: the camera over price tags, each price shown in the
/// user's currency next to the tag. A tap on a converted price keeps it in
/// the panel below with «Записать расход».
///
/// - The tags' currency («Цены в») comes from the phone's time zone or the
///   user's pick; a currency printed on a tag («$4.99») wins over it.
/// - Rates are the app's own (`CurrencyManager`), cached for offline use;
///   an old or rough rate says so under the currencies.
/// - The camera and the text recognition run on the phone; nothing is sent
///   anywhere.
struct PriceScanView: View {
    @Environment(AppViewModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let preview: PriceScanPreview?

    @State private var model = PriceScanModel()
    @State private var access: PriceScanAccess = .checking
    @State private var torchOn = false
    @State private var record: RecordDraft?
    @State private var pickingFrom = false
    @State private var pickingTo = false
    /// The whole screen — the camera view's size; plates are placed in
    /// its coordinates, the same ones the scanner reports text boxes in.
    @State private var canvas: CGSize = .zero
    /// Bottom of the top buttons and top of the panel, in those coordinates.
    @State private var topBarBottom: CGFloat = 0
    @State private var panelTop: CGFloat = 0

    private static let space = "priceScan"

    init(preview: PriceScanPreview? = nil) {
        self.preview = preview
    }

    private struct RecordDraft: Identifiable {
        let id = UUID()
        let prefill: TransactionFormPrefill
    }

    private var rates: [String: Double] { app.currencyManager.rates }

    var body: some View {
        // One full-screen box for the camera, the plates and the controls:
        // the scanner reports text in its own view's coordinates, so the
        // plates must share them. Inside it the safe area reads as zero, so
        // the insets are taken outside and the controls keep off the
        // Dynamic Island and the home indicator by hand.
        GeometryReader { safe in
            let insets = safe.safeAreaInsets
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    cameraLayer
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    if access == .ready {
                        PriceScanPlatesLayer(model: model, rates: rates, frame: plateFrame, reduceMotion: reduceMotion, select: select)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    controls
                        .padding(.top, insets.top)
                        .padding(.bottom, max(insets.bottom, 8))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .coordinateSpace(.named(Self.space))
                .onAppear { canvas = proxy.size }
                .onChange(of: proxy.size) { _, size in canvas = size }
            }
            .ignoresSafeArea()
        }
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .undoToastHost()
        // Outside the dark environment: the form opens in the app's look.
        .sheet(item: $record) { draft in
            TransactionFormView(
                categories: app.dataStore.displayCategories,
                accounts: app.dataStore.accounts,
                prefill: draft.prefill
            ) {
                await app.dataStore.loadAll()
                model.selected = nil
            }
        }
        .sheet(isPresented: $pickingFrom) {
            CurrencyPickerView(selection: Binding(get: { model.from }, set: { model.pickFrom($0) }))
        }
        .sheet(isPresented: $pickingTo) {
            CurrencyPickerView(selection: Binding(get: { model.to }, set: { model.pickTo($0) }))
        }
        .task { await start() }
        .onChange(of: rates) { _, rates in model.updateRates(rates) }
        .onChange(of: canvas) { _, _ in feedPreview() }
        .onDisappear { if torchOn { PriceScanTorch.set(false) } }
    }

    // MARK: - Start

    private func start() async {
        model.configure(
            display: app.currencyManager.selectedCurrency,
            accounts: app.dataStore.accounts,
            rates: rates
        )
        if let preview {
            access = preview.access
            feedPreview()
            return
        }
        AnalyticsService.logScreen("PriceScan")
        access = await Self.cameraAccess()
        // A one-hour cache: a refresh only when it is older.
        await app.currencyManager.fetchRates()
    }

    private static func cameraAccess() async -> PriceScanAccess {
        guard PriceScanCamera.isSupported else { return .unsupported }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return .ready
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video) ? .ready : .denied
        default:
            return .denied
        }
    }

    private func feedPreview() {
        guard let preview, canvas != .zero else { return }
        model.ingest(preview.items(canvas))
        if preview.selectsFirst, model.selected == nil,
           let first = plateFrame.plates(model.items, to: model.to.code, rates: rates).first {
            model.selected = first.reading
        }
    }

    // MARK: - Camera

    @ViewBuilder
    private var cameraLayer: some View {
        if let preview {
            preview.scene
        } else if access == .ready {
            PriceScanCamera(isScanning: record == nil && !pickingFrom && !pickingTo) { items in
                model.ingest(items)
            }
        } else {
            Color.black
        }
    }

    // MARK: - Plates

    /// Where the converted prices may go now. This view never reads
    /// `model.items` in its body — see `PriceScanPlatesLayer`.
    private var plateFrame: PriceScanPlateFrame {
        PriceScanPlateFrame(canvas: canvas, top: topBarBottom, bottom: max(0, canvas.height - panelTop))
    }

    private func select(_ reading: PriceTagReading) {
        HapticManager.selection()
        withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.15)) {
            model.selected = reading
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).maxY } action: { topBarBottom = $0 }
            Spacer(minLength: 0)
            panel
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { panelTop = $0 }
        }
        .padding(.horizontal, 16)
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .akifiGlass(in: Circle(), interactive: true)
            .accessibilityLabel(String(localized: "common.close"))

            Spacer()

            Text(String(localized: "priceScan.title"))
                .font(.headline)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .akifiGlass(in: Capsule())
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if preview == nil, access == .ready, PriceScanTorch.isAvailable {
                Button {
                    torchOn.toggle()
                    PriceScanTorch.set(torchOn)
                    HapticManager.light()
                } label: {
                    Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .akifiGlass(in: Circle(), interactive: true)
                .accessibilityLabel(String(localized: "priceScan.torch"))
                .accessibilityAddTraits(torchOn ? .isSelected : [])
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .foregroundStyle(.white)
        .padding(.top, 8)
    }

    private var panel: some View {
        VStack(spacing: 14) {
            status
            if access == .ready {
                currencyRow
                rateLine
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .akifiGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    @ViewBuilder
    private var status: some View {
        switch access {
        case .checking:
            ProgressView()
                .frame(height: 44)
        case .unsupported:
            Text(String(localized: "priceScan.unsupported"))
                .font(.subheadline)
                .multilineTextAlignment(.center)
        case .denied:
            VStack(spacing: 8) {
                Text(String(localized: "priceScan.permission.title"))
                    .font(.headline)
                Text(String(localized: "priceScan.permission.body"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Text(String(localized: "priceScan.permission.open"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)
                .controlSize(.large)
                .padding(.top, 4)
            }
        case .ready:
            if let selected = model.selected,
               let converted = PriceScanMath.convert(selected.amount, from: selected.currency, to: model.to.code, rates: rates) {
                selectedCard(selected, converted: converted)
            } else if PriceScanMath.rate(from: model.from.code, to: model.to.code, rates: rates) == nil {
                hint(String(format: String(localized: "priceScan.noRate %@"), model.from.code))
            } else {
                PriceScanHint(model: model, rates: rates, frame: plateFrame)
            }
        }
    }

    private func hint(_ text: String) -> some View {
        PriceScanHintText(text: text)
    }

    private func selectedCard(_ reading: PriceTagReading, converted: Decimal) -> some View {
        let currency = Currency(code: reading.currency) ?? model.from
        return VStack(spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ReceiptMoney.format(reading.amount, currency: currency))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(PriceScanMath.approx(converted, currency: model.to))
                        .font(.largeTitle.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { model.selected = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "common.close"))
            }
            Button {
                HapticManager.light()
                AnalyticsService.logEvent("price_scan_record", params: ["currency": reading.currency])
                record = RecordDraft(prefill: PriceScanMath.recordPrefill(reading, accounts: app.dataStore.accounts))
            } label: {
                Label(String(localized: "priceScan.record"), systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.akifiPrimary)
            .controlSize(.large)
        }
        .transition(.opacity)
    }

    // MARK: Currencies

    private var currencyRow: some View {
        HStack(spacing: 10) {
            currencyMenu(
                selection: model.from,
                label: String(localized: "priceScan.from"),
                pick: { model.pickFrom($0) },
                showAll: { pickingFrom = true }
            )
            Image(systemName: "arrow.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            currencyMenu(
                selection: model.to,
                label: String(localized: "priceScan.to"),
                pick: { model.pickTo($0) },
                showAll: { pickingTo = true }
            )
        }
    }

    /// The local, account, display and active currencies — one tap each.
    private var currencyChoices: [Currency] {
        var out: [Currency] = []
        let local = PriceScanDefaults.currency(forTimeZone: TimeZone.current.identifier).flatMap(Currency.init(code:))
        let accounts = PriceScanModel.accountCurrencies(app.dataStore.accounts).compactMap(Currency.init(code:))
        let candidates = [model.from, model.to] + [local].compactMap { $0 } + accounts
            + [app.currencyManager.selectedCurrency] + UserCurrencyPreferences.shared.activeCurrencies
        for currency in candidates where !out.contains(currency) {
            out.append(currency)
        }
        return out
    }

    private func currencyMenu(selection: Currency, label: String, pick: @escaping (Currency) -> Void, showAll: @escaping () -> Void) -> some View {
        Menu {
            ForEach(currencyChoices) { currency in
                Button {
                    HapticManager.selection()
                    pick(currency)
                } label: {
                    // One Text per row: menus drop the rest on some builds.
                    if currency == selection {
                        Label("\(currency.symbol)  \(currency.code)", systemImage: "checkmark")
                    } else {
                        Text("\(currency.symbol)  \(currency.code)")
                    }
                }
            }
            Divider()
            Button {
                showAll()
            } label: {
                Label(String(localized: "currencyPicker.allCurrencies"), systemImage: "ellipsis.circle")
            }
        } label: {
            HStack(spacing: 6) {
                Text("\(selection.symbol)  \(selection.code)")
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Capsule().fill(Color.white.opacity(0.14)))
            .contentShape(Capsule())
        }
        .accessibilityLabel(label)
        .accessibilityValue("\(selection.code), \(selection.localizedName)")
    }

    @ViewBuilder
    private var rateLine: some View {
        if let line = PriceScanMath.rateLine(from: model.from, to: model.to, rates: rates) {
            Text(rateText(line))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .multilineTextAlignment(.center)
        }
    }

    private func rateText(_ line: String) -> String {
        switch PriceScanMath.rateAge(from: model.from.code, to: model.to.code, quotedAt: app.currencyManager.rateQuotedAt) {
        case .fresh:
            return line
        case .stale(let date):
            let day = AppDateFormatters.dayMonth.string(from: date)
            return line + " · " + String(format: String(localized: "priceScan.rate.stale %@"), day)
        case .approximate:
            return line + " · " + String(localized: "priceScan.rate.approximate")
        }
    }
}

/// Where the converted prices may go: the camera view's size and the
/// strips the top buttons and the panel cover.
private struct PriceScanPlateFrame: Equatable {
    let canvas: CGSize
    let top: CGFloat
    let bottom: CGFloat

    func plates(_ items: [PriceScanItem], to: String, rates: [String: Double]) -> [PriceScanPlate] {
        guard canvas != .zero else { return [] }
        return PriceScanMath.plates(for: items, to: to, rates: rates, canvas: canvas, top: top, bottom: bottom)
    }
}

/// The converted prices over their tags.
///
/// A view of its own, like `PriceScanHint`: the camera reports every move
/// of a tag, dozens of times a second, and only these two views may redraw
/// that often. When the whole screen did, the currency menus were redrawn
/// under the finger and never opened while prices were in view
/// (2026-12-01).
private struct PriceScanPlatesLayer: View {
    let model: PriceScanModel
    let rates: [String: Double]
    let frame: PriceScanPlateFrame
    let reduceMotion: Bool
    let select: (PriceTagReading) -> Void

    var body: some View {
        let plates = frame.plates(model.items, to: model.to.code, rates: rates)
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(plates) { plate in
                PriceScanPlateView(
                    text: PriceScanMath.approx(plate.converted, currency: model.to),
                    original: ReceiptMoney.format(plate.reading.amount, currency: Currency(code: plate.reading.currency) ?? model.from),
                    isSelected: model.selected == plate.reading
                ) {
                    select(plate.reading)
                }
                .position(plate.center)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: plates)
    }
}

/// «Наведите камеру на ценник» until a price is in view, then «Нажмите на
/// цену». Reads the prices, so it is its own view (`PriceScanPlatesLayer`).
private struct PriceScanHint: View {
    let model: PriceScanModel
    let rates: [String: Double]
    let frame: PriceScanPlateFrame

    var body: some View {
        let empty = frame.plates(model.items, to: model.to.code, rates: rates).isEmpty
        PriceScanHintText(text: empty ? String(localized: "priceScan.hint") : String(localized: "priceScan.hint.tap"))
    }
}

private struct PriceScanHintText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.2), value: text)
    }
}

/// A converted price next to its tag: «≈ 171 ₽». The tapped one is white.
private struct PriceScanPlateView: View {
    let text: String
    let original: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.callout.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isSelected ? Color.accent : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(isSelected ? Color.white : Color.accent))
                .overlay(Capsule().strokeBorder(Color.white.opacity(isSelected ? 0 : 0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                .scaleEffect(isSelected ? 1.08 : 1)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: String(localized: "priceScan.plate.a11y %@ %@"), original, text))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
