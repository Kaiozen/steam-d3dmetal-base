import SwiftUI

struct SettingsView: View {
    @AppStorage("targetBottleName") private var targetBottleName = "Steam-D3DMetal-PORTABLE-TEST"
    @AppStorage("openTerminalOnFailure") private var openTerminalOnFailure = true

    var body: some View {
        Form {
            TextField("Target bottle", text: $targetBottleName)
            Toggle("Open Terminal automatically on failure", isOn: $openTerminalOnFailure)
        }
        .padding(20)
        .frame(width: 420)
    }
}
