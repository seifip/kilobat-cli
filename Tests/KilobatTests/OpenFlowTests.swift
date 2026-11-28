import Foundation
import Testing
@testable import KilobatCore

/// Open connections the filter holds on to, and when a change of policy closes one.
struct OpenFlowTests {
    private final class Connection {}
    private func flow(_ app: String, process: String = "tool", host: String? = "api.example.com") -> FilterPolicy.Flow {
        FilterPolicy.Flow(app: app, process: process, host: host, address: "203.0.113.7", port: "443", transport: "tcp")
    }
    private func policy(_ change: (inout SavedPreferences) -> Void = { _ in }, budgetReached: Bool = false,
                        killSwitch: KillSwitchPolicy = KillSwitchPolicy()) -> FilterPolicy {
        var preferences = SavedPreferences()
        preferences.profile = .work
        NewAppPolicy.Mode.allow.apply(to: &preferences)
        change(&preferences)
        return FilterPolicy(FilterController.policy(preferences, budgetReached: budgetReached, killSwitch: killSwitch))
    }

    @Test func onUnlessTurnedOffAndNarrowedToNamedApps() {
        var preferences = SavedPreferences(); preferences.profile = .work
        #expect(FilterPolicy(FilterController.policy(preferences, budgetReached: false)).watches(app: "com.example.editor", process: "editor"))
        preferences.cutOpenConnections = false
        #expect(!FilterPolicy(FilterController.policy(preferences, budgetReached: false)).watches(app: "com.example.editor", process: "editor"))
        #expect(policy().watches(app: "com.example.editor", process: "editor"))
        let narrowed = policy { $0.cutOpenConnectionsOnly = ["process:nc"] }
        #expect(narrowed.watches(app: "com.apple.nc", process: "nc"))
        #expect(!narrowed.watches(app: "com.example.editor", process: "editor"))
    }

    @Test func aHoldByCallModeRefusesNewConnectionsButLeavesOpenOnesAlone() {
        let now = Date()
        let key = NetworkProfile.work.rawValue + "|com.example.sync"
        let held = policy { $0.temporaryRules = [key: TemporaryRule(allowed: false, expires: now.addingTimeInterval(600), ownership: UUID())] }
        #expect(held.decide(flow("com.example.sync"), now: now).verdict == .block)
        #expect(held.closes(flow("com.example.sync"), now: now) == nil)
        // A timed block the person set themselves closes them.
        let timed = policy { $0.temporaryRules = [key: TemporaryRule(allowed: false, expires: now.addingTimeInterval(600))] }
        if case .temporaryRule = timed.closes(flow("com.example.sync"), now: now) {} else { Issue.record("a timed block should close open connections") }
    }

    @Test func aNewBlockRuleClosesTheAppsOpenConnection() {
        #expect(policy().closes(flow("com.example.editor")) == nil)
        let blocked = policy { $0.rules[NetworkProfile.work.rawValue] = ["com.example.editor": false] }
        #expect(blocked.closes(flow("com.example.editor")) == .appRule(false))
        #expect(blocked.closes(flow("com.example.other")) == nil)
    }

    @Test func aRuleForTheExecutableClosesItToo() {
        let blocked = policy { $0.rules[NetworkProfile.work.rawValue] = ["process:2.1.328": false] }
        #expect(blocked.closes(flow("com.anthropic.claude-code", process: "2.1.328")) == .appRule(false))
    }

    @Test func switchingToAProfileThatBlocksByDefaultClosesAppsWithoutARule() {
        let strict = policy { $0.profile = .travel; NewAppPolicy.Mode.block.apply(to: &$0); $0.rules[NetworkProfile.travel.rawValue] = ["com.example.mail": true] }
        #expect(strict.closes(flow("com.example.editor")) == .newAppDefault(false))
        #expect(strict.closes(flow("com.example.mail")) == nil)
        // Unrestricted closes nothing.
        #expect(policy { $0.profile = .unrestricted }.closes(flow("com.example.editor")) == nil)
    }

    @Test func askingLeavesAnOpenConnectionOpen() {
        let asking = policy { NewAppPolicy.Mode.ask.apply(to: &$0) }
        #expect(asking.decide(flow("com.example.editor")).verdict == .ask)
        #expect(asking.closes(flow("com.example.editor")) == nil)
    }

    @Test func aReachedBudgetAndTheKillSwitchClose() {
        #expect(policy(budgetReached: true).closes(flow("com.example.editor")) == .budget)
        let down = policy(killSwitch: KillSwitchPolicy(armed: true, vpnDown: true))
        #expect(down.closes(flow("com.example.editor")) == .killSwitch)
        let up = policy(killSwitch: KillSwitchPolicy(armed: true, vpnDown: false, tunnel: "utun4"))
        #expect(up.closes(flow("com.example.editor")) == nil)
        #expect(up.closes(flow("com.example.editor"), tunnelUp: { _ in false }) == .killSwitch)
    }

