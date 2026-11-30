import Foundation

/// Which currencies «Пересчёт цен» opens with.
///
/// «Цены в» (the tags' currency) — the phone's time zone says where the
/// user is without asking for their location: a phone in Vietnam is on
/// Asia/Ho_Chi_Minh, so the tags are in dong. The user's own pick wins while
/// they are still in the time zone they made it in; travelling on resets it.
///
/// «Показывать в» — the app's display currency unless the user picked
/// another one here.
///
/// Pure.
enum PriceScanDefaults {
    static let fromKey = "priceScan.fromCurrency"
    static let fromZoneKey = "priceScan.fromTimeZone"
    static let toKey = "priceScan.toCurrency"

    /// The tags' currency.
    /// - saved / savedZone: the user's last pick and the time zone it was
    ///   made in;
    /// - zone: the phone's time zone now;
    /// - accountCurrencies: the user's money accounts' currencies, most used
    ///   first;
    /// - to: the currency prices are shown in — never the answer.
    static func fromCurrency(saved: String?, savedZone: String?, zone: String, accountCurrencies: [String], to: String) -> String {
        let to = to.uppercased()
        let saved = saved?.uppercased()
        if let saved, saved != to, savedZone == zone { return saved }
        if let local = currency(forTimeZone: zone), local != to { return local }
        if let saved, saved != to { return saved }
        if let other = accountCurrencies.map({ $0.uppercased() }).first(where: { $0 != to }) { return other }
        return to == "USD" ? "EUR" : "USD"
    }

    /// The local currency of the place a time zone is in; nil when the zone
    /// is unknown or the place has no single currency for prices.
    static func currency(forTimeZone identifier: String) -> String? {
        if let code = zones[identifier] { return code }
        for (prefix, code) in zonePrefixes where identifier.hasPrefix(prefix) { return code }
        return nil
    }

    private static let zonePrefixes: [(String, String)] = [
        ("America/Indiana/", "USD"), ("America/Kentucky/", "USD"), ("America/North_Dakota/", "USD"),
        ("America/Argentina/", "ARS"), ("Australia/", "AUD"),
    ]

