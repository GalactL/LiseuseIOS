import SwiftUI
import UIKit

@main
struct LiseuseApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        EncryptedVault.purgeEphemeralFiles()
    }

    var body: some Scene {
        WindowGroup {
            RootShellView()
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
