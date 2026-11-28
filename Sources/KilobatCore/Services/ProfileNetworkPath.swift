import Foundation
import CryptoKit
import SystemConfiguration

/// Reconstruct the same key as DiagnosticSnapshot.networkKey from the current physical internet route.
/// A missing or ambiguous route never grants a remembered-network exception.
public enum ProfileNetworkPath {
    public static func key(ssid: String?, gateway: String, interface: String, wired: String? = nil, mac: String? = nil) -> String {
        var parts = [ssid ?? "SSID unavailable", gateway, interface]
        if let wired { parts += [wired, mac ?? ""] }
        return SHA256.hash(data: Data(parts.joined(separator: "|").utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    struct Route {
        let key: String?
        let signature: String?
        let interface: String
        let gateway: String

        func resolved(using confirmed: [String: String]) -> String? {
            key ?? signature.flatMap { confirmed[$0] }
        }
    }

    public static func current(confirmed: [String: String] = [:]) -> String? { route()?.resolved(using: confirmed) }

    static func route() -> Route? {
        let patterns = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6", "State:/Network/Service/[^/]+/IPv4",
                        "Setup:/Network/Service/[^/]+", "Setup:/Network/Service/[^/]+/Interface", "State:/Network/Interface/[^/]+/AirPort"]
        guard let state = SCDynamicStoreCopyMultiple(nil, nil, patterns as CFArray) as? [String: [String: Any]] else { return nil }
        return route(state)
    }

    static func identify(_ state: [String: [String: Any]]) -> String? { route(state)?.key }

    static func route(_ state: [String: [String: Any]]) -> Route? {
        guard let global = state["State:/Network/Global/IPv4"], let primary = global["PrimaryInterface"] as? String else { return nil }
        let physical = state.filter { key, values in
            key.hasPrefix("State:/Network/Service/") && key.hasSuffix("/IPv4")
                && (values["InterfaceName"] as? String)?.hasPrefix("en") == true && values["Router"] is String
        }
        let eligible = primary.hasPrefix("en") ? physical.filter { $0.value["InterfaceName"] as? String == primary } : physical
        guard eligible.count == 1, let (serviceKey, service) = eligible.first,
              let interface = service["InterfaceName"] as? String, let gateway = service["Router"] as? String else { return nil }
        if let v6 = state["State:/Network/Global/IPv6"]?["PrimaryInterface"] as? String, v6.hasPrefix("en"), v6 != interface { return nil }
        let id = serviceKey.components(separatedBy: "/")[3], setup = "Setup:/Network/Service/" + id
        guard let hardware = state[setup + "/Interface"]?["Hardware"] as? String else { return nil }
        if hardware == "AirPort" || hardware == "Wi-Fi" {
            let airport = state["State:/Network/Interface/" + interface + "/AirPort"]
            let ssid = (airport?["SSID_STR"] as? String).flatMap { $0.isEmpty || $0 == "<redacted>" ? nil : $0 }
            let profile = airport?["ProfileID"] as? String
            let router = service["ARPResolvedHardwareAddress"] as? String
            let signature: String?
            if let profile, !profile.isEmpty, let router, !router.isEmpty {
                signature = key(ssid: profile, gateway: gateway, interface: interface, wired: "Wi-Fi", mac: router.lowercased())
            } else { signature = nil }
            return Route(key: ssid.map { key(ssid: $0, gateway: gateway, interface: interface) }, signature: signature, interface: interface, gateway: gateway)
        }
        guard let serviceName = state[setup]?["UserDefinedName"] as? String,
              let mac = service["ARPResolvedHardwareAddress"] as? String, !mac.isEmpty else { return nil }
        return Route(key: key(ssid: nil, gateway: gateway, interface: serviceName, wired: interface, mac: mac.lowercased()), signature: nil, interface: interface, gateway: gateway)
    }
}
