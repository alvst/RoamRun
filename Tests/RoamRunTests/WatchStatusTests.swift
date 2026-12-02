import Foundation
import Testing
@testable import RoamRun

@Test func watchStatusReadsOnlyTheNamedPhysicalWatch() throws {
    func device(_ id: String, type: String = "appleWatch", reality: String = "physical",
                state: String = "connected") -> [String: Any]
    {
        ["hardwareProperties": ["udid": id, "deviceType": type, "reality": reality],
         "connectionProperties": ["tunnelState": state]]
    }
    let phone = device("123", type: "iPhone")
    let watch = device("ABC-123")
    let result: [String: Any] = ["devices": [phone, watch]]
    let connected = CLI.watchReport(udid: "abc-123", result: result)
    #expect(connected.state == "connected")
    #expect(connected.limitation.contains("does not verify remote routing"))
    #expect(CLI.watchReport(udid: "123", result: result).state == "not_watch")
    #expect(CLI.watchReport(udid: "456", result: result).state == "not_found")
    #expect(CLI.watchReport(udid: "ABC", result: ["devices": [device("ABC", reality: "simulated")]])
        .state == "not_watch")
    for state in ["disconnected", "unavailable"] {
        #expect(CLI.watchReport(udid: "ABC", result: ["devices": [device("ABC", state: state)]]).state == state)
    }
    #expect(CLI.watchReport(udid: "ABC", result: ["devices": [device("ABC", state: "new-state")]]).state == "unknown")
    #expect(CLI.watchReport(udid: "ABC", result: nil).state == "unknown")
    #expect(CLI.watchReport(udid: "ABC", result: ["devices": "bad"]).state == "unknown")
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(connected)) as? [String: String]
    #expect(json?["state"] == "connected" && json?["limitation"] == connected.limitation)
}

@Test func watchStatusArguments() throws {
    let parsed = try CLI.parse(["watch", "status", "ABC-123", "--json"]).get()
    #expect(parsed.words == ["status", "ABC-123"] && parsed.flags.contains("--json"))
    #expect(throws: CLI.ArgumentError.self) { try CLI.parse(["watch", "status", "ABC", "extra"]).get() }
    let check = try CLI.parse(["watch", "check", "ABC-123", "com.example.watchkitapp", "--json"]).get()
    #expect(check.words == ["check", "ABC-123", "com.example.watchkitapp"] && check.flags.contains("--json"))
    #expect(throws: CLI.ArgumentError.self) { try CLI.parse(["watch", "check", "ABC"]).get() }
}
