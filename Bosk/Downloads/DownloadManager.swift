import AppKit
import BoskCore
import WebKit

/// Downloads go to the folder chosen in Settings (~/Downloads at first), or to where the
/// user says for each file. The list of normal downloads is kept between launches
/// (downloads.json). Private downloads stay in memory until the last private window closes.
@MainActor
final class DownloadManager: NSObject, WKDownloadDelegate {
    static let shared = DownloadManager()

    enum Change {
        /// A download was added or removed, or its state changed.
        case list
        /// Bytes arrived. At most 4 times a second.
        case progress
        /// A download has its file name. The downloads list of its window opens.
        case started(Item)
        case finished(Item)
    }

    final class Item {
        enum State { case running, paused, finished, failed }
        /// Nil for a download from an earlier launch.
        var download: WKDownload?
        var filename = ""
        var destination: URL?
        var state = State.running
        var sourceURL: URL?
        var pageURL: URL?
        var date = Date()
        var received: Int64 = 0
        /// -1 when the server gave no size.
        var total: Int64 = -1
        var speed = DownloadSpeed()
        var error: String?
        /// From WebKit, for a paused or failed download: Resume continues from here, not from zero.
        var resumeData: Data?
        /// Resume and Retry use the cookies of this store. Keep a strong reference: WebKit gives
        /// no resume data on a cancel when the store of the download is gone.
        let dataStore: WKWebsiteDataStore
        /// The window of the tab that started the download. Its downloads list opens.
        weak var window: NSWindow?
        var progressObservation: NSKeyValueObservation?

        init(dataStore: WKWebsiteDataStore) { self.dataStore = dataStore }

        var isPrivate: Bool { !dataStore.isPersistent }
        var fileExists: Bool { destination.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        /// A blob: or data: address does not work again, and it can be very long.
        var webURL: URL? { sourceURL.flatMap { ["http", "https"].contains($0.scheme) ? $0 : nil } }
        var canRetry: Bool { resumeData != nil || webURL != nil }
    }

    private(set) var items: [Item] = []
    private var observers: [ObjectIdentifier: (Change) -> Void] = [:]
    private var progressUpdatePending = false
    private var quitHandler: (() -> Void)?
    private static let fileURL = Defaults.dataDirectory.appending(path: "downloads.json")

    private override init() {
        super.init()
        guard let data = try? Data(contentsOf: Self.fileURL) else { return }
        do {
            items = try DownloadRecord.decode(data).map(Self.item)
        } catch {
            NSLog("Bosk: downloads list did not load (%@). It starts empty.", "\(error)")
        }
    }

    var hasRunningDownloads: Bool { items.contains { $0.state == .running } }

    func items(isPrivate: Bool) -> [Item] { items.filter { $0.isPrivate == isPrivate } }

    func track(_ download: WKDownload) {
        let item = Item(dataStore: download.webView?.configuration.websiteDataStore ?? .default())
        item.sourceURL = download.originalRequest?.url
        item.pageURL = download.webView?.url
        item.window = download.webView?.window
        attach(download, to: item)
        items.insert(item, at: 0)
        changed(.list)
    }

    func addObserver(_ owner: AnyObject, _ handler: @escaping (Change) -> Void) {
        observers[ObjectIdentifier(owner)] = handler
    }

    func removeObserver(_ owner: AnyObject) {
        observers[ObjectIdentifier(owner)] = nil
    }

    // MARK: Actions

