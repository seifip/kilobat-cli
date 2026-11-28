import Foundation
import Testing
@testable import KilobatCore

/// The Mach service the app reaches the filter on, and what the app list says about an app with no rule.
struct FilterServiceTests {
    @Test func eachBuildHasItsOwnService() {
        #expect(FilterSigning.machService(team: "HAR874R67J", build: "245") == "HAR874R67J.co.seifi.kilobat.filter.245")
        #expect(FilterSigning.machService(team: "HAR874R67J", build: "245") != FilterSigning.machService(team: "HAR874R67J", build: "246"))
    }

    @Test func theRunningFiltersNameComesFirstThenTheBundledThenTheOldOne() {
        let names = FilterService.names(team: "T", reached: nil, active: "244", bundled: "245")
        #expect(names == ["T.co.seifi.kilobat.filter.244", "T.co.seifi.kilobat.filter.245", "T.co.seifi.kilobat.filter"])
        #expect(FilterService.names(team: "T", reached: nil, active: "245", bundled: "245") == ["T.co.seifi.kilobat.filter.245", "T.co.seifi.kilobat.filter"])
        // A development run has no bundle version: only the name older filters used.
        #expect(FilterService.names(team: "T", reached: nil, active: nil, bundled: nil) == ["T.co.seifi.kilobat.filter"])
    }

    @Test func aNameThatAnsweredIsTriedAlone() {
        #expect(FilterService.names(team: "T", reached: "T.co.seifi.kilobat.filter", active: "244", bundled: "245") == ["T.co.seifi.kilobat.filter"])
    }

    @Test func aBuildThatIsNotABuildNumberIsLeftOut() {
        #expect(FilterService.names(team: "T", reached: nil, active: "1 2;x", bundled: "") == ["T.co.seifi.kilobat.filter"])
    }

    @Test(.enabled(if: RepoFiles.has("Extension/Info.plist"))) func theExtensionDeclaresOneServicePerBuild() throws {
        let data = try Data(contentsOf: RepoFiles.root.appendingPathComponent("Extension/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let name = (plist["NetworkExtension"] as? [String: Any])?["NEMachServiceName"] as? String
        #expect(name == "$(TeamIdentifierPrefix)co.seifi.kilobat.filter.$(CURRENT_PROJECT_VERSION)")
    }

    @MainActor @Test func anAppWithoutARuleIsAskedAboutNotAllowed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TrafficStore(directory: dir, startMonitoring: false)
        store.preferences.profile = .work
        NewAppPolicy.Mode.ask.apply(to: &store.preferences)
        store.preferences.allowApple = true
        #expect(store.asksAbout("com.example.editor"))
        #expect(store.isAllowed("com.example.editor"))
        // Apple's software isn't asked about while it's allowed; a saved rule settles the rest.
        #expect(!store.asksAbout("com.apple.Safari"))
        store.setAllowed("com.example.editor", false)
        #expect(!store.asksAbout("com.example.editor"))
        #expect(!store.isAllowed("com.example.editor"))
        NewAppPolicy.Mode.block.apply(to: &store.preferences)
        #expect(!store.asksAbout("com.example.other"))
        #expect(!store.isAllowed("com.example.other"))
    }
}
