import Foundation
import Testing
@testable import KilobatCore

@MainActor struct TravelProfileTests {
    @Test func sharingCreatesAnInactiveIndependentCopy() throws {
        var local = SavedPreferences()
        let trip = try local.addProfile(named: "Conference")
        local.profile = trip
        local.setNewAppsMode(.ask, for: trip)
        local.setVPNRequirement(.required, for: trip)
        local.setAllowsApple(true, for: trip)
        local.rules[trip.rawValue] = ["owner:example.Editor": false, "agent:claude": false, "domain:claude.ai": false]
        local.connectionRules = [ConnectionRule(app: "example.Browser", host: "other.test", allowed: false, profile: trip.rawValue)]
        local.networkProfiles = ["private-network": trip.rawValue]
        local.fallbackProfile = trip.rawValue
        local.blockedHosts = ["private.example"]
        let bytes = try SharedProfile(profile: trip, in: local).data()
        let json = String(decoding: bytes, as: UTF8.self)
        #expect(!json.contains("private-") && !json.contains("private.example") && !json.contains(trip.rawValue))
        let document = try SharedProfile.parse(bytes)
        let before = local
        let imported = try document.add(named: document.suggestedName(in: local), to: &local)
        #expect(imported != trip && local.profile == trip && local.title(of: imported.rawValue) == "Conference 2")
        #expect(local.networkProfiles == before.networkProfiles && local.fallbackProfile == before.fallbackProfile)
        #expect(local.rules[imported.rawValue] == local.rules[trip.rawValue])
        #expect(local.vpnRequirement(for: imported) == .required && local.newAppsMode(for: imported) == .ask)
        #expect(local.connectionRules?.last?.profile == imported.rawValue && local.connectionRules?.first?.id != local.connectionRules?.last?.id)
    }

