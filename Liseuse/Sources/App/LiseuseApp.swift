import SwiftUI
import UIKit

final class LiseuseAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated {
            ReaderOrientationLockController.shared.supportedInterfaceOrientations
        }
    }
}

@main
struct LiseuseApp: App {
    @UIApplicationDelegateAdaptor(LiseuseAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var libraryStore: LibraryStore
    @State private var webSourcesStore: WebSourcesStore
    @State private var syncStore: SyncStore
    @State private var selectedSection: AppSection = .bibliotheque
    @State private var appearanceStore = AppAppearanceStore()
    @State private var eyeProtection = EyeProtectionController()
    @State private var readingDisplayPrefs = ReadingDisplayPreferencesStore()
    @State private var orientationLock = ReaderOrientationLockController.shared
    @State private var idleTimer = ReaderIdleTimerController.shared
    #if DEBUG
    private let screenshotVaultRootDirectory: URL?
    #endif

    init() {
        #if DEBUG
        if let configuration = ScreenshotLaunchConfiguration.current {
            let bootstrap = ScreenshotDemoVaultFactory.makeBootstrap(
                configuration: configuration
            )
            _libraryStore = State(initialValue: bootstrap.libraryStore)
            _webSourcesStore = State(initialValue: bootstrap.webSourcesStore)
            _syncStore = State(
                initialValue: SyncStore(
                    libraryStore: bootstrap.libraryStore,
                    webSourcesStore: bootstrap.webSourcesStore,
                    credentialsStore: InMemorySyncCredentialsStore(),
                    stateFileURL: bootstrap.rootDirectory.appendingPathComponent("sync-state.json")
                )
            )
            screenshotVaultRootDirectory = bootstrap.rootDirectory
            return
        }
        screenshotVaultRootDirectory = nil
        #endif

        EncryptedVault.purgeEphemeralFiles()
        let store = LibraryStore()
        let webStore = WebSourcesStore(
            libraryStore: store,
            loadImmediately: false
        )
        _libraryStore = State(initialValue: store)
        _webSourcesStore = State(initialValue: webStore)
        _syncStore = State(
            initialValue: SyncStore(
                libraryStore: store,
                webSourcesStore: webStore
            )
        )
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .preferredColorScheme(appearanceStore.colorScheme)
                .environment(appearanceStore)
                .environment(eyeProtection)
                .environment(readingDisplayPrefs)
                .environment(orientationLock)
                .environment(idleTimer)
                .environment(syncStore)
                .eyeProtectionOverlay(
                    eyeProtection,
                    isDarkSurface: appearanceStore.mode == .dark
                )
                .onAppear {
                    eyeProtection.startPeriodicEvaluation()
                    syncStore.triggerAutomaticSync()
                }
                .onOpenURL { url in
                    if selectedSection != .bibliotheque {
                        selectedSection = .bibliotheque
                    }
                    libraryStore.importFile(at: url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        eyeProtection.startPeriodicEvaluation()
                        syncStore.triggerAutomaticSync()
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
        RootShellView(
            libraryStore: libraryStore,
            webSourcesStore: webSourcesStore,
            selectedSection: $selectedSection
        )
    }

    @MainActor
    private func purgeActiveVaultEphemeralFiles() {
        libraryStore.clearDecryptedThumbnailCache()
        #if DEBUG
        if let screenshotVaultRootDirectory {
            EncryptedVault.purgeEphemeralFiles(in: screenshotVaultRootDirectory)
            return
        }
        #endif
        EncryptedVault.purgeEphemeralFiles()
    }
}
