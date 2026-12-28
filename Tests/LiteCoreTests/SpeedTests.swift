import Foundation
import Testing
@testable import LiteCore

// The engine's cases are the website's (web/src/lib/speedtest.test.ts) and
// the Apple app's, so the three measure the same way.

@Suite struct SpeedStatistics {
    @Test func statistics() {
        #expect(SpeedTest.median([]) == nil)
        #expect(SpeedTest.median([3, 1, 2]) == 2)
        #expect(SpeedTest.median([4, 1, 3, 2]) == 2.5)
        #expect(SpeedTest.percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 90) == 9)
        #expect(SpeedTest.percentile([5], 90) == 5)
        #expect(SpeedTest.jitter([10]) == nil)
        #expect(SpeedTest.jitter([10, 14, 12]) == 3)
        #expect(SpeedTest.mbps(bytes: 1_000_000, ms: 80) == 100)
        #expect(SpeedTest.mbps(bytes: 1, ms: 0) == 0)
    }

    @Test func theFileNamesMatchTheR2Objects() {
        #expect([0, 100_000, 1_000_000, 25_000_000, 100_000_000].map(SpeedTest.sizeName) == ["0", "100k", "1m", "25m", "100m"])
    }

    @MainActor @Test func uploadsStayUnderTheWorkersLimit() {
        // The Worker answers 413 over 10 MB (web/src/worker/speed.ts MAX_UPLOAD).
        #expect(SpeedTest.maxUpload == 10_000_000)
        #expect(SpeedTest.upSizes.allSatisfy { $0 <= SpeedTest.maxUpload })
    }

    @Test func latencyUnderLoadIsGradedOnTheWorseDirection() {
        #expect(SpeedTest.addedUnderLoad(idle: 20, download: 35, upload: 140) == 120)
        #expect(SpeedTest.addedUnderLoad(idle: 20, download: 15, upload: nil) == 0)
        #expect(SpeedTest.addedUnderLoad(idle: 20, download: nil, upload: nil) == nil)
        #expect(SpeedTest.grade(addedMs: 29) == .good)
        #expect(SpeedTest.grade(addedMs: 30) == .fair)
        #expect(SpeedTest.grade(addedMs: 100) == .fair)
        #expect(SpeedTest.grade(addedMs: 101) == .poor)
        #expect(SpeedTest.grade(addedMs: nil) == nil)
    }

    @Test func theMetaAnswerIsCheckedFieldByField() {
        let full = Data(#"{"colo":"IAD","city":"Dulles","country":"US","latitude":38.94,"longitude":-77.46}"#.utf8)
        #expect(SpeedServer.parse(full) == SpeedServer(colo: "IAD", city: "Dulles", country: "US", latitude: 38.94, longitude: -77.46))
        #expect(SpeedServer.parse(Data(#"{"colo":"iad"}"#.utf8)) == nil)
        #expect(SpeedServer.parse(Data(#"{"colo":"XYZ","latitude":120,"longitude":5}"#.utf8)) == SpeedServer(colo: "XYZ"))
        #expect(SpeedServer.parse(Data("not json".utf8)) == nil)
    }

    @Test func distanceIsRoundedForReading() {
        let iad = SpeedServer(colo: "IAD", latitude: 38.94, longitude: -77.46)
        #expect(SpeedTest.distanceKm(from: 38.95, -77.45, to: iad) == 0)
        #expect(SpeedTest.distanceKm(from: nil, -77.45, to: iad) == nil)
        let km = SpeedTest.distanceKm(from: 40.71, -74.01, to: iad)!
        #expect(km % 10 == 0 && km > 300 && km < 400)
    }

    @Test func progressPhasesShareTheBar() {
        #expect(SpeedTest.at(.latency, 1) == 0.1)
        #expect(SpeedTest.at(.download, 1) == 0.55)
        #expect(SpeedTest.at(.upload, 2) == 1)
    }
}

/// What a run reported, collected from its callbacks.
@MainActor
private final class Seen {
    var phases: [SpeedPhase] = []
    var server: SpeedServer?
    var idlePings = 0
    var live: [SpeedPhase: [Double]] = [:]
}

private let iad = SpeedServer(colo: "IAD", city: "Dulles", country: "US", latitude: 38.94, longitude: -77.46)

/// A line with a fixed speed each way, a fake clock, and a round-trip time that rises under
/// load. Transfers in flight share the line evenly, as on a real one: the clock jumps to the
/// next one to finish, and the others carry on with what's left.
@MainActor
private final class FakeLine: SpeedTransport {
    let down: Double, up: Double, idleMs: Double, loadedMs: Double
    var clock = 0.0
    /// Faster than the line for the sizes up to this many bytes, as if they came in one burst.
    var burstUpTo = 0
    var largestUpload = 0
    /// The Worker wants a pass this line doesn't have.
    var refusesUploads = false