    /// Moves the file to the Trash (the user can get it back) and takes it off the list.
    func delete(_ item: Item) {
        if let url = item.destination { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        items.removeAll { $0 === item }
        changed(.list)
    }

    /// Stops a running or paused download, removes its partial file, and takes it off the list.
    func cancel(_ item: Item) {
        items.removeAll { $0 === item }
        changed(.list)
        Task { await stop(item) }
    }

    /// Takes a finished or failed download off the list. A finished file stays; a failed
    /// download's partial file is removed, because nothing can use it after this.
    func remove(_ items: [Item]) {
        for item in items where item.state == .failed {
            if let url = item.destination { try? FileManager.default.removeItem(at: url) }
        }
        self.items.removeAll { item in items.contains { $0 === item } }
        changed(.list)
    }

    /// WebKit has no pause: a cancel keeps the partial file and gives resume data.
    func pause(_ item: Item) async {
        guard item.state == .running, let download = item.download else { return }
        item.received = download.progress.completedUnitCount
        item.state = .paused
        changed(.list)
        item.resumeData = await download.cancel()
        changed(.list)
    }

    /// Continues a paused or failed download from its resume data. Without resume data
    /// (the server gave none, or Bosk quit without a pause), it starts again from zero.
    func resume(_ item: Item) {
        guard item.state == .paused || item.state == .failed || (item.state == .finished && !item.fileExists) else { return }
        let webView = helperWebView(for: item)
        let resumeData = item.resumeData
        if resumeData == nil {
            guard let url = item.webURL else { return }
            // The partial file is of no use now. A missing finished file needs nothing.
            if item.state != .finished, let destination = item.destination { try? FileManager.default.removeItem(at: destination) }
            item.destination = nil
            item.received = 0
            item.total = -1
            Task { attachIfListed(await webView.startDownload(using: URLRequest(url: url)), to: item) }
        } else {
            // WebKit writes to the same file, so it does not ask for a destination again.
            Task { attachIfListed(await webView.resumeDownload(fromResumeData: resumeData!), to: item) }
        }
        item.state = .running
        item.error = nil
        item.resumeData = nil
        item.speed = DownloadSpeed()
        changed(.list)
    }

    /// The last private window closed: forget its downloads, as other browsers do.
    /// Running ones continue and show in the next private window.
    func endPrivateSession() {
        remove(items.filter { $0.isPrivate && $0.state == .failed })
        let paused = items.filter { $0.isPrivate && $0.state == .paused }
        paused.forEach(cancel)
        items.removeAll { $0.isPrivate && $0.state == .finished }
        changed(.list)
    }

    /// Before a quit: pauses normal downloads so they can resume at the next launch, and
    /// stops private ones. Calls `done` when WebKit has answered, or after 2 seconds.
    func stopAllForQuit(then done: @escaping () -> Void) {
        quitHandler = done
        let running = items.filter { $0.state == .running }
        Task {
            for item in running {
                if item.isPrivate { await stop(item) } else { await pause(item) }
            }
            finishQuit()
        }
        // WebKit may not answer (its network process can be gone); do not stop the quit.
        Task {
            try? await Task.sleep(for: .seconds(2))
            finishQuit()
        }
    }

    // MARK: Private

    private func finishQuit() {
        guard let quitHandler else { return }
        self.quitHandler = nil
        save()
        quitHandler()
    }

    /// WebKit keeps the partial file after a cancel, so remove it when WebKit has stopped writing.
    private func stop(_ item: Item) async {
        if item.state == .running { _ = await item.download?.cancel() }
        if item.state != .finished, let url = item.destination { try? FileManager.default.removeItem(at: url) }
    }

    /// The user can cancel the row before WebKit starts the download.
    private func attachIfListed(_ download: WKDownload, to item: Item) {
        guard items.contains(where: { $0 === item }) else { return download.cancel(nil) }
        attach(download, to: item)
    }

    private func attach(_ download: WKDownload, to item: Item) {
        download.delegate = self
        item.download = download
        // Changes for each received chunk, maybe not on the main thread.
        item.progressObservation = download.progress.observe(\.completedUnitCount) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { DownloadManager.shared.progressChanged() } }
        }
    }

