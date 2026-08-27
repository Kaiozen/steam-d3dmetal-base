import AppKit
import CoreAudio
import Darwin
import Observation
import os

@MainActor
@Observable
final class AudioProcessMonitor {
    private static let logger = Logger(
        subsystem: "dev.kaiozen.fader-crossover",
        category: "AudioProcessMonitor"
    )

    private(set) var apps: [AudioApp] = []

    @ObservationIgnored private var listListener: HALListener?
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    #if RENDER_SHOTS
    func seedForRender(apps: [AudioApp]) {
        self.apps = apps
    }
    #endif

    func start() {
        guard pollTask == nil else { return }

        listListener = AudioObjectID.system.listen(
            kAudioHardwarePropertyProcessObjectList
        ) {
            Task { @MainActor [weak self] in
                self?.scheduleRefresh()
            }
        }

        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(
                    for: .seconds(2),
                    tolerance: .milliseconds(500)
                )
                self?.refresh()
            }
        }

        refresh()
    }

    deinit {
        pollTask?.cancel()
        pendingRefresh?.cancel()
    }

    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private struct Group {
        let id: pid_t
        let bundleID: String
        let name: String
        let regular: Bool
        var objects: [AudioObjectID] = []
        var playing = false
        var recording = false
    }

    func refresh() {
        guard let objectIDs = try? AudioObjectID.readProcessList() else {
            Self.logger.error("Failed to read HAL process list")
            return
        }

        var groups: [String: Group] = [:]

        for objectID in objectIDs {
            guard let pid = try? objectID.readProcessPID() else { continue }

            if let wine = Self.crossOverIdentity(for: pid) {
                var group = groups[wine.bundleID] ?? Group(
                    id: pid,
                    bundleID: wine.bundleID,
                    name: wine.displayName,
                    regular: true
                )

                group.objects.append(objectID)
                group.playing =
                    group.playing || objectID.readProcessIsRunningOutput()
                group.recording =
                    group.recording || objectID.readProcessIsRunningInput()
                groups[wine.bundleID] = group
                continue
            }

            let ownerPID = Self.responsiblePID(for: pid)

            guard
                let running =
                    NSRunningApplication(processIdentifier: ownerPID)
                    ?? NSRunningApplication(processIdentifier: pid),
                let bundleID = running.bundleIdentifier,
                bundleID != Bundle.main.bundleIdentifier
            else {
                continue
            }

            var group = groups[bundleID] ?? Group(
                id: running.processIdentifier,
                bundleID: bundleID,
                name:
                    running.localizedName
                    ?? running.bundleIdentifier
                    ?? "pid \(running.processIdentifier)",
                regular: running.activationPolicy == .regular
            )

            group.objects.append(objectID)
            group.playing =
                group.playing || objectID.readProcessIsRunningOutput()
            group.recording =
                group.recording || objectID.readProcessIsRunningInput()
            groups[bundleID] = group
        }

        var nextApps = groups.values.compactMap { group -> AudioApp? in
            guard group.regular || group.playing || group.recording else {
                return nil
            }

            return AudioApp(
                id: group.id,
                bundleID: group.bundleID,
                name: group.name,
                objectIDs: group.objects.sorted(),
                isPlaying: group.playing,
                isRecording: group.recording
            )
        }

        nextApps.sort {
            if $0.isPlaying != $1.isPlaying {
                return $0.isPlaying
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name)
                == .orderedAscending
        }

        if nextApps != apps {
            apps = nextApps
        }
    }

    private struct CrossOverIdentity {
        let bundleID: String
        let displayName: String
    }

    private struct ProcessInfoStrings {
        let arguments: [String]
        let environment: [String]
    }

    private static func processInfoStrings(
        for pid: pid_t
    ) -> ProcessInfoStrings? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0

        let sizeStatus = mib.withUnsafeMutableBufferPointer { ptr in
            sysctl(
                ptr.baseAddress,
                u_int(ptr.count),
                nil,
                &size,
                nil,
                0
            )
        }

        guard sizeStatus == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }

        var buffer = [UInt8](repeating: 0, count: size)

        let readStatus = mib.withUnsafeMutableBufferPointer { mibPtr in
            buffer.withUnsafeMutableBytes { bytes in
                sysctl(
                    mibPtr.baseAddress,
                    u_int(mibPtr.count),
                    bytes.baseAddress,
                    &size,
                    nil,
                    0
                )
            }
        }

        guard readStatus == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }

        var argc32: Int32 = 0

        withUnsafeMutableBytes(of: &argc32) { destination in
            buffer.withUnsafeBytes { source in
                destination.copyBytes(
                    from: source.prefix(MemoryLayout<Int32>.size)
                )
            }
        }

        let argc = max(0, Int(argc32))
        var index = MemoryLayout<Int32>.size
        let limit = min(buffer.count, Int(size))

        func nextCString() -> String? {
            while index < limit, buffer[index] == 0 {
                index += 1
            }

            guard index < limit else { return nil }
            let start = index

            while index < limit, buffer[index] != 0 {
                index += 1
            }

            let value = String(
                decoding: buffer[start..<index],
                as: UTF8.self
            )

            if index < limit {
                index += 1
            }

            return value
        }

        _ = nextCString()

        var arguments: [String] = []

        for _ in 0..<argc {
            guard let value = nextCString() else { break }
            arguments.append(value)
        }

        var environment: [String] = []

        while let value = nextCString() {
            if !value.isEmpty {
                environment.append(value)
            }
        }

        return ProcessInfoStrings(
            arguments: arguments,
            environment: environment
        )
    }

    private static func environmentValue(
        _ name: String,
        in values: [String]
    ) -> String? {
        let prefix = name + "="

        guard let item = values.first(where: { $0.hasPrefix(prefix) }) else {
            return nil
        }

        return String(item.dropFirst(prefix.count))
    }

    private static func crossOverIdentity(
        for pid: pid_t
    ) -> CrossOverIdentity? {
        guard let info = processInfoStrings(for: pid) else {
            return nil
        }

        let explicitBottle = environmentValue(
            "CX_BOTTLE",
            in: info.environment
        )

        let winePrefix = environmentValue(
            "WINEPREFIX",
            in: info.environment
        )

        let bottle: String?

        if let explicitBottle, !explicitBottle.isEmpty {
            bottle = explicitBottle
        } else if let winePrefix,
                  winePrefix.localizedCaseInsensitiveContains(
                      "/CrossOver/Bottles/"
                  ) {
            bottle = URL(fileURLWithPath: winePrefix).lastPathComponent
        } else {
            bottle = nil
        }

        guard let bottle, !bottle.isEmpty else {
            return nil
        }

        let executable = windowsExecutableName(
            from: info.arguments
        )

        let label = executable.map(friendlyWindowsName) ?? "CrossOver"

        return CrossOverIdentity(
            bundleID:
                "dev.kaiozen.crossover-audio."
                + bundleComponent(bottle)
                + "."
                + bundleComponent(label),
            displayName: "\(label) · \(bottle)"
        )
    }

    private static func windowsExecutableName(
        from arguments: [String]
    ) -> String? {
        let systemHelpers: Set<String> = [
            "explorer.exe",
            "services.exe",
            "rpcss.exe",
            "plugplay.exe",
            "svchost.exe",
            "wineboot.exe",
            "winedevice.exe",
            "conhost.exe",
            "start.exe",
            "reg.exe",
            "rundll32.exe"
        ]

        let steamHelpers: Set<String> = [
            "steam.exe",
            "steamwebhelper.exe",
            "steamservice.exe",
            "steamerrorreporter.exe",
            "gameoverlayui.exe",
            "gameoverlayui64.exe"
        ]

        var steamSeen = false

        for argument in arguments {
            let lower = argument.lowercased()

            guard let exeRange = lower.range(of: ".exe") else {
                continue
            }

            let throughExe = String(argument[..<exeRange.upperBound])
            let normalized = throughExe.replacingOccurrences(
                of: "\\",
                with: "/"
            )

            guard let raw = normalized.split(separator: "/").last else {
                continue
            }

            let name = String(raw)
            let loweredName = name.lowercased()

            if systemHelpers.contains(loweredName) {
                continue
            }

            if steamHelpers.contains(loweredName) {
                steamSeen = true
                continue
            }

            return name
        }

        return steamSeen ? "Steam.exe" : nil
    }

    private static func friendlyWindowsName(
        _ executable: String
    ) -> String {
        var name = executable

        if name.lowercased().hasSuffix(".exe") {
            name.removeLast(4)
        }

        name = name.replacingOccurrences(of: "_", with: " ")
        return name.isEmpty ? "CrossOver" : name
    }

    private static func bundleComponent(
        _ value: String
    ) -> String {
        let raw = value.lowercased().map { character -> Character in
            if character.isLetter || character.isNumber {
                return character
            }
            return "-"
        }

        let pieces = String(raw).split(
            separator: "-",
            omittingEmptySubsequences: true
        )

        let result = pieces.joined(separator: "-")
        return result.isEmpty ? "unknown" : result
    }

    private typealias ResponsiblePIDFunction =
        @convention(c) (pid_t) -> pid_t

    private static let responsiblePIDFunction:
        ResponsiblePIDFunction? = {
            guard
                let handle = dlopen(nil, RTLD_NOW),
                let symbol = dlsym(
                    handle,
                    "responsibility_get_pid_responsible_for_pid"
                )
            else {
                return nil
            }

            return unsafeBitCast(
                symbol,
                to: ResponsiblePIDFunction.self
            )
        }()

    private static func responsiblePID(
        for pid: pid_t
    ) -> pid_t {
        guard let function = responsiblePIDFunction else {
            return pid
        }

        let owner = function(pid)
        return owner > 0 ? owner : pid
    }
}
