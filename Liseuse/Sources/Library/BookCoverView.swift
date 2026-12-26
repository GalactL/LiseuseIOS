import SwiftUI
import UIKit

struct BookCoverView: View {
    let book: Book
    let thumbnailData: Data?
    var isCompact: Bool = false
    var showBadges: Bool = true

    init(
        book: Book,
        thumbnailData: Data?,
        isCompact: Bool = false,
        showBadges: Bool = true
    ) {
        self.book = book
        self.thumbnailData = thumbnailData
        self.isCompact = isCompact
        self.showBadges = showBadges
    }

    private var cornerRadius: CGFloat {
        isCompact ? 6 : 8
    }

    private var decodedImage: UIImage? {
        guard let thumbnailData else {
            return nil
        }
        return UIImage(data: thumbnailData)
    }

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                coverContent
            }
            .overlay(alignment: .topTrailing) {
                if showBadges && book.isFavorite {
                    favoriteBadge
                        .padding(isCompact ? 4 : 8)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if showBadges {
                    formatBadge
                        .padding(isCompact ? 4 : 8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(EditorialPalette.bordure, lineWidth: 1)
            )
            .shadow(
                color: EditorialPalette.encre.opacity(0.08),
                radius: isCompact ? 3 : 6,
                x: 0,
                y: isCompact ? 1 : 3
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

    private var typographicFallbackCover: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [EditorialPalette.papier, EditorialPalette.sepia],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Rectangle()
                .fill(EditorialPalette.encre.opacity(0.12))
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
                    .foregroundStyle(EditorialPalette.encre)
                    .lineLimit(isCompact ? 3 : 4)
                    .multilineTextAlignment(.leading)

                if !isCompact, let author = book.author, !author.isEmpty {
                    Text(author)
                        .font(.caption2)
                        .foregroundStyle(EditorialPalette.pierre)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)
            }
            .padding(.top, isCompact ? 6 : 14)
            .padding(.leading, isCompact ? 10 : 18)
            .padding(.trailing, isCompact ? 6 : 12)
            .padding(.bottom, isCompact ? 6 : 28)
        }
    }

    private var formatBadge: some View {
        Text(book.format.displayName)
            .font(.system(.caption2, design: .monospaced).weight(.semibold))
            .foregroundStyle(EditorialPalette.papier)
            .padding(.horizontal, isCompact ? 5 : 7)
            .padding(.vertical, isCompact ? 2 : 3)
            .background(
                Capsule()
                    .fill(EditorialPalette.encre.opacity(0.9))
            )
    }

    private var favoriteBadge: some View {
        Image(systemName: "star.fill")
            .font(.system(size: isCompact ? 9 : 11, weight: .semibold))
            .foregroundStyle(EditorialPalette.encre)
            .padding(isCompact ? 4 : 6)
            .background(
                Circle()
                    .fill(EditorialPalette.papier.opacity(0.94))
            )
            .overlay(
                Circle()
                    .stroke(EditorialPalette.bordure, lineWidth: 1)
            )
    }
}
