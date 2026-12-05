import Darwin
import Foundation

/// A real preferences suite leased to one test. Reuses slots after crashes as well as normal teardown.
final class FixtureDefaults: UserDefaults, @unchecked Sendable {
    let domain: String
    private let lockFile: Int32

    init(product: String) {
        precondition(!product.isEmpty && product.allSatisfy { $0.isASCII && $0.isLetter })
        let locks = URL.cachesDirectory.appendingPathComponent("studio-fixture-locks", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            preconditionFailure("Cannot create fixture lock directory: \(error)")
        }
        var slot = 0
        while true {
            let name = "studio.fixture.\(product).\(slot)"
            let fd = open(locks.appendingPathComponent(name).path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
            precondition(fd >= 0, "Cannot open preferences fixture lock")
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                domain = name
                lockFile = fd
                break
            }
            let failure = errno
            close(fd)
            precondition(failure == EWOULDBLOCK, "Cannot lock preferences fixture")
            slot += 1
        }
        super.init(suiteName: domain)!
        removePersistentDomain(forName: domain)
    }

    deinit {
        removePersistentDomain(forName: domain)
        synchronize()
        close(lockFile)
    }
}
