import SwiftUI

/// Non-blocking Liquid Glass toast shown inside PDF/EPUB readers after an automatic remote
/// progress jump (§6.2), letting the reader tap « Revenir » to restore their prior position.
struct SyncRemoteJumpRevertToast: View {
    let revert: PendingRemoteJumpRevert
    let glass: ReaderGlassPalette
    let onRevert: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(glass.accentText)
                .accessibilityHidden(true)

            Text("Position de \(revert.remoteDeviceName)")
                .font(.caption.weight(.medium))
                .foregroundStyle(glass.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Button(action: onRevert) {
                Text("Revenir")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(glass.accentButtonText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(glass.accentButtonBg)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Revenir à la position précédente")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(glass.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer la notification de synchronisation")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .readerGlassCapsule(.hud, palette: glass)
        .padding(.horizontal, 16)
    }
}

/// Choice banner shown inside PDF/EPUB readers on true offline progress divergence (§6.3),
/// comparing local and remote `(deviceName, position/%, status, timestamp)`.
struct SyncProgressConflictBanner: View {
    let conflict: ReadingProgressConflict
    let bookFormat: BookFormat
    let glass: ReaderGlassPalette
    let onChooseLocal: () -> Void
    let onChooseRemote: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(glass.accentText)
                    .accessibilityHidden(true)

                Text("Positions de lecture différentes")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(glass.textPrimary)
            }

            Text("Deux appareils ont modifié l'avancement hors ligne. Choisissez la position à conserver :")
                .font(.caption)
                .foregroundStyle(glass.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                conflictChoiceRow(
                    title: "\(conflict.local.deviceName) (cet appareil)",
                    snapshot: conflict.local,
                    isAccent: false,
                    action: onChooseLocal
                )

                conflictChoiceRow(
                    title: conflict.remote.deviceName,
                    snapshot: conflict.remote,
                    isAccent: true,
                    action: onChooseRemote
                )
            }
        }
        .padding(16)
        .readerGlassSurface(.sheet, cornerRadius: LiquidGlassRadii.card, palette: glass)
        .padding(.horizontal, 16)
        .frame(maxWidth: 520)
    }

    private func conflictChoiceRow(
        title: String,
        snapshot: ProgressSnapshot,
        isAccent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(glass.textPrimary)
                        .lineLimit(1)

                    Text(positionSummary(for: snapshot))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(glass.textSecondary)
                        .lineLimit(1)

                    Text(formattedTimestamp(snapshot.updatedAt))
                        .font(.caption2)
                        .foregroundStyle(glass.textSecondary)
                }

                Spacer(minLength: 8)

                Text("Choisir")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isAccent ? glass.accentButtonText : glass.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isAccent ? glass.accentButtonBg : glass.segmentedTrackBg)
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                    .fill(glass.segmentedTrackBg.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                    .strokeBorder(glass.hairline, lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func positionSummary(for snapshot: ProgressSnapshot) -> String {
        let pos: String
        switch bookFormat {
        case .pdf:
            pos = "Page \(snapshot.currentPageIndex + 1)"
        case .epub:
            pos = "Chapitre \(snapshot.currentChapterIndex + 1)"
        }
        return "\(pos) (\(snapshot.progressPercent) %) · \(snapshot.status.displayName)"
    }

    private func formattedTimestamp(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened)
                .locale(Locale(identifier: "fr_FR"))
        )
    }
}
