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
        XCTAssertFalse(singleStep.didTriggerMagneticHaptic)
        XCTAssertFalse(singleStep.isLatchedAtBoundary)
    }

    // MARK: - Normal-Speed Magnetic Snap & Breakthrough

    func testNormalSpeedMagneticSnapHapticAndBreakthroughDistance() {
        var engine = ChapterScrubberEngine(
            segments: makeEPUBSegments(count: 4),
            fastVelocityThreshold: 450.0,
            breakthroughDistance: 28.0
        )

        engine.beginDrag(initialProgress: 0.10)

        // Move inside Chapter 1: no snap
        let step1 = engine.updateDrag(
            rawProgress: 0.20,
            deltaPoints: 30,
            velocityPointsPerSecond: 120,
            trackWidth: 300
        )
        XCTAssertEqual(step1.resolvedProgress, 0.20, accuracy: 0.0001)
        XCTAssertEqual(step1.activeSegmentIndex, 0)
        XCTAssertEqual(step1.activeSegmentTitle, "Chapitre 1")
        XCTAssertFalse(step1.didTriggerMagneticHaptic)
        XCTAssertFalse(step1.isLatchedAtBoundary)

        // Cross Chapter 2 boundary (0.25) slowly -> snaps & fires magnetic haptic once
        let snapStep = engine.updateDrag(
            rawProgress: 0.28,
            deltaPoints: 24,
            velocityPointsPerSecond: 140,
            trackWidth: 300
        )
        XCTAssertEqual(snapStep.resolvedProgress, 0.25, accuracy: 0.0001)
        XCTAssertEqual(snapStep.activeSegmentIndex, 1)
        XCTAssertEqual(snapStep.activeSegmentTitle, "Chapitre 2")
        XCTAssertTrue(snapStep.didTriggerMagneticHaptic)
        XCTAssertTrue(snapStep.isLatchedAtBoundary)

        // Subsequent push below breakthroughDistance (14 < 28) stays latched without repeating haptic
        let holdStep = engine.updateDrag(
            rawProgress: 0.30,
            deltaPoints: 14,
            velocityPointsPerSecond: 100,
            trackWidth: 300
        )
        XCTAssertEqual(holdStep.resolvedProgress, 0.25, accuracy: 0.0001)
        XCTAssertEqual(holdStep.activeSegmentIndex, 1)
        XCTAssertEqual(holdStep.activeSegmentTitle, "Chapitre 2")
        XCTAssertFalse(holdStep.didTriggerMagneticHaptic)
        XCTAssertTrue(holdStep.isLatchedAtBoundary)

        // Pushing another 16 pt (14 + 16 = 30 >= 28) breaks through cleanly
        let breakthroughStep = engine.updateDrag(
            rawProgress: 0.34,
            deltaPoints: 16,
            velocityPointsPerSecond: 110,
            trackWidth: 300
        )
        XCTAssertEqual(breakthroughStep.resolvedProgress, 0.34, accuracy: 0.0001)
        XCTAssertEqual(breakthroughStep.activeSegmentIndex, 1)
        XCTAssertEqual(breakthroughStep.activeSegmentTitle, "Chapitre 2")
        XCTAssertFalse(breakthroughStep.didTriggerMagneticHaptic)
        XCTAssertFalse(breakthroughStep.isLatchedAtBoundary)

        // Continuing to next boundary (0.50) latches again with haptic
        let nextSnap = engine.updateDrag(
            rawProgress: 0.52,
            deltaPoints: 54,
            velocityPointsPerSecond: 150,
            trackWidth: 300
        )
        XCTAssertEqual(nextSnap.resolvedProgress, 0.50, accuracy: 0.0001)
        XCTAssertEqual(nextSnap.activeSegmentIndex, 2)
        XCTAssertEqual(nextSnap.activeSegmentTitle, "Chapitre 3")
        XCTAssertTrue(nextSnap.didTriggerMagneticHaptic)
        XCTAssertTrue(nextSnap.isLatchedAtBoundary)
    }

    func testReverseAwayFromLatchedBoundaryUnlatchesFreely() {
        var engine = ChapterScrubberEngine(
            segments: makeEPUBSegments(count: 4),
            fastVelocityThreshold: 450.0,
            breakthroughDistance: 28.0
        )

        engine.beginDrag(initialProgress: 0.20)
        let latched = engine.updateDrag(
            rawProgress: 0.27,
            deltaPoints: 21,
            velocityPointsPerSecond: 120,
            trackWidth: 300
        )
        XCTAssertTrue(latched.isLatchedAtBoundary)
        XCTAssertEqual(latched.resolvedProgress, 0.25, accuracy: 0.0001)

        // User reverses back below 0.25 -> unlatches immediately and moves freely
        let reversed = engine.updateDrag(
            rawProgress: 0.21,
            deltaPoints: -12,
            velocityPointsPerSecond: -90,
            trackWidth: 300
        )
        XCTAssertFalse(reversed.isLatchedAtBoundary)
        XCTAssertFalse(reversed.didTriggerMagneticHaptic)
        XCTAssertEqual(reversed.resolvedProgress, 0.21, accuracy: 0.0001)
        XCTAssertEqual(reversed.activeSegmentIndex, 0)
    }

    func testBackwardCrossLatchesAndBreaksThrough() {
        var engine = ChapterScrubberEngine(
            segments: makeEPUBSegments(count: 4),
            fastVelocityThreshold: 450.0,
            breakthroughDistance: 28.0
        )

        engine.beginDrag(initialProgress: 0.65)

        // Drag backward across 0.50 -> snaps to 0.50 with haptic
        let snapBack = engine.updateDrag(
            rawProgress: 0.45,
            deltaPoints: -60,
            velocityPointsPerSecond: -150,
            trackWidth: 300
        )
        XCTAssertEqual(snapBack.resolvedProgress, 0.50, accuracy: 0.0001)
        XCTAssertTrue(snapBack.didTriggerMagneticHaptic)
        XCTAssertTrue(snapBack.isLatchedAtBoundary)

        // Push backward beyond breakthroughDistance (-30 -> abs 30 >= 28) -> breaks through into Chapter 2
        let broken = engine.updateDrag(
            rawProgress: 0.40,
            deltaPoints: -30,
            velocityPointsPerSecond: -120,
            trackWidth: 300
        )
        XCTAssertEqual(broken.resolvedProgress, 0.40, accuracy: 0.0001)
        XCTAssertEqual(broken.activeSegmentIndex, 1)
        XCTAssertEqual(broken.activeSegmentTitle, "Chapitre 2")
        XCTAssertFalse(broken.isLatchedAtBoundary)
        XCTAssertFalse(broken.didTriggerMagneticHaptic)
    }

    // MARK: - Lift-and-Re-Drag Crossing

    func testLiftAndReDragAtBoundaryCrossesCleanly() {
        var engine = ChapterScrubberEngine(
            segments: makeEPUBSegments(count: 4),
            fastVelocityThreshold: 450.0,
            breakthroughDistance: 28.0
        )

        engine.beginDrag(initialProgress: 0.15)
        let latched = engine.updateDrag(
            rawProgress: 0.27,
            deltaPoints: 36,
            velocityPointsPerSecond: 140,
            trackWidth: 300
        )
        XCTAssertEqual(latched.resolvedProgress, 0.25, accuracy: 0.0001)
        XCTAssertTrue(latched.isLatchedAtBoundary)

        // User lifts finger
        engine.endDrag()

        // User starts a new drag from 0.25 and moves into Chapter 2 -> crosses immediately
        engine.beginDrag(initialProgress: 0.25)
        let resumed = engine.updateDrag(
            rawProgress: 0.30,
            deltaPoints: 15,
            velocityPointsPerSecond: 90,
            trackWidth: 300
        )
        XCTAssertEqual(resumed.resolvedProgress, 0.30, accuracy: 0.0001)
        XCTAssertEqual(resumed.activeSegmentIndex, 1)
        XCTAssertEqual(resumed.activeSegmentTitle, "Chapitre 2")
        XCTAssertFalse(resumed.isLatchedAtBoundary)
        XCTAssertFalse(resumed.didTriggerMagneticHaptic)
    }

    // MARK: - Fast-Velocity Smooth Traversal

    func testFastVelocityTraversesSmoothlyAcrossMultipleChapters() {
        var engine = ChapterScrubberEngine(
            segments: makeEPUBSegments(count: 4),
            fastVelocityThreshold: 450.0,
            breakthroughDistance: 28.0
        )

        engine.beginDrag(initialProgress: 0.05)

        // Fast scrub crosses 0.25, 0.50, and 0.75 in one swift drag without stopping
        let fastForward = engine.updateDrag(
            rawProgress: 0.85,
            deltaPoints: 240,
            velocityPointsPerSecond: 600.0,
            trackWidth: 300
        )
        XCTAssertEqual(fastForward.resolvedProgress, 0.85, accuracy: 0.0001)
        XCTAssertEqual(fastForward.activeSegmentIndex, 3)
        XCTAssertEqual(fastForward.activeSegmentTitle, "Chapitre 4")
        XCTAssertFalse(fastForward.didTriggerMagneticHaptic)
        XCTAssertFalse(fastForward.isLatchedAtBoundary)

        // Fast backward scrub also clears any latch and traverses freely
        let fastBackward = engine.updateDrag(
            rawProgress: 0.12,
            deltaPoints: -219,
            velocityPointsPerSecond: -520.0,
            trackWidth: 300
        )
        XCTAssertEqual(fastBackward.resolvedProgress, 0.12, accuracy: 0.0001)
        XCTAssertEqual(fastBackward.activeSegmentIndex, 0)
        XCTAssertEqual(fastBackward.activeSegmentTitle, "Chapitre 1")
        XCTAssertFalse(fastBackward.didTriggerMagneticHaptic)
        XCTAssertFalse(fastBackward.isLatchedAtBoundary)
    }
}
