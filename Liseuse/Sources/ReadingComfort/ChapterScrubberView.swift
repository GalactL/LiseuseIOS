import SwiftUI
import UIKit

struct ChapterScrubberTooltipPill: View {
    let title: String
    let primaryTextColor: Color
    let secondaryTextColor: Color
    let backgroundColor: Color?
    let borderColor: Color?

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: reduceTransparency)
            ?? reduceTransparency
    }

    private var tooltipPalette: LiquidGlassPalette {
        colorScheme == .dark ? .dark : .light
    }

    init(
        title: String,
        primaryTextColor: Color,
        secondaryTextColor: Color,
        backgroundColor: Color? = nil,
        borderColor: Color? = nil
    ) {
        self.title = title
        self.primaryTextColor = primaryTextColor
        self.secondaryTextColor = secondaryTextColor
        self.backgroundColor = backgroundColor
        self.borderColor = borderColor
    }

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(primaryTextColor)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                if let backgroundColor {
                    Capsule(style: .continuous)
                        .fill(backgroundColor)
                } else if isReducedGlass {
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
                        borderColor
                            ?? (isReducedGlass
                                ? tooltipPalette.reducedTransparencyBorder
                                : secondaryTextColor.opacity(0.24)),
                        lineWidth: (borderColor != nil || isReducedGlass) ? 1 : 0.75
                    )
            }
            .shadow(color: Color.black.opacity(0.16), radius: 8, x: 0, y: 4)
    }
}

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
    let tooltipBackgroundColor: Color?
    let tooltipBorderColor: Color?
    let showsTooltip: Bool
    let onScrubPreviewTitleChanged: ((String?) -> Void)?
    let onScrubChanged: (Double, ChapterScrubberSegment?) -> Void
    let onScrubEnded: (Double, ChapterScrubberSegment?) -> Void

    @State private var engine: ChapterScrubberEngine
    @State private var isScrubbing: Bool = false
    @GestureState private var isScrubDragActive: Bool = false
    @State private var scrubProgress: Double
    @State private var activeScrubTitle: String? = nil
    @State private var lastDragX: CGFloat? = nil
    @State private var lastDragTimestamp: Date? = nil
    @State private var selectionFeedback = UISelectionFeedbackGenerator()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        tooltipBackgroundColor: Color? = nil,
        tooltipBorderColor: Color? = nil,
        showsTooltip: Bool = true,
        onScrubPreviewTitleChanged: ((String?) -> Void)? = nil,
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
        self.tooltipBackgroundColor = tooltipBackgroundColor
        self.tooltipBorderColor = tooltipBorderColor
        self.showsTooltip = showsTooltip
        self.onScrubPreviewTitleChanged = onScrubPreviewTitleChanged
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
                trackCanvas()
                    .frame(width: usableWidth, height: Self.trackHeight)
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isScrubDragActive) { _, dragActive, _ in
                        if isEnabled {
                            dragActive = true
                        }
                    }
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
        .frame(height: 44)
        .overlay(alignment: .top) {
            if showsTooltip,
               isScrubbing,
               let title = activeScrubTitle,
               !title.isEmpty {
                ChapterScrubberTooltipPill(
                    title: title,
                    primaryTextColor: primaryTextColor,
                    secondaryTextColor: secondaryTextColor,
                    backgroundColor: tooltipBackgroundColor,
                    borderColor: tooltipBorderColor
                )
                .alignmentGuide(.top) { d in d[.bottom] + 8 }
                .allowsHitTesting(false)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .opacity(isEnabled ? 1.0 : 0.45)
        .allowsHitTesting(isEnabled)
        .onChange(of: segments) { _, newSegments in
            engine = ChapterScrubberEngine(segments: newSegments)
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled && isScrubbing {
                engine.endDrag()
                isScrubbing = false
                updateActiveScrubTitle(nil)
                lastDragX = nil
                lastDragTimestamp = nil
            }
        }
        .onChange(of: isScrubDragActive) { _, isActive in
            if !isActive && isScrubbing {
                handleDragEnded()
            }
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

    private func trackCanvas() -> some View {
        let currentProgress = displayedProgress
        let currentSegments = segments
        let bgColor = trackColor
        let fillColor = accentColor

        return Canvas { context, size in
            let trackWidth = max(size.width, 1)
            let trackHeight = size.height
            let baseCornerRadius = trackHeight / 2

            if currentSegments.count >= 2 {
                var trackPath = Path()
                var fillPath = Path()

                if let firstStart = currentSegments.first?.startFraction, firstStart > 0.0001 {
                    let rawLead = trackWidth * CGFloat(firstStart)
                    let effectiveGap = min(Self.segmentGap, max(0.5, rawLead * 0.25))
                    let leadWidth = max(1, rawLead - effectiveGap)
                    Self.appendSegmentCapsule(
                        to: &trackPath,
                        fillPath: &fillPath,
                        xOffset: 0,
                        barWidth: leadWidth,
                        trackHeight: trackHeight,
                        startFraction: 0.0,
                        endFraction: firstStart,
                        displayedProgress: currentProgress
                    )
                }

                let lastIndex = currentSegments.count - 1
                for segment in currentSegments {
                    let isLast = segment.index == lastIndex
                    let startX = trackWidth * CGFloat(segment.startFraction)
                    let rawSpan = trackWidth * CGFloat(max(0.0, segment.endFraction - segment.startFraction))
                    let effectiveGap = isLast ? 0 : min(Self.segmentGap, max(0.5, rawSpan * 0.25))
                    let barWidth = max(1, rawSpan - effectiveGap)

                    Self.appendSegmentCapsule(
                        to: &trackPath,
                        fillPath: &fillPath,
                        xOffset: startX,
                        barWidth: barWidth,
                        trackHeight: trackHeight,
                        startFraction: segment.startFraction,
                        endFraction: segment.endFraction,
                        displayedProgress: currentProgress
                    )
                }

                context.fill(trackPath, with: .color(bgColor))
                if !fillPath.isEmpty {
                    context.fill(fillPath, with: .color(fillColor))
                }
            } else {
                let bgRect = CGRect(x: 0, y: 0, width: trackWidth, height: trackHeight)
                let bgPath = Path(roundedRect: bgRect, cornerRadius: baseCornerRadius, style: .continuous)
                context.fill(bgPath, with: .color(bgColor))

                if currentProgress > 0.0001 {
                    let fillWidth = max(0, min(trackWidth, trackWidth * CGFloat(currentProgress)))
                    let fillRect = CGRect(x: 0, y: 0, width: fillWidth, height: trackHeight)
                    let fillRadius = min(baseCornerRadius, fillWidth / 2)
                    let fillPath = Path(roundedRect: fillRect, cornerRadius: fillRadius, style: .continuous)
                    context.fill(fillPath, with: .color(fillColor))
                }
            }
        }
    }

    private static func appendSegmentCapsule(
        to trackPath: inout Path,
        fillPath: inout Path,
        xOffset: CGFloat,
        barWidth: CGFloat,
        trackHeight: CGFloat,
        startFraction: Double,
        endFraction: Double,
        displayedProgress: Double
    ) {
        let cornerRadius = min(trackHeight / 2, barWidth / 2)
        let bgRect = CGRect(x: xOffset, y: 0, width: barWidth, height: trackHeight)
        trackPath.addRoundedRect(
            in: bgRect,
            cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
            style: .continuous
        )

        let span = max(endFraction - startFraction, 1e-6)
        let localFillFraction: Double
        if displayedProgress <= startFraction {
            localFillFraction = 0.0
        } else if displayedProgress >= endFraction {
            localFillFraction = 1.0
        } else {
            localFillFraction = (displayedProgress - startFraction) / span
        }

        if localFillFraction > 0.0001 {
            let minFillWidth = min(2, barWidth)
            let fillWidth = min(barWidth, max(minFillWidth, barWidth * CGFloat(localFillFraction)))
            let fillRadius = min(trackHeight / 2, fillWidth / 2)
            let fillRect = CGRect(x: xOffset, y: 0, width: fillWidth, height: trackHeight)
            fillPath.addRoundedRect(
                in: fillRect,
                cornerSize: CGSize(width: fillRadius, height: fillRadius),
                style: .continuous
            )
        }
    }

    private func segment(atIndex index: Int?) -> ChapterScrubberSegment? {
        guard let index else {
            return nil
        }
        if segments.indices.contains(index), segments[index].index == index {
            return segments[index]
        }
        return segments.first(where: { $0.index == index })
    }

    private func updateActiveScrubTitle(_ title: String?) {
        let normalized = title.flatMap { $0.isEmpty ? nil : $0 }
        if activeScrubTitle != normalized {
            activeScrubTitle = normalized
            onScrubPreviewTitleChanged?(normalized)
        }
    }

    private func handleDragChanged(
        value: DragGesture.Value,
        usableWidth: CGFloat
    ) {
        let adjustedX = value.location.x - (Self.thumbDiameter / 2)
        let timestamp = value.time.timeIntervalSinceReferenceDate

        if !isScrubbing {
            isScrubbing = true
            selectionFeedback.prepare()

            let initial = engine.beginDrag(
                initialProgress: clampedExternalProgress,
                touchStartX: Double(adjustedX),
                trackWidth: Double(usableWidth)
            )
            scrubProgress = initial.resolvedProgress
            updateActiveScrubTitle(initial.activeSegmentTitle)
            lastDragX = value.location.x
            lastDragTimestamp = value.time

            if !engine.startedNearThumb {
                let activeSegment = segment(atIndex: initial.activeSegmentIndex)
                    ?? engine.segment(forProgress: initial.resolvedProgress)
                onScrubChanged(initial.resolvedProgress, activeSegment)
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
            touchX: Double(adjustedX),
            deltaPoints: deltaPoints,
            velocityPointsPerSecond: resolvedVelocity,
            trackWidth: Double(usableWidth),
            timestamp: timestamp
        )

        if step.didTriggerChapterTick {
            selectionFeedback.selectionChanged()
            selectionFeedback.prepare()
        }

        scrubProgress = step.resolvedProgress
        updateActiveScrubTitle(step.activeSegmentTitle)
        let activeSegment = segment(atIndex: step.activeSegmentIndex)
            ?? engine.segment(forProgress: step.resolvedProgress)

        onScrubChanged(step.resolvedProgress, activeSegment)
    }

    private func handleDragEnded() {
        guard isScrubbing else {
            return
        }
        let finalProgress = scrubProgress
        let finalSegment = engine.segment(forProgress: finalProgress)
        engine.endDrag()
        isScrubbing = false
        updateActiveScrubTitle(nil)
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
