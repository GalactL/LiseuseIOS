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
    static let defaultNearThumbGrabRadius: Double = 24.0
    static let defaultBoundaryJitterDeadbandPoints: Double = 0.75
    static let defaultMinimumHapticInterval: TimeInterval = 0.050

    struct ScrubStepResult: Equatable, Sendable {
        let resolvedProgress: Double
        let activeSegmentIndex: Int?
        let activeSegmentTitle: String?
        let didTriggerChapterTick: Bool
        let isLatchedAtBoundary: Bool

        var didTriggerMagneticHaptic: Bool {
            didTriggerChapterTick
        }
    }

    private static let boundaryEpsilon: Double = 1e-9

    let segments: [ChapterScrubberSegment]
    let nearThumbGrabRadius: Double
    let boundaryJitterDeadbandPoints: Double
    let minimumHapticInterval: TimeInterval

    private(set) var startedNearThumb: Bool = false
    private(set) var initialFingerOffset: Double = 0.0

    private var isDragging: Bool = false
    private var lastResolvedProgress: Double = 0.0
    private var anchorTouchX: Double? = nil
    private var anchorThumbX: Double? = nil
    private var lastTickedSegmentIndex: Int? = nil
    private var lastTickProgress: Double? = nil
    private var lastHapticTimestamp: TimeInterval? = nil

    init(
        segments: [ChapterScrubberSegment],
        nearThumbGrabRadius: Double = ChapterScrubberEngine.defaultNearThumbGrabRadius,
        boundaryJitterDeadbandPoints: Double = ChapterScrubberEngine.defaultBoundaryJitterDeadbandPoints,
        minimumHapticInterval: TimeInterval = ChapterScrubberEngine.defaultMinimumHapticInterval
    ) {
        self.segments = segments
        self.nearThumbGrabRadius = nearThumbGrabRadius.isFinite
            ? max(0.0, nearThumbGrabRadius)
            : Self.defaultNearThumbGrabRadius
        self.boundaryJitterDeadbandPoints = boundaryJitterDeadbandPoints.isFinite
            ? max(0.0, boundaryJitterDeadbandPoints)
            : Self.defaultBoundaryJitterDeadbandPoints
        self.minimumHapticInterval = minimumHapticInterval.isFinite
            ? max(0.0, minimumHapticInterval)
            : Self.defaultMinimumHapticInterval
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

    @discardableResult
    mutating func beginDrag(
        initialProgress: Double,
        touchStartX: Double? = nil,
        trackWidth: Double? = nil
    ) -> ScrubStepResult {
        isDragging = true
        let clampedInitial = Self.clampProgress(initialProgress)
        let resolvedInitial: Double

        if let touchStartX,
           let trackWidth,
           touchStartX.isFinite,
           trackWidth.isFinite,
           trackWidth > 0 {
            let currentThumbX = clampedInitial * trackWidth
            let isNearThumb = abs(touchStartX - currentThumbX) <= nearThumbGrabRadius
            startedNearThumb = isNearThumb

            if isNearThumb {
                initialFingerOffset = currentThumbX - touchStartX
                anchorTouchX = min(max(touchStartX, 0.0), trackWidth)
                anchorThumbX = currentThumbX
                resolvedInitial = clampedInitial
            } else {
                initialFingerOffset = 0.0
                anchorTouchX = nil
                anchorThumbX = nil
                resolvedInitial = Self.clampProgress(touchStartX / trackWidth)
            }
        } else {
            startedNearThumb = false
            initialFingerOffset = 0.0
            anchorTouchX = nil
            anchorThumbX = nil
            resolvedInitial = clampedInitial
        }

        lastResolvedProgress = resolvedInitial
        let active = segment(forProgress: resolvedInitial)
        lastTickedSegmentIndex = active?.index
        lastTickProgress = nil
        lastHapticTimestamp = nil

        return ScrubStepResult(
            resolvedProgress: resolvedInitial,
            activeSegmentIndex: active?.index,
            activeSegmentTitle: active?.title,
            didTriggerChapterTick: false,
            isLatchedAtBoundary: false
        )
    }

    func resolvedProgress(forTouchX touchX: Double, trackWidth: Double) -> Double {
        guard trackWidth.isFinite, trackWidth > 0, touchX.isFinite else {
            return lastResolvedProgress
        }

        guard startedNearThumb,
              let anchorTouchX,
              let anchorThumbX else {
            return Self.clampProgress(touchX / trackWidth)
        }

        if touchX <= 0.0 {
            if anchorTouchX <= Self.boundaryEpsilon && abs(touchX) <= Self.boundaryEpsilon {
                return Self.clampProgress(anchorThumbX / trackWidth)
            }
            return 0.0
        }

        if touchX >= trackWidth {
            if trackWidth - anchorTouchX <= Self.boundaryEpsilon
                && abs(touchX - trackWidth) <= Self.boundaryEpsilon {
                return Self.clampProgress(anchorThumbX / trackWidth)
            }
            return 1.0
        }

        let mappedX: Double
        if touchX <= anchorTouchX {
            if anchorTouchX <= Self.boundaryEpsilon {
                mappedX = anchorThumbX
            } else {
                // Linearly blends initialFingerOffset -> 0 as finger approaches 0.
                let t = touchX / anchorTouchX
                mappedX = anchorThumbX * t
            }
        } else {
            let remainingToEnd = trackWidth - anchorTouchX
            if remainingToEnd <= Self.boundaryEpsilon {
                mappedX = anchorThumbX
            } else {
                // Linearly blends initialFingerOffset -> 0 as finger approaches trackWidth.
                let t = (touchX - anchorTouchX) / remainingToEnd
                mappedX = anchorThumbX + (trackWidth - anchorThumbX) * t
            }
        }

        return Self.clampProgress(mappedX / trackWidth)
    }

    mutating func updateDrag(
        touchX: Double,
        deltaPoints: Double,
        velocityPointsPerSecond: Double,
        trackWidth: Double,
        timestamp: TimeInterval? = nil
    ) -> ScrubStepResult {
        let mappedProgress = resolvedProgress(forTouchX: touchX, trackWidth: trackWidth)
        return updateDrag(
            rawProgress: mappedProgress,
            deltaPoints: deltaPoints,
            velocityPointsPerSecond: velocityPointsPerSecond,
            trackWidth: trackWidth,
            timestamp: timestamp
        )
    }

    mutating func updateDrag(
        rawProgress: Double,
        deltaPoints: Double,
        velocityPointsPerSecond: Double,
        trackWidth: Double,
        timestamp: TimeInterval? = nil
    ) -> ScrubStepResult {
        _ = deltaPoints
        _ = velocityPointsPerSecond

        let clamped = Self.clampProgress(rawProgress)
        if !isDragging {
            isDragging = true
        }

        lastResolvedProgress = clamped
        let active = segment(forProgress: clamped)
        let newIndex = active?.index

        guard segments.count >= 2 else {
            return ScrubStepResult(
                resolvedProgress: clamped,
                activeSegmentIndex: newIndex,
                activeSegmentTitle: active?.title,
                didTriggerChapterTick: false,
                isLatchedAtBoundary: false
            )
        }

        var didTriggerTick = false
        if let newIndex, newIndex != lastTickedSegmentIndex {
            let passesDeadband: Bool
            if let lastTickProgress, trackWidth.isFinite, trackWidth > 0 {
                let distancePoints = abs(clamped - lastTickProgress) * trackWidth
                let effectiveDeadband = min(
                    boundaryJitterDeadbandPoints,
                    max(0.0, (trackWidth / Double(segments.count)) * 0.25)
                )
                passesDeadband = distancePoints >= effectiveDeadband
            } else {
                passesDeadband = true
            }

            let passesCooldown: Bool
            if let timestamp, timestamp.isFinite,
               let lastHapticTimestamp,
               timestamp >= lastHapticTimestamp {
                passesCooldown = (timestamp - lastHapticTimestamp) >= minimumHapticInterval
            } else {
                passesCooldown = true
            }

            if passesDeadband && passesCooldown {
                didTriggerTick = true
                lastTickedSegmentIndex = newIndex
                lastTickProgress = clamped
                if let timestamp, timestamp.isFinite {
                    lastHapticTimestamp = timestamp
                }
            }
        }

        return ScrubStepResult(
            resolvedProgress: clamped,
            activeSegmentIndex: newIndex,
            activeSegmentTitle: active?.title,
            didTriggerChapterTick: didTriggerTick,
            isLatchedAtBoundary: false
        )
    }

    mutating func endDrag() {
        isDragging = false
        startedNearThumb = false
        initialFingerOffset = 0.0
        anchorTouchX = nil
        anchorThumbX = nil
        lastTickProgress = nil
        lastHapticTimestamp = nil
    }

    private static func clampProgress(_ value: Double) -> Double {
        guard value.isFinite else {
            return 0.0
        }
        return min(max(value, 0.0), 1.0)
    }
}