    private struct Job {
        var left: Double
        let bytes: Int
        let start: Double
        let line: Double
        let done: CheckedContinuation<SpeedTransfer, Never>
    }
    private var jobs: [Job] = []
    private var pumping = false

    init(down: Double, up: Double, idleMs: Double, loadedMs: Double) {
        self.down = down
        self.up = up
        self.idleMs = idleMs
        self.loadedMs = loadedMs
    }

    var speedClock: SpeedClock {
        SpeedClock(now: { [unowned self] in clock }, sleep: { _ in await Task.yield() })
    }

    private func pump() async {
        guard !pumping else { return }
        pumping = true
        for _ in 0..<20 { await Task.yield() }  // Every stream about to start joins first.
        while !jobs.isEmpty {
            let perMs = jobs[0].line * 1000 / 8 / Double(jobs.count)  // bytes a ms for each
            let dt = (jobs.map(\.left).min() ?? 0) / perMs
            clock += dt
            for i in jobs.indices { jobs[i].left -= perMs * dt }
            let finished = jobs.filter { $0.left <= 1e-6 }
            jobs.removeAll { $0.left <= 1e-6 }
            for j in finished {
                let ms = clock - j.start
                j.done.resume(returning: SpeedTransfer(bytes: j.bytes, ms: ms, mbps: SpeedTest.mbps(bytes: j.bytes, ms: ms)))
            }
            for _ in 0..<20 { await Task.yield() }  // Streams that finished start their next transfer.
        }
        pumping = false
    }

    private func transfer(_ bytes: Int, _ line: Double) async -> SpeedTransfer {
        if bytes <= burstUpTo { return SpeedTransfer(bytes: bytes, ms: 1, mbps: line * 50) }
        return await withCheckedContinuation { done in
            jobs.append(Job(left: Double(bytes), bytes: bytes, start: clock, line: line, done: done))
            Task { await pump() }
        }
    }

    func location() async -> SpeedServer? { iad }
    func ping() async throws -> Double {
        await Task.yield()
        return jobs.isEmpty ? idleMs : loadedMs
    }
    func download(_ bytes: Int) async throws -> SpeedTransfer { await transfer(bytes, down) }
    func upload(_ bytes: Int, idleRttMs: Double) async throws -> SpeedTransfer {
        if refusesUploads { throw SpeedFailure.passRequired }
        largestUpload = max(largestUpload, bytes)
        return await transfer(bytes, up)
    }
}

/// A line that serves transfers in flight one after another, at its full speed, as URLSession
/// served parallel uploads over one HTTP/2 connection on December 21, 2026, and tells how the
/// data moves, in pieces.
@MainActor
private final class OneAtATimeLine: SpeedTransport {
    let down: Double, up: Double
    var clock = 0.0
    private var queue: [(bytes: Int, line: Double, asked: Double, moving: Moving, done: CheckedContinuation<SpeedTransfer, Never>)] = []
    private var serving = false

    init(down: Double, up: Double) {
        self.down = down
        self.up = up
    }

    var speedClock: SpeedClock {
        SpeedClock(now: { [unowned self] in clock }, sleep: { _ in await Task.yield() })
    }

