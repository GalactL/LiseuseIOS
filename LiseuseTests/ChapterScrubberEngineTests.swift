import Foundation
import XCTest
@testable import Liseuse

final class ChapterScrubberEngineTests: XCTestCase {
    private func makeEPUBSegments(count: Int = 4) -> [ChapterScrubberSegment] {
        let chapters = (0..<count).map { index in
            EPUBSpineChapter(
                index: index,
                idRef: "ch\(index + 1)",
                archivePath: "OEBPS/text/ch\(index + 1).xhtml",
                mediaType: "application/xhtml+xml",
                title: "Chapitre \(index + 1)"
            )
        }
        return ChapterScrubberSegment.forEPUB(chapters: chapters)
    }

    // MARK: - Segment Builders

    func testForEPUBSegmentBuilderAndFallbackTitles() {
        XCTAssertTrue(ChapterScrubberSegment.forEPUB(chapters: []).isEmpty)

        let chapters = [
            EPUBSpineChapter(index: 0, idRef: "c1", archivePath: "c1.xhtml", mediaType: "application/xhtml+xml", title: "Prologue"),
            EPUBSpineChapter(index: 1, idRef: "c2", archivePath: "c2.xhtml", mediaType: "application/xhtml+xml", title: "   "),
            EPUBSpineChapter(index: 2, idRef: "c3", archivePath: "c3.xhtml", mediaType: "application/xhtml+xml", title: nil),
            EPUBSpineChapter(index: 3, idRef: "c4", archivePath: "c4.xhtml", mediaType: "application/xhtml+xml", title: "Épilogue")
        ]

        let segments = ChapterScrubberSegment.forEPUB(chapters: chapters)
        XCTAssertEqual(segments.count, 4)

        XCTAssertEqual(segments[0].title, "Prologue")
        XCTAssertEqual(segments[0].startFraction, 0.0, accuracy: 0.0001)
        XCTAssertEqual(segments[0].endFraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(segments[0].targetChapterIndex, 0)
        XCTAssertNil(segments[0].targetPageIndex)

        XCTAssertEqual(segments[1].title, "Chapitre 2")
        XCTAssertEqual(segments[1].startFraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(segments[1].endFraction, 0.50, accuracy: 0.0001)

        XCTAssertEqual(segments[2].title, "Chapitre 3")
        XCTAssertEqual(segments[2].startFraction, 0.50, accuracy: 0.0001)
        XCTAssertEqual(segments[2].endFraction, 0.75, accuracy: 0.0001)

        XCTAssertEqual(segments[3].title, "Épilogue")
        XCTAssertEqual(segments[3].startFraction, 0.75, accuracy: 0.0001)
        XCTAssertEqual(segments[3].endFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(segments[3].targetChapterIndex, 3)
    }

    func testForPDFSegmentBuilderSortsDeduplicatesAndRequiresAtLeastTwoPages() {
        // Fewer than 2 distinct pages -> empty
        let singlePageOutline = [
            ReaderOutlineItem(id: "1", title: "Intro", level: 0, destination: .pdfPage(0)),
            ReaderOutlineItem(id: "2", title: "Doublon page 0", level: 0, destination: .pdfPage(0)),
            ReaderOutlineItem(id: "3", title: "Sans destination", level: 0, destination: nil)
        ]
        XCTAssertTrue(ChapterScrubberSegment.forPDF(outlineItems: singlePageOutline, pageCount: 10).isEmpty)
        XCTAssertTrue(ChapterScrubberSegment.forPDF(outlineItems: singlePageOutline, pageCount: 1).isEmpty)

        // Top-level items only, unsorted, with duplicate page & nested child ignored
        let nestedChild = ReaderOutlineItem(id: "child", title: "Sous-section", level: 1, destination: .pdfPage(2))
        let outline = [
            ReaderOutlineItem(id: "b", title: "Partie II", level: 0, destination: .pdfPage(5)),
            ReaderOutlineItem(id: "a", title: "Partie I", level: 0, destination: .pdfPage(0), children: [nestedChild]),
            ReaderOutlineItem(id: "dup", title: "Partie II bis", level: 0, destination: .pdfPage(5)),
            ReaderOutlineItem(id: "oob", title: "Hors bornes", level: 0, destination: .pdfPage(99)),
            ReaderOutlineItem(id: "c", title: "Conclusion", level: 0, destination: .pdfPage(9))
        ]

        let segments = ChapterScrubberSegment.forPDF(outlineItems: outline, pageCount: 11) // denominator = 10
        XCTAssertEqual(segments.count, 3)

        XCTAssertEqual(segments[0].title, "Partie I")
        XCTAssertEqual(segments[0].targetPageIndex, 0)
        XCTAssertNil(segments[0].targetChapterIndex)
        XCTAssertEqual(segments[0].startFraction, 0.0, accuracy: 0.0001)
        XCTAssertEqual(segments[0].endFraction, 0.5, accuracy: 0.0001)

        XCTAssertEqual(segments[1].title, "Partie II")
        XCTAssertEqual(segments[1].targetPageIndex, 5)
        XCTAssertEqual(segments[1].startFraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(segments[1].endFraction, 0.9, accuracy: 0.0001)

        XCTAssertEqual(segments[2].title, "Conclusion")
        XCTAssertEqual(segments[2].targetPageIndex, 9)
        XCTAssertEqual(segments[2].startFraction, 0.9, accuracy: 0.0001)
        XCTAssertEqual(segments[2].endFraction, 1.0, accuracy: 0.0001)
    }

    // MARK: - Continuous Fallback

    func testLessThanTwoSegmentsScrubContinuouslyWithoutLatching() {
        var emptyEngine = ChapterScrubberEngine(segments: [])
        emptyEngine.beginDrag(initialProgress: 0.1)
        let step = emptyEngine.updateDrag(
            rawProgress: 0.65,
            deltaPoints: 40,
            velocityPointsPerSecond: 80,
            trackWidth: 300
        )
        XCTAssertEqual(step.resolvedProgress, 0.65, accuracy: 0.0001)
        XCTAssertNil(step.activeSegmentIndex)
        XCTAssertNil(step.activeSegmentTitle)
        XCTAssertFalse(step.didTriggerChapterTick)
        XCTAssertFalse(step.didTriggerMagneticHaptic)
        XCTAssertFalse(step.isLatchedAtBoundary)

        let oneSegment = makeEPUBSegments(count: 1)
        var singleEngine = ChapterScrubberEngine(segments: oneSegment)
        singleEngine.beginDrag(initialProgress: 0.0)
        let singleStep = singleEngine.updateDrag(
            rawProgress: 0.5,
            deltaPoints: 50,
            velocityPointsPerSecond: 100,
            trackWidth: 300
        )
        XCTAssertEqual(singleStep.resolvedProgress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(singleStep.activeSegmentIndex, 0)
        XCTAssertEqual(singleStep.activeSegmentTitle, "Chapitre 1")
        XCTAssertFalse(singleStep.didTriggerChapterTick)
        XCTAssertFalse(singleStep.didTriggerMagneticHaptic)
        XCTAssertFalse(singleStep.isLatchedAtBoundary)
    }

    // MARK: - Continuous 1:1 Monotonic Chapter-by-Chapter Tracking

    func testSlowSequentialDragAcross45ChaptersVisitsEveryChapterWithoutSkips() {
        let segments = makeEPUBSegments(count: 45)
        var engine = ChapterScrubberEngine(segments: segments)
        let trackWidth = 300.0

        let initial = engine.beginDrag(
            initialProgress: 0.0,
            touchStartX: 0.0,
            trackWidth: trackWidth
        )
        XCTAssertEqual(initial.resolvedProgress, 0.0, accuracy: 1e-9)
        XCTAssertEqual(initial.activeSegmentIndex, 0)
        XCTAssertFalse(initial.isLatchedAtBoundary)

        var visitedChapters: [Int] = [0]
        var previousProgress = 0.0
        var tickCount = 0
        var timestamp: TimeInterval = 0.0

        // 1 pt steps across 300 pt track at 15 ms/pt (~100 ms per chapter, slow scrub)
        for point in 1...300 {
            timestamp += 0.015
            let step = engine.updateDrag(
                touchX: Double(point),
                deltaPoints: 1.0,
                velocityPointsPerSecond: 1.0 / 0.015,
                trackWidth: trackWidth,
                timestamp: timestamp
            )

            XCTAssertGreaterThanOrEqual(step.resolvedProgress, previousProgress)
            XCTAssertEqual(step.resolvedProgress, Double(point) / trackWidth, accuracy: 1e-9)
            XCTAssertFalse(step.isLatchedAtBoundary)

            if let idx = step.activeSegmentIndex, visitedChapters.last != idx {
                visitedChapters.append(idx)
            }
            if step.didTriggerChapterTick {
                tickCount += 1
            }

            previousProgress = step.resolvedProgress
        }

        XCTAssertEqual(previousProgress, 1.0, accuracy: 1e-9)
        XCTAssertEqual(visitedChapters, Array(0..<45))
        XCTAssertEqual(tickCount, 44)
    }

    func testBackwardScrubbingAcross45ChaptersVisitsEveryChapterSequentially() {
        let segments = makeEPUBSegments(count: 45)
        var engine = ChapterScrubberEngine(segments: segments)
        let trackWidth = 300.0

        let initial = engine.beginDrag(
            initialProgress: 1.0,
            touchStartX: trackWidth,
            trackWidth: trackWidth
        )
        XCTAssertEqual(initial.resolvedProgress, 1.0, accuracy: 1e-9)
        XCTAssertEqual(initial.activeSegmentIndex, 44)
        XCTAssertFalse(initial.isLatchedAtBoundary)

        var visitedChapters: [Int] = [44]
        var previousProgress = 1.0
        var tickCount = 0
        var timestamp: TimeInterval = 0.0

        for stepOffset in 1...300 {
            let x = trackWidth - Double(stepOffset)
            timestamp += 0.015
            let step = engine.updateDrag(
                touchX: x,
                deltaPoints: -1.0,
                velocityPointsPerSecond: -1.0 / 0.015,
                trackWidth: trackWidth,
                timestamp: timestamp
            )

            XCTAssertLessThanOrEqual(step.resolvedProgress, previousProgress)
            XCTAssertEqual(step.resolvedProgress, x / trackWidth, accuracy: 1e-9)
            XCTAssertFalse(step.isLatchedAtBoundary)

            if let idx = step.activeSegmentIndex, visitedChapters.last != idx {
                visitedChapters.append(idx)
            }
            if step.didTriggerChapterTick {
                tickCount += 1
            }

            previousProgress = step.resolvedProgress
        }

        XCTAssertEqual(previousProgress, 0.0, accuracy: 1e-9)
        XCTAssertEqual(visitedChapters, Array((0..<45).reversed()))
        XCTAssertEqual(tickCount, 44)
    }

    // MARK: - Near-Thumb Off-Center Grab & Endpoint Reachability

    func testNearThumbOffCenterGrabHasZeroInitialJumpAndReachesBothEndpoints() {
        let segments = makeEPUBSegments(count: 20)
        let trackWidth = 300.0
        let initialProgress = 0.50
        let thumbX = initialProgress * trackWidth // 150.0 pt

        for fingerOffsetFromThumb in [-20.0, 20.0] {
            var engine = ChapterScrubberEngine(segments: segments)
            let touchStartX = thumbX + fingerOffsetFromThumb

            let startResult = engine.beginDrag(
                initialProgress: initialProgress,
                touchStartX: touchStartX,
                trackWidth: trackWidth
            )
            XCTAssertTrue(engine.startedNearThumb)
            XCTAssertEqual(startResult.resolvedProgress, initialProgress, accuracy: 1e-9)

            // First 1 pt movement must not jump
            let firstMove = engine.updateDrag(
                touchX: touchStartX + 1.0,
                deltaPoints: 1.0,
                velocityPointsPerSecond: 60.0,
                trackWidth: trackWidth,
                timestamp: 0.016
            )
            XCTAssertGreaterThan(firstMove.resolvedProgress, initialProgress)
            XCTAssertLessThan(firstMove.resolvedProgress - initialProgress, 0.01)

            // Smooth drag to right edge reaches exact 1.0 monotonically
            var lastForward = firstMove.resolvedProgress
            var x = touchStartX + 2.0
            while x <= trackWidth {
                let step = engine.updateDrag(
                    touchX: x,
                    deltaPoints: 2.0,
                    velocityPointsPerSecond: 100.0,
                    trackWidth: trackWidth
                )
                XCTAssertGreaterThanOrEqual(step.resolvedProgress, lastForward)
                lastForward = step.resolvedProgress
                x += 2.0
            }
            let rightEdge = engine.updateDrag(
                touchX: trackWidth,
                deltaPoints: 1.0,
                velocityPointsPerSecond: 60.0,
                trackWidth: trackWidth
            )
            XCTAssertEqual(rightEdge.resolvedProgress, 1.0, accuracy: 1e-9)
            XCTAssertEqual(rightEdge.activeSegmentIndex, 19)

            // Smooth drag all the way to left edge reaches exact 0.0 monotonically
            var lastBackward = rightEdge.resolvedProgress
            var backX = trackWidth - 2.0
            while backX >= 0.0 {
                let step = engine.updateDrag(
                    touchX: backX,
                    deltaPoints: -2.0,
                    velocityPointsPerSecond: -100.0,
                    trackWidth: trackWidth
                )
                XCTAssertLessThanOrEqual(step.resolvedProgress, lastBackward)
                lastBackward = step.resolvedProgress
                backX -= 2.0
            }
            let leftEdge = engine.updateDrag(
                touchX: 0.0,
                deltaPoints: -1.0,
                velocityPointsPerSecond: -60.0,
                trackWidth: trackWidth
            )
            XCTAssertEqual(leftEdge.resolvedProgress, 0.0, accuracy: 1e-9)
            XCTAssertEqual(leftEdge.activeSegmentIndex, 0)
        }

        // Starting outside the 24 pt grab zone jumps cleanly once and tracks 1:1
        var farEngine = ChapterScrubberEngine(segments: segments)
        let farStart = farEngine.beginDrag(
            initialProgress: initialProgress,
            touchStartX: 240.0,
            trackWidth: trackWidth
        )
        XCTAssertFalse(farEngine.startedNearThumb)
        XCTAssertEqual(farStart.resolvedProgress, 0.80, accuracy: 1e-9)
        let farEnd = farEngine.updateDrag(
            touchX: trackWidth,
            deltaPoints: 60.0,
            velocityPointsPerSecond: 200.0,
            trackWidth: trackWidth
        )
        XCTAssertEqual(farEnd.resolvedProgress, 1.0, accuracy: 1e-9)
    }

    // MARK: - Boundary Jitter Deadband & Haptic Cooldown

    func testBoundaryJitterDeadbandPreventsDoubleFireWhilePreservingSegmentUpdates() {
        var engine = ChapterScrubberEngine(
            segments: makeEPUBSegments(count: 4),
            boundaryJitterDeadbandPoints: 0.75,
            minimumHapticInterval: 0.050
        )
        let trackWidth = 300.0 // Chapter 2 boundary is at 75.0 pt (0.25)

        engine.beginDrag(initialProgress: 74.0 / trackWidth)

        // Cross into Chapter 2 (75.2 pt) -> ticks once
        let enterCh2 = engine.updateDrag(
            rawProgress: 75.2 / trackWidth,
            deltaPoints: 1.2,
            velocityPointsPerSecond: 40.0,
            trackWidth: trackWidth,
            timestamp: 0.100
        )
        XCTAssertEqual(enterCh2.activeSegmentIndex, 1)
        XCTAssertEqual(enterCh2.activeSegmentTitle, "Chapitre 2")
        XCTAssertTrue(enterCh2.didTriggerChapterTick)
        XCTAssertFalse(enterCh2.isLatchedAtBoundary)

        // Sub-pixel jitter backward across boundary (74.9 pt, 0.3 pt < 0.75 pt deadband):
        // Segment updates immediately, but haptic does NOT double-fire.
        let jitterBack = engine.updateDrag(
            rawProgress: 74.9 / trackWidth,
            deltaPoints: -0.3,
            velocityPointsPerSecond: -10.0,
            trackWidth: trackWidth,
            timestamp: 0.200
        )
        XCTAssertEqual(jitterBack.activeSegmentIndex, 0)
        XCTAssertEqual(jitterBack.activeSegmentTitle, "Chapitre 1")
        XCTAssertFalse(jitterBack.didTriggerChapterTick)

        // Sub-pixel jitter forward back into Chapter 2 -> still no double-fire
        let jitterForward = engine.updateDrag(
            rawProgress: 75.2 / trackWidth,
            deltaPoints: 0.3,
            velocityPointsPerSecond: 10.0,
            trackWidth: trackWidth,
            timestamp: 0.300
        )
        XCTAssertEqual(jitterForward.activeSegmentIndex, 1)
        XCTAssertFalse(jitterForward.didTriggerChapterTick)

        // Deliberate backward move past deadband (73.5 pt, 1.7 pt >= 0.75 pt) -> ticks cleanly
        let deliberateBack = engine.updateDrag(
            rawProgress: 73.5 / trackWidth,
            deltaPoints: -1.7,
            velocityPointsPerSecond: -30.0,
            trackWidth: trackWidth,
            timestamp: 0.400
        )
        XCTAssertEqual(deliberateBack.activeSegmentIndex, 0)
        XCTAssertEqual(deliberateBack.activeSegmentTitle, "Chapitre 1")
        XCTAssertTrue(deliberateBack.didTriggerChapterTick)
    }

    func testHapticCooldownRateLimitsRapidFlickWithoutDroppingSegmentUpdates() {
        let segments = makeEPUBSegments(count: 45)
        var engine = ChapterScrubberEngine(
            segments: segments,
            boundaryJitterDeadbandPoints: 0.75,
            minimumHapticInterval: 0.050
        )
        let trackWidth = 300.0

        engine.beginDrag(initialProgress: 0.0)

        var tickTimestamps: [TimeInterval] = []
        var timestamp: TimeInterval = 0.0

        // Rapid 80 ms flick across all 45 chapters (16 frames @ 5 ms each)
        for frame in 1...16 {
            timestamp = Double(frame) * 0.005
            let progress = Double(frame) / 16.0
            let step = engine.updateDrag(
                rawProgress: progress,
                deltaPoints: trackWidth / 16.0,
                velocityPointsPerSecond: trackWidth / 0.080,
                trackWidth: trackWidth,
                timestamp: timestamp
            )

            // Segment index must ALWAYS match resolved progress with zero drops
            let expectedSegment = engine.segment(forProgress: step.resolvedProgress)
            XCTAssertEqual(step.activeSegmentIndex, expectedSegment?.index)
            XCTAssertEqual(step.activeSegmentTitle, expectedSegment?.title)
            XCTAssertFalse(step.isLatchedAtBoundary)

            if step.didTriggerChapterTick {
                tickTimestamps.append(timestamp)
            }
        }

        // In 80 ms with 50 ms cooldown, at most 2 ticks can fire (e.g. at 5 ms and >= 55 ms)
        XCTAssertEqual(tickTimestamps.count, 2)
        if tickTimestamps.count >= 2 {
            XCTAssertGreaterThanOrEqual(tickTimestamps[1] - tickTimestamps[0], 0.050 - 1e-9)
        }
    }
}
