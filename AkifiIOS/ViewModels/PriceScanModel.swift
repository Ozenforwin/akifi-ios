import CoreGraphics
import Foundation
import Observation

/// One line of text the camera recognised, before it is read as a price.
struct PriceScanRawItem: Equatable, Sendable {
    /// The scanner's id — stable while the text stays in view.
    let id: String
    let text: String
    /// Its box in the camera view's coordinates.
    let rect: CGRect
}

/// State of «Пересчёт цен»: the two currencies, the prices in view and the
/// one the user tapped.
@Observable @MainActor
final class PriceScanModel {
    /// «Цены в» — the tags' currency when a tag prints none.
    private(set) var from: Currency = .usd
    /// «Показывать в».
    private(set) var to: Currency = .rub
    /// Prices in view, read with the current `from`.
    private(set) var items: [PriceScanItem] = []
    /// The price the user tapped; stays when its tag leaves the frame.
    var selected: PriceTagReading?

    @ObservationIgnored private var raw: [PriceScanRawItem] = []
    @ObservationIgnored private var rates: [String: Double] = [:]
    @ObservationIgnored private var displayCode = "RUB"
    @ObservationIgnored private var zone = TimeZone.current.identifier
    @ObservationIgnored private var defaults: UserDefaults = .standard

    /// The currencies to open with (`PriceScanDefaults`).
    /// - display: the app's display currency;
    /// - accounts: the user's accounts, for their currencies.
    func configure(display: Currency, accounts: [Account], rates: [String: Double], zone: String = TimeZone.current.identifier, defaults: UserDefaults = .standard) {
        self.displayCode = display.code
        self.zone = zone
        self.defaults = defaults
        self.rates = rates
        let savedTo = defaults.string(forKey: PriceScanDefaults.toKey).flatMap(Currency.init(code:))
        let to = savedTo ?? display
        let fromCode = PriceScanDefaults.fromCurrency(
            saved: defaults.string(forKey: PriceScanDefaults.fromKey),
            savedZone: defaults.string(forKey: PriceScanDefaults.fromZoneKey),
            zone: zone,
            accountCurrencies: Self.accountCurrencies(accounts),
            to: to.code
        )
        self.to = to
        self.from = Currency(code: fromCode) ?? (to == .usd ? .eur : .usd)
        reparse()
    }

    /// Money accounts' currencies, the primary account's first.
    static func accountCurrencies(_ accounts: [Account]) -> [String] {
        let money = accounts.filter { $0.accountType.isMoney }
        var out: [String] = []
        for account in money.filter(\.isPrimary) + money.filter({ !$0.isPrimary }) {
            let code = account.currency.uppercased()
            if !out.contains(code) { out.append(code) }
        }
        return out
    }

    // MARK: Picks

    /// The user chose the tags' currency. Picking the «Показывать в» one
    /// swaps the two.
    func pickFrom(_ currency: Currency) {
        guard currency != from else { return }
        if currency == to { setTo(from) }
        from = currency
        defaults.set(currency.code, forKey: PriceScanDefaults.fromKey)
        defaults.set(zone, forKey: PriceScanDefaults.fromZoneKey)
        selected = nil
        reparse()
    }

    /// The user chose the currency to show prices in. Picking the tags'
    /// currency swaps the two.
    func pickTo(_ currency: Currency) {
        guard currency != to else { return }
        if currency == from {
            from = to
            defaults.set(from.code, forKey: PriceScanDefaults.fromKey)
            defaults.set(zone, forKey: PriceScanDefaults.fromZoneKey)
        }
        setTo(currency)
        reparse()
    }

    private func setTo(_ currency: Currency) {
        to = currency
        // The display currency is not a pick: a later change of it in
        // Settings must reach this screen too.
        if currency.code == displayCode {
            defaults.removeObject(forKey: PriceScanDefaults.toKey)
        } else {
            defaults.set(currency.code, forKey: PriceScanDefaults.toKey)
        }
    }

    // MARK: Camera

    /// The text the camera sees now.
    func ingest(_ raw: [PriceScanRawItem]) {
        guard raw != self.raw else { return }
        self.raw = raw
        reparse()
    }

    /// New rates (a refresh came in): the sanity range moves with them.
    func updateRates(_ rates: [String: Double]) {
        guard rates != self.rates else { return }
        self.rates = rates
        reparse()
    }

    private func reparse() {
        let parsed = raw.compactMap { item -> PriceScanItem? in
            PriceTagReader.read(item.text, assumed: from.code, rates: rates)
                .map { PriceScanItem(id: item.id, reading: $0, rect: item.rect) }
        }
        if parsed != items { items = parsed }
    }
}