    private func serve() async {
        guard !serving else { return }
        serving = true
        for _ in 0..<20 { await Task.yield() }
        while !queue.isEmpty {
            let job = queue.removeFirst()
            let started = clock
            let ms = Double(job.bytes) * 8 / job.line / 1000
            var pieces: [SpeedSpan] = []
            let count = max(1, Int(ms / 100))
            for k in 0..<count {
                let piece = SpeedSpan(start: started + ms * Double(k) / Double(count),
                                      end: started + ms * Double(k + 1) / Double(count), bytes: job.bytes / count)
                pieces.append(piece)
                job.moving(piece)
            }
            clock += ms
            // Its own rate covers the wait for the others too, as URLSession's does.
            let wall = clock - job.asked
            job.done.resume(returning: SpeedTransfer(bytes: job.bytes, ms: wall, mbps: SpeedTest.mbps(bytes: job.bytes, ms: wall), pieces: pieces))
            for _ in 0..<20 { await Task.yield() }
        }
        serving = false
    }

    private func transfer(_ bytes: Int, _ line: Double, _ moving: @escaping Moving) async -> SpeedTransfer {
        await withCheckedContinuation { done in
            queue.append((bytes, line, clock, moving, done))
            Task { await serve() }
        }
    }

    func location() async -> SpeedServer? { iad }
    func ping() async throws -> Double {
        await Task.yield()
        return 20
    }
    func download(_ bytes: Int) async throws -> SpeedTransfer { await transfer(bytes, down) { _ in } }
    func upload(_ bytes: Int, idleRttMs: Double) async throws -> SpeedTransfer { await transfer(bytes, up) { _ in } }
    func download(_ bytes: Int, moving: @escaping Moving) async throws -> SpeedTransfer { await transfer(bytes, down, moving) }
    func upload(_ bytes: Int, idleRttMs: Double, moving: @escaping Moving) async throws -> SpeedTransfer {
        await transfer(bytes, up, moving)
    }
}

@Suite struct SpeedRuns {
    @MainActor @Test func parallelTransfersServedOneAfterAnotherStillReadTheLinesSpeed() async throws {
        // Spread evenly over each upload's own time, four 10 MB uploads finishing at 3, 6, 9 and 12
        // seconds read about twice the line. The pieces say when the data really moved.
        let line = OneAtATimeLine(down: 100, up: 26)
        let seen = Seen()
        let r = try await SpeedTest.run(line, clock: line.speedClock, onProgress: { p in
            if let mbps = p.mbps, p.phase != .latency { seen.live[p.phase, default: []].append(mbps) }
        })
        #expect(abs(r.downloadMbps - 100) < 5)
        #expect(abs((r.uploadMbps ?? 0) - 26) < 2)
        #expect((seen.live[.upload]?.max() ?? 0) < 26 * 1.15)
        #expect((seen.live[.download]?.max() ?? 0) < 100 * 1.15)
    }

    @MainActor @Test func aFullRunMeasuresBothDirectionsAndGradesTheLineUnderLoad() async throws {
        let line = FakeLine(down: 100, up: 20, idleMs: 18, loadedMs: 160)
        let seen = Seen()
        let r = try await SpeedTest.run(line, clock: line.speedClock, onServer: { seen.server = $0 }, onProgress: { p in
            if seen.phases.last != p.phase { seen.phases.append(p.phase) }
            if p.phase == .latency, p.pingMs != nil { seen.idlePings += 1 }
        })
        #expect(r.server == iad)
        #expect(seen.server == iad)
        #expect(abs(r.downloadMbps - 100) < 5)
        #expect(abs((r.uploadMbps ?? 0) - 20) < 2)
        #expect(r.rttMs == 18)
        #expect(r.jitterMs == 0)
        #expect(r.grade == .poor)
        #expect(r.addedMs == 142)
        #expect(seen.phases == [.latency, .download, .upload])
        #expect(seen.idlePings == 20)
        #expect(r.downloadBytes <= SpeedCaps.standard.download + 100_000_000)
        #expect(r.uploadBytes <= SpeedCaps.standard.upload + SpeedTest.maxUpload)
    }

    @MainActor @Test func aSlowLineStopsRampingEarlyAndStillGetsASpeed() async throws {
        let line = FakeLine(down: 2, up: 0.5, idleMs: 40, loadedMs: 50)
        let r = try await SpeedTest.run(line, clock: line.speedClock)
        #expect(abs(r.downloadMbps - 2) < 0.3)
        #expect(abs((r.uploadMbps ?? 0) - 0.5) < 0.1)
        #expect(r.grade == .good)
    }

