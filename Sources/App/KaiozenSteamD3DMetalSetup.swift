import SwiftUI
import AppKit
import Foundation

private let appVersion = "1.3.0"
private let testedPreviewVersion = "20260717"
private let testedCrossOverBuild = "27.0.0.40734"
private let firstSupportedStableVersion = "26.3.0"
private let supportRepository = "https://github.com/Kaiozen/steam-d3dmetal-base"
private let steamInstallerURL = URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!

enum SupportLevel: Int, Comparable {
    case blocked = 0
    case compatible = 1
    case verified = 2

    static func < (lhs: SupportLevel, rhs: SupportLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

private func versionParts(_ value: String) -> [Int] {
    value.split(separator: ".").map { part in
        Int(String(part.filter { $0.isNumber })) ?? 0
    }
}

private func versionIsAtLeast(_ value: String, _ minimum: String) -> Bool {
    let a = versionParts(value)
    let b = versionParts(minimum)
    let count = max(a.count, b.count)
    for index in 0..<count {
        let left = index < a.count ? a[index] : 0
        let right = index < b.count ? b[index] : 0
        if left != right { return left > right }
    }
    return true
}

struct CrossOverInstall: Identifiable, Hashable {
    let url: URL
    let version: String
    let build: String

    var id: String { url.path }
    var isOfficialPreview: Bool { url.lastPathComponent == "CrossOver Preview.app" }
    var isOfficialStable: Bool { url.lastPathComponent == "CrossOver.app" }
    var isOfficial: Bool { isOfficialPreview || isOfficialStable }
    var isCustomCopy: Bool { !isOfficial }
    var isPreview: Bool { isOfficialPreview }
    var isExactTestedBuild: Bool {
        isOfficialPreview && version == testedPreviewVersion && build == testedCrossOverBuild
    }

    private var crossOverRoot: URL {
        url.appendingPathComponent("Contents/SharedSupport/CrossOver", isDirectory: true)
    }

    var d3dMetalFramework: URL? {
        let fm = FileManager.default
        let known = crossOverRoot.appendingPathComponent("lib/apple_gptk/external/D3DMetal.framework", isDirectory: true)
        if fm.fileExists(atPath: known.path) { return known }
        let lib = crossOverRoot.appendingPathComponent("lib", isDirectory: true)
        guard let enumerator = fm.enumerator(at: lib, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return nil }
        for case let candidate as URL in enumerator where candidate.lastPathComponent == "D3DMetal.framework" {
            return candidate
        }
        return nil
    }

    var x64D3DMetalDXGI: URL? {
        let fm = FileManager.default
        let known = crossOverRoot.appendingPathComponent("lib/apple_gptk/wine/x86_64-windows/dxgi.dll")
        if fm.fileExists(atPath: known.path) { return known }
        let lib = crossOverRoot.appendingPathComponent("lib", isDirectory: true)
        guard let enumerator = fm.enumerator(at: lib, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for case let candidate as URL in enumerator {
            let lower = candidate.path.lowercased()
            if candidate.lastPathComponent.lowercased() == "dxgi.dll" && lower.contains("x86_64-windows") && lower.contains("apple_gptk") {
                return candidate
            }
        }
        return nil
    }

    var hasD3DMetal: Bool { d3dMetalFramework != nil && x64D3DMetalDXGI != nil }

    var supportLevel: SupportLevel {
        guard isOfficial else { return .blocked }
        guard hasD3DMetal else { return .blocked }
        if isExactTestedBuild { return .verified }

        if isPreview {
            if let date = Int(version), let minimum = Int(testedPreviewVersion), date >= minimum {
                return .compatible
            }
            return .blocked
        }

        return versionIsAtLeast(version, firstSupportedStableVersion) ? .compatible : .blocked
    }

    var displayName: String {
        if isOfficialPreview { return "CrossOver Preview" }
        if isOfficialStable { return "CrossOver" }
        return url.deletingPathExtension().lastPathComponent
    }

    var detail: String {
        let value = [version, build].filter { !$0.isEmpty }.joined(separator: " · ")
        return value.isEmpty ? url.deletingPathExtension().lastPathComponent : value
    }

    var supportTitle: String {
        switch supportLevel {
        case .verified:
            return "Ready. This is the version we tested."
        case .compatible:
            return "Ready to check. This CrossOver is newer or current."
        case .blocked:
            if isCustomCopy { return "Use the official CrossOver Preview or CrossOver app for one-click setup." }
            if !hasD3DMetal { return "This CrossOver does not have the D3DMetal files this patch needs." }
            return "This CrossOver is too old for this patch."
        }
    }

    var supportShortName: String {
        switch supportLevel {
        case .verified: return "Tested"
        case .compatible: return "Can check"
        case .blocked: return isCustomCopy ? "Custom copy" : "Not ready"
        }
    }
}

struct SteamBottle: Identifiable, Hashable {
    let name: String
    let root: URL
    let isPatched: Bool

    var id: String { root.path }
}

enum InstallState: Equatable {
    case ready
    case downloadingSteam
    case waitingForSteam
    case patching
    case complete
    case failed(String)
}

@MainActor
final class InstallerModel: ObservableObject {
    @Published var crossOverInstalls: [CrossOverInstall] = []
    @Published var selectedCrossOverID: String = ""
    @Published var bottles: [SteamBottle] = []
    @Published var selectedBottleID: String = ""
    @Published var state: InstallState = .ready
    @Published var progress: Double = 0
    @Published var stage = "Ready"
    @Published var log = ""
    @Published var showAdvanced = false
    @Published var showLogs = false
    @Published var reportPath: String?
    @Published var reportMessage = ""

    private var activeProcess: Process?
    private var patchWatchdog: Task<Void, Never>?
    private var streamBuffer = ""

    var selectedCrossOver: CrossOverInstall? {
        crossOverInstalls.first { $0.id == selectedCrossOverID }
    }

    var selectedBottle: SteamBottle? {
        bottles.first { $0.id == selectedBottleID }
    }

    var canPatch: Bool {
        guard state != .patching && state != .downloadingSteam,
              selectedBottle != nil,
              let cx = selectedCrossOver else { return false }
        return cx.supportLevel != .blocked
    }

    init() {
        refresh()
    }

    func refresh() {
        crossOverInstalls = findCrossOverInstalls()
        if !crossOverInstalls.contains(where: { $0.id == selectedCrossOverID }) {
            selectedCrossOverID = crossOverInstalls.first?.id ?? ""
        }
        bottles = findSteamBottles()
        if !bottles.contains(where: { $0.id == selectedBottleID }) {
            selectedBottleID = bottles.first?.id ?? ""
        }
        if state == .waitingForSteam && !bottles.isEmpty {
            state = .ready
            stage = "Steam found"
        }
    }

    func downloadAndOpenSteam() {
        guard let crossOver = selectedCrossOver, crossOver.supportLevel != .blocked else { return }
        state = .downloadingSteam
        stage = "Getting Steam"
        progress = 0.08
        appendLog("Downloading Steam from Valve...")

        let destination = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kaiozen Steam D3DMetal Setup", isDirectory: true)
            .appendingPathComponent("Downloads", isDirectory: true)
            .appendingPathComponent("SteamSetup.exe")

        Task.detached(priority: .userInitiated) {
            do {
                let (temporaryURL, response) = try await URLSession.shared.download(from: steamInstallerURL)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw URLError(.badServerResponse)
                }
                let fm = FileManager.default
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                try fm.moveItem(at: temporaryURL, to: destination)

                await MainActor.run {
                    self.progress = 0.25
                    self.stage = "Opening Steam"
                    self.appendLog("Steam installer downloaded: \(destination.path)")
                    self.openInstaller(destination, with: crossOver)
                }
            } catch {
                await MainActor.run {
                    self.fail("Steam could not be downloaded. Check your internet, then try again.")
                    self.appendLog(error.localizedDescription)
                }
            }
        }
    }

    func patchSelectedBottle() {
        guard canPatch,
              let bottle = selectedBottle,
              let crossOver = selectedCrossOver,
              let resources = Bundle.main.resourceURL else { return }

        let script = resources.appendingPathComponent("setup-bottle.sh")
        guard FileManager.default.fileExists(atPath: script.path) else {
            fail("This app is missing a setup file. Download a fresh copy.")
            return
        }

        state = .patching
        progress = 0.02
        stage = "Starting"
        log = ""
        reportMessage = ""
        streamBuffer = ""
        appendLog("Fixing \(bottle.name)...")

        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, bottle.name]
        var environment = ProcessInfo.processInfo.environment
        environment["KAIOZEN_RESOURCE_DIR"] = resources.path
        environment["KAIOZEN_CROSSOVER_APP"] = crossOver.url.path
        environment["KAIOZEN_BOTTLE_ROOT"] = bottle.root.deletingLastPathComponent().path
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = pipe
        activeProcess = process

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.consumeOutput(text) }
        }

