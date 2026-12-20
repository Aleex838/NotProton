import Darwin
import Foundation
import Testing

@testable import NotProtonApp

private final class FileLockTestState: @unchecked Sendable {
    private let lock = NSLock()
    private var stopping = false
    private var spawned = 0

    func isStopping() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopping
    }

    func requestStop() {
        lock.lock()
        defer { lock.unlock() }
        stopping = true
    }

    func recordSpawn() {
        lock.lock()
        defer { lock.unlock() }
        spawned += 1
    }

    func spawnedCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return spawned
    }
}

@Suite("File locks")
struct FileLockTests {
    @Test("A lock released while another thread spawns processes is free at once")
    func releasedDuringSpawn() throws {
        let dir = try scratchDirectory("file-lock")
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appending(path: "lock").path
        let state = FileLockTestState()
        Thread.detachNewThread {
            while !state.isStopping() {
                let child = Process()
                child.executableURL = URL(filePath: "/usr/bin/true")
                guard (try? child.run()) != nil else { continue }
                child.waitUntilExit()
                state.recordSpawn()
            }
        }
        defer { state.requestStop() }

        var busy = 0
        let deadline = ContinuousClock.now + .seconds(10)
        while state.spawnedCount() < 200, ContinuousClock.now < deadline {
            let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            try #require(fd >= 0)
            if flock(fd, LOCK_EX | LOCK_NB) != 0 { busy += 1 }
            FileLock.release(fd)
        }
        #expect(state.spawnedCount() >= 200)
        #expect(busy == 0)
    }
}
