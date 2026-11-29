//
//  SpeedTest.swift
//  DotquadLite
//
//  The speed test: download, upload, latency and jitter, and how much the
//  latency rises while the line is busy. It measures the same way as the
//  speed test on dotquad.app/speed-test/ and in Dotquad's Apple app, so the
//  three agree.
//
//  Every byte goes between this Mac and Cloudflare's nearest location at
//  speed.dotquad.app: downloads and round trips are cached files, uploads go
//  to a small Worker that counts them and throws them away. The result is
//  worked out here and kept in memory only.
//
//  The engine takes a `SpeedTransport`, so the tests drive it with a fake
//  line and clock, and the Droplet drives it with URLSession.
//
//  Phases, about 20 seconds in all:
//
//  1. Location: GET /meta, alongside everything else.
//  2. Idle round trips: one warm-up, then 20 GETs of an empty file.
//  3. Download: a ramp of growing files until one takes 300 ms, then four
//     at once until 8 s from the phase's start or the data cap.
//  4. Upload: the same with POST /up, aiming at 800 ms per upload so the
//     Worker sees fewer requests.
//  5. Round trips under load: one every 250 ms during 3 and 4.
//

import Foundation

@MainActor
public enum SpeedTest {
    /// Download file sizes, as the files are named (`/dl/<name>.bin`).
    public static let downSizes = [100_000, 1_000_000, 10_000_000, 25_000_000, 100_000_000]
    /// Upload sizes. The Worker refuses bodies over `maxUpload`.
    public static let upSizes = [100_000, 1_000_000, 10_000_000]
    public nonisolated static let maxUpload = 10_000_000

    /// How long each of the download and upload phases runs, ramp included, in ms.
    public static let phaseMs = 8000.0
    /// Transfers running at once in the steady part of a phase.
    public static let streams = 4
    /// The ramp stops at the first size that takes at least this long on its
    /// own. Uploads aim longer, so a test makes fewer requests to the Worker.
    public static func rampTargetMs(_ phase: SpeedPhase) -> Double { phase == .upload ? 800 : 300 }
    /// Round trips measured while idle, after one warm-up.
    public static let idlePings = 20
    /// Gap between round trips measured under load, in ms.
    public static let loadedPingMs = 250.0

    /// Grades for the latency added under load, in ms: under 30 good, up to
    /// 100 fair, over that poor.
    public nonisolated static let gradeLimits = (good: 30.0, fair: 100.0)
    /// The live view turns amber when latency under load is this much over idle.
    public nonisolated static let amberMs = 100.0

    public nonisolated static func sizeName(_ bytes: Int) -> String {
        bytes == 0 ? "0" : bytes >= 1_000_000 ? "\(bytes / 1_000_000)m" : "\(bytes / 1000)k"
    }

    // MARK: Statistics

