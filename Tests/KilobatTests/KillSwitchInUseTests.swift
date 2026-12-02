import Foundation
import Testing
@testable import KilobatCore

/// The kill switch as the app's banner, the CLI and MCP set it: what they read back is what they wrote.
struct KillSwitchInUseTests {
    @Test func aProfileWithItsOwnChoiceKeepsTheDefaultApart() {
        var preferences = SavedPreferences()
        preferences.profile = .work
        preferences.setVPNRequirement(.required, for: .work)
        preferences.setKillSwitchInUse(false)
        #expect(!KillSwitchState.enabled(preferences) && preferences.vpnRequirement(for: .work) == .off && preferences.killSwitch == nil)
        preferences.setKillSwitchInUse(true)
        #expect(KillSwitchState.enabled(preferences) && preferences.vpnRequirement(for: .work) == .required && preferences.killSwitch == nil)
    }

    @Test func aProfileOnTheDefaultChangesTheDefault() {
        var preferences = SavedPreferences()
        preferences.profile = .travel
        preferences.setKillSwitchInUse(true)
        #expect(preferences.killSwitch == true && preferences.vpnRequirement(for: .travel) == .inherit)
        preferences.killSwitchAllowedUntil = Date().addingTimeInterval(300)
        preferences.setKillSwitchInUse(false)
        #expect(preferences.killSwitch == nil && preferences.killSwitchAllowedUntil == nil)
    }

    @Test func turningTheDefaultOffKeepsAPauseWhileTheProfileStillWaits() {
        var preferences = SavedPreferences()
        preferences.profile = .work
        preferences.killSwitch = true
        preferences.setVPNRequirement(.required, for: .work)
        let until = Date().addingTimeInterval(300)
        preferences.killSwitchAllowedUntil = until
        preferences.setKillSwitchDefault(false)
        #expect(preferences.killSwitch == nil && preferences.killSwitchAllowedUntil == until && KillSwitchState.enabled(preferences))
        let apart = KillSwitchState.overrides(preferences)
        #expect(apart.required == [.work] && apart.off.isEmpty)
    }
}
