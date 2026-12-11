import Darwin
import Foundation

public enum OverlayStateDirectory {
    public static func resolve(home: String, xdgStateHome: String?, override: String? = nil) throws -> URL {
        let xdgStateHome = xdgStateHome.flatMap { $0.isEmpty ? nil : $0 }
        let override = override.flatMap { $0.isEmpty ? nil : $0 }
        let defaultURL = override.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? xdgStateHome.map {
            URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("herdr-status-overlay", isDirectory: true)
        } ?? URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/HerdrStatusOverlay", isDirectory: true)
        let legacyRoot = xdgStateHome ?? URL(fileURLWithPath: home).appendingPathComponent(".local/state").path
        let legacyURL = URL(fileURLWithPath: legacyRoot, isDirectory: true)
            .appendingPathComponent("herdr/plugins/local.status-overlay", isDirectory: true)
        let manager = FileManager.default
        let destination = defaultURL.appendingPathComponent("panel.json")
        let legacy = legacyURL.appendingPathComponent("panel.json")
        guard !manager.fileExists(atPath: destination.path), manager.fileExists(atPath: legacy.path) else { return defaultURL }
        try manager.createDirectory(at: defaultURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.copyItem(at: legacy, to: destination)
        return defaultURL
    }

    /// A nil result means another overlay owns the lock. The caller keeps a successful descriptor open until exit.
    public static func acquireInstanceLock(in directory: URL) throws -> Int32? {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("overlay.lock").path
        let fd = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var locked = false
        defer { if !locked { close(fd) } }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EINVAL) }
        guard info.st_uid == getuid() else { throw POSIXError(.EPERM) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let error = errno
            if error == EWOULDBLOCK { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
        }
        locked = true
        return fd
    }
}