    @MainActor @Test func gigabitBothWaysGetsMostOfTheEightSecondsBeforeTheCap() async throws {
        let line = FakeLine(down: 1000, up: 1000, idleMs: 5, loadedMs: 6)
        let r = try await SpeedTest.run(line, clock: line.speedClock)
        #expect(abs(r.downloadMbps - 1000) < 50)
        #expect(abs((r.uploadMbps ?? 0) - 1000) < 50)
        #expect(r.downloadBytes >= 750_000_000 && r.downloadBytes <= SpeedCaps.standard.download)
        #expect(r.uploadBytes >= 250_000_000 && r.uploadBytes <= SpeedCaps.standard.upload)
        // A gigabit line ramps to the biggest upload, which the Worker still takes.
        #expect(line.largestUpload == SpeedTest.maxUpload)
    }

    @MainActor @Test func onAMeteredNetworkTheLowerCapsHold() async throws {
        let line = FakeLine(down: 1000, up: 1000, idleMs: 5, loadedMs: 6)
        let r = try await SpeedTest.run(line, caps: .metered, clock: line.speedClock)
        #expect(r.downloadBytes <= SpeedCaps.metered.download)
        #expect(r.uploadBytes <= SpeedCaps.metered.upload)
    }

    @MainActor @Test func theLiveSpeedStaysNearTheLineSpeedWhileStreamsRun() async throws {
        let line = FakeLine(down: 100, up: 20, idleMs: 18, loadedMs: 20)
        let seen = Seen()
        _ = try await SpeedTest.run(line, clock: line.speedClock, onProgress: { p in
            if let mbps = p.mbps, p.phase != .latency { seen.live[p.phase, default: []].append(mbps) }
        })
        for (phase, truth) in [(SpeedPhase.download, 100.0), (.upload, 20.0)] {
            let steady = (seen.live[phase] ?? []).suffix(6)
            #expect(steady.count >= 3)
            for v in steady { #expect(v > truth * 0.7 && v < truth * 1.3) }
        }
    }

    @MainActor @Test func refusedUploadsStillGiveDownloadAndLatency() async throws {
        let line = FakeLine(down: 100, up: 20, idleMs: 18, loadedMs: 60)
        line.refusesUploads = true
        let r = try await SpeedTest.run(line, clock: line.speedClock)
        #expect(abs(r.downloadMbps - 100) < 5)
        #expect(r.uploadMbps == nil)
        #expect(r.uploadBytes == 0)
        #expect(r.addedMs == 42)
        #expect(SpeedFinding.best(r, context: SpeedContext()) == .uploadRefused)
        #expect(SpeedText.text(r).contains("Upload: not measured"))
    }

    @MainActor @Test func stoppingThrowsWithoutAResult() async {
        let line = FakeLine(down: 100, up: 20, idleMs: 18, loadedMs: 20)
        let run = Task { @MainActor in
            try await SpeedTest.run(line, clock: line.speedClock, onProgress: { p in
                if p.phase == .download { withUnsafeCurrentTask { $0?.cancel() } }
            })
        }
        await #expect(throws: CancellationError.self) { try await run.value }
    }

    @Test func slicesSpreadEachTransferOverTheTimeItsDataMoved() {
        // 1 MB that moved at 8 Mbit/s took 1 s, so it began 1 s before it ended.
        #expect(SpeedTest.span(of: SpeedTransfer(bytes: 1_000_000, ms: 1200, mbps: 8), begun: 0, end: 1200)
            == SpeedSpan(start: 200, end: 1200, bytes: 1_000_000))
        // Never before it was asked for.
        #expect(SpeedTest.span(of: SpeedTransfer(bytes: 1_000_000, ms: 500, mbps: 8), begun: 300, end: 800).start == 300)
        // Two streams side by side add up in each slice.
        let two = [SpeedSpan(start: 0, end: 1000, bytes: 1_000_000), SpeedSpan(start: 0, end: 1000, bytes: 1_000_000)]
        #expect(SpeedTest.sliceRates(two, from: 0, to: 1000) == [16, 16, 16, 16])
    }