    @Test func aSingleSampleProcessRemainsAvailableAfterRelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrafficStore(directory: directory, startMonitoring: false)
        let now = Date()
        store.consume(TrafficSnapshot(timestamp: now, processes: [ProcessTraffic(pid: 1_234_567, process: "short-tool", received: 0, sent: 0)]))
        store.consume(TrafficSnapshot(timestamp: now.addingTimeInterval(1), processes: []))
        store.shutdown()
        let reopened = TrafficStore(directory: directory, startMonitoring: false)
        #expect(reopened.ruleSightings["process:short-tool"]?.lastSeen != nil)
    }

    @Test func rejectsMalformedAndOversizedProfileFiles() {
        #expect(throws: (any Error).self) { try SharedProfile.parse(Data("{}".utf8)) }
        #expect(throws: (any Error).self) { try SharedProfile.parse(Data(repeating: 0, count: RuleBackup.maxBytes + 1)) }
    }

    @Test func profileModesInheritExistingPreferencesUntilChanged() {
        var p = SavedPreferences()
        p.askNewApps = true
        #expect(p.newAppsMode(for: .work) == .ask && p.newAppsMode(for: .travel) == .ask)
        p.setNewAppsMode(.block, for: .work)
        p.setAllowsApple(true, for: .work)
        #expect(p.newAppsMode(for: .work) == .block && p.newAppsMode(for: .travel) == .ask)
        #expect(p.allowsApple(in: .work) && !p.allowsApple(in: .travel))
    }

    @Test func newHelpersAndVersionChangesFollowTheRule() {
        var p = SavedPreferences()
        p.profile = .work
        p.defaultAllow = true
        p.rules["Work"] = ["owner:com.example.T3": false, "agent:claude": false]
        let filter = FilterPolicy(FilterController.policy(p, budgetReached: false))
        var node = FilterPolicy.Flow(app: "node", process: "node", host: nil)
        #expect(filter.decide(node).verdict == .allow)
        node.ownerRule = "owner:com.example.T3"
        #expect(filter.decide(node).verdict == .block)
        var updated = FilterPolicy.Flow(app: "com.anthropic.claude-code", process: "2.1.328", host: nil)
        updated.agentRule = "agent:claude"
        #expect(filter.decide(updated).verdict == .block)
    }

    @Test func lostOrUnidentifiedHotspotRevokesAccessEvenInUnrestricted() {
        var config: [String: Any] = ["enabled": true, "profile": "Unrestricted", "unrestricted": true, "activeNetwork": "phone",
                                    "allowedRuleNetworks": ["com.example.Tool": ["phone"]]]
        config["fallbackProfile"] = "Work"
        config["networkPolicies"] = ["Work": ["enabled": true, "profile": "Work", "defaultAllow": false]]
        let cache = FilterPolicyCache()
        let tool = FilterPolicy.Flow(app: "com.example.Tool", process: "tool", host: nil)
        let phone = cache.onNetwork("phone", configuration: config)
        #expect(phone.decide(tool).verdict == .allow && phone.watches(tool))
        #expect(!phone.watches(FilterPolicy.Flow(app: "com.example.Other", process: "other", host: nil)))
        var trigger = OpenFlowSweepTrigger()
        let firstSweep = trigger.due(configuration: config, policy: phone, tunnelUp: { _ in true })
        #expect(firstSweep)
        for next: String? in [nil, "hotel"] {
            let filter = cache.onNetwork(next, configuration: config)
            #expect(filter.profile == "Work" && filter.decide(tool).verdict == .block && filter.closes(tool) == .networkRestriction("com.example.Tool"))
            if next == nil {
                let changed = trigger.due(configuration: config, policy: filter, tunnelUp: { _ in true })
                #expect(changed)
            }
        }
    }

    @Test func fallbackAndRememberedHotspotAlternate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TrafficStore(directory: folder, startMonitoring: false)
        func snapshot(_ ssid: String?) -> DiagnosticSnapshot {
            DiagnosticSnapshot(date: Date(), radio: RadioSample(ssid: ssid, interface: "en0", rssi: -50, noise: -90, transmitMbps: 100, channel: 1, band: "2.4 GHz"),
                               gateway: "192.168.1.1", router: nil, internet: PingResult(host: "test", samples: [], lossPercent: 0), dnsMilliseconds: nil, dnsServers: [], networkService: "Wi-Fi")
        }
        store.preferences.fallbackProfile = NetworkProfile.travel.rawValue
        store.preferences.setVPNRequirement(.required, for: .travel)
        store.preferences.setVPNRequirement(.off, for: .work)
        let phone = snapshot("My phone")
        store.switchNetwork(phone)
        store.rememberProfile(.work, for: phone.networkKey)
        #expect(store.preferences.profile == .work)
        for unknown in [snapshot(nil), snapshot("Conference")] {
            store.switchNetwork(unknown)
            #expect(store.preferences.profile == .travel)
            let policy = FilterPolicy(FilterController.policy(store.preferences, budgetReached: false))
            #expect(policy.requiresVPN && policy.killSwitch.blocks())
        }
        store.switchNetwork(phone)
        #expect(store.preferences.profile == .work)
        #expect(!FilterPolicy(FilterController.policy(store.preferences, budgetReached: false)).killSwitch.blocks())
    }

    @Test func aLiveRouteMustNameOnePhysicalNetwork() {
        let service = "State:/Network/Service/one/IPv4"
        var state: [String: [String: Any]] = [
            "State:/Network/Global/IPv4": ["PrimaryInterface": "utun3"], service: ["InterfaceName": "en0", "Router": "192.168.1.1"],
            "Setup:/Network/Service/one/Interface": ["Hardware": "AirPort"], "State:/Network/Interface/en0/AirPort": ["SSID_STR": "Phone"]]
        let expected = ProfileNetworkPath.key(ssid: "Phone", gateway: "192.168.1.1", interface: "en0")
        #expect(ProfileNetworkPath.identify(state) == expected)
        state["State:/Network/Service/two/IPv4"] = ["InterfaceName": "en7", "Router": "192.168.1.1"]
        #expect(ProfileNetworkPath.identify(state) == nil)
        state["State:/Network/Global/IPv4"] = ["PrimaryInterface": "en0"]
        #expect(ProfileNetworkPath.identify(state) == expected)
        state["State:/Network/Interface/en0/AirPort"] = ["ProfileID": "known-local-configuration"]
        state[service]?["ARPResolvedHardwareAddress"] = "01:02:03:04:05:06"
        let redacted = ProfileNetworkPath.route(state)
        #expect(redacted?.resolved(using: [:]) == nil)
        if let signature = redacted?.signature {
            #expect(redacted?.resolved(using: [signature: expected]) == expected)
            state[service]?["ARPResolvedHardwareAddress"] = "0a:0b:0c:0d:0e:0f"
            #expect(ProfileNetworkPath.route(state)?.resolved(using: [signature: expected]) == nil)
        } else { Issue.record("Missing route signature") }
        state["State:/Network/Interface/en0/AirPort"] = nil
        #expect(ProfileNetworkPath.identify(state) == nil)
    }

    @Test func fullBackupAndSharedFileHaveDifferentScopes() throws {
        var p = SavedPreferences()
        p.setNewAppsMode(.block, for: .work)
        p.setVPNRequirement(.off, for: .work)
        p.fallbackProfile = NetworkProfile.work.rawValue
        p.allowedRuleNetworks = ["agent:claude": ["known-hotspot"], "owner:com.example.Editor": []]
        let exported = SettingsBackup(preferences: p, defaults: [:], areas: [.networks, .rules])
        let file = try SettingsBackup.parse(exported.data())
        #expect(file.allowedRuleNetworks == p.allowedRuleNetworks)
        let applied = RuleImportPlan(try #require(file.rules), into: SavedPreferences(), mode: .merge).result
        #expect(applied.newAppsMode(for: .work) == .block && applied.vpnRequirement(for: .work) == .off)
        #expect(applied.fallbackProfile == p.fallbackProfile)
        let shared = try SharedProfile(profile: .work, in: p)
        let encoded = String(decoding: try shared.data(), as: UTF8.self)
        #expect(!encoded.contains("known-hotspot") && !encoded.contains("fallbackProfile"))
    }

    @Test func descendantsGetAnOwnerThroughAnExternalExecutable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Editor.app/Contents")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.Editor", "CFBundlePackageType": "APPL"], format: .xml, options: 0).write(to: bundle.appendingPathComponent("Info.plist"))
        let lookup = AgentLineage.Lookup(entry: { pid in .init(ppid: pid == 27 ? 14 : 1, name: "tool", start: 1) },
                                        path: { pid in pid == 14 ? bundle.appendingPathComponent("MacOS/Editor").path : "/usr/local/bin/node" }, arguments: { _ in nil })
        #expect(ProfileRuleIdentity.owningBundle(pid: 27, lookup: lookup) == "com.example.Editor")
        #expect(ProfileRuleIdentity.owningBundle(pid: 33, lookup: lookup) == nil)
        #expect(AppTraffic(id: "process:2.1.999", name: "2.1.999", executablePath: "/user/claude/versions/2.1.999").stableRuleKey == "agent:claude")
    }
}