    public nonisolated static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2
    }

    /// Nearest-rank percentile, p from 0 to 100.
    public nonisolated static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let rank = Int((p / 100 * Double(s.count)).rounded(.up))
        return s[min(s.count, max(1, rank)) - 1]
    }

    /// Mean difference between consecutive round trips.
    public nonisolated static func jitter(_ values: [Double]) -> Double? {
        guard values.count >= 2 else { return nil }
        var sum = 0.0
        for i in 1..<values.count { sum += abs(values[i] - values[i - 1]) }
        return sum / Double(values.count - 1)
    }

    public nonisolated static func mbps(bytes: Int, ms: Double) -> Double {
        ms > 0 ? Double(bytes) * 8 / ms / 1000 : 0
    }

    public nonisolated static func grade(addedMs: Double?) -> SpeedGrade? {
        guard let addedMs else { return nil }
        return addedMs < gradeLimits.good ? .good : addedMs <= gradeLimits.fair ? .fair : .poor
    }

    /// The latency added under load: the worse of download and upload, never below 0.
    public nonisolated static func addedUnderLoad(idle: Double, download: Double?, upload: Double?) -> Double? {
        let loaded = [download, upload].compactMap { $0 }
        guard let worst = loaded.max() else { return nil }
        return max(0, worst - idle)
    }

    /// Kilometres from the Mac's approximate place to the server, rounded for
    /// reading: 0 within 10 km ("in your area"), to 5 km under 100 km, to
    /// 10 km above. Nil without both places.
    public nonisolated static func distanceKm(
        from latitude: Double?, _ longitude: Double?, to server: SpeedServer?
    ) -> Int? {
        guard let latitude, let longitude, let slat = server?.latitude, let slon = server?.longitude else { return nil }
        let km = greatCircleKm(latitude, longitude, slat, slon)
        if km < 10 { return 0 }
        return km < 100 ? Int((km / 5).rounded()) * 5 : Int((km / 10).rounded()) * 10
    }

    /// Haversine distance on a 6,371 km sphere.
    public nonisolated static func greatCircleKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let rad = Double.pi / 180
        let dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 6371 * 2 * atan2(a.squareRoot(), (1 - a).squareRoot())
    }

    nonisolated static func round1(_ n: Double) -> Double { (n * 10).rounded() / 10 }

    // MARK: The run

    /// Where each phase sits on the progress bar.
    public nonisolated static func at(_ phase: SpeedPhase, _ part: Double) -> Double {
        let span: (Double, Double)
        switch phase {
        case .latency: span = (0, 0.1)
        case .download: span = (0.1, 0.55)
        case .upload: span = (0.55, 1)
        }
        return span.0 + (span.1 - span.0) * min(1, max(0, part))
    }

    /// Runs the phases. Cancelling the task stops it, and it throws `CancellationError`.
    public static func run(
        _ t: any SpeedTransport,
        caps: SpeedCaps = .standard,
        clock: SpeedClock = .live,
        onServer: @escaping @MainActor @Sendable (SpeedServer?) -> Void = { _ in },
        onProgress: @escaping @MainActor @Sendable (SpeedProgress) -> Void = { _ in }
    ) async throws -> SpeedResult {
        // 1. Location, alongside everything else.
        let locating = Task { @MainActor in
            let server = await t.location()
            onServer(server)
            return server
        }
        defer { locating.cancel() }

        // 2. Idle round trips: one warm-up (it may open the connection), then idlePings.
        onProgress(SpeedProgress(phase: .latency, fraction: 0))
        _ = try await t.ping()
        var idle: [Double] = []
        for i in 0..<idlePings {
            try Task.checkCancellation()
            let ms = try await t.ping()
            idle.append(ms)
            onProgress(SpeedProgress(
                phase: .latency, fraction: at(.latency, Double(i + 1) / Double(idlePings)),
                rttMs: median(idle), pingMs: ms
            ))
        }
        let rtt = median(idle) ?? 0

        // 3 and 4. Download, then upload, each with round trips measured while it runs.
        let down = try await phase(.download, sizes: downSizes, cap: caps.download, t: t, clock: clock, report: onProgress) {
            try await t.download($0)
        }
        // When the Worker refuses uploads for want of a pass, the download and
        // the latency still stand: the result says upload wasn't measured.
        let up: (mbps: Double, bytes: Int, pings: [Double])?
        do {
            up = try await phase(.upload, sizes: upSizes, cap: caps.upload, t: t, clock: clock, report: onProgress) {
                try await t.upload($0, idleRttMs: rtt)
            }
        } catch SpeedFailure.passRequired {
            up = nil
        }

        let loadedDown = median(down.pings), loadedUp = up.flatMap { median($0.pings) }
        let added = addedUnderLoad(idle: rtt, download: loadedDown, upload: loadedUp)
        return SpeedResult(
            server: await locating.value,
            downloadMbps: round1(down.mbps), uploadMbps: up.map { round1($0.mbps) },
            rttMs: round1(rtt), jitterMs: round1(jitter(idle) ?? 0),
            loadedDownloadMs: loadedDown.map(round1), loadedUploadMs: loadedUp.map(round1),
            addedMs: added.map(round1), grade: grade(addedMs: added),
            downloadBytes: down.bytes, uploadBytes: up?.bytes ?? 0, testedAt: Date()
        )
    }

    /// One direction: a ramp of growing sizes, then `streams` transfers at once
    /// until the time or the data runs out, with round trips measured all the while.
    private static func phase(
        _ name: SpeedPhase, sizes: [Int], cap: Int, t: any SpeedTransport, clock: SpeedClock,
        report: @escaping @MainActor @Sendable (SpeedProgress) -> Void,
        transfer: @escaping @MainActor @Sendable (Int) async throws -> SpeedTransfer
    ) async throws -> (mbps: Double, bytes: Int, pings: [Double]) {
        let state = PhaseState(start: clock.now())
        let elapsed: @MainActor @Sendable () -> Double = { clock.now() - state.start }
        let tick: @MainActor @Sendable () -> Void = {
            report(SpeedProgress(phase: name, fraction: at(name, elapsed() / phaseMs), mbps: round1(state.live)))
        }

        // Round trips while this phase loads the line, one at a time.
        let pinger = Task { @MainActor in
            while !state.done && !Task.isCancelled {
                await clock.sleep(loadedPingMs)
                if state.done || Task.isCancelled { break }
                // A round trip lost under load says nothing more than a slow one; skip it.
                guard let ms = try? await t.ping(), !state.done else { continue }
                state.pings.append(ms)
                report(SpeedProgress(
                    phase: name, fraction: at(name, elapsed() / phaseMs), pingMs: ms,
                    loadedRttMs: median(state.pings)
                ))
            }
        }
        defer {
            state.done = true
            pinger.cancel()
        }

        // Ramp: bigger sizes until one takes the target time on its own. The
        // first transfer only warms the connection and the cache, so its rate
        // isn't counted.
        var ramp: [Double] = []
        var size = sizes[0]
        for (i, s) in sizes.enumerated() {
            try Task.checkCancellation()
            size = s
            let r = try await transfer(s)
            state.bytes += r.bytes
            if i > 0 { ramp.append(r.mbps) }
            state.live = r.mbps  // The latest, not the highest: one quick small file can read high.
            tick()
            if r.ms >= rampTargetMs(name) || elapsed() >= phaseMs { break }
        }

        // Steady part: all the data the streams move, divided by the wall time
        // it took. The live figure is the streams' latest rates added up, as
        // each has a share of the line.
        let steadyStart = clock.now()
        let chosen = size
        let more: @MainActor @Sendable () -> Bool = {
            elapsed() < phaseMs && state.bytes + chosen <= cap && !Task.isCancelled
        }
        if more() {
            state.latest = Array(repeating: nil, count: streams)
            state.running = streams
            // Four tasks of their own, cancelled with the run, or all together when one fails.
            let workers = (0..<streams).map { i in
                Task { @MainActor in
                    while more() {
                        state.bytes += chosen  // Reserved now, so parallel streams respect the cap.
                        let r = try await transfer(chosen)
                        state.bytes += r.bytes - chosen
                        state.steadyBytes += r.bytes
                        state.latest[i] = r.mbps
                        let known = state.latest.compactMap { $0 }
                        state.live = known.reduce(0, +) / Double(known.count) * Double(state.running)
                        tick()
                    }
                    state.latest[i] = nil
                    state.running -= 1
                }
            }
            try await withTaskCancellationHandler {
                do {
                    for worker in workers { try await worker.value }
                } catch {
                    workers.forEach { $0.cancel() }
                    throw error
                }
            } onCancel: {
                workers.forEach { $0.cancel() }
            }
        }
        try Task.checkCancellation()
        let steadyMs = clock.now() - steadyStart
        let rate = state.steadyBytes > 0
            ? mbps(bytes: state.steadyBytes, ms: steadyMs)
            : (percentile(ramp, 90) ?? state.live)
        report(SpeedProgress(phase: name, fraction: at(name, 1), mbps: round1(rate)))
        state.done = true
        return (rate, state.bytes, state.pings)
    }

    @MainActor
    private final class PhaseState {
        let start: Double
        var done = false
        var bytes = 0
        var steadyBytes = 0
        var live = 0.0
        var pings: [Double] = []
        var latest: [Double?] = []
        var running = 0
        init(start: Double) { self.start = start }
    }
}