    @Test func oneStalledTransferDoesntDragTheSpeedDown() {
        // Four streams share a 100 Mbit/s line in 2-second transfers for 4 seconds. Then one
        // transfer stalls for 8 seconds and the others wait for it, as a phase does at its end.
        var spans: [SpeedSpan] = []
        for _ in 0..<4 {
            for t in stride(from: 0.0, to: 4000, by: 2000) { spans.append(SpeedSpan(start: t, end: t + 2000, bytes: 6_250_000)) }
        }
        spans.append(SpeedSpan(start: 4000, end: 12_000, bytes: 100_000))
        let total = SpeedTest.mbps(bytes: spans.reduce(0) { $0 + $1.bytes }, ms: 12_000)
        #expect(total < 40)
        let rate = SpeedTest.steadyRate(spans, from: 0, to: 12_000) ?? 0
        #expect(abs(rate - 100) < 5)
    }

    @MainActor @Test func smallFilesThatLandInOneBurstDontSetTheLiveSpeedOrThePeak() async throws {
        let line = FakeLine(down: 100, up: 20, idleMs: 18, loadedMs: 20)
        line.burstUpTo = 1_000_000
        let seen = Seen()
        let r = try await SpeedTest.run(line, clock: line.speedClock, onProgress: { p in
            if let mbps = p.mbps, p.phase != .latency { seen.live[p.phase, default: []].append(mbps) }
        })
        let down = seen.live[.download] ?? [], up = seen.live[.upload] ?? []
        #expect((down.max() ?? 0) < 130)
        #expect((up.max() ?? 0) < 26)
        #expect(abs(r.downloadMbps - 100) < 5)
        // The result is one of the readings, so the peak is never below it.
        #expect((down.max() ?? 0) >= r.downloadMbps)
    }

    @Test func downloadsRunSixStreamsAndUploadsFour() {
        #expect(SpeedTest.streams(.download) == 6)
        #expect(SpeedTest.streams(.upload) == 4)
    }
}

// MARK: - Lite's own

private func result(down: Double, up: Double = 20, rtt: Double = 12, added: Double? = 8) -> SpeedResult {
    SpeedResult(server: iad, downloadMbps: down, uploadMbps: up, rttMs: rtt, jitterMs: 1.2,
                loadedDownloadMs: added.map { rtt + $0 }, loadedUploadMs: nil, addedMs: added,
                grade: SpeedTest.grade(addedMs: added), downloadBytes: 600_000_000, uploadBytes: 90_000_000,
                testedAt: Date(timeIntervalSince1970: 1_800_000_000))
}

@Suite struct SpeedFindings {
    @Test func bufferbloatComesFirst() {
        let context = SpeedContext(wifi: WiFiLink(rateMbps: 100, rssi: -80))
        let finding = SpeedFinding.best(result(down: 90, added: 140), context: context)
        #expect(finding == .bufferbloat(addedMs: 140))
        #expect(finding?.isWarning == true)
        #expect(finding?.detail.contains("SQM") == true)
    }

    @Test func aDownloadNearTheWiFiLinkRateBlamesTheWiFi() {
        let context = SpeedContext(interfaceKind: "Wi-Fi", wifi: WiFiLink(rateMbps: 144, rssi: -55))
        #expect(SpeedFinding.best(result(down: 80), context: context) == .wifiLimit(rateMbps: 144))
        // Well under the link's rate, the line is the limit.
        #expect(SpeedFinding.best(result(down: 40), context: context) == .verdict(.good, addedMs: 8))
    }

    @Test func aWeakSignalIsSaid() {
        let context = SpeedContext(wifi: WiFiLink(rateMbps: 866, rssi: -74))
        let finding = SpeedFinding.best(result(down: 100), context: context)
        #expect(finding == .weakSignal(rssi: -74))
        #expect(finding?.short == "Weak Wi-Fi signal")
        #expect(finding?.detail.contains("\u{2212}74 dBm") == true)
    }

    @Test func aVPNIsNamedWhenNothingIsWrong() {
        #expect(SpeedFinding.best(result(down: 100), context: SpeedContext(throughTunnel: true)) == .vpn)
        #expect(SpeedFinding.best(result(down: 100), context: SpeedContext(vpnAddress: true)) == .vpn)
    }

    @Test func otherwiseTheVerdict() {
        #expect(SpeedFinding.best(result(down: 100), context: SpeedContext())?.short == "Stays quick when busy")
        #expect(SpeedFinding.best(result(down: 100, added: nil), context: SpeedContext()) == nil)
    }

