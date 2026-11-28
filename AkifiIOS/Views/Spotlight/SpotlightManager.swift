import SwiftUI

@Observable @MainActor
final class SpotlightManager {
    var isActive = false
    var currentStepIndex = 0
    /// Frames of the targets currently on screen, in global coordinates.
    /// Written by `.spotlight(_:)` anchors through `report` / `withdraw`.
    private(set) var frames: [SpotlightTarget: CGRect] = [:]

    /// How long a step may wait for its target to appear (tab switch, first
    /// layout of a tab) before it is skipped as having nothing to point at.
    static let anchorGracePeriod: Duration = .seconds(1.2)

    /// The steps of the run in progress: the whole tour, or the lessons
    /// asked for from Settings → «Обучение».
    private(set) var steps: [SpotlightStep]
    /// Lessons asked for from Settings, waiting for Settings to get out of
    /// the way (`HomeTabView` pops it, `ContentView` then `startPending`s).
    private(set) var pendingLessons: [TutorialLesson]?
    /// Lessons gone through — Settings → «Обучение» «Пройдено N из M».
    private(set) var completedLessons: Set<TutorialLesson>

    @ObservationIgnored private let defaultSteps: [SpotlightStep]
    @ObservationIgnored private let defaults: UserDefaults
    /// Which anchor instance reported each frame (see `SpotlightAnchor`).
    @ObservationIgnored private var frameOwners: [SpotlightTarget: UUID] = [:]

    static let completedKey = "spotlight_completed"
    /// The «Знакомство с Akifi» invitation was answered.
    static let introSeenKey = "tutorial_intro_seen"

    init(steps: [SpotlightStep] = SpotlightStep.allSteps, defaults: UserDefaults = .standard) {
        self.defaultSteps = steps
        self.steps = steps
        self.defaults = defaults
        self.completedLessons = TutorialProgress.load(defaults)
    }

    @ObservationIgnored
    private var completed: Bool {
        get { defaults.bool(forKey: Self.completedKey) }
        set { defaults.set(newValue, forKey: Self.completedKey) }
    }

    var currentStep: SpotlightStep? {
        guard isActive, currentStepIndex < steps.count else { return nil }
        return steps[currentStepIndex]
    }

    /// The frame to cut out for the current step — `nil` while its target
    /// isn't on screen (or has no size yet).
    var currentFrame: CGRect? {
        guard let step = currentStep,
              let frame = frames[step.target],
              frame.width > 0, frame.height > 0
        else { return nil }
        return frame
    }

    var requiredTab: AppTab? {
        currentStep?.tab
    }

    var totalSteps: Int { steps.count }

    // MARK: - Runs

    /// The whole tour, once (it never starts again by itself after it was
    /// finished or skipped).
    func start() {
        guard !completed else { return }
        begin(defaultSteps)
    }

    /// These lessons, now.
    func run(_ lessons: [TutorialLesson]) {
        begin(lessons.flatMap(\.steps))
    }

    private func begin(_ steps: [SpotlightStep]) {
        guard !steps.isEmpty else { return }
        self.steps = steps
        currentStepIndex = 0
        isActive = true
    }

    /// Settings → «Обучение»: run these lessons once Settings is closed.
    func request(_ lessons: [TutorialLesson]) {
        pendingLessons = lessons
    }

    func startPending() {
        guard let lessons = pendingLessons else { return }
        pendingLessons = nil
        run(lessons)
    }

    func next() {
        markLessonIfFinished(at: currentStepIndex)
        if currentStepIndex + 1 < steps.count {
            currentStepIndex += 1
        } else {
            finish()
        }
    }

    func skip() {
        finish()
    }

    func finish() {
        isActive = false
        completed = true
        currentStepIndex = 0
    }

    func reset() {
        completed = false
        currentStepIndex = 0
    }

    /// The whole tour from its first step, right now.
    func restart() {
        reset()
        start()
    }

    /// A lesson counts as gone through once its last step was passed.
    private func markLessonIfFinished(at index: Int) {
        guard steps.indices.contains(index),
              let lesson = TutorialLesson.lesson(for: steps[index].target) else { return }
        let following = steps.indices.contains(index + 1)
            ? TutorialLesson.lesson(for: steps[index + 1].target)
            : nil
        guard following != lesson, !completedLessons.contains(lesson) else { return }
        completedLessons.insert(lesson)
        TutorialProgress.save(completedLessons, to: defaults)
    }

    // MARK: - Invitation

    /// A new user is invited («Знакомство с Akifi») instead of the tour
    /// starting by itself.
    var shouldOfferIntro: Bool {
        !completed && !defaults.bool(forKey: Self.introSeenKey)
    }

    /// «Показать» runs the tour; «Позже» leaves it to Settings → «Обучение».
    func answerIntro(showTour: Bool) {
        defaults.set(true, forKey: Self.introSeenKey)
        if showTour {
            start()
        } else {
            completed = true
        }
    }

    // MARK: - Anchors

    func report(_ target: SpotlightTarget, frame: CGRect, owner: UUID) {
        frameOwners[target] = owner
        if frames[target] != frame {
            frames[target] = frame
        }
    }

    func withdraw(_ target: SpotlightTarget, owner: UUID) {
        guard frameOwners[target] == owner else { return }
        frameOwners[target] = nil
        frames[target] = nil
    }

    /// No step may point at nothing: called once the grace period after a
    /// step change has passed; if the step's target still isn't on screen
    /// (no budgets yet → no budget card, …) the tour moves on.
    func skipStepIfUnanchored() {
        guard isActive, currentStep != nil, currentFrame == nil else { return }
        next()
    }
}
