//
//  SpeedSession.swift
//  DotquadLite
//
//  One speed test at a time, run from this Mac against speed.dotquad.app,
//  with everything the live view needs as it happens.
//
//  Its own ObservableObject, not the Droplet's: readings arrive many times a
//  second, and every change the Droplet broadcasts makes Droppy re-read its
//  widget list. The Droplet hears only the moments that change the live
//  activity (start, a new step, the end).
//
//  A test runs only when the user presses Start Test, or an AI app they
//  allowed in Droppy asks. Results stay in memory and are gone when Droppy
//  quits, as Lite's other answers are.
//
//  What this Mac adds that a website can't: the Wi-Fi link's rate and
//  signal (CoreWLAN, read here and never sent), whether the network is
//  metered (lower data caps), and whether the traffic goes through a VPN.
//

import Foundation
import CoreWLAN

@MainActor
final class SpeedSession: ObservableObject {
    /// A reading for the speed-over-time chart.
    struct Point: Equatable {
        /// Where on the test it was, 0 to 1.
        let fraction: Double
        let mbps: Double
        let phase: SpeedPhase
    }

    @Published private(set) var isRunning = false
    @Published private(set) var phase: SpeedPhase?
    /// 0 to 1 across the whole test.
    @Published private(set) var fraction = 0.0
    /// The latest speed of each direction, live, then final.
    @Published private(set) var mbps: [SpeedPhase: Double] = [:]
    /// The idle latency so far, and its round trips, for the live jitter.
    @Published private(set) var idleRttMs: Double?
    @Published private(set) var idlePings: [Double] = []
    /// The median latency under load in the current phase, and in each finished one.
    @Published private(set) var loadedRttMs: [SpeedPhase: Double] = [:]
    @Published private(set) var server: SpeedServer?
    /// When the last round trip finished, and how long it took, for the ring
    /// that goes out and back.
    @Published private(set) var lastPing: (at: Date, ms: Double)?
    @Published private(set) var points: [Point] = []
    @Published private(set) var result: SpeedResult?
    /// What the Mac knew about its network during the last test.
    @Published private(set) var context: SpeedContext?
    @Published private(set) var problem: String?
    /// When the last test ended, for the moment that marks it.
    @Published private(set) var finishedAt: Date?
    /// The network the last test ran on, to say when the Mac has since moved.
    @Published private(set) var testedOn: LocalNetwork?

    /// The last few results, newest first, for AI apps. Memory only.
    private(set) var recent: [SpeedResult] = []

    weak var droplet: DotquadLiteDroplet?
    private var task: Task<Void, Never>?
    /// Counts runs, so a stopped one still awaiting can't touch the next.
    private var runGeneration = 0
    /// Callers waiting on the running test (an AI app's tool call).
    private var waiters: [CheckedContinuation<SpeedResult, Error>] = []

    // MARK: Live

    /// Latency under load is far over idle: the line slows when busy. Drawn in amber.
    var underLoad: Bool {
        guard let idle = idleRttMs, let phase, let loaded = loadedRttMs[phase] else { return false }
        return loaded - idle > SpeedTest.amberMs
    }

    /// Latency added under load so far: the worse of the two directions.
    var liveAddedMs: Double? {
        guard let idle = idleRttMs else { return nil }
        return SpeedTest.addedUnderLoad(idle: idle, download: loadedRttMs[.download], upload: loadedRttMs[.upload])
    }

    var liveJitterMs: Double? { SpeedTest.jitter(idlePings) }

    /// The caps for the network the Mac is on now.
    var caps: SpeedCaps { (droplet?.pathMetered ?? false) ? .metered : .standard }

    /// The finding for the last result, most useful first.
    var finding: SpeedFinding? {
        guard let result else { return nil }
        return SpeedFinding.best(result, context: context ?? SpeedContext())
    }

