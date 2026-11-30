import Foundation

/// A category for a Wallet merchant the user has never filed before
/// (device feedback 2026-11-29: «Lotte Mart Da Nang» came in as «Без
/// категории»). The merchant's name tells what kind of place it is
/// («… Mart», «Highlands Coffee», «Grab», «Pharmacity»); the kind picks the
/// user's own category whose name (or icon) means it — «Продукты» 🛒 for a
/// supermarket, falling back to a broad «Еда» 🍔. Nothing is guessed when no
/// category of the user fits: the payment then asks for one.
///
/// Pure and deterministic. History always wins over this — the planner only
/// asks when the quick-entry engine found nothing.
enum MerchantCategoryGuess {
    enum Kind: String, CaseIterable, Sendable {
        case groceries, cafe, transport, pharmacy, subscriptions
    }

    /// What kind of place the merchant is; nil when its name doesn't say.
    static func kind(of merchant: String?) -> Kind? {
        let tokens = normalizedTokens(merchant ?? "")
        guard !tokens.isEmpty else { return nil }
        let joined = " " + tokens.joined(separator: " ") + " "
        // Order matters: «GrabFood» is food, «Grab» a ride; a «Coffee Mart»
        // is a café.
        for kind in [Kind.subscriptions, .pharmacy, .cafe, .groceries, .transport] {
            let rules = merchantRules[kind] ?? MerchantRules()
            if tokens.contains(where: rules.words.contains)
                || rules.phrases.contains(where: { joined.contains(" \($0) ") })
                || tokens.contains(where: { token in rules.suffixes.contains { token.count > $0.count && token.hasSuffix($0) && !rules.notSuffixed.contains(token) } }) {
                return kind
            }
        }
        return nil
    }

    /// The user's category for the merchant's kind, nil when there is none.
    /// `categories` are the expense categories a picker shows, in its order.
    static func categoryId(merchant: String?, categories: [Category]) -> String? {
        guard let kind = kind(of: merchant) else { return nil }
        return categoryId(for: kind, categories: categories)
    }

    static func categoryId(for kind: Kind, categories: [Category]) -> String? {
        let rules = categoryRules[kind] ?? CategoryRules()
        var best: (id: String, score: Int)?
        for category in categories where category.type == .expense {
            let words = normalizedTokens(category.name)
            guard !words.isEmpty else { continue }
            let name = words.joined(separator: " ")
            if rules.excluded.contains(where: { stem in words.contains { $0.hasPrefix(stem) } }) { continue }
            var score = 0
            for (index, stem) in rules.stems.enumerated() {
                let matches: Bool
                if stem.contains(" ") {
                    matches = name.contains(stem)
                } else if stem.count <= 3 {
                    // «car», «gas», «еда»: whole words only («card» isn't a car).
                    matches = words.contains(stem)
                } else {
                    matches = words.contains { $0.hasPrefix(stem) }
                }
                if matches { score = max(score, 1_000 - index * 10) }
            }
            if score == 0, let index = rules.icons.firstIndex(of: category.icon.trimmingCharacters(in: .whitespaces)) {
                score = 100 - index
            }
            // The picker's order breaks ties: strictly greater only.
            if score > 0, score > (best?.score ?? 0) { best = (category.id, score) }
        }
        return best?.id
    }

    // MARK: - Text

