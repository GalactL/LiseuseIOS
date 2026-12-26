import SwiftUI
import UIKit

/// Full-screen immersive Kindle-style PDF reader view managing decrypted session lifecycle,
/// reading themes, left-edge vertical brightness gestures, floating HUD, and display settings.
struct PDFReaderView: View {
    @State private var readerState: PDFReaderState
    @State private var isDisplaySettingsPresented: Bool = false
    @State private var isDismissing: Bool = false
    @State private var brightnessGestureStart: Double? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(book: Book, store: LibraryStore) {
        _readerState = State(initialValue: PDFReaderState(book: book, store: store))
    }

    private var theme: ReadingTheme {
        readerState.theme
    }

    private var primaryColor: Color {
        theme.foregroundColor
    }

    private var secondaryColor: Color {
        switch theme {
        case .papier, .sepia:
            return EditorialPalette.pierre
        case .nuit:
            return EditorialPalette.encreNuit.opacity(0.68)
        }
    }

    private var cardBackgroundColor: Color {
        switch theme {
        case .papier:
            return EditorialPalette.surfaceElevee
        case .sepia:
            return Color(hex: 0xFAF3E3)
        case .nuit:
            return Color(hex: 0x1E1E1C)
        }
    }

    private var borderColor: Color {
        switch theme {
        case .papier:
            return EditorialPalette.bordure
        case .sepia:
            return EditorialPalette.encre.opacity(0.14)
        case .nuit:
            return EditorialPalette.encreNuit.opacity(0.14)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let isLandscape = geometry.size.width > geometry.size.height
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            let spreadMode = PDFSpreadMode.effectiveMode(
                prefersTwoUpInLandscape: readerState.prefersTwoUpInLandscape,
                isPad: isPad,
                isLandscape: isLandscape
            )

            ZStack {
                theme.backgroundColor
                    .ignoresSafeArea()

                if readerState.document != nil {
                    PDFPageCanvasView(state: readerState, spreadMode: spreadMode)
                        .pdfReadingThemeEffect(theme)
                        .ignoresSafeArea()

                    leftEdgeBrightnessStrip(
                        containerSize: geometry.size,
                        spreadMode: spreadMode
                    )
                } else if let errorMessage = readerState.errorMessage {
                    errorFallbackView(message: errorMessage)
                } else if !isDismissing {
                    loadingView
                }

                if readerState.isAdjustingBrightness {
                    brightnessIndicatorPill
                        .transition(.opacity)
                }

                PDFReaderHUDView(
                    state: readerState,
                    onClose: closeReader,
                    onOpenDisplaySettings: {
                        isDisplaySettingsPresented = true
                    }
                )
                .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)
            }
            .animation(.easeInOut(duration: 0.16), value: readerState.isAdjustingBrightness)
        }
        .statusBarHidden(!readerState.isHUDVisible)
        .persistentSystemOverlays(readerState.isHUDVisible ? .automatic : .hidden)
        .preferredColorScheme(theme == .nuit ? .dark : .light)
        .sheet(isPresented: $isDisplaySettingsPresented) {
            PDFDisplaySettingsSheet(state: readerState)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            isDismissing = false
            if let screen = activeScreen() {
                readerState.brightness = Double(screen.brightness)
            }
            readerState.open()
        }
        .onDisappear {
            isDismissing = true
            readerState.closeSession()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background, .inactive:
                readerState.persistReadingState()
            case .active:
                if !isDismissing {
                    readerState.handleScenePhaseActive()
                }
            @unknown default:
                break
            }
        }
    }

    // MARK: - Left-Edge Brightness Gesture

    private func leftEdgeBrightnessStrip(
        containerSize: CGSize,
        spreadMode: PDFSpreadMode
    ) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: PDFBrightnessGesture.leftEdgeWidth)
                .contentShape(Rectangle())
                .onTapGesture {
                    let step = spreadMode == .twoUp ? 2 : 1
                    readerState.handleTap(
                        at: 1,
                        containerWidth: max(containerSize.width, 1),
                        step: step
                    )
                }
                .gesture(
                    DragGesture(minimumDistance: 10, coordinateSpace: .local)
                        .onChanged { value in
                            handleBrightnessDragChanged(
                                value: value,
                                containerHeight: containerSize.height
                            )
                        }
                        .onEnded { value in
                            handleBrightnessDragEnded(
                                value: value,
                                spreadMode: spreadMode
                            )
                        }
                )
                .padding(.vertical, readerState.isHUDVisible ? 88 : 20)
                .accessibilityHidden(true)

            Spacer(minLength: 0)
        }
    }

    private func handleBrightnessDragChanged(
        value: DragGesture.Value,
        containerHeight: CGFloat
    ) {
        let absWidth = abs(value.translation.width)
        let absHeight = abs(value.translation.height)

        if !readerState.isAdjustingBrightness {
            guard PDFBrightnessGesture.isWithinLeftEdge(startX: value.startLocation.x),
                  absHeight > absWidth * 1.2 else {
                return
            }
            let currentBrightness = activeScreen().map { Double($0.brightness) } ?? readerState.brightness
            brightnessGestureStart = currentBrightness
            readerState.brightness = currentBrightness
            readerState.isAdjustingBrightness = true
        }

        guard readerState.isAdjustingBrightness else {
            return
        }

        let startBrightness = brightnessGestureStart ?? readerState.brightness
        let trackHeight = max(containerHeight * 0.65, 220)
        let updated = PDFBrightnessGesture.updatedBrightness(
            startingAt: startBrightness,
            verticalDelta: value.translation.height,
            trackHeight: trackHeight
        )
        readerState.brightness = updated
        activeScreen()?.brightness = CGFloat(updated)
    }

    private func handleBrightnessDragEnded(
        value: DragGesture.Value,
        spreadMode: PDFSpreadMode
    ) {
        if readerState.isAdjustingBrightness {
            readerState.isAdjustingBrightness = false
            brightnessGestureStart = nil
            return
        }

        let absWidth = abs(value.translation.width)
        let absHeight = abs(value.translation.height)
        if !readerState.isZoomed,
           value.translation.width > 36,
           absWidth > absHeight * 1.25 {
            let step = spreadMode == .twoUp ? 2 : 1
            readerState.previousPage(step: step)
        }
    }

    private var brightnessIndicatorPill: some View {
        let percentage = Int((min(max(readerState.brightness, 0.0), 1.0) * 100.0).rounded())

        return HStack(spacing: 10) {
            Image(systemName: "sun.max.fill")
                .font(.subheadline)
                .foregroundStyle(primaryColor)

            ProgressView(value: min(max(readerState.brightness, 0.0), 1.0))
                .tint(primaryColor)
                .frame(width: 96)

            Text("\(percentage) %")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(primaryColor)
                .frame(minWidth: 36, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            Capsule()
                .fill(cardBackgroundColor.opacity(0.96))
        )
        .overlay(
            Capsule()
                .stroke(borderColor, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(theme == .nuit ? 0.35 : 0.1), radius: 10, x: 0, y: 4)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Luminosité \(percentage) pour cent")
    }

    // MARK: - Loading & Error Fallbacks

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(primaryColor)
            Text("Ouverture du document…")
                .font(.subheadline)
                .foregroundStyle(secondaryColor)
        }
        .padding(24)
    }

    private func errorFallbackView(message: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .foregroundStyle(primaryColor)
                .accessibilityHidden(true)

            Text("Impossible d'ouvrir ce PDF")
                .font(.system(.title3, design: .serif).weight(.medium))
                .foregroundStyle(primaryColor)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(secondaryColor)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button {
                    readerState.open()
                } label: {
                    Text("Réessayer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.backgroundColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(primaryColor)
                        )
                }
                .buttonStyle(.plain)

                Button(action: closeReader) {
                    Text("Fermer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(borderColor, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(cardBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .padding(.horizontal, 24)
        .frame(maxWidth: 460)
    }

    // MARK: - Helpers

    private func closeReader() {
        isDismissing = true
        readerState.closeSession()
        dismiss()
    }

    private func activeScreen() -> UIScreen? {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        return windowScenes.first(where: { $0.activationState == .foregroundActive })?.screen
            ?? windowScenes.first?.screen
    }
}