        process.terminationHandler = { [weak self] process in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in
                guard let self else { return }
                self.patchWatchdog?.cancel()
                self.patchWatchdog = nil
                self.activeProcess = nil
                if process.terminationStatus == 0 {
                    self.progress = 1
                    self.stage = "Done"
                    self.state = .complete
                    self.appendLog("Setup finished successfully.")
                    self.refresh()
                } else {
                    self.fail("The fix did not finish. No new changes from this try were kept. Make a Help Report if you want us to see the exact step.")
                }
            }
        }

        do {
            try process.run()

            patchWatchdog?.cancel()
            patchWatchdog = Task { [weak self, weak process] in
                try? await Task.sleep(nanoseconds: 180_000_000_000)
                guard !Task.isCancelled,
                      let self,
                      let process,
                      process.isRunning else { return }

                self.appendLog("The setup took too long, so it was stopped safely.")
                process.terminate()
            }
        } catch {
            patchWatchdog?.cancel()
            patchWatchdog = nil
            pipe.fileHandleForReading.readabilityHandler = nil
            fail("The fix could not start. Make a Help Report and try a fresh download of this app.")
            appendLog(error.localizedDescription)
        }
    }

    func restoreSelectedBottle() {
        guard let bottle = selectedBottle,
              let crossOver = selectedCrossOver,
              let resources = Bundle.main.resourceURL else { return }
        let script = resources.appendingPathComponent("uninstall.sh")
        state = .patching
        stage = "Putting things back"
        progress = 0.15
        log = ""
        runSimpleScript(script: script, bottle: bottle, crossOver: crossOver, resources: resources) { ok in
            self.state = ok ? .ready : .failed("Restore did not finish. Make a Help Report before changing more things.")
            self.progress = ok ? 0 : self.progress
            self.stage = ok ? "Restored" : "Needs help"
            self.refresh()
        }
    }

    func makeSupportReport() {
        guard let crossOver = selectedCrossOver,
              let resources = Bundle.main.resourceURL else {
            reportMessage = "CrossOver was not found."
            return
        }
        let script = resources.appendingPathComponent("gather-report.sh")
        guard FileManager.default.fileExists(atPath: script.path) else {
            reportMessage = "The report tool is missing. Download a fresh copy of this app."
            return
        }

        reportMessage = "Making a small help report..."
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, selectedBottle?.name ?? ""]
        var environment = ProcessInfo.processInfo.environment
        environment["KAIOZEN_CROSSOVER_APP"] = crossOver.url.path
        if let bottle = selectedBottle {
            environment["KAIOZEN_BOTTLE_ROOT"] = bottle.root.deletingLastPathComponent().path
        }
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = pipe

        process.terminationHandler = { [weak self] process in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""
            Task { @MainActor in
                guard let self else { return }
                self.appendLog(output)
                guard process.terminationStatus == 0,
                      let line = output.split(separator: "\n").first(where: { $0.hasPrefix("REPORT_PATH=") }) else {
                    self.reportMessage = "The report could not be made. The log has more details."
                    self.showLogs = true
                    return
                }
                let path = String(line.dropFirst("REPORT_PATH=".count))
                self.reportPath = path
                self.reportMessage = "Report ready. Finder and GitHub are opening."
                let reportURL = URL(fileURLWithPath: path)
                NSWorkspace.shared.activateFileViewerSelecting([reportURL])
                self.openGitHubIssue(reportURL: reportURL, crossOver: crossOver)
            }
        }

        do { try process.run() }
        catch {
            reportMessage = "The report could not start."
            appendLog(error.localizedDescription)
        }
    }

    func openCrossOver() {
        guard let url = selectedCrossOver?.url else { return }
        _ = NSWorkspace.shared.open(url)
    }

    func revealSelectedBottle() {
        guard let bottle = selectedBottle else { return }
        NSWorkspace.shared.activateFileViewerSelecting([bottle.root])
    }

    private func openGitHubIssue(reportURL: URL, crossOver: CrossOverInstall) {
        var components = URLComponents(string: supportRepository + "/issues/new")!
        components.queryItems = [
            URLQueryItem(name: "template", value: "bug_report.md"),
            URLQueryItem(name: "title", value: "Support report: \(crossOver.displayName) \(crossOver.version) - \(reportURL.lastPathComponent)")
        ]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }

    private func openInstaller(_ installer: URL, with crossOver: CrossOverInstall) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([installer], withApplicationAt: crossOver.url, configuration: configuration) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.fail("CrossOver could not open Steam. Try again, or make a Help Report.")
                    self.appendLog(error.localizedDescription)
                    return
                }
                self.state = .waitingForSteam
                self.progress = 0.3
                self.stage = "Finish Steam setup"
                self.appendLog("CrossOver opened the official Steam installer.")
                self.beginSteamBottlePolling()
            }
        }
    }

    private func beginSteamBottlePolling() {
        Task { [weak self] in
            for _ in 0..<180 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self else { return }
                await MainActor.run { self.refresh() }
                let found = await MainActor.run { !self.bottles.isEmpty }
                if found { return }
            }
        }
    }

    private func runSimpleScript(script: URL, bottle: SteamBottle, crossOver: CrossOverInstall, resources: URL, completion: @escaping (Bool) -> Void) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, bottle.name]
        var environment = ProcessInfo.processInfo.environment
        environment["KAIOZEN_RESOURCE_DIR"] = resources.path
        environment["KAIOZEN_CROSSOVER_APP"] = crossOver.url.path
        environment["KAIOZEN_BOTTLE_ROOT"] = bottle.root.deletingLastPathComponent().path
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.appendLog(text) }
        }
        process.terminationHandler = { process in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in completion(process.terminationStatus == 0) }
        }
        do { try process.run() }
        catch {
            appendLog("Could not start restore: \(error.localizedDescription)")
            completion(false)
        }
    }

    private func consumeOutput(_ text: String) {
        streamBuffer += text
        while let newline = streamBuffer.firstIndex(of: "\n") {
            let line = String(streamBuffer[..<newline]).trimmingCharacters(in: .newlines)
            streamBuffer.removeSubrange(...newline)
            consumeLine(line)
        }
    }

    private func consumeLine(_ line: String) {
        guard !line.isEmpty else { return }
        if line.hasPrefix("@@PROGRESS ") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            if parts.count >= 3, let value = Double(parts[1]) {
                progress = min(max(value, 0), 1)
                stage = String(parts[2])
            }
        } else {
            appendLog(line)
        }
    }

    private func appendLog(_ text: String) {
        let clean = text.trimmingCharacters(in: .newlines)
        guard !clean.isEmpty else { return }
        if log.isEmpty { log = clean }
        else { log += "\n" + clean }
    }

    private func fail(_ message: String) {
        state = .failed(message)
        stage = "Needs help"
        appendLog("ERROR: \(message)")
    }

    private func findCrossOverInstalls() -> [CrossOverInstall] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let folders = [
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications", isDirectory: true)
        ]
        var candidates = Set<URL>()
        for folder in folders {
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name == "CrossOver Preview.app" || name == "CrossOver.app" {
                candidates.insert(folder.appendingPathComponent(name, isDirectory: true))
            }
        }
        return candidates.compactMap { url in
            let wine = url.appendingPathComponent("Contents/SharedSupport/CrossOver/bin/wine")
            guard fm.fileExists(atPath: wine.path), let bundle = Bundle(url: url) else { return nil }
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            return CrossOverInstall(url: url, version: version, build: build)
        }.sorted {
            if $0.supportLevel != $1.supportLevel { return $0.supportLevel > $1.supportLevel }
            if $0.isPreview != $1.isPreview { return $0.isPreview }
            return $0.url.path < $1.url.path
        }
    }

    private func findSteamBottles() -> [SteamBottle] {
        let fm = FileManager.default
        var roots: [URL] = [fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CrossOver/Bottles", isDirectory: true)]
        if let custom = UserDefaults(suiteName: "com.codeweavers.CrossOver")?.string(forKey: "BottleDir"), !custom.isEmpty {
            roots.append(URL(fileURLWithPath: NSString(string: custom).expandingTildeInPath, isDirectory: true))
        }

        var result: [SteamBottle] = []
        var seen = Set<String>()
        for root in roots where fm.fileExists(atPath: root.path) {
            let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
            for name in names {
                let bottleRoot = root.appendingPathComponent(name, isDirectory: true)
                let steam = bottleRoot.appendingPathComponent("drive_c/Program Files (x86)/Steam/steam.exe")
                guard fm.fileExists(atPath: steam.path), seen.insert(bottleRoot.path).inserted else { continue }
                let marker = bottleRoot.appendingPathComponent(".KaiozenSteamD3DMetal/installed.txt")
                result.append(SteamBottle(name: name, root: bottleRoot, isPatched: fm.fileExists(atPath: marker.path)))
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

@main
struct KaiozenSteamD3DMetalSetupApp: App {
    @StateObject private var model = InstallerModel()

    var body: some Scene {
        WindowGroup("Steam D3DMetal Setup") {
            ContentView(model: model)
                .frame(minWidth: 680, minHeight: 610)
        }
        .defaultSize(width: 760, height: 700)
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @ObservedObject var model: InstallerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                readyCard
                actionCard
                if model.state == .patching || model.state == .downloadingSteam || model.state == .waitingForSteam {
                    progressCard
                }
                resultCard
                featuresCard
                helpCard
                advancedCard
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 30)
            .padding(.vertical, 28)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItemGroup {
                Button { model.refresh() } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                }
                .help("Look for CrossOver and Steam again")
                Button { model.openCrossOver() } label: {
                    Label("Open CrossOver", systemImage: "arrow.up.forward.app")
                }
                .disabled(model.selectedCrossOver == nil)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.state)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 34, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .frame(width: 46, height: 46)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("Make Steam work better in CrossOver")
                    .font(.largeTitle.weight(.semibold))
                Text("Pick your Steam bottle. Click one button. The app checks your setup, saves a backup, and adds the fix.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var readyCard: some View {
        GroupBox {
            VStack(spacing: 0) {
                statusRow(
                    icon: "shippingbox",
                    title: "CrossOver",
                    detail: crossOverDetail,
                    state: crossOverState
                )
                Divider().padding(.leading, 34)
                statusRow(
                    icon: "checkmark.shield",
                    title: "Safety check",
                    detail: supportDetail,
                    state: supportState
                )
            }
        } label: {
            Text("1. Check your Mac").font(.headline)
        }
    }

    private var crossOverDetail: String {
        guard let cx = model.selectedCrossOver else { return "CrossOver was not found." }
        return "\(cx.displayName) \(cx.version.isEmpty ? "" : cx.version)"
    }

    private var supportDetail: String {
        guard let cx = model.selectedCrossOver else { return "Install CrossOver first." }
        return cx.supportTitle
    }

    private var crossOverState: SupportLevel {
        model.selectedCrossOver == nil ? .blocked : .compatible
    }

    private var supportState: SupportLevel {
        model.selectedCrossOver?.supportLevel ?? .blocked
    }

    private var actionCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                if let cx = model.selectedCrossOver, cx.supportLevel == .blocked {
                    Label(cx.supportTitle, systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                    Text(cx.isCustomCopy
                         ? "Open the regular CrossOver Preview or CrossOver app, then click Check Again."
                         : (cx.hasD3DMetal
                            ? "Update CrossOver, then click Check Again."
                            : "This fix needs D3DMetal. Use a CrossOver version that includes D3DMetal."))
                        .foregroundStyle(.secondary)
                    Button("Make a Help Report") { model.makeSupportReport() }
                } else if model.bottles.isEmpty {
                    Text("Steam is not in a CrossOver bottle yet.")
                        .font(.headline)
                    Text("Click Install Steam. CrossOver will open. Finish the normal Steam setup, then come back here.")
                        .foregroundStyle(.secondary)
                    Button("Install Steam") { model.downloadAndOpenSteam() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(model.selectedCrossOver == nil || model.selectedCrossOver?.supportLevel == .blocked)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Picker("Steam bottle", selection: $model.selectedBottleID) {
                        ForEach(model.bottles) { bottle in
                            Text(bottle.isPatched ? "\(bottle.name) · Fixed" : bottle.name).tag(bottle.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityHint("A bottle is the Windows folder CrossOver uses for Steam.")

                    Text("A bottle is the Windows folder CrossOver uses for Steam.")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Button(model.selectedBottle?.isPatched == true ? "Fix Steam Again" : "Fix Steam") {
                            model.patchSelectedBottle()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canPatch)

                        Button("Show Bottle") { model.revealSelectedBottle() }
                            .disabled(model.selectedBottle == nil)
                    }

                    if let cx = model.selectedCrossOver, cx.supportLevel == .compatible {
                        Label("This CrossOver has the D3DMetal files the fix needs. Your old bottle settings are saved first.", systemImage: "checkmark.shield")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } label: {
            Text("2. Fix Steam").font(.headline)
        }
    }

    private var progressCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(model.stage).font(.headline)
                    Spacer()
                    Text(model.progress, format: .percent.precision(.fractionLength(0)))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: model.progress)
                    .accessibilityLabel(model.stage)
                if model.state == .waitingForSteam {
                    Text("Finish the Steam installer in CrossOver. You do not need to sign in yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            Text("Working").font(.headline)
        }
    }

    @ViewBuilder
    private var resultCard: some View {
        switch model.state {
        case .complete:
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Steam is fixed", systemImage: "checkmark.circle.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.green)

                    VStack(alignment: .leading, spacing: 8) {
                        statusRow("Steam overlay", "Ready")
                        statusRow("Performance monitor", "Ready")
                        statusRow("Game windows", "Ready")
                        statusRow("Copied bottles", "Ready")
                    }

                    Text("Open Steam the normal way from CrossOver. The full fix now lives inside this bottle.")
                        .foregroundStyle(.secondary)
                }
            }
        case .failed(let message):
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Fix did not finish", systemImage: "xmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.red)
                    Text("No new changes from this try were kept.")
                        .font(.callout.weight(.medium))
                    Text(message).foregroundStyle(.secondary)
                    Button("Make a Help Report") { model.makeSupportReport() }
                        .buttonStyle(.borderedProminent)
                    if !model.reportMessage.isEmpty {
                        Text(model.reportMessage).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private var featuresCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                feature("Shift+Tab Steam overlay can work while games stay on D3DMetal.")
                feature("Friends, chat, and game invites use the fixed Steam overlay path.")
                feature("Steam performance text is readable, with CPU, GPU, GPU memory, and RAM data.")
                feature("New games in this Steam bottle get the same graphics fix automatically.")
                feature("Windowed games can get normal Mac resize and green-button behavior when the game allows it.")
                feature("Your old files and settings are saved before the app changes them.")
                feature("Copied CrossOver bottles keep the patch because the helpers live inside the bottle.")
            }
        } label: {
            Text("What this fixes").font(.headline)
        }
    }

    private var helpCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("If a future CrossOver version does not work, make a Help Report. The report shows the CrossOver and patch details without copying your Steam login or game files.")
                Text("Click Make a Help Report. Finder and GitHub will open. Drag the ZIP into the GitHub issue, then click Submit.")
                    .foregroundStyle(.secondary)
                Button("Make a Help Report") { model.makeSupportReport() }
                if !model.reportMessage.isEmpty {
                    Text(model.reportMessage).font(.callout).foregroundStyle(.secondary)
                }
            }
        } label: {
            Text("Need help?").font(.headline)
        }
    }

    private var advancedCard: some View {
        DisclosureGroup("Advanced", isExpanded: $model.showAdvanced) {
            VStack(alignment: .leading, spacing: 12) {
                if !model.crossOverInstalls.isEmpty {
                    Picker("CrossOver copy", selection: $model.selectedCrossOverID) {
                        ForEach(model.crossOverInstalls) { install in
                            Text("\(install.displayName) · \(install.detail) · \(install.supportShortName)").tag(install.id)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Text("Fully tested: CrossOver Preview 20260717, build 27.0.0.40734. Current CrossOver 26.3.0 and newer builds are allowed only when the required D3DMetal x86-64 files are present and the before-and-after graphics test passes.")
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Show Log") { model.showLogs.toggle() }
                    Button("Restore Old Settings", role: .destructive) { model.restoreSelectedBottle() }
                        .disabled(model.selectedBottle?.isPatched != true || model.state == .patching)
                }

                if model.showLogs {
                    ScrollView {
                        Text(model.log.isEmpty ? "No log yet." : model.log)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(minHeight: 140, maxHeight: 260)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(.top, 10)
        }
        .font(.callout)
    }

    private func statusRow(icon: String, title: String, detail: String, state: SupportLevel) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 22)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: state == .blocked ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(state == .blocked ? .orange : .green)
                .accessibilityLabel(state == .blocked ? "Needs attention" : "Ready")
        }
        .padding(.vertical, 10)
    }

    private func statusRow(_ name: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(name)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func feature(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
