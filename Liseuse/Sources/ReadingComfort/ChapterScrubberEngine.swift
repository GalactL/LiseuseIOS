import Foundation

struct ChapterScrubberSegment: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let index: Int
    let title: String
    let startFraction: Double
    let endFraction: Double
    let targetPageIndex: Int?
    let targetChapterIndex: Int?

    static func forEPUB(chapters: [EPUBSpineChapter]) -> [ChapterScrubberSegment] {
        guard !chapters.isEmpty else {
            return []
        }

        let total = Double(chapters.count)
        return chapters.enumerated().map { position, chapter in
            let start = Double(position) / total
            let end = Double(position + 1) / total
            let trimmedTitle = chapter.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedTitle = trimmedTitle.isEmpty ? "Chapitre \(position + 1)" : trimmedTitle

            return ChapterScrubberSegment(
                id: "epub-\(chapter.index)",
                index: position,
                title: resolvedTitle,
                startFraction: start,
                endFraction: end,
                targetPageIndex: nil,
                targetChapterIndex: chapter.index
            )
        }
    }

    static func forPDF(
        outlineItems: [ReaderOutlineItem],
        pageCount: Int
    ) -> [ChapterScrubberSegment] {
        guard pageCount >= 2, !outlineItems.isEmpty else {
            return []
        }

        struct Candidate {
            let originalOrder: Int
            let pageIndex: Int
            let title: String
        }

        var candidates: [Candidate] = []
        candidates.reserveCapacity(outlineItems.count)

        for (order, item) in outlineItems.enumerated() {
            guard case let .pdfPage(pageIndex) = item.destination,
                  pageIndex >= 0,
                  pageIndex < pageCount else {
                continue
            }
            let trimmedTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = trimmedTitle.isEmpty ? "Page \(pageIndex + 1)" : trimmedTitle
            candidates.append(
                Candidate(
                    originalOrder: order,
                    pageIndex: pageIndex,
                    title: resolvedTitle
                )
            )
        }

        let sorted = candidates.sorted { lhs, rhs in
            if lhs.pageIndex != rhs.pageIndex {
                return lhs.pageIndex < rhs.pageIndex
            }
            return lhs.originalOrder < rhs.originalOrder
        }

        var deduplicated: [Candidate] = []
        var seenPages = Set<Int>()
        for candidate in sorted where seenPages.insert(candidate.pageIndex).inserted {
            deduplicated.append(candidate)
        }

        guard deduplicated.count >= 2 else {
            return []
        }

        let denominator = Double(pageCount - 1)
        return deduplicated.enumerated().map { index, entry in
            let start = min(max(Double(entry.pageIndex) / denominator, 0.0), 1.0)
            let end: Double
            if index + 1 < deduplicated.count {
                let nextPage = deduplicated[index + 1].pageIndex
                end = min(max(Double(nextPage) / denominator, start), 1.0)
            } else {
                end = 1.0
            }

            return ChapterScrubberSegment(
                id: "pdf-\(index)-\(entry.pageIndex)",
                index: index,
                title: entry.title,
                startFraction: start,
                endFraction: end,
                targetPageIndex: entry.pageIndex,
                targetChapterIndex: nil
            )
        }
    }
}

struct ChapterScrubberEngine: Equatable, Sendable {
    static let defaultFastVelocityThreshold: Double = 450.0
    static let defaultBreakthroughDistance: Double = 28.0

    struct ScrubStepResult: Equatable, Sendable {
        let resolvedProgress: Double
        let activeSegmentIndex: Int?
        let activeSegmentTitle: String?
        let didTriggerMagneticHaptic: Bool
        let isLatchedAtBoundary: Bool
    }

    private static let boundaryEpsilon: Double = 1e-9

    let segments: [ChapterScrubberSegment]
    let fastVelocityThreshold: Double
    let breakthroughDistance: Double

    private var isDragging: Bool = false
    private var lastResolvedProgress: Double = 0.0
    private var latchedBoundaryFraction: Double? = nil
    private var latchedSegmentIndex: Int? = nil
    private var latchDirection: Double = 0.0
    private var accumulatedBreakthroughDistance: Double = 0.0

    init(
        segments: [ChapterScrubberSegment],
        fastVelocityThreshold: Double = ChapterScrubberEngine.defaultFastVelocityThreshold,
        breakthroughDistance: Double = ChapterScrubberEngine.defaultBreakthroughDistance
    ) {
        self.segments = segments
        self.fastVelocityThreshold = fastVelocityThreshold.isFinite
            ? max(0.0, fastVelocityThreshold)
            : Self.defaultFastVelocityThreshold
        self.breakthroughDistance = breakthroughDistance.isFinite
            ? max(0.0, breakthroughDistance)
            : Self.defaultBreakthroughDistance
    }

    func segment(forProgress progress: Double) -> ChapterScrubberSegment? {
        guard !segments.isEmpty else {
            return nil
        }

        let clamped = Self.clampProgress(progress)
        if clamped >= 1.0 - Self.boundaryEpsilon {
            return segments.last
        }

        for segment in segments {
            if clamped >= segment.startFraction - Self.boundaryEpsilon
                && clamped < segment.endFraction - Self.boundaryEpsilon {
                return segment
            }
        }

        return nil
    }

    mutating func beginDrag(initialProgress: Double) {
        isDragging = true
        lastResolvedProgress = Self.clampProgress(initialProgress)
        clearLatch()
    }

