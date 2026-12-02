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
        /// On a wired link, the router's hardware address as `normalized` writes it; nil on Wi-Fi.
        var wiredRouter: String? = nil

        /// The app's key for this route. A wired link's own key is built from its service's name, which the filter
        /// can read differently from the app, so what the app confirmed for this exact link comes first.
        func resolved(using confirmed: [String: String]) -> String? {
            if wiredRouter != nil, let signature, let known = confirmed[signature] { return known }
            return key ?? signature.flatMap { confirmed[$0] }
        }

        /// Whether this live route is the network a check described: the same interface, router address and, on a
        /// wired link, router hardware. Only then may the app tie the route's signature to that check's network key.
        func describes(wired: String?, radio: String?, gateway: String?, gatewayMAC: String?) -> Bool {
            guard self.gateway == gateway else { return false }
            if let wired { return interface == wired && wiredRouter != nil && wiredRouter == gatewayMAC.flatMap(ProfileNetworkPath.normalized) }
            return wiredRouter == nil && interface == radio
        }
    }

    /// `0:1a:2b:3:4:5` or `00:1A:2B:03:04:05` as `00:1a:2b:03:04:05`; nil when it isn't six bytes.
    static func normalized(_ mac: String) -> String? {
        let parts = mac.lowercased().split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 6, parts.allSatisfy({ (1...2).contains($0.count) && UInt8($0, radix: 16) != nil }) else { return nil }
        return parts.map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":")
    }
    /// A normalized address as `arp` prints it, without leading zeros: the form the app's network key holds.
    static func arpForm(_ mac: String) -> String {
        mac.split(separator: ":").map { UInt8($0, radix: 16).map { String($0, radix: 16) } ?? String($0) }.joined(separator: ":")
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
        // A wired link: Ethernet, a dock, an iPhone over USB. The app's key holds the service name `networksetup`
        // prints and the router address `arp` prints. The name stored here can differ (an iPhone's service is stored
        // as "iPhone" and shown as "iPhone USB", and either may be translated), so the link also gets a signature
        // with no name in it, which the app confirms as it does for Wi-Fi whose name is hidden.
        guard let mac = (service["ARPResolvedHardwareAddress"] as? String).flatMap(normalized) else { return nil }
        let named = (state[setup]?["UserDefinedName"] as? String).map {
            key(ssid: nil, gateway: gateway, interface: $0, wired: interface, mac: arpForm(mac))
        }
        return Route(key: named, signature: key(ssid: "Wired", gateway: gateway, interface: interface, wired: "Ethernet", mac: mac),
                     interface: interface, gateway: gateway, wiredRouter: mac)
    }
}
