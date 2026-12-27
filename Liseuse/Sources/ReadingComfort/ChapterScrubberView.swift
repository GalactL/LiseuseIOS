import SwiftUI
import UIKit

struct ChapterScrubberView: View {
    let segments: [ChapterScrubberSegment]
    let progress: Double
    let accentColor: Color
    let trackColor: Color
    let primaryTextColor: Color
    let secondaryTextColor: Color
    let isEnabled: Bool
    let accessibilityLabelText: String
    let accessibilityValueText: String
    let onScrubChanged: (Double, ChapterScrubberSegment?) -> Void
    let onScrubEnded: (Double, ChapterScrubberSegment?) -> Void

    @State private var engine: ChapterScrubberEngine
    @State private var isScrubbing: Bool = false
    @State private var scrubProgress: Double
    @State private var activeScrubTitle: String? = nil
    @State private var lastDragX: CGFloat? = nil
    @State private var lastDragTimestamp: Date? = nil

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: reduceTransparency)
            ?? reduceTransparency
    }

    private var tooltipPalette: LiquidGlassPalette {
        colorScheme == .dark ? .dark : .light
    }

    private static let thumbDiameter: CGFloat = 20
    private static let trackHeight: CGFloat = 6
    private static let segmentGap: CGFloat = 2

    init(
        segments: [ChapterScrubberSegment],
        progress: Double,
        accentColor: Color,
        trackColor: Color,
        primaryTextColor: Color,
        secondaryTextColor: Color,
        isEnabled: Bool = true,
        accessibilityLabelText: String = "Progression de lecture",
        accessibilityValueText: String = "",
        onScrubChanged: @escaping (Double, ChapterScrubberSegment?) -> Void,
        onScrubEnded: @escaping (Double, ChapterScrubberSegment?) -> Void
    ) {
        self.segments = segments
        self.progress = progress
        self.accentColor = accentColor
        self.trackColor = trackColor
        self.primaryTextColor = primaryTextColor
        self.secondaryTextColor = secondaryTextColor
        self.isEnabled = isEnabled
        self.accessibilityLabelText = accessibilityLabelText
        self.accessibilityValueText = accessibilityValueText
        self.onScrubChanged = onScrubChanged
        self.onScrubEnded = onScrubEnded

        let clamped = Self.clampProgress(progress)
        _engine = State(initialValue: ChapterScrubberEngine(segments: segments))
        _scrubProgress = State(initialValue: clamped)
    }

    private var clampedExternalProgress: Double {
        Self.clampProgress(progress)
    }

    private var displayedProgress: Double {
        isScrubbing ? scrubProgress : clampedExternalProgress
    }

    private var resolvedAccessibilityValue: String {
        if !accessibilityValueText.isEmpty {
            return accessibilityValueText
        }
        let percentage = Int((displayedProgress * 100.0).rounded())
        if let segmentTitle = engine.segment(forProgress: displayedProgress)?.title,
           !segmentTitle.isEmpty {
            return "\(percentage) %, \(segmentTitle)"
        }
        return "\(percentage) %"
    }

    var body: some View {
        GeometryReader { geometry in
            let totalWidth = max(geometry.size.width, 1)
            let usableWidth = max(totalWidth - Self.thumbDiameter, 1)
            let thumbCenterX = (Self.thumbDiameter / 2) + (usableWidth * CGFloat(displayedProgress))

            ZStack(alignment: .leading) {
                trackLayer(width: usableWidth)
                    .frame(height: Self.trackHeight)
                    .offset(x: Self.thumbDiameter / 2)

                Circle()
                    .fill(Color.white)
                    .overlay {
                        Circle()
                            .strokeBorder(accentColor, lineWidth: isScrubbing ? 2.5 : 2.0)
                    }
                    .shadow(color: Color.black.opacity(0.20), radius: isScrubbing ? 6 : 4, x: 0, y: 2)
                    .frame(width: Self.thumbDiameter, height: Self.thumbDiameter)
                    .scaleEffect(isScrubbing && !reduceMotion ? 1.12 : 1.0)
                    .position(x: thumbCenterX, y: geometry.size.height / 2)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.78),
                        value: isScrubbing
                    )
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled else {
                            return
                        }
                        handleDragChanged(
                            value: value,
                            usableWidth: usableWidth
                        )
                    }
                    .onEnded { _ in
                        guard isEnabled else {
                            return
                        }
                        handleDragEnded()
                    }
            )
        }
        .frame(height: 32)
        .overlay(alignment: .top) {
            if isScrubbing,
               let title = activeScrubTitle,
               !title.isEmpty {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background {
                        if isReducedGlass {
                            Capsule(style: .continuous)
                                .fill(tooltipPalette.reducedTransparencyCardBg)
                        } else {
                            Capsule(style: .continuous)
                                .fill(.thinMaterial)
                        }
                    }
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isReducedGlass
                                    ? tooltipPalette.reducedTransparencyBorder
                                    : secondaryTextColor.opacity(0.24),
                                lineWidth: isReducedGlass ? 1 : 0.75
                            )
                    }
                    .shadow(color: Color.black.opacity(0.16), radius: 8, x: 0, y: 4)
                    .offset(y: -36)
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .opacity(isEnabled ? 1.0 : 0.45)
        .allowsHitTesting(isEnabled)
        .onChange(of: segments) { _, newSegments in
            engine = ChapterScrubberEngine(segments: newSegments)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(resolvedAccessibilityValue)
        .accessibilityAdjustableAction { direction in
            guard isEnabled else {
                return
            }
            handleAccessibilityAdjustment(direction)
        }
    }

    @ViewBuilder
    private func trackLayer(width: CGFloat) -> some View {
        if segments.count >= 2 {
            ZStack(alignment: .leading) {
                if let firstStart = segments.first?.startFraction, firstStart > 0.0001 {
                    let leadWidth = max(2, width * CGFloat(firstStart) - Self.segmentGap)
                    segmentTrackBar(
                        startFraction: 0.0,
                        endFraction: firstStart,
                        xOffset: 0,
                        barWidth: leadWidth
                    )
                }

                ForEach(segments) { segment in
                    let isLast = segment.index == segments.count - 1
                    let startX = width * CGFloat(segment.startFraction)
                    let rawSpan = width * CGFloat(max(0.0, segment.endFraction - segment.startFraction))
                    let barWidth = max(2, isLast ? rawSpan : rawSpan - Self.segmentGap)
                    segmentTrackBar(
                        startFraction: segment.startFraction,
                        endFraction: segment.endFraction,
                        xOffset: startX,
                        barWidth: barWidth
                    )
                }
            }
            .frame(width: width, height: Self.trackHeight, alignment: .leading)
        } else {
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackColor)
                    .frame(width: width, height: Self.trackHeight)

                Capsule(style: .continuous)
                    .fill(accentColor)
                    .frame(
                        width: max(0, width * CGFloat(displayedProgress)),
                        height: Self.trackHeight
                    )
            }
        }
    }

    private func segmentTrackBar(
        startFraction: Double,
        endFraction: Double,
        xOffset: CGFloat,
        barWidth: CGFloat
    ) -> some View {
        let span = max(endFraction - startFraction, 1e-6)
        let localFillFraction: Double
        if displayedProgress <= startFraction {
            localFillFraction = 0.0
        } else if displayedProgress >= endFraction {
            localFillFraction = 1.0
        } else {
            localFillFraction = (displayedProgress - startFraction) / span
        }

        return ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(trackColor)
                .frame(width: barWidth, height: Self.trackHeight)

            if localFillFraction > 0.0001 {
                Capsule(style: .continuous)
                    .fill(accentColor)
                    .frame(
                        width: max(2, barWidth * CGFloat(localFillFraction)),
                        height: Self.trackHeight
                    )
            }
        }
        .offset(x: xOffset)
    }

    private func handleDragChanged(
        value: DragGesture.Value,
        usableWidth: CGFloat
    ) {
        let adjustedX = value.location.x - (Self.thumbDiameter / 2)
        let rawProgress = Self.clampProgress(Double(adjustedX / usableWidth))

        if !isScrubbing {
            isScrubbing = true
            let currentThumbX = usableWidth * CGFloat(clampedExternalProgress)
            let startedNearThumb = abs(adjustedX - currentThumbX) <= 24.0
            let initial = startedNearThumb ? clampedExternalProgress : rawProgress

            engine.beginDrag(initialProgress: initial)
            scrubProgress = initial
            let activeSegment = engine.segment(forProgress: initial)
            activeScrubTitle = activeSegment?.title
            lastDragX = value.location.x
            lastDragTimestamp = value.time

            if !startedNearThumb {
                onScrubChanged(initial, activeSegment)
            }
            return
        }

        let previousX = lastDragX ?? value.location.x
        let previousTime = lastDragTimestamp ?? value.time
        let deltaPoints = Double(value.location.x - previousX)
        let deltaTime = max(value.time.timeIntervalSince(previousTime), 0.001)
        let gestureVelocity = Double(value.velocity.width)
        let resolvedVelocity = gestureVelocity != 0.0 ? gestureVelocity : (deltaPoints / deltaTime)

        lastDragX = value.location.x
        lastDragTimestamp = value.time

        let step = engine.updateDrag(
            rawProgress: rawProgress,
            deltaPoints: deltaPoints,
            velocityPointsPerSecond: resolvedVelocity,
            trackWidth: Double(usableWidth)
        )

        if step.didTriggerMagneticHaptic {
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()
        }

        scrubProgress = step.resolvedProgress
        activeScrubTitle = step.activeSegmentTitle
        let activeSegment = step.activeSegmentIndex.flatMap { idx in
            segments.first(where: { $0.index == idx })
        } ?? engine.segment(forProgress: step.resolvedProgress)

        onScrubChanged(step.resolvedProgress, activeSegment)
    }

    private func handleDragEnded() {
        let finalProgress = scrubProgress
        let finalSegment = engine.segment(forProgress: finalProgress)
        engine.endDrag()
        isScrubbing = false
        activeScrubTitle = nil
        lastDragX = nil
        lastDragTimestamp = nil
        onScrubEnded(finalProgress, finalSegment)
    }

    private func handleAccessibilityAdjustment(_ direction: AccessibilityAdjustmentDirection) {
        let current = clampedExternalProgress
        let targetProgress: Double

        if segments.count >= 2 {
            let currentSegmentIndex = engine.segment(forProgress: current)?.index
            switch direction {
            case .increment:
                if let index = currentSegmentIndex {
                    if index + 1 < segments.count {
                        targetProgress = segments[index + 1].startFraction
                    } else {
                        targetProgress = 1.0
                    }
                } else {
                    targetProgress = segments.first?.startFraction ?? 1.0
                }
            case .decrement:
                if let index = currentSegmentIndex {
                    if current > segments[index].startFraction + 0.02 {
                        targetProgress = segments[index].startFraction
                    } else if index > 0 {
                        targetProgress = segments[index - 1].startFraction
                    } else {
                        targetProgress = 0.0
                    }
                } else {
                    targetProgress = 0.0
                }
            @unknown default:
                return
            }
        } else {
            switch direction {
            case .increment:
                targetProgress = Self.clampProgress(current + 0.05)
            case .decrement:
                targetProgress = Self.clampProgress(current - 0.05)
            @unknown default:
                return
            }
        }

        let targetSegment = engine.segment(forProgress: targetProgress)
        scrubProgress = targetProgress
        onScrubChanged(targetProgress, targetSegment)
        onScrubEnded(targetProgress, targetSegment)
    }

    private static func clampProgress(_ value: Double) -> Double {
        guard value.isFinite else {
            return 0.0
        }
        return min(max(value, 0.0), 1.0)
    }
}
