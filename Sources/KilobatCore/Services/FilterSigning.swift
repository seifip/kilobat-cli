import Foundation
import Security
import os

/// The team and code requirement the filter, the power helper and the app check each other's connections against.
/// Its own file so the power helper compiles it without the filter's event and policy types.
public enum FilterSigning {
    public static func team() -> String? {
        var code: SecCode?, staticCode: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any], let team = values[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else { return nil }
        return team
    }
    public static func requirement(team: String, bundle: String) -> String {
        "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(bundle)\""
    }

    /// The Mach service the filter answers the app on. Each build has its own name. macOS starts an update's filter
    /// while the one it replaces still holds its services (it lingers for seconds after being stopped), and launchd
    /// gives a name to one job only and never hands it over later: with one shared name the new filter ran without a
    /// service until the next restart, so the app could not reach it and nothing was asked about or reported.
    public static func machService(team: String, build: String) -> String { legacyMachService(team: team) + "." + build }
    /// The name every filter up to 1.50.1 used, whatever its build.
    public static func legacyMachService(team: String) -> String { team + ".co.seifi.kilobat.filter" }
}

/// Which Mach service the app reaches the filter on: the one that last answered, else the running filter's, the
/// bundled one's and the name older filters used, in that order.
public enum FilterService {
    private struct State { var active: String?; var reached: String? }
    private static let state = OSAllocatedUnfairLock(initialState: State())

    /// The build of the filter macOS has enabled, as System Extensions reports it.
    public static func noteActive(build: String?) { state.withLock { $0.active = build } }
    /// `name` answered: it is tried alone until it fails.
    public static func reached(_ name: String) { state.withLock { $0.reached = name } }
    public static func failed(_ name: String) { state.withLock { if $0.reached == name { $0.reached = nil } } }

    public static func names(team: String, bundled: String? = bundledBuild) -> [String] {
        let state = state.withLock { $0 }
        return names(team: team, reached: state.reached, active: state.active, bundled: bundled)
    }
    static func names(team: String, reached: String?, active: String?, bundled: String?) -> [String] {
        if let reached { return [reached] }
        var names: [String] = []
        for build in [active, bundled].compactMap({ $0 }) where build.range(of: "^[0-9A-Za-z.]{1,20}$", options: .regularExpression) != nil {
            let name = FilterSigning.machService(team: team, build: build)
            if !names.contains(name) { names.append(name) }
        }
        return names + [FilterSigning.legacyMachService(team: team)]
    }
    /// The build of the filter inside this app, which is the app's own.
    public static var bundledBuild: String? { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String }
}
