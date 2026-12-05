import BurndownCore
import Foundation

/// Live Spotlight query for downloads saved anywhere in the home folder except ~/Downloads (which
/// `DownloadsWatcher` covers with FSEvents): files with a download origin (`kMDItemWhereFroms`)
/// created at or after `since`, kept only if `DownloadOrigin` judges them the download itself rather
/// than a copy. Downloads with no origin metadata (`curl`, most command-line tools) can only be caught
/// in ~/Downloads. The query only exists between start() and stop().
@MainActor
final class DownloadOriginWatcher {
    private let since: Date
    private let downloadsDir: String
    private let home: String
    private let onArrival: @MainActor (URL) -> Void
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    /// File identities already reported, so a later rename, move or edit is not a new arrival.
    private var reported: Set<FileID> = []

    private struct FileID: Hashable {
        var dev: Int32
        var ino: UInt64
    }

    init(since: Date, downloadsDir: URL, onArrival: @escaping @MainActor (URL) -> Void) {
        self.since = since
        self.downloadsDir = downloadsDir.resolvingSymlinksInPath().path
        self.home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        self.onArrival = onArrival
    }

    /// Spotlight silently hides results from protected folders (Desktop, Documents) until the app has
    /// access; AppModel asks for it at launch.
    func start() {
        guard query == nil else { return }
        let q = NSMetadataQuery()
        // `fromMetadataQueryString` for the "attribute is set" test, which NSPredicate cannot express.
        q.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(fromMetadataQueryString: "kMDItemWhereFroms == \"*\"")!,
            NSPredicate(format: "%K >= %@", NSMetadataItemFSCreationDateKey, since as NSDate),
        ])
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        q.notificationBatchingInterval = 0.5
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.processAll() }
            },
            nc.addObserver(forName: .NSMetadataQueryDidUpdate, object: q, queue: .main) { [weak self] note in
                let info = note.userInfo ?? [:]
                let items = ((info[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem]) ?? [])
                    + ((info[NSMetadataQueryUpdateChangedItemsKey] as? [NSMetadataItem]) ?? [])
                let paths = items.compactMap { $0.value(forAttribute: NSMetadataItemPathKey) as? String }
                MainActor.assumeIsolated { self?.report(paths) }
            },
        ]
        query = q
        q.start()
    }

    func stop() {
        guard let q = query else { return }
        q.stop()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        query = nil
        reported = []
    }

    private func processAll() {
        guard let q = query else { return }
        q.disableUpdates()
        let paths = (0..<q.resultCount).compactMap {
            (q.result(at: $0) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String
        }
        q.enableUpdates()
        report(paths)
    }

    private func report(_ paths: [String]) {
        for path in paths {
            guard !DownloadOrigin.isExcluded(path: path, downloadsDir: downloadsDir, home: home) else { continue }
            var st = stat()
            guard lstat(path, &st) == 0,
                  !reported.contains(FileID(dev: st.st_dev, ino: UInt64(st.st_ino))),
                  DownloadOrigin.isFreshDownload(atPath: path)
            else { continue }
            reported.insert(FileID(dev: st.st_dev, ino: UInt64(st.st_ino)))
            onArrival(URL(fileURLWithPath: path))
        }
    }
}
