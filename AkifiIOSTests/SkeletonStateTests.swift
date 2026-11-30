import XCTest
@testable import AkifiIOS

/// Skeletons only on a first load with nothing to show (device feedback
/// 2026-11-29: «Уровень 1 · 0 очков» and a blank profile while loading).
final class SkeletonStateTests: XCTestCase {
    func testOnlyAFirstLoadWithNothingInMemoryIsASkeleton() {
        XCTAssertTrue(AkifiLoadState.showsSkeleton(hasLoaded: false, hasData: false))
        XCTAssertFalse(AkifiLoadState.showsSkeleton(hasLoaded: false, hasData: true), "what is in memory shows right away")
        XCTAssertFalse(AkifiLoadState.showsSkeleton(hasLoaded: true, hasData: false), "loaded and empty: the empty state")
        XCTAssertFalse(AkifiLoadState.showsSkeleton(hasLoaded: true, hasData: true), "a refresh keeps the data")
    }

    @MainActor
    func testAchievementsStartAsASkeletonInTheGridsShape() {
        let model = AchievementsViewModel()
        XCTAssertFalse(model.hasLoaded)
        XCTAssertEqual(AchievementsViewModel.skeletonBadges.count, 9, "three full rows")
        XCTAssertEqual(Set(AchievementsViewModel.skeletonBadges.map(\.id)).count, 9, "unique ids for ForEach")
    }
}
