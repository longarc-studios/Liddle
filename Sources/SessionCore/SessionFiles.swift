import Darwin
import Foundation

public enum SessionFiles {
    public static func renew(_ lease: URL, now: Date = Date()) -> Bool {
        guard let fd = openFile(lease, mode: O_WRONLY) else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_size == 0, info.st_mode & 0o077 == 0 else { return false }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        // A resumed UI must never bring an expired lease back to life.
        guard SessionPolicy.freshAge.contains(now.timeIntervalSince1970 - modified) else { return false }
        return futimes(fd, nil) == 0
    }

    public static func message(at url: URL) -> String? {
        guard let fd = openFile(url, mode: O_RDONLY) else { return nil }
        defer { close(fd) }
        var data = [UInt8](repeating: 0, count: 1025)
        let n = read(fd, &data, data.count)
        guard n > 0, n < data.count else { return nil }
        return String(bytes: data.prefix(n), encoding: .utf8)
    }

    private static func openFile(_ url: URL, mode: Int32) -> Int32? {
        let fd = open(url.path, mode | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_uid == getuid(), info.st_nlink == 1
        else {
            close(fd)
            return nil
        }
        return fd
    }
}