// MARK: - Types

public enum SpeedPhase: String, Codable, Sendable { case latency, download, upload }

public enum SpeedGrade: String, Codable, Sendable { case good, fair, poor }

/// Data caps per phase. Lower on a metered network (a Personal Hotspot, say),
/// so one test can't use a day's data.
public struct SpeedCaps: Sendable, Equatable {
    public var download: Int
    public var upload: Int

    public init(download: Int, upload: Int) {
        self.download = download
        self.upload = upload
    }

    public static let standard = SpeedCaps(download: 1_000_000_000, upload: 300_000_000)
    public static let metered = SpeedCaps(download: 400_000_000, upload: 120_000_000)

    /// The most one test can move, for the words before it starts.
    public var total: Int { download + upload }
}

/// The Cloudflare location a test ran against: its code ("IAD") and place, when known.
public struct SpeedServer: Codable, Equatable, Sendable {
    public var colo: String
    public var city: String?
    /// ISO 3166-1 alpha-2.
    public var country: String?
    public var latitude: Double?
    public var longitude: Double?

    public init(colo: String, city: String? = nil, country: String? = nil, latitude: Double? = nil, longitude: Double? = nil) {
        self.colo = colo
        self.city = city
        self.country = country
        self.latitude = latitude
        self.longitude = longitude
    }

    /// The Worker's `/meta` answer, checked field by field. Nil when it names no location.
    public static func parse(_ data: Data) -> SpeedServer? {
        guard data.count <= 4096,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let colo = object["colo"] as? String, colo.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        else { return nil }
        func number(_ key: String, _ limit: Double) -> Double? {
            guard let v = (object[key] as? NSNumber)?.doubleValue, v.isFinite, abs(v) <= limit else { return nil }
            return v
        }
        let lat = number("latitude", 90), lon = number("longitude", 180)
        let city = (object["city"] as? String).flatMap { $0.count <= 80 ? $0 : nil }
        let country = (object["country"] as? String).flatMap {
            $0.range(of: "^[A-Z]{2}$", options: .regularExpression) != nil ? $0 : nil
        }
        let placed = lat != nil && lon != nil
        return SpeedServer(colo: colo, city: city, country: country,
                           latitude: placed ? lat : nil, longitude: placed ? lon : nil)
    }

