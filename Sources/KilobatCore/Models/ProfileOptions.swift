import Foundation

public enum ProfileVPNRequirement: String, Codable, CaseIterable, Sendable {
    case inherit, required, off
}

public struct ProfileOptions: Equatable, Codable, Sendable {
    var mode: NewAppPolicy.Mode?
    var vpn: ProfileVPNRequirement?
    var apple: Bool?
}

extension SavedPreferences {
    public var usesProfileVPN: Bool { profileOptions?.values.contains(where: { $0.vpn == .required }) == true }

    public func behaviourSummary(for profile: NetworkProfile) -> String {
        profile.keepsRules ? newAppsMode(for: profile).title : NewAppPolicy.Mode.allow.title
    }

    public func newAppsMode(for profile: NetworkProfile) -> NewAppPolicy.Mode {
        profileOptions?[profile.rawValue]?.mode ?? NewAppPolicy.legacyMode(self)
    }

    public mutating func setNewAppsMode(_ mode: NewAppPolicy.Mode, for profile: NetworkProfile) {
        updateOptions(for: profile) { $0.mode = mode }
    }

    public func allowsApple(in profile: NetworkProfile) -> Bool {
        profileOptions?[profile.rawValue]?.apple ?? (allowApple == true)
    }

    public mutating func setAllowsApple(_ allow: Bool, for profile: NetworkProfile) {
        updateOptions(for: profile) { $0.apple = allow }
    }

    public func vpnRequirement(for profile: NetworkProfile) -> ProfileVPNRequirement {
        profileOptions?[profile.rawValue]?.vpn ?? .inherit
    }

    public mutating func setVPNRequirement(_ vpn: ProfileVPNRequirement, for profile: NetworkProfile) {
        updateOptions(for: profile) { $0.vpn = vpn == .inherit ? nil : vpn }
    }

    private mutating func updateOptions(for profile: NetworkProfile, _ update: (inout ProfileOptions) -> Void) {
        var options = profileOptions ?? [:]
        var entry = options[profile.rawValue] ?? ProfileOptions()
        update(&entry)
        options[profile.rawValue] = entry == ProfileOptions() ? nil : entry
        profileOptions = options.isEmpty ? nil : options
    }
}
