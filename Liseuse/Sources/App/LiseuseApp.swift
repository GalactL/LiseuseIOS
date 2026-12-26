import SwiftUI
import UIKit

@main
struct LiseuseApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var libraryStore = LibraryStore()
    @State private var selectedSection: AppSection = .bibliotheque

    init() {
        EncryptedVault.purgeEphemeralFiles()
    }

    var body: some Scene {
        WindowGroup {
            RootShellView(
                libraryStore: libraryStore,
                selectedSection: $selectedSection
            )
            .preferredColorScheme(.light)
            .onOpenURL { url in
                selectedSection = .bibliotheque
                libraryStore.importFile(at: url)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    EncryptedVault.purgeEphemeralFiles()
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            ) { _ in
                EncryptedVault.purgeEphemeralFiles()
            }
        }
    }
}