    @Test func wifiReadingsKeepTheBest() {
        let first = WiFiLink(rateMbps: 400, rssi: -60, band: "5 GHz", channel: 36)
        let merged = first.merged(with: WiFiLink(rateMbps: 866, rssi: -58))
        #expect(merged == WiFiLink(rateMbps: 866, rssi: -58, band: "5 GHz", channel: 36))
        #expect(first.merged(with: nil) == first)
        #expect(WiFiLink(rateMbps: 866, band: "5 GHz").summary == "866 Mbit/s · 5 GHz")
        #expect(WiFiLink(rssi: -70).isWeak)
        #expect(!WiFiLink(rssi: -69).isWeak)
        #expect(!WiFiLink().isWeak)
    }
}

@Suite struct SpeedWords {
    let english = Locale(identifier: "en_US")

    @Test func speedsSwitchUnitsAtAGigabit() {
        #expect(SpeedText.speed(9.44, locale: english) == ("9.4", "Mbit/s"))
        #expect(SpeedText.speed(412.4, locale: english) == ("412", "Mbit/s"))
        #expect(SpeedText.speed(1240, locale: english) == ("1.24", "Gbit/s"))
        #expect(SpeedText.ms(8.44, locale: english) == "8.4")
        #expect(SpeedText.ms(23.4, locale: english) == "23")
    }

    @Test func dataIsSaidInMegabytesOrGigabytes() {
        #expect(SpeedText.bytes(SpeedCaps.standard.total) == "1.3 GB")
        #expect(SpeedText.bytes(SpeedCaps.metered.total) == "520 MB")
    }

    @Test func theIntroSaysWhatTheTestMovesAndWhereTheResultGoes() {
        #expect(SpeedText.intro(caps: .standard, metered: false).contains("1.3 GB"))
        #expect(SpeedText.intro(caps: .metered, metered: true).hasPrefix("This network is metered"))
        #expect(SpeedText.intro(caps: .metered, metered: true).contains("520 MB"))
        // Three short lines in the widget's narrowest column.
        for metered in [false, true] {
            let intro = SpeedText.intro(caps: metered ? .metered : .standard, metered: metered)
            #expect(intro.hasSuffix("The result stays on this Mac."))
            #expect(intro.count <= 90)
        }
    }

    @Test func speedsCanBeShownInMegabytes() {
        #expect(SpeedText.speed(412, unit: .bytes, locale: english) == ("52", "MB/s"))
        #expect(SpeedText.speed(40, unit: .bytes, locale: english) == ("5.0", "MB/s"))
        #expect(SpeedText.speed(9040, unit: .bytes, locale: english) == ("1.13", "GB/s"))
        #expect(SpeedText.speed(412, unit: .bits, locale: english) == ("412", "Mbit/s"))
        // The Wi-Fi link follows, so it compares with the download beside it.
        #expect(WiFiLink(rateMbps: 866, band: "5 GHz").summary(.bytes)?.hasSuffix("MB/s · 5 GHz") == true)
        #expect(SpeedFinding.wifiLimit(rateMbps: 400).short(.bytes).contains("50 MB/s"))
        // AI apps always get Mbit/s.
        #expect(SpeedFinding.wifiLimit(rateMbps: 400).detail.contains("400 Mbit/s"))
    }

    @Test func theCopiedTextUsesTheChosenUnit() {
        let text = SpeedText.text(result(down: 412.4), unit: .bytes)
        #expect(text.contains("Download: "))
        #expect(text.contains("MB/s"))
        #expect(!text.contains("Mbit/s"))
    }

    @Test func aResultSaysHowOldItIs() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        #expect(SpeedText.age(of: now.addingTimeInterval(-20), now: now) == "Just now")
        #expect(SpeedText.age(of: now.addingTimeInterval(-12 * 60), now: now) == "12 min ago")
        #expect(SpeedText.age(of: now.addingTimeInterval(-3 * 3600), now: now) == "3 hr ago")
        #expect(SpeedText.age(of: now.addingTimeInterval(-26 * 3600), now: now) == "1 day ago")
        #expect(SpeedText.age(of: now.addingTimeInterval(-50 * 3600), now: now) == "2 days ago")
    }