    /// Kilometres from where the public IP appears to the server, when
    /// lookups are on and both places are known.
    var distanceKm: Int? {
        guard let droplet, droplet.lookupsOn, let me = droplet.result, let server = result?.server ?? server else { return nil }
        return SpeedTest.distanceKm(from: me.latitude, me.longitude, to: server)
    }

    var copyText: String? {
        result.map { SpeedText.text($0, context: context, km: distanceKm, unit: droplet?.speedUnit ?? .bits) }
    }

    /// The result came from another network than the one the Mac is on now,
    /// so it no longer describes this line.
    var onAnotherNetwork: Bool {
        guard result != nil, !isRunning, let then = testedOn, let now = droplet?.localNetwork else { return false }
        return !then.isSameNetwork(as: now)
    }

    // MARK: Running

    /// Starts a test unless one is running.
    func start() {
        guard !isRunning, let droplet, droplet.networkGranted else {
            if droplet?.networkGranted == false { problem = "Droppy has network access switched off for Dotquad Lite." }
            return
        }
        reset()
        isRunning = true
        droplet.updateActivity()
        runGeneration += 1
        let generation = runGeneration
        task = Task { @MainActor [weak self] in await self?.run(generation) }
    }

    /// Runs a test, or waits for the one running, and returns its result.
    /// For AI apps. Throws when it fails or is stopped.
    func runForTool() async throws -> SpeedResult {
        if !isRunning { start() }
        guard isRunning else { throw ToolMessage(problem ?? "The speed test couldn't start.") }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func stop() {
        task?.cancel()
        task = nil
        runGeneration += 1
        guard isRunning else { return }
        isRunning = false
        phase = nil
        finish(throwing: CancellationError())
        droplet?.updateActivity()
    }

    private func reset() {
        phase = nil
        fraction = 0
        mbps = [:]
        idleRttMs = nil
        idlePings = []
        loadedRttMs = [:]
        server = nil
        lastPing = nil
        points = []
        result = nil
        problem = nil
        finishedAt = nil
        testedOn = nil
    }

    /// The run is still the current one and hasn't been stopped.
    private func isCurrent(_ generation: Int) -> Bool {
        generation == runGeneration && !Task.isCancelled
    }

    private func run(_ generation: Int) async {
        guard let droplet else { return }
        let caps = self.caps
        var context = SpeedContext(
            interfaceKind: droplet.localNetwork?.kind,
            throughTunnel: droplet.localNetwork?.isTunnel ?? false,
            vpnAddress: droplet.lookupsOn && droplet.result?.hidesAddress == true,
            metered: droplet.pathMetered
        )
        let readsWiFi = droplet.localNetwork?.symbol == "wifi"
        if readsWiFi { context.wifi = await WiFiReader.read() }
        guard isCurrent(generation) else { return }
        self.context = context
        testedOn = droplet.localNetwork

        let userAgent = "DotquadLite/\(DotquadLiteDroplet.version) (speed test)"
        let pass: String?
        do {
            pass = try await SpeedPass.fetch(userAgent: userAgent)
        } catch let failure as SpeedFailure {
            guard isCurrent(generation) else { return }
            fail(failure)
            return
        } catch {
            pass = nil
        }
        guard isCurrent(generation) else { return }
        let uploadData = await URLSessionSpeedTransport.makeUploadData()
        guard isCurrent(generation) else { return }
        let transport = URLSessionSpeedTransport(version: DotquadLiteDroplet.version, pass: pass, uploadData: uploadData)

        // The Wi-Fi rate moves with traffic: read it again while the line is
        // busy, and keep the best.
        let wifiWatch: Task<Void, Never>? = readsWiFi ? Task { @MainActor [weak self] in
            for delay in [6.0, 14.0] {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
                guard !Task.isCancelled, let self, self.isRunning, generation == self.runGeneration else { return }
                let reading = await WiFiReader.read()
                guard generation == self.runGeneration else { return }
                self.context?.wifi = self.context?.wifi?.merged(with: reading) ?? reading
            }
        } : nil
        defer { wifiWatch?.cancel() }

        do {
            let result = try await SpeedTest.run(
                transport, caps: caps,
                onServer: { [weak self] in
                    guard let self, generation == self.runGeneration else { return }
                    self.server = $0
                },
                onProgress: { [weak self] in
                    guard let self, generation == self.runGeneration else { return }
                    self.update($0)
                }
            )
            guard isCurrent(generation) else { return }
            if readsWiFi, let reading = await WiFiReader.read() {
                guard isCurrent(generation) else { return }
                self.context?.wifi = self.context?.wifi?.merged(with: reading) ?? reading
            }
            self.result = result
            server = result.server ?? server
            mbps = [.download: result.downloadMbps]
            mbps[.upload] = result.uploadMbps
            recent.insert(result, at: 0)
            if recent.count > 10 { recent.removeLast() }
            finishedAt = Date()
            fraction = 1
            isRunning = false
            phase = nil
            task = nil
            droplet.speedDidFinish(result)
            finish(returning: result)
        } catch is CancellationError {
            // Stopped: stop() has already cleaned up, with nothing to show
            // or keep. A cancelled request with no Stop behind it (the
            // system dropped the connection) is a failure, or the test
            // would stay running with its activity up and a tool call
            // waiting.
            guard isCurrent(generation) else { return }
            fail(.unreachable)
        } catch {
            guard isCurrent(generation) else { return }
            fail(error as? SpeedFailure ?? .unreachable)
        }
    }

    private func fail(_ failure: SpeedFailure) {
        problem = failure.message
        isRunning = false
        phase = nil
        task = nil
        droplet?.host?.feedback.play(.failure)
        droplet?.updateActivity()
        finish(throwing: ToolMessage(failure.message))
    }

    private func finish(returning result: SpeedResult) {
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume(returning: result) }
    }