    @Test func aTimedAllowThatRanOutClosesUnderADefaultDenyProfile() throws {
        let now = Date()
        let timed = policy {
            NewAppPolicy.Mode.block.apply(to: &$0)
            $0.temporaryRules = [NetworkProfile.work.rawValue + "|com.example.editor": TemporaryRule(allowed: true, expires: now.addingTimeInterval(60))]
        }
        #expect(timed.closes(flow("com.example.editor"), now: now) == nil)
        #expect(timed.closes(flow("com.example.editor"), now: now.addingTimeInterval(61)) == .newAppDefault(false))
        // The expiry goes through the saved configuration as seconds, so it is compared within a millisecond.
        let next = try #require(timed.nextTimedChange(after: now))
        #expect(abs(next.timeIntervalSince(now) - 60) < 0.001)
        #expect(timed.nextTimedChange(after: now.addingTimeInterval(61)) == nil)
    }

    @Test func aFilterThatIsOffClosesNothing() {
        var off = policy { $0.rules[NetworkProfile.work.rawValue] = ["com.example.editor": false] }
        off.enabled = false
        #expect(off.closes(flow("com.example.editor")) == nil)
        #expect(!off.watches(app: "com.example.editor", process: "editor"))
    }

    @Test func theTableForgetsConnectionsThatEnded() {
        let table = OpenFlowTable<Connection>(capacity: 2)
        var first: Connection? = Connection()
        let second = Connection(), third = Connection()
        let ids = [UUID(), UUID(), UUID()]
        #expect(table.insert(first!, id: ids[0], info: flow("a"), token: Data(), team: nil))
        #expect(table.insert(second, id: ids[1], info: flow("b"), token: Data(), team: nil))
        // Full of open connections: the third isn't taken, and stays as it was before, not closable.
        #expect(!table.insert(third, id: ids[2], info: flow("c"), token: Data(), team: nil))
        first = nil
        #expect(table.insert(third, id: ids[2], info: flow("c"), token: Data(), team: nil))
        #expect(Set(table.open().compactMap(\.info.app)) == ["b", "c"])
        table.setHost("named.example", for: ids[1])
        #expect(table.open().first { $0.id == ids[1] }?.info.host == "named.example")
        table.remove(ids[1])
        #expect(!table.contains(ids[1]) && table.contains(ids[2]))
    }

    @Test func aSweepIsDueOnlyWhenSomethingChanged() {
        var trigger = OpenFlowSweepTrigger()
        var preferences = SavedPreferences(); preferences.profile = .work; preferences.cutOpenConnections = true
        let start = Date()
        func due(_ saved: [String: Any], at seconds: TimeInterval, tunnelUp: Bool = true) -> Bool {
            trigger.due(configuration: saved, policy: FilterPolicy(saved), tunnelUp: { _ in tunnelUp }, now: start.addingTimeInterval(seconds))
        }
        let saved = FilterController.policy(preferences, budgetReached: false)
        let first = due(saved, at: 0), again = due(saved, at: 1)
        #expect(first && !again)
        // A saved rule changes the policy.
        preferences.rules[NetworkProfile.work.rawValue] = ["com.example.editor": false]
        let changed = FilterController.policy(preferences, budgetReached: false)
        let onChange = due(changed, at: 2), afterChange = due(changed, at: 3)
        #expect(onChange && !afterChange)
        // A timed rule running out, with nothing saved in between.
        preferences.temporaryRules = [NetworkProfile.work.rawValue + "|com.example.mail": TemporaryRule(allowed: true, expires: start.addingTimeInterval(10))]
        let timed = FilterController.policy(preferences, budgetReached: false)
        let onTimed = due(timed, at: 4), beforeExpiry = due(timed, at: 9), atExpiry = due(timed, at: 11), afterExpiry = due(timed, at: 12)
        #expect(onTimed && !beforeExpiry && atExpiry && !afterExpiry)
        // The VPN going down under an armed kill switch, seen through the tunnel's interface.
        let armed = FilterController.policy(preferences, budgetReached: false, killSwitch: KillSwitchPolicy(armed: true, vpnDown: false, tunnel: "utun4"))
        let onArmed = due(armed, at: 13), stillUp = due(armed, at: 14), wentDown = due(armed, at: 15, tunnelUp: false), stillDown = due(armed, at: 16, tunnelUp: false)
        #expect(onArmed && !stillUp && wentDown && !stillDown)
    }
}
