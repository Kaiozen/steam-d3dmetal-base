import SwiftUI

struct ContentView: View {
    @StateObject private var model = InstallerViewModel()
    @Namespace private var animation

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                Label("Overview", systemImage: "house")
                    .tag(InstallerSection.overview)
                Label("Install", systemImage: "square.and.arrow.down")
                    .tag(InstallerSection.install)
                Label("Logs", systemImage: "text.alignleft")
                    .tag(InstallerSection.logs)
                Label("Verify", systemImage: "checkmark.shield")
                    .tag(InstallerSection.verify)
            }
            .navigationTitle("Steam D3DMetal")
            .listStyle(.sidebar)
        } detail: {
            ZStack {
                LinearGradient(
                    colors: [Color(nsColor: .windowBackgroundColor), Color.blue.opacity(0.06)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        headerCard
                        statusCard
                        switchesCard
                        actionCard
                        if model.selection == .logs { logsCard }
                        if model.selection == .verify { verifyCard }
                    }
                    .padding(28)
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Steam D3DMetal Base")
                    .font(.largeTitle)
                    .fontWeight(.semibold)
                Text("A clean, guided installer shell for the working CrossOver Preview setup.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Label("SwiftUI", systemImage: "swift")
                    Label("CrossOver Preview", systemImage: "shippingbox")
                    Label("Portable Bottle", systemImage: "lock.shield")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .frame(width: 280, height: 180)
                VStack(spacing: 10) {
                    Image("BenBiggerPlaceholder")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 220, height: 120)
                        .opacity(0.9)
                    Text("Hero art placeholder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 18, x: 0, y: 10)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Current state")
                .font(.title3.weight(.semibold))

            HStack(spacing: 16) {
                statusPill("CrossOver Preview", model.hasCrossOver ? .green : .orange)
                statusPill("Steam Bottle", model.hasBottle ? .green : .orange)
                statusPill("Portable Runtime", model.hasPortableRuntime ? .green : .orange)
                statusPill("Ready to Verify", model.readyToVerify ? .green : .orange)
            }
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var switchesCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Options")
                .font(.title3.weight(.semibold))
            Toggle("Install PerfMonCompat", isOn: $model.installPerfMonCompat)
            Toggle("Install Portable Lock", isOn: $model.installPortableLock)
            Toggle("Install Shortcut Polish", isOn: $model.installShortcutPolish)
            Toggle("Open logs after each stage", isOn: $model.openLogsAfterEachStage)
        }
        .toggleStyle(.switch)
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Actions")
                .font(.title3.weight(.semibold))
            HStack(spacing: 12) {
                Button {
                    model.runPreflight()
                } label: {
                    Label("Run Preflight", systemImage: "waveform.path.ecg")
                }
                Button {
                    model.runInstall()
                } label: {
                    Label("Start Install", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.runVerification()
                } label: {
                    Label("Verify", systemImage: "checkmark.circle")
                }
            }
            ProgressView(value: model.progress)
                .animation(.easeInOut(duration: 0.25), value: model.progress)
            Text(model.statusLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var logsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Logs")
                .font(.title3.weight(.semibold))
            ScrollView {
                Text(model.logText)
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 240)
            .padding()
            .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var verifyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Verify")
                .font(.title3.weight(.semibold))
            ForEach(model.verifyChecklist, id: \.self) { line in
                Label(line, systemImage: "checkmark")
            }
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func statusPill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(color.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.25), lineWidth: 1))
    }
}
