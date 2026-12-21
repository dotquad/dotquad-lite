//
//  SpeedTransport.swift
//  DotquadLite
//
//  The speed test's line to speed.dotquad.app, through URLSession: cached
//  files for downloads and round trips, the Worker for uploads and the
//  location. Downloads are counted as they arrive and thrown away, so four
//  100 MB transfers never sit in memory.
//
//  Before a test, one request to api.dotquad.app for a pass, which the
//  Worker wants with uploads when the daily cap is on. Only the API's own
//  "that's today's tests" stops a test: with the cap off, or the API down,
//  the test runs without a pass, so it never depends on the API.
//

import Foundation

/// Why a test stopped short, in the website's words.
public enum SpeedFailure: Error, Equatable, Sendable {
    /// The Worker's per-minute limit, or the API's daily one, with its words.
    case rateLimited(String?)
    case unreachable
    /// The Worker wants a pass and the API gave none.
    case passRequired
    case badResponse(String)

    public var message: String {
        switch self {
        case .rateLimited(let text?): return text
        case .rateLimited(nil): return "Too many tests from your address. Try again in a minute."
        case .unreachable: return "Couldn't reach the test server. Check your connection and try again."
        case .passRequired: return "The test server refused the upload. Try again in a minute."
        case .badResponse(let text): return text
        }
    }
}

public enum SpeedPass {
    /// Asked once before each test. `/lite/speed` is Lite's own, counted apart
    /// from the website's.
    public static let endpoint = URL(string: "https://api.dotquad.app/lite/speed")!

    /// One session for every pass request, made once and reused, rather than
    /// a new one per test that's never invalidated.
    public static let session = LiteClient.makeSession()

    /// The pass, nil to run without one, or `SpeedFailure.rateLimited` when
    /// the API says this address has run today's tests.
    public static func fetch(userAgent: String, session: URLSession = SpeedPass.session) async throws -> String? {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        return try parse(data: data, status: http.statusCode)
    }

    public static func parse(data: Data, status: Int) throws -> String? {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 429 {
            let error = object?["error"] as? [String: Any]
            throw SpeedFailure.rateLimited((error?["message"] as? String).flatMap { $0.count <= 300 ? $0 : nil })
        }
        guard status == 200, let pass = object?["pass"] as? String,
              pass.count <= 200, pass.hasPrefix("v1.") else { return nil }
        return pass
    }
}

@MainActor
public final class URLSessionSpeedTransport: SpeedTransport {
    public nonisolated static let defaultBase = URL(string: "https://speed.dotquad.app")!

    private let base: URL
    private let session: URLSession
    private let pass: String?
    /// The Worker lets clients without a browser Origin in when they name
    /// themselves Dotquad: "DotquadLite/1.2.0 (speed test)".
    private let userAgent: String
    /// Random bytes, so nothing on the way can compress an upload. Made for
    /// this test and let go with it.
    private let uploadData: Data

    public init(base: URL = URLSessionSpeedTransport.defaultBase, version: String, pass: String?, uploadData: Data) {
        self.base = base
        self.pass = pass
        self.uploadData = uploadData
        userAgent = "DotquadLite/\(version) (speed test)"
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpMaximumConnectionsPerHost = SpeedTest.streams(.download) + 2
        config.timeoutIntervalForRequest = 15
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    deinit { session.invalidateAndCancel() }

    /// Random bytes for the uploads, made off the main actor.
    public nonisolated static func makeUploadData() async -> Data {
        await Task.detached(priority: .userInitiated) {
            var data = Data(count: SpeedTest.maxUpload)
            data.withUnsafeMutableBytes { buffer in
                var generator = SystemRandomNumberGenerator()
                let words = buffer.bindMemory(to: UInt64.self)
                for i in words.indices { words[i] = generator.next() }
            }
            return data
        }.value
    }

    private func request(_ path: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    public func location() async -> SpeedServer? {
        guard let (data, response) = try? await session.data(for: request("meta")), Self.ok(response) else { return nil }
        return SpeedServer.parse(data)
    }

    public func ping() async throws -> Double {
        let timing = Timing()
        let started = Date()
        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request("dl/0.bin"), delegate: timing)
        } catch {
            throw Self.failure(error)
        }
        try Self.check(response, body: nil)
        // The request's own timing (request sent to first byte back), else the wall time.
        if let metric = timing.metrics?.transactionMetrics.last, let sent = metric.requestStartDate,
           let answered = metric.responseStartDate, answered > sent {
            return answered.timeIntervalSince(sent) * 1000
        }
        return Date().timeIntervalSince(started) * 1000
    }