    /// "Dulles, United States", or nil when the place isn't known.
    public func place(locale: Locale = .current) -> String? {
        guard let city else { return nil }
        let countryName = LiteText.countryName(country, locale: locale)
        return [city, countryName].compactMap { $0 }.joined(separator: ", ")
    }
}

public struct SpeedTransfer: Sendable, Equatable {
    public var bytes: Int
    /// Wall time for the whole request, from sending to the last byte, in ms.
    public var ms: Double
    /// This request's own rate in Mbit/s, without the time to the first byte.
    public var mbps: Double

    public init(bytes: Int, ms: Double, mbps: Double) {
        self.bytes = bytes
        self.ms = ms
        self.mbps = mbps
    }
}

/// How the test reaches the server: URLSession in the Droplet, a fake line in the tests.
@MainActor
public protocol SpeedTransport: AnyObject, Sendable {
    /// Which Cloudflare location answers, and where it is, if known.
    func location() async -> SpeedServer?
    /// One round trip, in ms.
    func ping() async throws -> Double
    func download(_ bytes: Int) async throws -> SpeedTransfer
    /// `idleRttMs` is taken off when the server's own timing is missing.
    func upload(_ bytes: Int, idleRttMs: Double) async throws -> SpeedTransfer
}

/// The time and waiting the engine uses, so the tests can run a whole test in an instant.
public struct SpeedClock: Sendable {
    /// Milliseconds since some fixed point.
    public var now: @MainActor @Sendable () -> Double
    public var sleep: @MainActor @Sendable (Double) async -> Void

    public init(now: @escaping @MainActor @Sendable () -> Double, sleep: @escaping @MainActor @Sendable (Double) async -> Void) {
        self.now = now
        self.sleep = sleep
    }

    public static var live: SpeedClock {
        SpeedClock(
            now: { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 },
            sleep: { ms in try? await Task.sleep(nanoseconds: UInt64(max(0, ms) * 1_000_000)) }
        )
    }
}

public struct SpeedProgress: Sendable, Equatable {
    public var phase: SpeedPhase
    /// 0 to 1 across the whole test.
    public var fraction: Double
    /// The phase's speed so far, in Mbit/s.
    public var mbps: Double?
    /// The idle round-trip time so far, in ms.
    public var rttMs: Double?
    /// One round trip that just finished, in ms: idle in the latency phase, else under load.
    public var pingMs: Double?
    /// The median round-trip time under load so far in this phase, in ms.
    public var loadedRttMs: Double?

    public init(phase: SpeedPhase, fraction: Double, mbps: Double? = nil, rttMs: Double? = nil,
                pingMs: Double? = nil, loadedRttMs: Double? = nil) {
        self.phase = phase
        self.fraction = fraction
        self.mbps = mbps
        self.rttMs = rttMs
        self.pingMs = pingMs
        self.loadedRttMs = loadedRttMs
    }
}

public struct SpeedResult: Codable, Equatable, Sendable {
    public var server: SpeedServer?
    public var downloadMbps: Double
    /// Nil when the test server refused the uploads.
    public var uploadMbps: Double?
    /// Idle round-trip time (median) and jitter, in ms.
    public var rttMs: Double
    public var jitterMs: Double
    /// Median round-trip time while downloading and while uploading, in ms.
    public var loadedDownloadMs: Double?
    public var loadedUploadMs: Double?
    /// The larger of the two increases over idle, in ms, and its grade.
    public var addedMs: Double?
    public var grade: SpeedGrade?
    /// Data moved, in bytes.
    public var downloadBytes: Int
    public var uploadBytes: Int
    public var testedAt: Date

    public init(server: SpeedServer?, downloadMbps: Double, uploadMbps: Double?, rttMs: Double, jitterMs: Double,
                loadedDownloadMs: Double?, loadedUploadMs: Double?, addedMs: Double?, grade: SpeedGrade?,
                downloadBytes: Int, uploadBytes: Int, testedAt: Date) {
        self.server = server
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.rttMs = rttMs
        self.jitterMs = jitterMs
        self.loadedDownloadMs = loadedDownloadMs
        self.loadedUploadMs = loadedUploadMs
        self.addedMs = addedMs
        self.grade = grade
        self.downloadBytes = downloadBytes
        self.uploadBytes = uploadBytes
        self.testedAt = testedAt
    }
}
