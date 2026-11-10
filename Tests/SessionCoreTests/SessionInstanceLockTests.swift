import Foundation
import Testing

@testable import SessionCore

@Suite struct SessionInstanceLockTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "liddle-instance-test.\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }

    @Test func onlyOneControllerCanOwnRecoveryPreferences() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var first: SessionInstanceLock? = try SessionInstanceLock(directory: dir)
        #expect(throws: (any Error).self) { try SessionInstanceLock(directory: dir) }
        withExtendedLifetime(first) {}
        first = nil
        let next = try SessionInstanceLock(directory: dir)
        withExtendedLifetime(next) {}
    }

    @Test func symlinkedLockCannotRedirectTheController() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("other")
        try Data("preserve".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("controller.lock"), withDestinationURL: target)
        #expect(throws: (any Error).self) { try SessionInstanceLock(directory: dir) }
        #expect(try String(contentsOf: target, encoding: .utf8) == "preserve")
    }

    @Test func sharedDirectoryCannotHoldControlData() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        #expect(throws: (any Error).self) { try SessionInstanceLock(directory: dir) }
    }
}
