import SwiftUI

@main
struct CapitalMakerApp: App {
    @StateObject private var lockManager = BiometricLockManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(lockManager)
                .preferredColorScheme(.dark)
                .onAppear {
                    LocalNotifier.requestPermission()
                    lockManager.authenticateIfEnabled()
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .background && lockManager.isLockEnabled {
                        lockManager.isUnlocked = false
                    } else if newPhase == .active && lockManager.isLockEnabled && !lockManager.isUnlocked {
                        lockManager.authenticateIfEnabled()
                    }
                }
        }
    }
}
