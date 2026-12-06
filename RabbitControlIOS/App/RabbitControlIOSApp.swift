import RabbitControlCore
import SwiftUI
import UIKit

final class RabbitControlAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        SessionOrientationLock.currentMask
    }
}

@main
struct RabbitControlIOSApp: App {
    @UIApplicationDelegateAdaptor(RabbitControlAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
        CoreClient.installProcessSignalGuards()
        DebugLogStore.shared.bootstrapProcessEnvironment()
        TerminalUnlockKeychainStore.purgeLegacyEntriesIfNeeded()
        _ = rc_apple_media_init()
        SessionService.shared.observeAudioSession()
        SessionService.shared.observeAppLifecycle()
        ProxyConfigStore.shared.applyPersistedOnStartup()
        let target = AuthService.shared.serverTarget
        if !AuthService.shared.requiresPasswordChange {
            RuntimeService.shared.sync(AuthService.shared.session, target: target, rebuild: true)
        }
        NetworkMonitorService.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: LANDiscoveryService.shared.setForeground(true)
            case .background: LANDiscoveryService.shared.setForeground(false)
            default: break
            }
        }
    }
}
