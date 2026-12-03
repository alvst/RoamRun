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
    struct Outcome {
        let title: String
        let message: String
    }

    var expected = ""
    var showsOutcome = false
    private(set) var outcome: Outcome?
    private(set) var status = "Ready to scan"
    private(set) var endsAt: ContinuousClock.Instant?
    private(set) var seen: Set<UUID> = []
    private let clock = ContinuousClock()
    private var browser: NWBrowser?
    private var browserReady = false
    private var deadline: Task<Void, Never>?
    private var generation = 0

    var running: Bool {
        endsAt != nil
    }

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

    func secondsRemaining(until endsAt: ContinuousClock.Instant) -> Int64 {
        let remaining = max(.zero, clock.now.duration(to: endsAt)).components
        return remaining.seconds + (remaining.attoseconds > 0 ? 1 : 0)
    }

    func start() {
        guard validExpected else {
            status = "Enter a valid UUID or leave the field empty."
            return
        }
        outcome = nil
        showsOutcome = false
        seen.removeAll()
        status = "Starting…"
        let current = generation
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_rp-tunnel._tcp", domain: nil), using: parameters)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, running, generation == current else { return }
                switch state {
                case .ready:
                    browserReady = true
                    status = "Looking for services…"
                case .waiting(let error):
                    browserReady = false
                    status = "Waiting: \(error.localizedDescription)"
                case .failed(let error):
                    finish(.init(title: "Scan incomplete", message: error.localizedDescription))
                default:
                    break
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
        let endsAt = clock.now.advanced(by: .seconds(60))
        self.endsAt = endsAt
        browser.start(queue: .main)
        deadline = Task { @MainActor [weak self, clock] in
            do { try await clock.sleep(until: endsAt) } catch { return }
            guard let self, running, generation == current else { return }
            if browserReady {
                let message = seen.isEmpty ? "No Watch services found." : "Watch services found: \(seen.count)."
                finish(.init(title: "Scan complete", message: message))
            } else {
                finish(.init(
                    title: "Scan incomplete",
                    message: "Watch service discovery wasn’t ready when time ran out. \(status)"
                ))
            }
        }
    }

    private func finish(_ result: Outcome) {
        stop(message: result.title)
        outcome = result
        showsOutcome = true
    }

    func stop(message: String = "Scan stopped early") {
        guard running else { return }
        generation += 1
        endsAt = nil
        browserReady = false
        deadline?.cancel()
        deadline = nil
        browser?.cancel()
        browser = nil
        status = message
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
                    if let endsAt = probe.endsAt {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            LabeledContent("Time remaining") {
                                Text(
                                    .seconds(probe.secondsRemaining(until: endsAt)),
                                    format: .units(allowed: [.seconds], width: .wide)
                                )
                                .monospacedDigit()
                            }
                        }
                    }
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
            if phase == .background {
                probe.stop(message: "Scan stopped when the app went to the background")
            }
        }
        .onDisappear {
            probe.stop()
        }
        .alert(probe.outcome?.title ?? "Scan ended", isPresented: $probe.showsOutcome, presenting: probe.outcome) { _ in
            Button("OK", role: .cancel) {}
        } message: { outcome in
            Text(outcome.message)
        }
    }
}
