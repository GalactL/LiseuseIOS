import SwiftUI

/// Local-only reading statistics tab rendered in Liseuse's iOS Liquid Glass style.
/// All metrics are computed on-device from `LibraryStore.readingSessions`.
struct StatisticsView: View {
    let store: LibraryStore
    let onOpenBook: ((Book) -> Void)?

    @Environment(AppAppearanceStore.self) private var appearanceStore

    private let metricColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)
    ]

    init(
        store: LibraryStore,
        onOpenBook: ((Book) -> Void)? = nil
    ) {
        self.store = store
        self.onOpenBook = onOpenBook
    }

    private var palette: LiquidGlassPalette {
        appearanceStore.palette
    }

    private var summary: ReadingStatisticsSummary {
        ReadingStatisticsCalculator.summarize(
            sessions: store.readingSessions,
            books: store.books
        )
    }

    var body: some View {
        let currentSummary = summary

        ZStack {
            LiquidGlassCanvasBackground(palette: palette)

            if currentSummary.isEmpty {
                emptyStateView
            } else {
                populatedContent(summary: currentSummary)
            }
        }
        .navigationTitle(AppSection.statistiques.title)
        .liquidGlassScrollHeader(palette: palette)
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: AppSection.statistiques.systemImage)
                        .font(.system(size: 28, weight: .regular))
                        .foregroundStyle(palette.accentText)
                        .accessibilityHidden(true)

                    Text("Aucune séance enregistrée")
                        .font(.system(.title3, design: .serif).weight(.medium))
                        .foregroundStyle(palette.textPrimary)

                    Text("Votre temps de lecture quotidien et vos séries apparaîtront ici, stockés uniquement sur votre appareil.")
                        .font(.body)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
                .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.card, palette: palette)
                .accessibilityElement(children: .combine)

                localPrivacyFooter
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: 22))
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Populated Content

    private func populatedContent(summary: ReadingStatisticsSummary) -> some View {
        let maxBookDuration = max(summary.perBookStats.first?.totalDurationSeconds ?? 1.0, 1.0)

        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                overviewSection(summary: summary)

                if !summary.perBookStats.isEmpty {
                    perBookSection(
                        stats: summary.perBookStats,
                        maxDuration: maxBookDuration
                    )
                }

                localPrivacyFooter
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: 22))
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

    private func overviewSection(summary: ReadingStatisticsSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vue d'ensemble")
                .font(.caption.weight(.semibold))
                .tracking(0.5)
                .foregroundStyle(palette.textSecondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)

            LazyVGrid(columns: metricColumns, spacing: 12) {
                metricCard(
                    title: "Aujourd'hui",
                    value: ReadingDurationFormatter.format(summary.todayDurationSeconds),
                    caption: "temps actif",
                    systemImage: "sun.max"
                )

                metricCard(
                    title: "Cette semaine",
                    value: ReadingDurationFormatter.format(summary.thisWeekDurationSeconds),
                    caption: "cumul hebdomadaire",
                    systemImage: "calendar"
                )

                metricCard(
                    title: "Série en cours",
                    value: ReadingDurationFormatter.formatStreak(summary.currentStreakDays),
                    caption: streakCaption(for: summary),
                    systemImage: "flame"
                )
            }
        }
    }

    private func streakCaption(for summary: ReadingStatisticsSummary) -> String {
        if summary.longestStreakDays > summary.currentStreakDays {
            return "Record : \(ReadingDurationFormatter.formatStreak(summary.longestStreakDays))"
        }
        return "jours consécutifs"
    }

    private func metricCard(
        title: String,
        value: String,
        caption: String,
        systemImage: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accentText)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Text(value)
                .font(.system(.title2, design: .serif).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(caption)
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 102, alignment: .topLeading)
        .padding(16)
        .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.card, palette: palette)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) : \(value), \(caption)")
    }

    // MARK: - Per Book Section

    private func perBookSection(
        stats: [BookReadingStatistic],
        maxDuration: TimeInterval
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Temps passé par livre")
                .font(.caption.weight(.semibold))
                .tracking(0.5)
                .foregroundStyle(palette.textSecondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                    let matchingBook = store.books.first { $0.id == stat.bookID }
                    let ratio = min(max(stat.totalDurationSeconds / maxDuration, 0.04), 1.0)

                    if let matchingBook, let onOpenBook {
                        Button {
                            onOpenBook(matchingBook)
                        } label: {
                            bookStatRow(stat: stat, ratio: ratio, isInteractive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Ouvre ce livre dans la bibliothèque")
                    } else {
                        bookStatRow(stat: stat, ratio: ratio, isInteractive: false)
                    }

                    if index < stats.count - 1 {
                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.5)
                            .padding(.leading, 16)
                    }
                }
            }
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    private func bookStatRow(
        stat: BookReadingStatistic,
        ratio: Double,
        isInteractive: Bool
    ) -> some View {
        let formattedDuration = ReadingDurationFormatter.format(stat.totalDurationSeconds)

        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    bookIdentityLabels(stat: stat)
                    Spacer(minLength: 8)
                    bookDurationCluster(
                        format: stat.format,
                        formattedDuration: formattedDuration,
                        isInteractive: isInteractive
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    bookIdentityLabels(stat: stat)
                    bookDurationCluster(
                        format: stat.format,
                        formattedDuration: formattedDuration,
                        isInteractive: isInteractive
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GeometryReader { barGeometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(palette.glassSubtleBg)
                        .frame(height: 4)

                    Capsule()
                        .fill(palette.accentFill)
                        .frame(width: max(4, barGeometry.size.width * ratio), height: 4)
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(bookRowAccessibilityLabel(stat: stat, duration: formattedDuration))
    }

    private func bookIdentityLabels(stat: BookReadingStatistic) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(stat.title)
                .font(.system(.body, design: .serif).weight(.medium))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let author = stat.author, !author.isEmpty {
                Text(author)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private func bookDurationCluster(
        format: BookFormat,
        formattedDuration: String,
        isInteractive: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Text(format.displayName)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accentText)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(palette.accentTintBg)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(palette.glassActivePillBorder, lineWidth: 0.75)
                )

            Text(formattedDuration)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(palette.textPrimary)
                .fixedSize()

            if isInteractive {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.textSecondary.opacity(0.75))
                    .accessibilityHidden(true)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func bookRowAccessibilityLabel(
        stat: BookReadingStatistic,
        duration: String
    ) -> String {
        var parts = [stat.title]
        if let author = stat.author, !author.isEmpty {
            parts.append(author)
        }
        parts.append(stat.format.displayName)
        parts.append(duration)
        return parts.joined(separator: ", ")
    }

    // MARK: - Local Privacy Footer

    private var localPrivacyFooter: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text("Toutes vos statistiques sont enregistrées uniquement dans le coffre chiffré de cet appareil.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}