    @Test func anotherNetworkIsAnotherInterfaceRouterOrTunnel() {
        let home = LocalNetwork(interface: "en0", kind: "Wi-Fi", ipv4: "192.168.1.23", ipv6: "2001:db8::1", router: "192.168.1.1", dns: [])
        // A new IPv6 privacy address on the same network isn't a move.
        let rotated = LocalNetwork(interface: "en0", kind: "Wi-Fi", ipv4: "192.168.1.23", ipv6: "2001:db8::2", router: "192.168.1.1", dns: [])
        let cafe = LocalNetwork(interface: "en0", kind: "Wi-Fi", ipv4: "10.0.0.5", ipv6: nil, router: "10.0.0.1", dns: [])
        let vpn = LocalNetwork(interface: "en0", kind: "Wi-Fi", ipv4: "192.168.1.23", ipv6: nil, router: "192.168.1.1", dns: [], tunnel: "utun3")
        #expect(home.isSameNetwork(as: rotated))
        #expect(!home.isSameNetwork(as: cafe))
        #expect(!home.isSameNetwork(as: vpn))
    }

    @Test func theRouteLineNamesTheServerAndDistance() {
        #expect(SpeedText.routeLine(iad, km: 40).hasPrefix("Cloudflare IAD in Dulles"))
        #expect(SpeedText.routeLine(iad, km: 40).hasSuffix(", about 40 km away"))
        #expect(SpeedText.routeLine(iad, km: 0).hasSuffix(", in your area"))
        #expect(SpeedText.routeLine(SpeedServer(colo: "XYZ"), km: nil) == "Cloudflare XYZ")
    }

    @Test func theDistanceNoteCatchesAnAddressFarAway() {
        // 6,000 km is 60 ms of light there and back: a 12 ms latency can't be from there.
        #expect(SpeedText.distanceNote(km: 6000, rttMs: 12)?.contains("too far") == true)
        #expect(SpeedText.distanceNote(km: 40, rttMs: 12)?.contains("It's close") == true)
        #expect(SpeedText.distanceNote(km: 900, rttMs: 12)?.contains("distance explains most") == true)
        #expect(SpeedText.distanceNote(km: nil, rttMs: 12) == nil)
    }

    @Test func theCopiedTextUsesTheWebsitesTerms() {
        let text = SpeedText.text(result(down: 412.4), context: SpeedContext(wifi: WiFiLink(rateMbps: 866, band: "5 GHz")), km: 40)
        #expect(text.contains("Download: 412 Mbit/s"))
        #expect(text.contains("Latency under load: +8"))
        #expect(text.contains("Wi-Fi link: 866 Mbit/s · 5 GHz"))
        #expect(text.contains("Measured to Cloudflare IAD"))
        #expect(!text.lowercased().contains("ping"))
    }
}

@Suite struct SpeedPasses {
    @Test func aPassIsTaken() throws {
        let body = Data(#"{"pass":"v1.1800000180000.abc.sig","expires_at":"2027-01-15T08:03:00.000Z","limit":20,"remaining":19}"#.utf8)
        #expect(try SpeedPass.parse(data: body, status: 200) == "v1.1800000180000.abc.sig")
    }

    @Test func noPassRunsWithoutOne() throws {
        // The cap is off, or the API has no /lite/speed yet, or answers something else.
        #expect(try SpeedPass.parse(data: Data(#"{"pass":null}"#.utf8), status: 200) == nil)
        #expect(try SpeedPass.parse(data: Data(#"{"error":{"code":"not_found"}}"#.utf8), status: 404) == nil)
        #expect(try SpeedPass.parse(data: Data(), status: 503) == nil)
        #expect(try SpeedPass.parse(data: Data(#"{"pass":"forged"}"#.utf8), status: 200) == nil)
    }

    @Test func onlyTheDailyCapStopsATest() {
        let body = Data(#"{"error":{"code":"rate_limited","message":"You've run 20 speed tests today from this address."}}"#.utf8)
        #expect(throws: SpeedFailure.rateLimited("You've run 20 speed tests today from this address.")) {
            try SpeedPass.parse(data: body, status: 429)
        }
    }
}
