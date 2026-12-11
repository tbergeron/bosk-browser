import Foundation

/// The download speed, smoothed so the "time left" text does not jump at each chunk.
public struct DownloadSpeed: Sendable {
    private var last: (bytes: Int64, time: TimeInterval)?
    public private(set) var bytesPerSecond: Double?

    public init() {}

    /// - Parameters:
    ///   - bytes: All bytes received until now.
    ///   - time: Seconds, from any fixed start.
    public mutating func add(bytes: Int64, at time: TimeInterval) {
        guard let last else {
            self.last = (bytes, time)
            return
        }
        // Samples close together give a noisy speed; wait for more time.
        let interval = time - last.time
        guard interval >= 0.2 else { return }
        let speed = Double(max(0, bytes - last.bytes)) / interval
        bytesPerSecond = bytesPerSecond.map { 0.3 * speed + 0.7 * $0 } ?? speed
        self.last = (bytes, time)
    }
}

/// The second line of a download row.
public enum DownloadStatusText {
    /// "12.3 MB of 45 MB · 2.1 MB/s · 20s left". Parts that are not known are left out.
    /// - Parameter total: -1 or 0 when the server did not give a size.
    public static func running(received: Int64, total: Int64, bytesPerSecond: Double?) -> String {
        var parts = [amount(received: received, total: total)]
        if let bytesPerSecond, bytesPerSecond > 0 {
            parts.append(size(Int64(bytesPerSecond)) + "/s")
            if total > 0 {
                let seconds = Double(max(0, total - received)) / bytesPerSecond
                if let left = timeLeft(seconds) { parts.append(left + " left") }
            }
        }
        return parts.joined(separator: " · ")
    }

    /// "Paused · 12.3 MB of 45 MB"
    public static func paused(received: Int64, total: Int64) -> String {
        "Paused · " + amount(received: received, total: total)
    }

    /// "45 MB · example.com"
    public static func finished(size bytes: Int64, host: String?) -> String {
        [size(bytes), host].compactMap { $0 }.joined(separator: " · ")
    }

    private static func amount(received: Int64, total: Int64) -> String {
        total > 0 ? "\(size(received)) of \(size(total))" : size(received)
    }

    static func size(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowsNonnumericFormatting = false  // "0 bytes", not "Zero KB"
        return formatter.string(fromByteCount: bytes)
    }

    /// "20s", "3min", "2h". Nil when it is too long to be useful.
    static func timeLeft(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds < 7 * 24 * 60 * 60 else { return nil }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = [.second, .minute, .hour, .day]
        return formatter.string(from: max(1, seconds.rounded()))
    }
}

/// A download in the list that is kept between launches.
public struct DownloadRecord: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable { case paused, finished, failed }

    public var filename: String
    public var path: String?
    public var sourceURL: URL?
    public var pageURL: URL?
    public var date: Date
    public var state: State
    public var received: Int64
    public var total: Int64
    public var error: String?
    /// From WebKit, for a paused or failed download: it continues from here, not from zero.
    public var resumeData: Data?

    public init(filename: String, path: String?, sourceURL: URL?, pageURL: URL?, date: Date, state: State,
                received: Int64, total: Int64, error: String?, resumeData: Data?) {
        self.filename = filename
        self.path = path
        self.sourceURL = sourceURL
        self.pageURL = pageURL
        self.date = date
        self.state = state
        self.received = received
        self.total = total
        self.error = error
        self.resumeData = resumeData
    }

    /// The newest `limit` records (the list is newest first), as JSON.
    public static func encode(_ records: [DownloadRecord], limit: Int) throws -> Data {
        try JSONEncoder().encode(Array(records.prefix(limit)))
    }

    public static func decode(_ data: Data) throws -> [DownloadRecord] {
        try JSONDecoder().decode([DownloadRecord].self, from: data)
    }
}
