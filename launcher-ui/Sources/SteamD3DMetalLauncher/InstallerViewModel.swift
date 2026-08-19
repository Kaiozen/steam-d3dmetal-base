import Foundation

final class InstallerViewModel: ObservableObject {
    @Published var selection: InstallerSection? = .overview
    @Published var installPerfMonCompat = true
    @Published var installPortableLock = true
    @Published var installShortcutPolish = true
    @Published var openLogsAfterEachStage = false
    @Published var hasCrossOver = true
    @Published var hasBottle = false
    @Published var hasPortableRuntime = false
    @Published var readyToVerify = false
    @Published var progress: Double = 0.0
    @Published var statusLine = "Ready."
    @Published var logText = "Logs will appear here once the shell wrappers are connected."

    let verifyChecklist = [
        "Steam launches with -no-dwrite",
        "Steam overlay text is readable",
        "CPU / GPU / RAM overlay metrics appear",
        "Bottle view is clean: Steam only",
        "Duplicate bottle still works"
    ]

    func runPreflight() {
        statusLine = "Running preflight checks..."
        progress = 0.2
        hasBottle = true
    }

    func runInstall() {
        statusLine = "Install flow started."
        progress = 0.65
        hasPortableRuntime = true
    }

    func runVerification() {
        statusLine = "Verification ready."
        progress = 1.0
        readyToVerify = true
        selection = .verify
    }
}

enum InstallerSection: Hashable {
    case overview
    case install
    case logs
    case verify
}
