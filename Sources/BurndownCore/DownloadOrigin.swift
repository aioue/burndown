import Foundation

/// Tells a real download saved outside ~/Downloads from other files that carry download metadata.
///
/// Browsers, AirDrop and Mail write `kMDItemWhereFroms` and `com.apple.quarantine` on what they save.
/// Copies keep both (`cp`, Finder and archive extraction carry the xattrs over), so the metadata alone
/// would make Burndown trash a copy of an old download. The quarantine value holds the time of the
/// download and a copy is born later, so only a file born close to that time counts.
public enum DownloadOrigin {
    /// How long a file's birth may trail its quarantine time and still be the download itself.
    /// Measured on 243 quarantined files in ~/Downloads: 222 were born within 60 s of it (Brave can
    /// stamp it up to 4 min after the file appears, so birth also runs ahead of it); the other 19 were
    /// born days to months later, all copies or extracted archive contents.
    public static let birthSlack: TimeInterval = 300

    /// The download time in a quarantine value such as `0281;6b143f43;Brave;2F2D...`: the second field
    /// is seconds since 1970 in hex.
    public static func quarantineDate(_ value: String) -> Date? {
        let fields = value.split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count >= 2, let secs = UInt64(fields[1], radix: 16), secs > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(secs))
    }

    public static func isDownload(born: Date, quarantined: Date) -> Bool {
        born.timeIntervalSince(quarantined) <= birthSlack
    }

    /// True for a regular file whose quarantine time matches its birth. Folders are left out: a
    /// downloaded app dragged to Applications, or an extracted archive, must never be trashed.
    public static func isFreshDownload(atPath path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG,
              let value = quarantineValue(atPath: path), let q = quarantineDate(value)
        else { return false }
        let born = Date(timeIntervalSince1970: TimeInterval(st.st_birthtimespec.tv_sec))
        return isDownload(born: born, quarantined: q)
    }

    /// Places a download outside ~/Downloads is never tracked from: the Downloads tree itself (its own
    /// watcher counts a new folder there as one item), ~/Library and app bundles (app-internal files),
    /// and hidden or in-progress paths. Paths are compared without case, as APFS is case-insensitive.
    public static func isExcluded(path: String, downloadsDir: String, home: String) -> Bool {
        let p = path.lowercased()
        func under(_ dir: String) -> Bool {
            let d = dir.lowercased()
            return p.hasPrefix(d.hasSuffix("/") ? d : d + "/")
        }
        if under(downloadsDir) || under((home as NSString).appendingPathComponent("Library")) { return true }
        let parts = (path as NSString).pathComponents.dropFirst()
        return parts.contains { part in
            PartialFilter.shouldSkip(name: part) || part.lowercased().hasSuffix(".app")
        }
    }

    static func quarantineValue(atPath path: String) -> String? {
        let name = "com.apple.quarantine"
        let len = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard len > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: len)
        guard getxattr(path, name, &buf, len, 0, XATTR_NOFOLLOW) == len else { return nil }
        return String(decoding: buf, as: UTF8.self)
    }
}
