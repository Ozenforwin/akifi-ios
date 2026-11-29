import Foundation

/// A popular service the subscription form offers: its name and a brand-ish
/// colour (no logos).
struct SubscriptionPreset: Identifiable, Equatable, Sendable {
    let name: String
    let color: String
    var id: String { name }
}

/// Which services «Популярные» offers (device feedback 2026-11-29: «у нас
/// международная прила, им Яндекс не сдался»).
///
/// - **What people really track first.** Names at least five different
///   users added (`popular_subscription_services`, a fixed privacy floor on
///   the server), most used first.
/// - **International by default.** Then global services, most widespread first.
/// - **Russian services** only where they are used: the device's region is
///   Russia, or the user keeps money in roubles.
/// - **Never one the user already has.**
///
/// On 2026-11-29 prod had 29 subscriptions from 3 people — nothing reaches
/// the floor yet, so the curated lists carry it until real usage does.
///
/// Pure: same inputs, same list.
enum SubscriptionPresets {
    static let international: [SubscriptionPreset] = [
        SubscriptionPreset(name: "Netflix", color: "#E50914"),
        SubscriptionPreset(name: "Spotify", color: "#1DB954"),
        SubscriptionPreset(name: "YouTube Premium", color: "#FF0000"),
        SubscriptionPreset(name: "Apple Music", color: "#FA243C"),
        SubscriptionPreset(name: "iCloud+", color: "#3693F3"),
        SubscriptionPreset(name: "ChatGPT Plus", color: "#10A37F"),
        SubscriptionPreset(name: "Amazon Prime", color: "#00A8E1"),
        SubscriptionPreset(name: "Disney+", color: "#113CCF"),
        SubscriptionPreset(name: "Apple TV+", color: "#1C1C1E"),
        SubscriptionPreset(name: "Google One", color: "#4285F4"),
        SubscriptionPreset(name: "Microsoft 365", color: "#D83B01"),
        SubscriptionPreset(name: "Telegram Premium", color: "#2AABEE"),
        SubscriptionPreset(name: "Duolingo", color: "#58CC02"),
        SubscriptionPreset(name: "Claude Pro", color: "#D97757"),
        SubscriptionPreset(name: "Adobe Creative Cloud", color: "#DA1F26"),
        SubscriptionPreset(name: "PlayStation Plus", color: "#0070D1"),
        SubscriptionPreset(name: "Xbox Game Pass", color: "#107C10"),
        SubscriptionPreset(name: "Dropbox", color: "#0061FF"),
    ]

    /// Russian services, shown first where they apply.
    static let russian: [SubscriptionPreset] = [
        SubscriptionPreset(name: "Яндекс Плюс", color: "#FC3F1D"),
        SubscriptionPreset(name: "Кинопоиск", color: "#FF6600"),
        SubscriptionPreset(name: "VK Музыка", color: "#0077FF"),
        SubscriptionPreset(name: "Okko", color: "#7B61FF"),
        SubscriptionPreset(name: "Иви", color: "#EA003D"),
        SubscriptionPreset(name: "Wink", color: "#FF4F12"),
    ]

    /// How many chips the form shows.
    static let limit = 14

    /// The chips for this user.
    /// - region: the device's region code («RU», «VN», …);
    /// - baseCurrency: the currency the user's money is kept in;
    /// - existing: the names of the subscriptions the user already has.
    /// - popular: names from the server, most used first.
    static func suggestions(region: String?, baseCurrency: String?, existing: [String], popular: [String] = []) -> [SubscriptionPreset] {
        let usesRussian = region?.uppercased() == "RU" || baseCurrency?.uppercased() == "RUB"
        let curated = usesRussian ? russian + international : international
        // A popular name keeps the curated colour of the same service.
        let fromServer = popular.compactMap { name -> SubscriptionPreset? in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key(trimmed).isEmpty else { return nil }
            if let known = (russian + international).first(where: { matches(key($0.name), key(trimmed)) }) {
                return known
            }
            return SubscriptionPreset(name: trimmed, color: color(for: trimmed))
        }
        let owned = existing.map(key).filter { !$0.isEmpty }
        var seen: [String] = []
        var result: [SubscriptionPreset] = []
        for preset in fromServer + curated {
            let candidate = key(preset.name)
            guard !owned.contains(where: { matches($0, candidate) }),
                  !seen.contains(where: { matches($0, candidate) }) else { continue }
            seen.append(candidate)
            result.append(preset)
            if result.count == limit { break }
        }
        return result
    }

    /// A colour for a service the lists don't know — the same one every time.
    static let fallbackColors = ["#60A5FA", "#4ADE80", "#F472B6", "#FBBF24", "#A78BFA", "#FB923C", "#F87171", "#34D399"]

    static func color(for name: String) -> String {
        let sum = key(name).unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return fallbackColors[abs(sum) % fallbackColors.count]
    }

    /// Letters and digits only, lowercased: «iCloud+» → «icloud»,
    /// «ChatGPT Plus» → «chatgptplus».
    static func key(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The same service under a slightly different name: equal keys, or one
    /// starts with the other («chatgpt» / «chatgptplus», «icloud» /
    /// «icloudapple»), not for very short names.
    static func matches(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 4 else { return false }
        return a.hasPrefix(b) || b.hasPrefix(a)
    }
}
