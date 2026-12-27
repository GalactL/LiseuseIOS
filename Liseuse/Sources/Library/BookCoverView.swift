import SwiftUI
import UIKit

struct BookCoverView: View {
    let book: Book
    let thumbnailData: Data?
    var isCompact: Bool = false
    var showBadges: Bool = true
    var showFormatBadge: Bool = false

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        book: Book,
        thumbnailData: Data?,
        isCompact: Bool = false,
        showBadges: Bool = true,
        showFormatBadge: Bool = false
    ) {
        self.book = book
        self.thumbnailData = thumbnailData
        self.isCompact = isCompact
        self.showBadges = showBadges
        self.showFormatBadge = showFormatBadge
    }

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: reduceTransparency)
            ?? reduceTransparency
    }

    private var cornerRadius: CGFloat {
        isCompact ? LiquidGlassRadii.coverCompact : LiquidGlassRadii.cover
    }

    private var decodedImage: UIImage? {
        guard let thumbnailData else {
            return nil
        }
        return UIImage(data: thumbnailData)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                coverContent
            }
            .overlay {
                spineSheenOverlay
            }
            .overlay(alignment: .topTrailing) {
                if showBadges && book.isFavorite {
                    favoriteBadge
                        .padding(isCompact ? 4 : 8)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if showBadges && showFormatBadge {
                    formatBadge
                        .padding(isCompact ? 4 : 8)
                }
            }
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(palette.glassOuterRim, lineWidth: 0.75)
            }
            .shadow(
                color: palette.shadowColor.opacity(palette.isDark ? 0.70 : 0.85),
                radius: isCompact ? 3 : 5,
                x: 0,
                y: isCompact ? 1.5 : 3
            )
            .shadow(
                color: palette.shadowColor.opacity(palette.isDark ? 0.55 : 0.60),
                radius: isCompact ? 6 : 14,
                x: 0,
                y: isCompact ? 3 : 8
            )
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var coverContent: some View {
        if let image = decodedImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            typographicFallbackCover
        }
    }

    private var spineSheenOverlay: some View {
        LinearGradient(
            stops: [
                .init(color: Color.white.opacity(palette.isDark ? 0.14 : 0.24), location: 0.0),
                .init(color: Color.black.opacity(palette.isDark ? 0.24 : 0.08), location: 0.035),
                .init(color: Color.white.opacity(palette.isDark ? 0.08 : 0.12), location: 0.065),
                .init(color: .clear, location: 0.15)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .allowsHitTesting(false)
    }

    private var typographicFallbackCover: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [palette.coverFallbackTop, palette.coverFallbackBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Rectangle()
                .fill(palette.hairline)
                .frame(width: 1)
                .padding(.leading, isCompact ? 5 : 10)

            VStack(alignment: .leading, spacing: isCompact ? 3 : 6) {
                Text(book.title)
                    .font(
                        .system(
                            isCompact ? .caption2 : .subheadline,
                            design: .serif
                        )
                        .weight(.medium)
                    )
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(isCompact ? 3 : 4)
                    .multilineTextAlignment(.leading)

                if !isCompact, let author = book.author, !author.isEmpty {
                    Text(author)
                        .font(.caption2)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)
            }
            .padding(.top, isCompact ? 6 : 14)
            .padding(.leading, isCompact ? 10 : 18)
            .padding(.trailing, isCompact ? 6 : 12)
            .padding(.bottom, isCompact ? 6 : 24)
        }
    }

    private var favoriteBadge: some View {
        Image(systemName: "star.fill")
            .font(.system(size: isCompact ? 9 : 11.5, weight: .semibold))
            .foregroundStyle(palette.favoriteStar)
            .shadow(
                color: palette.favoriteStarStroke.opacity(palette.isDark ? 0.35 : 0.50),
                radius: 1.5,
                x: 0,
                y: 0.5
            )
            .frame(width: isCompact ? 20 : 26, height: isCompact ? 20 : 26)
            .background {
                if isReducedGlass {
                    Circle().fill(palette.reducedTransparencyNavBg)
                } else {
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(palette.coverBadgeBg)
                    }
                }
            }
            .overlay {
                Circle()
                    .strokeBorder(palette.coverBadgeBorder, lineWidth: 0.8)
            }
            .shadow(color: palette.shadowColor.opacity(0.65), radius: 4, x: 0, y: 2)
    }

    private var formatBadge: some View {
        Text(book.format.displayName)
            .font(.system(.caption2, design: .monospaced).weight(.semibold))
            .foregroundStyle(palette.coverBadgeText)
            .padding(.horizontal, isCompact ? 5 : 7)
            .padding(.vertical, isCompact ? 2 : 3)
            .background {
                if isReducedGlass {
                    Capsule().fill(palette.reducedTransparencyNavBg)
                } else {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(palette.coverBadgeBg)
                    }
                }
            }
            .overlay {
                Capsule()
                    .strokeBorder(palette.coverBadgeBorder, lineWidth: 0.75)
            }
    }
}
