import Foundation
import Testing
@testable import BoskCore

/// The user must see that a download moves and when it ends, and must never see a
/// wrong promise (a "time left" without a known size, or a speed of 0).
struct DownloadStatusTests {
    @Test("A known size shows the amount, the speed and the time left")
    func knownSize() {
        let text = DownloadStatusText.running(received: 10_000_000, total: 30_000_000, bytesPerSecond: 2_000_000)
        #expect(text == "10 MB of 30 MB · 2 MB/s · 10s left")
    }

    @Test("No size from the server: no total and no time left, but the speed shows")
    func unknownSize() {
        let text = DownloadStatusText.running(received: 10_000_000, total: -1, bytesPerSecond: 2_000_000)
        #expect(text == "10 MB · 2 MB/s")
    }

    @Test("Before the first speed sample, or when stalled at 0, no speed and no time left")
    func noSpeedYet() {
        #expect(DownloadStatusText.running(received: 0, total: 30_000_000, bytesPerSecond: nil) == "0 bytes of 30 MB")
        #expect(DownloadStatusText.running(received: 0, total: 30_000_000, bytesPerSecond: 0) == "0 bytes of 30 MB")
    }

    @Test("Long times show one unit, rounded")
    func timeLeftUnits() {
        #expect(DownloadStatusText.timeLeft(95) == "2min")
        #expect(DownloadStatusText.timeLeft(3 * 3600 + 100) == "3h")
        #expect(DownloadStatusText.timeLeft(.infinity) == nil)
    }

    @Test("The speed is the bytes over the time, and one fast chunk does not make it jump")
    func speedSmoothing() {
        var speed = DownloadSpeed()
        speed.add(bytes: 0, at: 0)
        #expect(speed.bytesPerSecond == nil)
        speed.add(bytes: 1_000_000, at: 1)
        #expect(speed.bytesPerSecond == 1_000_000)
        // 10 MB in one second: the shown speed goes up, but not to 10 MB/s.
        speed.add(bytes: 11_000_000, at: 2)
        #expect(speed.bytesPerSecond! > 1_000_000 && speed.bytesPerSecond! < 5_000_000)
        // Samples less than 0.2 s apart are not used.
        let before = speed.bytesPerSecond
        speed.add(bytes: 50_000_000, at: 2.1)
        #expect(speed.bytesPerSecond == before)
    }

    @Test("A paused download keeps its resume data after a restart, so it does not start from zero")
    func recordKeepsResumeData() throws {
        let record = DownloadRecord(filename: "a.zip", path: "/tmp/a.zip", sourceURL: URL(string: "https://e.com/a.zip"),
                                    pageURL: nil, date: Date(timeIntervalSince1970: 0), state: .paused,
                                    received: 5, total: 10, error: nil, resumeData: Data([1, 2, 3]))
        let decoded = try DownloadRecord.decode(DownloadRecord.encode([record], limit: 10))
        #expect(decoded == [record])
    }

    @Test("Only the newest records are kept, so the file does not grow without end")
    func recordLimit() throws {
        let records = (0..<5).map {
            DownloadRecord(filename: "\($0)", path: nil, sourceURL: nil, pageURL: nil, date: Date(), state: .finished,
                           received: 0, total: 0, error: nil, resumeData: nil)
        }
        let decoded = try DownloadRecord.decode(DownloadRecord.encode(records, limit: 3))
        #expect(decoded.map(\.filename) == ["0", "1", "2"])
    }
}
