import Foundation

/// The checklist beside the photo while a receipt is read. Each stage is
/// a real event of the scan, in this order on screen (the request is sent
/// while Vision still reads, but is ticked after it).
enum ReceiptScanStage: Int, CaseIterable, Comparable, Sendable {
    /// The photo is prepared (downscaled, upright).
    case prepared
    /// Apple Vision read N lines on the phone.
    case read
    /// A clear «итого / total» was found on the phone (skipped otherwise).
    case total
    /// The photo went to the server.
    case sent
    /// The server answered with N items (or failed — then the phone's total).
    case parsed
    /// The items got the user's categories.
    case categories
    /// Done: the result screen follows.
    case done

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// When each stage appears. A stage shows once its event happened and the
/// one before it has been on screen for `minimumStep` (nothing flashes),
/// in checklist order. When the answer arrives the remaining stages are
/// squeezed so «Готово» shows at most `maximumFinalDelay` after it — the
/// animation never holds the result back. Pure; times are seconds since
/// the scan started.
struct ReceiptStagePacer: Equatable, Sendable {
    var minimumStep: TimeInterval = 0.35
    var maximumFinalDelay: TimeInterval = 0.4

    /// When each stage's event happened.
    private(set) var events: [ReceiptScanStage: TimeInterval] = [:]
    /// Stages that resolved without a row (no confident total; Vision
    /// overtaken by the server's answer).
    private(set) var skipped: Set<ReceiptScanStage> = []

    init(minimumStep: TimeInterval = 0.35, maximumFinalDelay: TimeInterval = 0.4) {
        self.minimumStep = minimumStep
        self.maximumFinalDelay = maximumFinalDelay
    }

    /// The stage's event happened at `time` (the first report wins).
    mutating func record(_ stage: ReceiptScanStage, at time: TimeInterval) {
        guard events[stage] == nil else { return }
        events[stage] = time
        skipped.remove(stage)
    }

    /// The stage resolved at `time` without showing.
    mutating func skip(_ stage: ReceiptScanStage, at time: TimeInterval) {
        guard events[stage] == nil else { return }
        events[stage] = time
        skipped.insert(stage)
    }

    func isResolved(_ stage: ReceiptScanStage) -> Bool { events[stage] != nil }

    /// The visible stages and when each appears, in order. Stops at the
    /// first unresolved stage — later events wait for it.
    func schedule() -> [(stage: ReceiptScanStage, time: TimeInterval)] {
        var shown: [(stage: ReceiptScanStage, time: TimeInterval)] = []
        var previous: TimeInterval?
        for stage in ReceiptScanStage.allCases {
            guard let event = events[stage] else { break }
            if skipped.contains(stage) { continue }
            let time = previous.map { max(event, $0 + minimumStep) } ?? event
            shown.append((stage, time))
            previous = time
        }

        // The answer is in: squeeze what is still to come into the window.
        guard let answer = events[.done],
              let last = shown.last, last.stage == .done,
              last.time > answer + maximumFinalDelay
        else { return shown }
        let deadline = answer + maximumFinalDelay
        guard let firstLate = shown.firstIndex(where: { $0.time > answer }) else { return shown }
        let start = firstLate > 0 ? max(shown[firstLate - 1].time, answer) : answer
        let count = shown.count - firstLate
        let step = (deadline - start) / Double(count)
        for (offset, index) in (firstLate..<shown.count).enumerated() {
            shown[index].time = start + step * Double(offset + 1)
        }
        return shown
    }

    /// How many stages are on screen at `time`.
    func visibleCount(at time: TimeInterval) -> Int {
        schedule().filter { $0.time <= time + 1e-9 }.count
    }

    /// When the next stage appears after `time`, if one is scheduled.
    func nextChange(after time: TimeInterval) -> TimeInterval? {
        schedule().first { $0.time > time + 1e-9 }?.time
    }
}
