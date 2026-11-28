import Foundation
import os

/// Rule keys shared by the filter, the live list and portable profiles.
public enum ProfileRuleIdentity {
    public static func owner(_ bundleID: String) -> String { "owner:" + bundleID }
    public static func agent(_ identifier: String) -> String { "agent:" + identifier }
    public static func domain(_ host: String) -> String { "domain:" + host.lowercased() }

    private static let identifiers = OSAllocatedUnfairLock(initialState: [String: String]())

    public static func bundleID(at path: String) -> String? {
        if let id = identifiers.withLock({ $0[path] }) { return id }
        guard let id = Bundle(path: path)?.bundleIdentifier else { return nil }
        identifiers.withLock {
            if $0.count >= 1_024 { $0.removeAll(keepingCapacity: true) }
            $0[path] = id
        }
        return id
    }

    public static func bundleID(containing path: String) -> String? {
        let components = URL(fileURLWithPath: path).standardized.pathComponents
        guard let end = components.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return bundleID(at: NSString.path(withComponents: Array(components[...end])))
    }

    /// Follow the actual origin of this socket. The first application is the owning app,
    /// including helpers inside its bundle and external command-line children.
    public static func owningBundle(pid: Int32, lookup: AgentLineage.Lookup = .live) -> String? {
        var current = pid
        for _ in 0..<32 {
            guard current > 1, let entry = lookup.entry(current) else { return nil }
            if let path = lookup.path(current), let identifier = bundleID(containing: path) { return identifier }
            guard entry.ppid != current else { return nil }
            current = entry.ppid
        }
        return nil
    }

    static func domains(matching host: String?) -> [String] {
        guard let host else { return [] }
        var label = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))[...]
        var keys: [String] = []
        while let dot = label.firstIndex(of: ".") {
            keys.append("domain:" + label)
            label = label[label.index(after: dot)...]
        }
        return keys
    }
}