    /// A web view only to start a download with the item's cookies. The tab of the download
    /// may be closed, and a tab's web view would show the download to extensions.
    private func helperWebView(for item: Item) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = item.dataStore
        configuration.applicationNameForUserAgent = Defaults.userAgentApplicationName
        return WKWebView(frame: .zero, configuration: configuration)
    }

    private func changed(_ change: Change) {
        if case .progress = change {} else { save() }
        observers.values.forEach { $0(change) }
    }

    /// Updates the UI at most 4 times a second for progress.
    private func progressChanged() {
        guard !progressUpdatePending else { return }
        progressUpdatePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            MainActor.assumeIsolated {
                self.progressUpdatePending = false
                let now = ProcessInfo.processInfo.systemUptime
                for item in self.items where item.state == .running {
                    guard let progress = item.download?.progress else { continue }
                    item.received = progress.completedUnitCount
                    item.total = progress.totalUnitCount
                    item.speed.add(bytes: item.received, at: now)
                }
                self.changed(.progress)
            }
        }
    }

    private func item(for download: WKDownload) -> Item? {
        items.first { $0.download === download }
    }

    /// Normal downloads only. A running download is saved as paused with no resume data:
    /// after a crash, Resume starts it again.
    private func save() {
        let records = items.filter { !$0.isPrivate }.map { item in
            let state: DownloadRecord.State = switch item.state {
                case .running, .paused: .paused
                case .finished: .finished
                case .failed: .failed
            }
            return DownloadRecord(filename: item.filename, path: item.destination?.path, sourceURL: item.sourceURL,
                                  pageURL: item.pageURL, date: item.date, state: state, received: item.received,
                                  total: item.total, error: item.error, resumeData: item.resumeData)
        }
        do {
            try FileManager.default.createDirectory(at: Defaults.dataDirectory, withIntermediateDirectories: true)
            try DownloadRecord.encode(records, limit: Defaults.downloadHistoryLimit).write(to: Self.fileURL, options: .atomic)
        } catch {
            NSLog("Bosk: downloads list was not saved (%@).", "\(error)")
        }
    }

    private static func item(_ record: DownloadRecord) -> Item {
        let item = Item(dataStore: .default())
        item.filename = record.filename
        item.destination = record.path.map { URL(fileURLWithPath: $0) }
        item.sourceURL = record.sourceURL
        item.pageURL = record.pageURL
        item.date = record.date
        item.state = switch record.state {
            case .paused: .paused
            case .finished: .finished
            case .failed: .failed
        }
        item.received = record.received
        item.total = record.total
        item.error = record.error
        item.resumeData = record.resumeData
        return item
    }

    /// Finder's "Where from" in Get Info, as Safari and Chrome write it: the file's address, then the page's.
    private static func setWhereFroms(of item: Item) {
        guard let path = item.destination?.path else { return }
        let urls = [item.webURL, item.pageURL].compactMap { $0?.absoluteString }.filter { $0.hasPrefix("http") }
        let unique = urls.enumerated().filter { !urls.prefix($0.offset).contains($0.element) }.map(\.element)
        guard !unique.isEmpty,
              let data = try? PropertyListSerialization.data(fromPropertyList: unique, format: .binary, options: 0) else { return }
        _ = data.withUnsafeBytes { setxattr(path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, data.count, 0, 0) }
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let folder = Preferences.downloadFolder
        let destination: URL
        if Preferences.asksWhereToSave {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedFilename
            panel.directoryURL = folder
            guard await panel.begin() == .OK, let url = panel.url else {
                // Returning nil cancels the download; it leaves the list.
                items.removeAll { $0.download === download }
                changed(.list)
                return nil
            }
            // The panel asked the user to replace a file with this name; WebKit does not
            // write over a file.
            try? FileManager.default.removeItem(at: url)
            destination = url
        } else {
            // WebKit makes the file later, so also skip names that running downloads will use.
            let taken = Set(items.filter { $0.state == .running }.compactMap { $0.destination?.path })
            destination = Self.uniqueURL(in: folder, name: suggestedFilename, excluding: taken)
        }
        guard let item = item(for: download) else { return destination }
        item.filename = destination.lastPathComponent
        item.destination = destination
        item.total = response.expectedContentLength
        changed(.started(item))
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        item.state = .finished
        item.received = download.progress.completedUnitCount
        item.total = item.received
        item.resumeData = nil
        if !item.isPrivate { Self.setWhereFroms(of: item) }
        changed(.finished(item))
        // Makes the Downloads stack in the Dock bounce, as Safari does.
        if let path = item.destination?.path {
            DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: path)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard let item = item(for: download) else { return }
        item.state = .failed
        item.received = download.progress.completedUnitCount
        item.error = error.localizedDescription
        item.resumeData = resumeData
        changed(.list)
    }

    /// "file.zip", then "file 2.zip", "file 3.zip", …
    static func uniqueURL(in directory: URL, name: String, excluding taken: Set<String> = []) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = directory.appending(path: name)
        var number = 2
        while taken.contains(candidate.path) || FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appending(path: ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            number += 1
        }
        return candidate
    }
}
