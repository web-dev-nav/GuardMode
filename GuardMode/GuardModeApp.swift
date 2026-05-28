import SwiftUI

@main
struct GuardModeApp: App {
    @StateObject private var appState = GuardAppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
        }
    }
}
