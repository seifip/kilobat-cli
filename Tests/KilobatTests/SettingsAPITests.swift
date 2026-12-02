import Foundation
import Testing
@testable import KilobatCore

/// MCP's get_settings and change_settings: every setting an agent may touch, changed with an import's checks, and
/// never made less protective by an agent.
struct SettingsAPITests {
    @Test func secretsAndRulesAreNotListed() {
        let rows = SettingsAPI.settings(preferences: SavedPreferences(), defaults: [:])
        #expect(rows.count > 40, "most settings are there")
        #expect(!rows.contains { $0.area == .webhook || $0.area == .rules || $0.area == .networks })
        #expect(Set(rows.map(\.path)).count == rows.count, "each path once; the menu bar's readings are one list")
        #expect(rows.first { $0.path == "menuBar.show" }?.type == "list")
    }

    @Test func aChangeIsPlannedAsAnImportPlansIt() throws {
        let outcome = SettingsAPI.change(["notifications.outages": false, "menuBar.show": ["download", "vpn"]], preferences: SavedPreferences(), defaults: [:])
        #expect(outcome.changed.sorted() == ["menuBar.show", "notifications.outages"])
        let plan = try #require(outcome.plan)
        #expect(plan.defaultsChanges["menu.download"] != nil && plan.defaultsChanges["menu.vpn"] != nil)
    }

    @Test func anAgentNeverMakesKilobatLessProtective() {
        let preferences = SavedPreferences() // Block threats is on by default.
        let outcome = SettingsAPI.change(["protection.threats": false, "consent.planCheck": true], preferences: preferences, defaults: [:])
        #expect(outcome.changed.isEmpty && outcome.plan == nil)
        #expect(Set(outcome.needsYou.map(\.path)) == ["protection.threats", "consent.planCheck"])
        // Tightening goes through.
        #expect(SettingsAPI.change(["protection.trackers": true], preferences: SavedPreferences(), defaults: [:]).changed == ["protection.trackers"])
    }

    @Test func badValuesAndUnknownPathsAreReported() {
        let outcome = SettingsAPI.change(["notifications.outages": "yes", "menuBar.show": ["nope"], "awakeWebhook": "https://x", "made.up": true],
                                         preferences: SavedPreferences(), defaults: [:])
        #expect(Set(outcome.rejected.map(\.path)) == ["notifications.outages", "menuBar.show"])
        #expect(Set(outcome.unknown) == ["awakeWebhook", "made.up"], "the phone address may hold a secret, so it isn't an agent's to set")
        #expect(outcome.plan == nil)
    }
}