    /// Lowercased words without accents or punctuation: «Phúc Long Coffee &
    /// Tea» → [phuc, long, coffee, tea], «7-Eleven» → [7, eleven],
    /// «Пятёрочка» → [пятерочка].
    static func normalizedTokens(_ text: String) -> [String] {
        let folded = text
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "D")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        return folded
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
    }

    // MARK: - Rules

    private struct MerchantRules {
        /// Whole words of the merchant's name.
        var words: Set<String> = []
        /// Runs of whole words («circle k»).
        var phrases: [String] = []
        /// Word endings («winmart», «minimart»).
        var suffixes: [String] = []
        /// Words that end like that but aren't («smart»).
        var notSuffixed: Set<String> = []
    }

    private struct CategoryRules {
        /// Word prefixes of a category name, best first. A stem with a
        /// space matches the name as a phrase.
        var stems: [String] = []
        /// Icons that mean the kind, best first (when the name says nothing).
        var icons: [String] = []
        /// A category whose name has one of these is never this kind
        /// («Еда в кафе» is not groceries).
        var excluded: [String] = []
    }

    /// Stems are written already normalized (no ё/й accents, lowercase).
    private static let merchantRules: [Kind: MerchantRules] = [
        .groceries: MerchantRules(
            words: ["mart", "minimart", "supermarket", "supermarkt", "hypermarket", "market", "grocery", "groceries",
                    "supermercado", "mercado", "aeon", "emart", "winmart", "coopmart", "familymart", "gs25",
                    "ministop", "lawson", "spar", "lidl", "aldi", "carrefour", "walmart", "tesco", "costco", "kmart",
                    "auchan", "7eleven", "seveneleven",
                    "супермаркет", "гипермаркет", "продукты", "пятерочка", "магнит", "перекресток", "ашан", "лента",
                    "вкусвилл", "дикси", "океи", "billa", "rewe", "edeka", "migros", "mercadona"],
            phrases: ["7 eleven", "circle k", "big c", "bach hoa xanh", "bach hoa", "co op", "whole foods",
                      "trader joe", "азбука вкуса"],
            suffixes: ["mart", "market"],
            notSuffixed: ["smart"]
        ),
        .cafe: MerchantRules(
            words: ["cafe", "caffe", "coffee", "coffeehouse", "espresso", "starbucks", "highlands", "katinat", "tealive",
                    "restaurant", "restaurante", "ristorante", "bistro", "bar", "pub", "brasserie", "diner", "eatery",
                    "bakery", "boulangerie", "patisserie", "pizza", "pizzeria", "burger", "sushi", "ramen", "bbq",
                    "kfc", "mcdonald", "mcdonalds", "lotteria", "jollibee", "dominos", "subway",
                    "grabfood", "shopeefood", "baemin",
                    "кафе", "кофе", "кофейня", "ресторан", "бар", "столовая", "пекарня", "пиццерия", "шаурма", "теремок",
                    "шоколадница", "додо", "cafeteria", "panaderia"],
            phrases: ["ca phe", "phuc long", "trung nguyen", "cong caphe", "the coffee house", "nha hang", "quan an",
                      "burger king", "pizza hut", "dunkin", "tim hortons", "costa coffee", "вкусно и точка", "кофе хауз",
                      "grab food", "food court"]
        ),
        .pharmacy: MerchantRules(
            words: ["pharmacy", "pharmacie", "pharmacity", "apotheke", "apteka", "farmacia", "drugstore", "chemist",
                    "walgreens", "cvs", "boots", "аптека", "аптеки", "ригла", "горздрав", "медси", "клиника", "hospital",
                    "clinic", "dental"],
            phrases: ["nha thuoc", "long chau", "an khang", "benh vien", "phong kham", "36 6"]
        ),
        .transport: MerchantRules(
            words: ["taxi", "cab", "uber", "grab", "gojek", "bolt", "lyft", "didi", "careem", "indrive",
                    "petrolimex", "shell", "esso", "chevron", "caltex", "fuel", "petrol", "parking",
                    "такси", "азс", "лукоил", "роснефть", "газпромнефть", "татнефть", "парковка", "метро"],
            phrases: ["xanh sm", "mai linh", "vinasun", "yandex go", "яндекс go", "яндекс такси", "gas station"]
        ),
        .subscriptions: MerchantRules(
            words: ["netflix", "spotify", "icloud", "youtube", "openai", "chatgpt", "anthropic", "claude", "notion",
                    "dropbox", "adobe", "patreon", "disney", "hbo", "kinopoisk", "кинопоиск", "okko", "иви", "ivi",
                    "wink", "литрес", "litres", "bookmate", "storytel", "amediateka", "амедиатека", "duolingo"],
            phrases: ["apple com bill", "google play", "google one", "app store", "яндекс плюс", "yandex plus",
                      "telegram premium", "apple music", "apple one", "apple tv", "vk музыка", "vk music",
                      "amazon prime", "prime video", "microsoft 365", "game pass", "playstation plus", "creative cloud"]
        ),
    ]

    private static let categoryRules: [Kind: CategoryRules] = [
        .groceries: CategoryRules(
            stems: ["продукт", "супермаркет", "grocer", "supermarket", "supermercado", "aliment", "comestible",
                    "еда", "питани", "food", "comida", "магазин"],
            icons: ["🛒", "🥦", "🍎", "🥖", "🧺", "🍔"],
            excluded: ["кафе", "ресторан", "доставк", "кофе", "cafe", "restaurant", "dining", "delivery", "restaurante"]
        ),
        .cafe: CategoryRules(
            stems: ["кафе", "ресторан", "кофе", "еда вне", "перекус", "фастфуд", "обед", "cafe", "restaurant", "coffee",
                    "dining", "eating out", "restaurante", "cafeteria", "еда", "питани", "food", "comida"],
            icons: ["🍽️", "🍽", "☕", "☕️", "🍕", "🍜", "🍣", "🥐", "🍔"],
            excluded: ["продукт", "grocer", "supermarket"]
        ),
        .pharmacy: CategoryRules(
            stems: ["аптек", "лекарств", "таблет", "здоров", "медицин", "врач", "pharmac", "medic", "health", "farmacia",
                    "salud", "medicina"],
            icons: ["💊", "🏥", "🩺", "⚕️"]
        ),
        .transport: CategoryRules(
            stems: ["такси", "транспорт", "проезд", "бензин", "топлив", "азс", "авто", "машин", "taxi", "transport",
                    "fuel", "gas", "car", "transporte", "gasolina", "coche"],
            icons: ["🚕", "🚗", "🚙", "🚌", "⛽", "⛽️", "🚇"]
        ),
        .subscriptions: CategoryRules(
            stems: ["подписк", "subscription", "suscripcion", "streaming"],
            icons: ["🔁", "💻", "📺"]
        ),
    ]
}