    public func download(_ bytes: Int) async throws -> SpeedTransfer {
        try await download(bytes, moving: nil)
    }

    public func download(_ bytes: Int, moving: @escaping Moving) async throws -> SpeedTransfer {
        try await download(bytes, moving: Optional(moving))
    }

    private func download(_ bytes: Int, moving: Moving?) async throws -> SpeedTransfer {
        let counter = DownloadCounter(moving: moving)
        let task = session.dataTask(with: request("dl/\(SpeedTest.sizeName(bytes)).bin"))
        task.delegate = counter
        let outcome = try await withTaskCancellationHandler {
            try await counter.run(task)
        } onCancel: {
            task.cancel()
        }
        guard outcome.total > 0 else { throw SpeedFailure.badResponse("The test server sent no data.") }
        // The rate leaves out the first chunk: it arrives with the time to the
        // first byte. Not when the rest came in one burst, too quick to time.
        let rate = outcome.total > outcome.first && outcome.end.timeIntervalSince(outcome.firstAt) >= 0.02
            ? SpeedTest.mbps(bytes: outcome.total - outcome.first, ms: outcome.end.timeIntervalSince(outcome.firstAt) * 1000)
            : SpeedTest.mbps(bytes: outcome.total, ms: outcome.end.timeIntervalSince(outcome.start) * 1000)
        return SpeedTransfer(bytes: outcome.total, ms: outcome.end.timeIntervalSince(outcome.start) * 1000, mbps: rate,
                             pieces: outcome.pieces)
    }

    public func upload(_ bytes: Int, idleRttMs: Double) async throws -> SpeedTransfer {
        try await upload(bytes, idleRttMs: idleRttMs, moving: nil)
    }

    public func upload(_ bytes: Int, idleRttMs: Double, moving: @escaping Moving) async throws -> SpeedTransfer {
        try await upload(bytes, idleRttMs: idleRttMs, moving: Optional(moving))
    }

    private func upload(_ bytes: Int, idleRttMs: Double, moving: Moving?) async throws -> SpeedTransfer {
        let body = uploadData.prefix(min(bytes, SpeedTest.maxUpload))
        let started = Date()
        let sent = UploadPieces(moving: moving)
        var upload = request("up", method: "POST")
        // In the address, not a header, as the website sends it: a header
        // would cost the Worker a preflight per upload in a browser.
        if let pass, var parts = upload.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) {
            parts.queryItems = [URLQueryItem(name: "pass", value: pass)]
            upload.url = parts.url
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.upload(for: upload, from: body, delegate: sent)
        } catch {
            throw Self.failure(error)
        }
        try Self.check(response, body: data)
        let wall = Date().timeIntervalSince(started) * 1000
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let got = (answer?["bytes"] as? NSNumber)?.intValue ?? body.count
        let serverMs = (answer?["ms"] as? NSNumber)?.doubleValue ?? 0
        // The Worker times the body itself. If Cloudflare buffered it first,
        // that time is too short, so never use less than this Mac's time
        // minus one idle round trip.
        let ms = max(serverMs, wall - idleRttMs, 1)
        return SpeedTransfer(bytes: got, ms: wall, mbps: SpeedTest.mbps(bytes: got, ms: ms), pieces: sent.finish())
    }

    // MARK: Answers

    private static func ok(_ response: URLResponse) -> Bool {
        ((response as? HTTPURLResponse)?.statusCode).map { (200..<300).contains($0) } ?? false
    }

    nonisolated static func check(_ response: URLResponse, body: Data?) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { return }
        if status == 429 { throw SpeedFailure.rateLimited(nil) }
        if status == 403, let body, String(decoding: body.prefix(200), as: UTF8.self).contains("pass_required") {
            throw SpeedFailure.passRequired
        }
        if !(200..<300).contains(status) {
            throw SpeedFailure.badResponse("The test server answered \(status). Try again in a minute.")
        }
    }

    nonisolated static func failure(_ error: Error) -> Error {
        if (error as? URLError)?.code == .cancelled || error is CancellationError { return CancellationError() }
        if let failure = error as? SpeedFailure { return failure }
        return SpeedFailure.unreachable
    }
}

