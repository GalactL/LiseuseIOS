import CoreGraphics
import Foundation
import SwiftUI

extension PageTransitionStyle {
    var displayName: String {
        switch self {
        case .slide:
            return "Glissement"
        case .curl:
            return "Page tournée"
        }
    }
}

enum PDFTouchZone: Equatable, Hashable, Sendable {
    case previousPage
    case toggleHUD
    case nextPage

    static func resolve(tapX: CGFloat, containerWidth: CGFloat) -> PDFTouchZone {
        guard tapX.isFinite, containerWidth.isFinite, containerWidth > 0 else {
            return .toggleHUD
        }
        let ratio = tapX / containerWidth
        if ratio < 0.25 {
            return .previousPage
        }
        if ratio > 0.75 {
            return .nextPage
        }
        return .toggleHUD
    }
}

enum ReaderTapAction: Equatable, Hashable, Sendable {
    case previousPage
    case nextPage
    case toggleHUD
    case none
}

extension PDFTouchZone {
    static func resolveSingleTapAction(
        tapX: CGFloat,
        containerWidth: CGFloat,
        isZoomed: Bool
    ) -> ReaderTapAction {
        switch resolve(tapX: tapX, containerWidth: containerWidth) {
        case .toggleHUD:
            return .toggleHUD
        case .previousPage:
            return isZoomed ? .none : .previousPage
        case .nextPage:
            return isZoomed ? .none : .nextPage
        }
    }

    static func resolveDoubleTapAction() -> ReaderTapAction {
        .toggleHUD
    }
}

enum PDFSpreadMode: Equatable, Hashable, Sendable {
    case singlePage
    case twoUp

    static func effectiveMode(
        prefersTwoUpInLandscape: Bool,
        isPad: Bool,
        isLandscape: Bool
    ) -> PDFSpreadMode {
        (prefersTwoUpInLandscape && isPad && isLandscape) ? .twoUp : .singlePage
    }
}

enum PDFBrightnessGesture {
    static let leftEdgeWidth: CGFloat = 36

    static func isWithinLeftEdge(startX: CGFloat) -> Bool {
        startX.isFinite && startX >= 0 && startX <= leftEdgeWidth
    }

    static func updatedBrightness(
        startingAt initial: Double,
        verticalDelta: CGFloat,
        trackHeight: CGFloat
    ) -> Double {
        let clampedInitial = initial.isFinite ? min(max(initial, 0.0), 1.0) : 0.5
        guard verticalDelta.isFinite, trackHeight.isFinite, trackHeight > 0 else {
            return clampedInitial
        }
        let delta = -Double(verticalDelta / trackHeight)
        return min(max(clampedInitial + delta, 0.0), 1.0)
    }
}

struct PDFReadingMetrics: Equatable, Sendable {
    let currentPageIndex: Int
    let pageCount: Int
    let displayPageNumber: Int
    let progressFraction: Double
    let progressPercentage: Int
    let remainingPages: Int

    init(currentPageIndex: Int, pageCount: Int) {
        let safePageCount = max(0, pageCount)
        self.pageCount = safePageCount

        guard safePageCount > 0 else {
            self.currentPageIndex = 0
            self.displayPageNumber = 0
            self.progressFraction = 0.0
            self.progressPercentage = 0
            self.remainingPages = 0
            return
        }

        let clampedIndex = min(max(currentPageIndex, 0), safePageCount - 1)
        self.currentPageIndex = clampedIndex
        self.displayPageNumber = clampedIndex + 1
        self.remainingPages = max(0, safePageCount - self.displayPageNumber)

        let fraction: Double
        if safePageCount == 1 {
            fraction = 1.0
        } else {
            fraction = Double(clampedIndex) / Double(safePageCount - 1)
        }
        let clampedFraction = min(max(fraction, 0.0), 1.0)
        self.progressFraction = clampedFraction
        self.progressPercentage = min(max(Int((clampedFraction * 100.0).rounded()), 0), 100)
    }

    var pageIndicatorText: String {
        "Page \(displayPageNumber) / \(pageCount)"
    }

    var remainingPagesText: String {
        guard pageCount > 0 else {
            return "0 page restante"
        }
        switch remainingPages {
        case 0:
            return "Dernière page"
        case 1:
            return "1 page restante"
        default:
            return "\(remainingPages) pages restantes"
        }
    }

    var percentageText: String {
        "\(progressPercentage) %"
    }

    static func automaticStatus(
        currentPageIndex: Int,
        pageCount: Int,
        hasBeenOpened: Bool
    ) -> ReadingStatus {
        if pageCount <= 0 {
            return .toRead
        }
        if pageCount == 1 {
            return hasBeenOpened ? .finished : .toRead
        }
        if currentPageIndex >= pageCount - 1 {
            return .finished
        }
        if currentPageIndex > 0 || hasBeenOpened {
            return .reading
        }
        return .toRead
    }
}

/// Subtle one-time floating pill shown on first reader open explaining the center-tap HUD gesture.
/// Strictly non-interactive so it never intercepts page turns or HUD toggles.
struct ReaderCenterTapHintPill: View {
    static let hintText = "Touchez le centre pour afficher les menus"

    let glass: ReaderGlassPalette

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "hand.tap")
                .font(.caption.weight(.medium))
                .foregroundStyle(glass.accentText)
                .accessibilityHidden(true)

            Text(Self.hintText)
                .font(.caption.weight(.medium))
                .foregroundStyle(glass.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .readerGlassCapsule(.hud, palette: glass)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.hintText)
    }
}
