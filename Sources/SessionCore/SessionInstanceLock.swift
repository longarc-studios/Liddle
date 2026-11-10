import Darwin
import Foundation

public final class SessionInstanceLock {
    private let descriptor: Int32

    public convenience init() throws {
        let parent = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ).appendingPathComponent("com.longarc.Lids", isDirectory: true)
        try self.init(directory: parent)
    }

    init(directory: URL) throws {
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        }
        var parent = stat()
        guard lstat(directory.path, &parent) == 0,
            parent.st_mode & S_IFMT == S_IFDIR, parent.st_uid == getuid(),
            parent.st_mode & 0o077 == 0
        else { throw SessionError("Liddle's local control directory is not private.") }
        let path = directory.appendingPathComponent("controller.lock").path
        let fd = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw SessionError("Could not open Liddle's local control lock.") }
        var file = stat()
        guard fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
            file.st_uid == getuid(), file.st_mode & 0o077 == 0, file.st_nlink == 1
        else {
            close(fd)
            throw SessionError("Liddle's local control lock is not private.")
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw SessionError("Another copy of Liddle is open. Use that copy to control the session.")
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