    mutating func updateDrag(
        rawProgress: Double,
        deltaPoints: Double,
        velocityPointsPerSecond: Double,
        trackWidth: Double
    ) -> ScrubStepResult {
        _ = trackWidth
        let clamped = Self.clampProgress(rawProgress)
        let safeDelta = deltaPoints.isFinite ? deltaPoints : 0.0
        let safeVelocity = velocityPointsPerSecond.isFinite ? velocityPointsPerSecond : 0.0

        if !isDragging {
            isDragging = true
        }

        // Single or zero segment: continuous scrubber without magnetic stops.
        guard segments.count >= 2 else {
            clearLatch()
            lastResolvedProgress = clamped
            let active = segment(forProgress: clamped)
            return ScrubStepResult(
                resolvedProgress: clamped,
                activeSegmentIndex: active?.index,
                activeSegmentTitle: active?.title,
                didTriggerMagneticHaptic: false,
                isLatchedAtBoundary: false
            )
        }

        // Fast scrub traverses smoothly across chapters without magnetic latching.
        if abs(safeVelocity) >= fastVelocityThreshold {
            clearLatch()
            lastResolvedProgress = clamped
            let active = segment(forProgress: clamped)
            return ScrubStepResult(
                resolvedProgress: clamped,
                activeSegmentIndex: active?.index,
                activeSegmentTitle: active?.title,
                didTriggerMagneticHaptic: false,
                isLatchedAtBoundary: false
            )
        }

        // Handle active magnetic latch at a chapter boundary.
        if let latchedFraction = latchedBoundaryFraction {
            let signedDelta = safeDelta * latchDirection

            let reversedPastBoundary =
                (latchDirection > 0 && clamped < latchedFraction - Self.boundaryEpsilon) ||
                (latchDirection < 0 && clamped > latchedFraction + Self.boundaryEpsilon)

            if reversedPastBoundary {
                clearLatch()
                lastResolvedProgress = clamped
                let active = segment(forProgress: clamped)
                return ScrubStepResult(
                    resolvedProgress: clamped,
                    activeSegmentIndex: active?.index,
                    activeSegmentTitle: active?.title,
                    didTriggerMagneticHaptic: false,
                    isLatchedAtBoundary: false
                )
            }

            if signedDelta < 0 {
                accumulatedBreakthroughDistance = max(0.0, accumulatedBreakthroughDistance + signedDelta)
            } else {
                accumulatedBreakthroughDistance += signedDelta
            }

            if abs(accumulatedBreakthroughDistance) >= breakthroughDistance {
                clearLatch()
                lastResolvedProgress = clamped
                let active = segment(forProgress: clamped)
                return ScrubStepResult(
                    resolvedProgress: clamped,
                    activeSegmentIndex: active?.index,
                    activeSegmentTitle: active?.title,
                    didTriggerMagneticHaptic: false,
                    isLatchedAtBoundary: false
                )
            }

            let latchedSegment = latchedSegmentIndex.flatMap { index in
                segments.first(where: { $0.index == index })
            } ?? segment(forProgress: latchedFraction)

            return ScrubStepResult(
                resolvedProgress: latchedFraction,
                activeSegmentIndex: latchedSegment?.index,
                activeSegmentTitle: latchedSegment?.title,
                didTriggerMagneticHaptic: false,
                isLatchedAtBoundary: true
            )
        }

        // Not currently latched: check whether movement crossed an internal chapter boundary.
        if clamped > lastResolvedProgress + Self.boundaryEpsilon {
            if let crossed = segments.first(where: { seg in
                seg.index > 0
                    && lastResolvedProgress < seg.startFraction - Self.boundaryEpsilon
                    && clamped >= seg.startFraction - Self.boundaryEpsilon
            }) {
                latchedBoundaryFraction = crossed.startFraction
                latchedSegmentIndex = crossed.index
                latchDirection = 1.0
                accumulatedBreakthroughDistance = 0.0
                lastResolvedProgress = crossed.startFraction

                return ScrubStepResult(
                    resolvedProgress: crossed.startFraction,
                    activeSegmentIndex: crossed.index,
                    activeSegmentTitle: crossed.title,
                    didTriggerMagneticHaptic: true,
                    isLatchedAtBoundary: true
                )
            }
        } else if clamped < lastResolvedProgress - Self.boundaryEpsilon {
            if let crossed = segments.last(where: { seg in
                seg.index > 0
                    && lastResolvedProgress > seg.startFraction + Self.boundaryEpsilon
                    && clamped <= seg.startFraction + Self.boundaryEpsilon
            }) {
                latchedBoundaryFraction = crossed.startFraction
                latchedSegmentIndex = crossed.index
                latchDirection = -1.0
                accumulatedBreakthroughDistance = 0.0
                lastResolvedProgress = crossed.startFraction

                return ScrubStepResult(
                    resolvedProgress: crossed.startFraction,
                    activeSegmentIndex: crossed.index,
                    activeSegmentTitle: crossed.title,
                    didTriggerMagneticHaptic: true,
                    isLatchedAtBoundary: true
                )
            }
        }

        lastResolvedProgress = clamped
        let active = segment(forProgress: clamped)
        return ScrubStepResult(
            resolvedProgress: clamped,
            activeSegmentIndex: active?.index,
            activeSegmentTitle: active?.title,
            didTriggerMagneticHaptic: false,
            isLatchedAtBoundary: false
        )
    }

    mutating func endDrag() {
        isDragging = false
        clearLatch()
    }

    private mutating func clearLatch() {
        latchedBoundaryFraction = nil
        latchedSegmentIndex = nil
        latchDirection = 0.0
        accumulatedBreakthroughDistance = 0.0
    }

    private static func clampProgress(_ value: Double) -> Double {
        guard value.isFinite else {
            return 0.0
        }
        return min(max(value, 0.0), 1.0)
    }
}
