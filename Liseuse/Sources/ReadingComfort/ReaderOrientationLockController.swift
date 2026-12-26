import Foundation
import Observation
import SwiftUI
import UIKit

/// User-selected orientation lock mode scoped strictly to active EPUB/PDF reader sessions.
enum ReaderOrientationLockMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case auto
    case portrait
    case landscape

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto:
            return "Auto"
        case .portrait:
            return "Portrait"
        case .landscape:
            return "Paysage"
        }
    }

    var systemImage: String {
        switch self {
        case .auto:
            return "arrow.triangle.2.circlepath"
        case .portrait:
            return "iphone"
        case .landscape:
            return "iphone.landscape"
        }
    }
}

/// Pure orientation-lock state machine mapping reader activity and preferred mode to an iOS orientation mask.
struct ReaderOrientationLockState: Equatable, Hashable, Sendable {
    var preferredMode: ReaderOrientationLockMode
    var isReaderActive: Bool

    func supportedMask(isPad: Bool) -> UIInterfaceOrientationMask {
        guard isReaderActive else {
            return isPad ? .all : .allButUpsideDown
        }

        switch preferredMode {
        case .auto:
            return isPad ? .all : .allButUpsideDown
        case .portrait:
            return .portrait
        case .landscape:
            return .landscape
        }
    }
}

/// Coordinates reader-scoped Portrait/Landscape orientation locking without altering iOS system rotation lock.
@MainActor
@Observable
final class ReaderOrientationLockController {
    static let shared = ReaderOrientationLockController()
    static let orientationLockModeKey = "liseuse.reader.orientationLockMode"

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let isPadProvider: () -> Bool
    @ObservationIgnored private let geometryUpdateHandler: (UIInterfaceOrientationMask) -> Void

    var mode: ReaderOrientationLockMode {
        didSet {
            userDefaults.set(mode.rawValue, forKey: Self.orientationLockModeKey)
            applyCurrentMaskIfNeeded()
        }
    }

    private(set) var activeReaderCount: Int = 0

    var isReaderActive: Bool {
        activeReaderCount > 0
    }

    var state: ReaderOrientationLockState {
        ReaderOrientationLockState(
            preferredMode: mode,
            isReaderActive: isReaderActive
        )
    }

    var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        state.supportedMask(isPad: isPadProvider())
    }

    init(
        userDefaults: UserDefaults = .standard,
        isPadProvider: @escaping () -> Bool = {
            MainActor.assumeIsolated {
                UIDevice.current.userInterfaceIdiom == .pad
            }
        },
        geometryUpdateHandler: ((UIInterfaceOrientationMask) -> Void)? = nil
    ) {
        self.userDefaults = userDefaults
        self.isPadProvider = isPadProvider
        self.geometryUpdateHandler = geometryUpdateHandler ?? { mask in
            MainActor.assumeIsolated {
                Self.defaultApplyOrientationMask(mask)
            }
        }

        if let rawValue = userDefaults.string(forKey: Self.orientationLockModeKey),
           let storedMode = ReaderOrientationLockMode(rawValue: rawValue) {
            self.mode = storedMode
        } else {
            self.mode = .auto
        }
    }

    func enterReader() {
        activeReaderCount += 1
        applyCurrentMaskIfNeeded()
    }

    func exitReader() {
        guard activeReaderCount > 0 else {
            return
        }
        activeReaderCount = max(0, activeReaderCount - 1)
        if activeReaderCount == 0 {
            geometryUpdateHandler(supportedInterfaceOrientations)
        }
    }

    func setMode(_ newMode: ReaderOrientationLockMode) {
        mode = newMode
    }

    // MARK: - Private Helpers

    private func applyCurrentMaskIfNeeded() {
        guard isReaderActive else {
            return
        }
        geometryUpdateHandler(supportedInterfaceOrientations)
    }

    private static func defaultApplyOrientationMask(_ mask: UIInterfaceOrientationMask) {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter {
                $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
            }

        for scene in windowScenes {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
            scene.requestGeometryUpdate(preferences) { _ in }
        }
    }
}

/// Reusable reader settings section for choosing Auto / Portrait / Landscape orientation lock.
struct ReaderOrientationSettingsSection: View {
    @Bindable var controller: ReaderOrientationLockController
    let primaryColor: Color
    let secondaryColor: Color
    let accentColor: Color
    let showsHeader: Bool

    init(
        controller: ReaderOrientationLockController,
        primaryColor: Color,
        secondaryColor: Color,
        accentColor: Color,
        showsHeader: Bool = true
    ) {
        self.controller = controller
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.accentColor = accentColor
        self.showsHeader = showsHeader
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsHeader {
                Text("ORIENTATION EN LECTURE")
                    .font(.caption.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(secondaryColor)
            } else {
                Text("Orientation en lecture")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(primaryColor)
            }

            Picker("Orientation en lecture", selection: $controller.mode) {
                ForEach(ReaderOrientationLockMode.allCases) { lockMode in
                    Text(lockMode.displayName)
                        .tag(lockMode)
                }
            }
            .pickerStyle(.segmented)
            .tint(accentColor)
            .accessibilityLabel("Orientation en lecture")

            Text("Appliqué uniquement dans le lecteur sans modifier le réglage système d'iOS.")
                .font(.caption)
                .foregroundStyle(secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
