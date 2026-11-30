import XCTest
@testable import AkifiIOS

/// «Популярные» in the subscription form: international by default, Russian
/// services only where they're used, never one the user already has.
final class SubscriptionPresetsTests: XCTestCase {
    private func names(region: String?, currency: String?, existing: [String] = []) -> [String] {
        SubscriptionPresets.suggestions(region: region, baseCurrency: currency, existing: existing).map(\.name)
    }

    func testAnInternationalUserSeesNoRussianServices() {
        for (region, currency) in [("US", "USD"), ("ES", "EUR"), ("VN", "VND"), ("MX", "MXN")] {
            let list = names(region: region, currency: currency)
            XCTAssertEqual(list.first, "Netflix", region)
            XCTAssertFalse(list.contains("Яндекс Плюс"), "\(region): «им Яндекс не сдался»")
            XCTAssertTrue(Set(list).isDisjoint(with: SubscriptionPresets.russian.map(\.name)), region)
            XCTAssertEqual(list.count, SubscriptionPresets.limit)
        }
    }

    func testRussianServicesForARussianRegionOrRoubles() {
        XCTAssertEqual(names(region: "RU", currency: "RUB").first, "Яндекс Плюс")
        // In Vietnam with money in roubles (the owner's case).
        XCTAssertTrue(names(region: "VN", currency: "RUB").contains("Кинопоиск"))
        XCTAssertTrue(names(region: "RU", currency: "USD").contains("Okko"))
    }

    func testWhatTheUserAlreadyHasIsNotOffered() {
        let list = names(region: "US", currency: "USD", existing: ["netflix", "iCloud apple", "Chat GPT", " SPOTIFY "])
        XCTAssertFalse(list.contains("Netflix"))
        XCTAssertFalse(list.contains("iCloud+"), "«iCloud apple» is iCloud")
        XCTAssertFalse(list.contains("ChatGPT Plus"), "«Chat GPT» is ChatGPT")
        XCTAssertFalse(list.contains("Spotify"))
        XCTAssertTrue(list.contains("YouTube Premium"))
    }

    func testShortNamesDoNotSwallowServices() {
        // «Max» or «Go» must not hide everything starting with those letters.
        let list = names(region: "US", currency: "USD", existing: ["Net", "Spo", "Ap"])
        XCTAssertTrue(list.contains("Netflix"))
        XCTAssertTrue(list.contains("Spotify"))
        XCTAssertTrue(list.contains("Apple Music"))
        XCTAssertEqual(SubscriptionPresets.key("iCloud+"), "icloud")
        XCTAssertTrue(SubscriptionPresets.matches("chatgpt", "chatgptplus"))
        XCTAssertFalse(SubscriptionPresets.matches("ap", "applemusic"))
    }

    func testEveryPresetIsUniqueAndGetsASubscriptionsCategory() {
        let all = SubscriptionPresets.international + SubscriptionPresets.russian
        XCTAssertEqual(Set(all.map(\.name)).count, all.count)
        for preset in all {
            XCTAssertEqual(MerchantCategoryGuess.kind(of: preset.name), .subscriptions, preset.name)
        }
    }

    // MARK: Real usage (popular_subscription_services)

    func testWhatPeopleReallyTrackComesFirst() {
        let list = SubscriptionPresets.suggestions(region: "US", baseCurrency: "USD", existing: [],
                                                   popular: ["Planet Fitness", "netflix", "Zoom"])
        XCTAssertEqual(list.prefix(3).map(\.name), ["Planet Fitness", "Netflix", "Zoom"],
                       "server order first; a known service keeps its curated spelling")
        XCTAssertEqual(list.filter { $0.name == "Netflix" }.count, 1, "no duplicate from the curated list")
        XCTAssertEqual(list[1].color, "#E50914", "Netflix keeps its colour")
        XCTAssertEqual(list.count, SubscriptionPresets.limit)
    }

    func testAPopularNameTheUserHasIsStillHidden() {
        let list = SubscriptionPresets.suggestions(region: "US", baseCurrency: "USD", existing: ["Planet fitness"],
                                                   popular: ["Planet Fitness", " ", "Zoom"])
        XCTAssertFalse(list.contains { $0.name == "Planet Fitness" })
        XCTAssertEqual(list.first?.name, "Zoom")
        XCTAssertFalse(list.contains { $0.name.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    func testAnUnknownServiceGetsTheSameColourEveryTime() {
        let a = SubscriptionPresets.color(for: "Planet Fitness")
        XCTAssertEqual(a, SubscriptionPresets.color(for: "planet fitness"))
        XCTAssertTrue(SubscriptionPresets.fallbackColors.contains(a))
    }

    @MainActor
    func testTheStoreAsksTheServerAtMostOnceADayAndKeepsItsCopy() async {
        let defaults = UserDefaults(suiteName: "PopularSubscriptionsTests")!
        defaults.removePersistentDomain(forName: "PopularSubscriptionsTests")
        defer { defaults.removePersistentDomain(forName: "PopularSubscriptionsTests") }
        let calls = Counter()
        let store = PopularSubscriptionsStore(defaults: defaults) {
            await calls.increment()
            return [PopularSubscriptionService(name: "Zoom", users: 7)]
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        await store.refreshIfStale(now: now)
        XCTAssertEqual(store.names, ["Zoom"])
        await store.refreshIfStale(now: now.addingTimeInterval(3_600))
        let afterAnHour = await calls.value
        XCTAssertEqual(afterAnHour, 1, "fresh for a day")

        // A day later the server fails: the last copy stays.
        let failing = PopularSubscriptionsStore(defaults: defaults) { throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(failing.names, ["Zoom"], "read back from the device")
        await failing.refreshIfStale(now: now.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(failing.names, ["Zoom"])
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
