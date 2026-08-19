import SwiftUI

@main
struct SteamD3DMetalLauncherApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1040, minHeight: 720)
        }
        .windowStyle(.automatic)
        Settings {
            SettingsView()
        }
    }
}
