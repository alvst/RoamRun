import Network
import SwiftUI

@main
struct WatchProbeApp: App {
    var body: some Scene {
        WindowGroup {
            ProbeView()
        }
    }
}

@MainActor
@Observable
private final class Probe {
    var expected = ""
    private(set) var status = "Stopped"
    private(set) var running = false
    private(set) var seen: Set<UUID> = []
    private var browser: NWBrowser?
    private var deadline: Task<Void, Never>?
    private var generation = 0
    var validExpected: Bool {
        expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || expectedUUID != nil
    }

    var hasMatch: Bool? {
        expectedUUID.map {
            seen.contains($0)
        }
    }

    private var expectedUUID: UUID? {
        UUID(uuidString: expected.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func start() {
        stop()
        guard validExpected else {
            status = "Enter a valid UUID or leave the field empty."
            return
        }
        seen.removeAll()
        running = true
        status = "Starting…"
        let current = generation
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_rp-tunnel._tcp", domain: nil), using: parameters)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self] state in
            let message: String?
            switch state {
            case .ready: message = "Looking for services…"
            case .waiting(let error): message = "Waiting: \(error.localizedDescription)"
            case .failed(let error): message = "Browse failed: \(error.localizedDescription)"
            case .setup, .cancelled: message = nil
            @unknown default: message = nil
            }
            guard let message else { return }
            Task { @MainActor [weak self] in
                guard let self, running, generation == current else { return }
                status = message
                if case .failed = state {
                    stop(keepingStatus: true)
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let ids: [UUID] = results.compactMap { result in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                return UUID(uuidString: name)
            }
            Task { @MainActor [weak self] in
                guard let self, running, generation == current else { return }
                for id in ids where seen.count < 64 {
                    seen.insert(id)
                }
            }
        }
        browser.start(queue: .main)
        deadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard let self, running, generation == current else { return }
            stop()
            status = "Stopped after 60 seconds."
        }
    }

    func stop(keepingStatus: Bool = false) {
        generation += 1
        running = false
        deadline?.cancel()
        deadline = nil
        browser?.cancel()
        browser = nil
        if !keepingStatus {
            status = "Stopped"
        }
    }
}

private struct ProbeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var probe = Probe()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(
                        "Look for nearby Watch debugging services while Xcode tries to connect. This probe only observes advertisements; it does not connect to them."
                    )
                    Text("Keep this app open. The probe stops after 60 seconds or when the app goes to the background.")
                        .foregroundStyle(.secondary)
                }
                Section("Optional service UUID") {
                    TextField("UUID from the Mac", text: $probe.expected)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    if !probe.validExpected {
                        Text("Enter a UUID or leave this blank.").foregroundStyle(.red)
                    }
                    Text("The UUID is checked locally and is not saved.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Probe") {
                    Button(probe.running ? "Stop" : "Start") {
                        if probe.running {
                            probe.stop()
                        } else {
                            probe.start()
                        }
                    }
                    .disabled(!probe.running && !probe.validExpected)
                    Text(probe.status).foregroundStyle(.secondary)
                    Text("Services seen in this scan: \(probe.seen.count)")
                    if let hasMatch = probe.hasMatch {
                        Text(hasMatch ? "Service UUID seen" : "Service UUID not seen")
                    }
                }
            }
            .navigationTitle("Watch Probe")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, probe.running {
                probe.stop()
            }
        }
        .onDisappear {
            probe.stop()
        }
    }
}
