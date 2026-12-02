import Foundation
import Testing
@testable import KilobatCore

/// The approval window's groups: one question per feature or app, sorted by what macOS needs.
struct ApprovalGroupsTests {
    private func apple(_ id: String, _ process: String, _ path: String, requests: Int = 1) -> PendingApproval {
        PendingApproval(app: id, process: process, path: path, signer: "Software Signing", signatureValid: true, pid: 1, uid: 501, requests: requests,
                        destinations: [.init(host: "gateway.icloud.com", address: nil, port: "443")])
    }

    @Test func everyFeatureMemberIsAKnownProcessOnce() {
        let explainer = Explainer.shared
        var seen = Set<String>()
        for feature in ApprovalFeatures.all {
            for slug in feature.members {
                #expect(explainer.process(slug: slug) != nil, "\(feature.id) lists \(slug), which the explainer doesn't know")
                #expect(seen.insert(slug).inserted, "\(slug) is in two features")
            }
        }
    }

    @Test func iCloudDaemonsBecomeTheirFeatures() {
        let pending = [apple("com.apple.bird", "bird", "/System/Library/PrivateFrameworks/iCloudDriveCore.framework/Versions/A/Support/bird"),
                       apple("com.apple.cloudphotod", "cloudphotod", "/System/Library/PrivateFrameworks/CloudPhotoLibrary.framework/Versions/A/Support/cloudphotod", requests: 9),
                       apple("com.apple.mediastream.mstreamd", "mstreamd", "/System/Library/PrivateFrameworks/MediaStream.framework/Versions/A/Support/mstreamd"),
                       apple("com.apple.analyticsd", "analyticsd", "/System/Library/PrivateFrameworks/CoreAnalytics.framework/Support/analyticsd"),
                       apple("com.apple.trustd", "trustd", "/usr/libexec/trustd")]
        let groups = ApprovalGrouping.groups(pending)
        #expect(groups.map(\.id) == ["feature:macos-core", "feature:diagnostics", "feature:icloud-photos", "feature:icloud-drive"])
        #expect(groups.map(\.section) == [.needed, .safe, .yourCall, .yourCall])
        let photos = groups[2]
        #expect(photos.members.map(\.process) == ["cloudphotod", "mstreamd"] && photos.apple && photos.requests == 10)
        // A lasting answer reaches photolibraryd too, which hasn't asked yet.
        #expect(photos.ruleKeys(explainer: .shared).contains("com.apple.photolibraryd"))
    }

    @Test func appleIsTheSignatureNotTheName() {
        let fake = PendingApproval(app: "com.apple.fake", process: "fake", path: "/Users/me/fake", signer: "Developer ID Application: Someone", signatureValid: true,
                                   pid: 1, uid: 501, destinations: [], team: "AB12CD34EF")
        #expect(!ApprovalGrouping.isApple(fake))
        #expect(ApprovalGrouping.isApple(apple("com.apple.bird", "bird", "/System/x/bird")))
    }

    @Test func aPromptAboutOneSiteStaysOutOfTheGroups() {
        var site = apple("com.apple.bird", "bird", "/System/x/bird")
        site.site = "icloud.com"
        #expect(ApprovalGrouping.groups([site]).isEmpty)
    }

    @Test func theGoalIsSavedPerProfileAndTrimmed() {
        var preferences = SavedPreferences()
        preferences.setGoal("  Save data; keep Codex  ", for: .travel)
        #expect(preferences.goal(for: .travel) == "Save data; keep Codex" && preferences.goal(for: .work) == nil)
        preferences.setGoal("", for: .travel)
        #expect(preferences.goal(for: .travel) == nil && preferences.profileOptions == nil)
    }
}