    private func finish(throwing error: Error) {
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume(throwing: error) }
    }

    private func update(_ p: SpeedProgress) {
        guard isRunning else { return }
        if p.phase != phase {
            phase = p.phase
            droplet?.updateActivity()
        }
        fraction = p.fraction
        if let rtt = p.rttMs { idleRttMs = rtt }
        if let ms = p.pingMs {
            lastPing = (Date(), ms)
            if p.phase == .latency { idlePings.append(ms) }
        }
        if let loaded = p.loadedRttMs { loadedRttMs[p.phase] = loaded }
        if let value = p.mbps, p.phase != .latency {
            mbps[p.phase] = value
            // Readings at the phase's very end come as its last streams
            // finish, when the live figure counts fewer of them; they'd draw
            // a cliff that isn't the line slowing.
            let end = p.phase == .download ? 0.55 : 1.0
            if p.fraction < end - 0.0001 { points.append(Point(fraction: p.fraction, mbps: value, phase: p.phase)) }
        }
    }
}

/// The Mac's Wi-Fi link, from CoreWLAN. Rate, signal, noise and band need no
/// Location permission (only the network's name does, which this doesn't
/// read). Off the main actor, since CoreWLAN asks a system service.
enum WiFiReader {
    static func read() async -> WiFiLink? {
        await Task.detached(priority: .utility) { () -> WiFiLink? in
            guard let wifi = CWWiFiClient.shared().interface(), wifi.powerOn() else { return nil }
            let rate = wifi.transmitRate()
            let rssi = wifi.rssiValue()
            let noise = wifi.noiseMeasurement()
            let channel = wifi.wlanChannel()
            let band: String?
            switch channel?.channelBand {
            case .band2GHz?: band = "2.4 GHz"
            case .band5GHz?: band = "5 GHz"
            case .band6GHz?: band = "6 GHz"
            default: band = nil
            }
            guard rate > 0 || rssi != 0 else { return nil }
            return WiFiLink(
                rateMbps: rate > 0 ? rate : nil,
                rssi: rssi != 0 ? rssi : nil,
                noise: noise != 0 ? noise : nil,
                band: band,
                channel: channel.map { $0.channelNumber }
            )
        }.value
    }
}
