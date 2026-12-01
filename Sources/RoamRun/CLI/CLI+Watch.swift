import Foundation

extension CLI {
    struct WatchReport: Encodable, Equatable {
        let udid: String
        let state: String
        let detail: String
        let limitation: String = "CoreDevice status does not verify remote routing, app launch, or LLDB debugging."
    }

    /// Read CoreDevice's record without assuming how the Watch is reached.
    nonisolated static func watchReport(udid: String, result: [String: Any]?) -> WatchReport {
        func report(_ state: String, _ detail: String) -> WatchReport {
            WatchReport(udid: udid, state: state, detail: detail)
        }
        guard let result, let devices = result["devices"] as? [[String: Any]] else {
            return report("unknown", "Xcode's device list could not be read.")
        }
        guard let device = devices.first(where: {
            (($0["hardwareProperties"] as? [String: Any])?["udid"] as? String)?
                .caseInsensitiveCompare(udid) == .orderedSame
        }) else {
            return report("not_found", "Xcode did not list this UDID.")
        }
        guard let hardware = device["hardwareProperties"] as? [String: Any],
              let type = hardware["deviceType"] as? String,
              let reality = hardware["reality"] as? String
        else {
            return report("unknown", "Xcode did not provide the device's type and reality.")
        }
        guard type == "appleWatch", reality == "physical" else {
            return report("not_watch", "The listed device is not a physical Apple Watch.")
        }
        let state = (device["connectionProperties"] as? [String: Any])?["tunnelState"] as? String
        switch state {
        case "connected": return report("connected", "CoreDevice reports the Watch connected.")
        case "disconnected": return report("disconnected", "CoreDevice reports the Watch disconnected.")
        case "unavailable": return report("unavailable", "CoreDevice reports the Watch unavailable.")
        default: return report("unknown", "CoreDevice did not report a recognized tunnel state.")
        }
    }

    static func watchStatus(_ udid: String, json: Bool) -> Never {
        guard !udid.isEmpty, udid.allSatisfy({
            $0.isHexDigit || $0 == "-"
        }) else {
            fail("the Watch UDID must contain only hexadecimal digits and hyphens")
        }
        let report = watchReport(udid: udid, result: Proc.devicectl(["list", "devices"], timeout: 30))
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: (try? encoder.encode(report)) ?? Data(), as: UTF8.self))
        } else {
            print("\(report.detail)\n\(report.limitation)")
        }
        exit(report.state == "connected" ? 0 : 1)
    }
}
