import SwiftUI
import UIKit

@main
struct LiseuseApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var libraryStore: LibraryStore
    @State private var selectedSection: AppSection = .bibliotheque
    @State private var appearanceStore = AppAppearanceStore()
    @State private var eyeProtection = EyeProtectionController()
    #if DEBUG
    @State private var screenshotWebSourcesStore: WebSourcesStore?
    private let screenshotVaultRootDirectory: URL?
    #endif

    init() {
        #if DEBUG
        if let configuration = ScreenshotLaunchConfiguration.current {
            let bootstrap = ScreenshotDemoVaultFactory.makeBootstrap(
                configuration: configuration
            )
            _libraryStore = State(initialValue: bootstrap.libraryStore)
            _screenshotWebSourcesStore = State(initialValue: bootstrap.webSourcesStore)
            screenshotVaultRootDirectory = bootstrap.rootDirectory
            return
        }
        _screenshotWebSourcesStore = State(initialValue: nil)
        screenshotVaultRootDirectory = nil
        #endif

        EncryptedVault.purgeEphemeralFiles()
        _libraryStore = State(initialValue: LibraryStore())
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .preferredColorScheme(appearanceStore.colorScheme)
                .environment(appearanceStore)
                .environment(eyeProtection)
                .eyeProtectionOverlay(
                    eyeProtection,
                    isDarkSurface: appearanceStore.mode == .dark
                )
                .onAppear {
                    eyeProtection.startPeriodicEvaluation()
                }
                .onOpenURL { url in
                    selectedSection = .bibliotheque
                    libraryStore.importFile(at: url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        eyeProtection.startPeriodicEvaluation()
                    case .background:
                        eyeProtection.stopPeriodicEvaluation()
                        purgeActiveVaultEphemeralFiles()
                    default:
                        break
                    }
                }
                .onReceive(
                    NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
                ) { _ in
                    eyeProtection.stopPeriodicEvaluation()
                    purgeActiveVaultEphemeralFiles()
                }
        }
    }

    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        RootShellView(
            libraryStore: libraryStore,
            webSourcesStore: screenshotWebSourcesStore,
            selectedSection: $selectedSection
        )
        #else
        RootShellView(
            libraryStore: libraryStore,
            selectedSection: $selectedSection
        )
        #endif
    }

    private func purgeActiveVaultEphemeralFiles() {
        #if DEBUG
        if let screenshotVaultRootDirectory {
            EncryptedVault.purgeEphemeralFiles(in: screenshotVaultRootDirectory)
            return
        }
        #endif
        EncryptedVault.purgeEphemeralFiles()
    }
}