    private static let zones: [String: String] = {
        var map: [String: String] = [:]
        func add(_ code: String, _ ids: [String]) { for id in ids { map[id] = code } }
        add("VND", ["Asia/Ho_Chi_Minh", "Asia/Saigon"])
        add("THB", ["Asia/Bangkok"])
        add("IDR", ["Asia/Jakarta", "Asia/Pontianak", "Asia/Makassar", "Asia/Jayapura"])
        add("MYR", ["Asia/Kuala_Lumpur", "Asia/Kuching"])
        add("SGD", ["Asia/Singapore"])
        add("PHP", ["Asia/Manila"])
        add("LAK", ["Asia/Vientiane"])
        add("MMK", ["Asia/Yangon", "Asia/Rangoon"])
        add("JPY", ["Asia/Tokyo"])
        add("KRW", ["Asia/Seoul"])
        add("CNY", ["Asia/Shanghai", "Asia/Chongqing", "Asia/Harbin", "Asia/Urumqi"])
        add("HKD", ["Asia/Hong_Kong"])
        add("TWD", ["Asia/Taipei"])
        add("MNT", ["Asia/Ulaanbaatar"])
        add("INR", ["Asia/Kolkata", "Asia/Calcutta"])
        add("LKR", ["Asia/Colombo"])
        add("NPR", ["Asia/Kathmandu"])
        add("BDT", ["Asia/Dhaka"])
        add("PKR", ["Asia/Karachi"])
        add("MVR", ["Indian/Maldives"])
        add("MUR", ["Indian/Mauritius"])
        add("AED", ["Asia/Dubai"])
        add("QAR", ["Asia/Qatar"])
        add("SAR", ["Asia/Riyadh"])
        add("OMR", ["Asia/Muscat"])
        add("BHD", ["Asia/Bahrain"])
        add("KWD", ["Asia/Kuwait"])
        add("JOD", ["Asia/Amman"])
        add("ILS", ["Asia/Jerusalem", "Asia/Tel_Aviv"])
        add("EGP", ["Africa/Cairo"])
        add("MAD", ["Africa/Casablanca"])
        add("TND", ["Africa/Tunis"])
        add("ZAR", ["Africa/Johannesburg"])
        add("KES", ["Africa/Nairobi"])
        add("TRY", ["Europe/Istanbul", "Asia/Istanbul"])
        add("GEL", ["Asia/Tbilisi"])
        add("AMD", ["Asia/Yerevan"])
        add("AZN", ["Asia/Baku"])
        add("KZT", ["Asia/Almaty", "Asia/Qostanay", "Asia/Aqtobe", "Asia/Aqtau", "Asia/Atyrau", "Asia/Oral", "Asia/Qyzylorda"])
        add("UZS", ["Asia/Tashkent", "Asia/Samarkand"])
        add("KGS", ["Asia/Bishkek"])
        add("TJS", ["Asia/Dushanbe"])
        add("BYN", ["Europe/Minsk"])
        add("UAH", ["Europe/Kyiv", "Europe/Kiev"])
        add("RUB", [
            "Europe/Moscow", "Europe/Kaliningrad", "Europe/Samara", "Europe/Volgograd", "Europe/Kirov",
            "Europe/Astrakhan", "Europe/Saratov", "Europe/Ulyanovsk", "Europe/Simferopol",
            "Asia/Yekaterinburg", "Asia/Omsk", "Asia/Novosibirsk", "Asia/Barnaul", "Asia/Tomsk",
            "Asia/Novokuznetsk", "Asia/Krasnoyarsk", "Asia/Irkutsk", "Asia/Chita", "Asia/Yakutsk",
            "Asia/Khandyga", "Asia/Vladivostok", "Asia/Ust-Nera", "Asia/Magadan", "Asia/Sakhalin",
            "Asia/Srednekolymsk", "Asia/Kamchatka", "Asia/Anadyr",
        ])
        add("EUR", [
            "Europe/Berlin", "Europe/Paris", "Europe/Rome", "Europe/Madrid", "Europe/Amsterdam", "Europe/Brussels",
            "Europe/Vienna", "Europe/Lisbon", "Atlantic/Madeira", "Atlantic/Canary", "Europe/Athens",
            "Europe/Helsinki", "Europe/Dublin", "Europe/Bratislava", "Europe/Ljubljana", "Europe/Tallinn",
            "Europe/Riga", "Europe/Vilnius", "Europe/Luxembourg", "Europe/Monaco", "Europe/Malta",
            "Europe/Zagreb", "Asia/Nicosia", "Asia/Famagusta", "Europe/Podgorica", "Europe/Andorra",
            "Europe/San_Marino", "Europe/Vatican",
        ])
        add("GBP", ["Europe/London"])
        add("CHF", ["Europe/Zurich", "Europe/Vaduz"])
        add("PLN", ["Europe/Warsaw"])
        add("CZK", ["Europe/Prague"])
        add("HUF", ["Europe/Budapest"])
        add("RON", ["Europe/Bucharest"])
        add("BGN", ["Europe/Sofia"])
        add("RSD", ["Europe/Belgrade"])
        add("NOK", ["Europe/Oslo"])
        add("SEK", ["Europe/Stockholm"])
        add("DKK", ["Europe/Copenhagen"])
        add("ISK", ["Atlantic/Reykjavik"])
        add("USD", [
            "America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles", "America/Phoenix",
            "America/Anchorage", "America/Detroit", "America/Boise", "Pacific/Honolulu", "America/Puerto_Rico",
            "America/Panama", "America/Guayaquil", "Asia/Dili",
        ])
        add("CAD", [
            "America/Toronto", "America/Vancouver", "America/Edmonton", "America/Winnipeg", "America/Halifax",
            "America/St_Johns", "America/Regina",
        ])
        add("MXN", ["America/Mexico_City", "America/Cancun", "America/Tijuana", "America/Monterrey", "America/Merida", "America/Chihuahua"])
        add("BRL", ["America/Sao_Paulo", "America/Bahia", "America/Fortaleza", "America/Recife", "America/Manaus", "America/Belem"])
        add("CLP", ["America/Santiago"])
        add("COP", ["America/Bogota"])
        add("PEN", ["America/Lima"])
        add("UYU", ["America/Montevideo"])
        add("NZD", ["Pacific/Auckland"])
        return map
    }()
}