/// Catches a request's timing.
private final class Timing: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var collected: URLSessionTaskMetrics?

    var metrics: URLSessionTaskMetrics? {
        lock.lock(); defer { lock.unlock() }
        return collected
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock(); defer { lock.unlock() }
        collected = metrics
    }
}

/// Cuts a transfer's progress into pieces of at least `minMs`, for the
/// engine's slices (`SpeedTransfer.pieces`), and hands each one on as it's
/// made. Not thread-safe: its owner locks.
private struct PieceCutter {
    static let minMs = 25.0
    let moving: Moving?
    private(set) var pieces: [SpeedSpan] = []
    private var from: Double?
    private var bytes = 0

    init(moving: Moving?) { self.moving = moving }

    /// Pieces start here, with nothing moved yet.
    mutating func start(at t: Double = SpeedClock.uptimeMs()) {
        from = t
        bytes = 0
    }

    /// `count` more bytes moved by now; `force` closes the piece however short it is.
    mutating func add(_ count: Int, force: Bool = false) -> SpeedSpan? {
        guard let from else { return nil }
        bytes += count
        let now = SpeedClock.uptimeMs()
        guard bytes > 0, force || now - from >= Self.minMs else { return nil }
        let piece = SpeedSpan(start: from, end: now, bytes: bytes)
        pieces.append(piece)
        start(at: now)
        return piece
    }
}

/// Times an upload's body as it goes out, in pieces for the engine's slices.
private final class UploadPieces: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var cutter: PieceCutter
    private var sent: Int64 = 0

    init(moving: Moving?) {
        cutter = PieceCutter(moving: moving)
        super.init()
        cutter.start()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        lock.lock()
        let count = Int(totalBytesSent - sent)
        sent = totalBytesSent
        let piece = cutter.add(count)
        lock.unlock()
        if let piece { cutter.moving?(piece) }
    }

    /// Every piece, once the answer is in.
    func finish() -> [SpeedSpan] {
        lock.lock(); defer { lock.unlock() }
        _ = cutter.add(0, force: true)
        return cutter.pieces
    }
}

/// Counts a download's bytes as they arrive, keeping none of them.
private final class DownloadCounter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Outcome: Sendable {
        var start: Date
        var firstAt: Date
        var end: Date
        var first: Int
        var total: Int
        var pieces: [SpeedSpan]
    }

    private let lock = NSLock()
    private var cutter: PieceCutter

    init(moving: Moving?) { cutter = PieceCutter(moving: moving) }

    private var start = Date()
    private var firstAt: Date?
    private var first = 0
    private var total = 0
    private var status: Int?
    private var continuation: CheckedContinuation<Outcome, Error>?

    func run(_ task: URLSessionDataTask) async throws -> Outcome {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            start = Date()
            lock.unlock()
            task.resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        status = (response as? HTTPURLResponse)?.statusCode
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        var piece: SpeedSpan?
        if total == 0 {
            // The first chunk comes with the time to the first byte: pieces start after it.
            first = data.count
            firstAt = Date()
            cutter.start()
        } else {
            piece = cutter.add(data.count)
        }
        total += data.count
        lock.unlock()
        if let piece { cutter.moving?(piece) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let end = Date()
        _ = cutter.add(0, force: true)
        // Pieces only when the rest took long enough to time, as for the rate.
        let pieces = end.timeIntervalSince(firstAt ?? end) >= 0.02 ? cutter.pieces : []
        let outcome = Outcome(start: start, firstAt: firstAt ?? end, end: end, first: first, total: total, pieces: pieces)
        let status = self.status
        lock.unlock()
        guard let continuation else { return }
        if let error {
            continuation.resume(throwing: URLSessionSpeedTransport.failure(error))
        } else if status == 429 {
            continuation.resume(throwing: SpeedFailure.rateLimited(nil))
        } else if let status, !(200..<300).contains(status) {
            continuation.resume(throwing: SpeedFailure.badResponse("The test server answered \(status). Try again in a minute."))
        } else {
            continuation.resume(returning: outcome)
        }
    }
}
