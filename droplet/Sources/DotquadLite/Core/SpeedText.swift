//
//  SpeedText.swift
//  DotquadLite
//
//  What the speed test says: numbers, verdicts, the one-line finding, the
//  copied text and the MCP answer. No DroppyKit, so the tests check it.
//
//  Wording follows the website's speed test: "latency" on the speed test
//  (explained once as the round-trip time), "latency under load", and
//  "bufferbloat" only beside its fix, SQM.
//

import Foundation

/// The Mac's Wi-Fi link while the test ran, read on the Mac with CoreWLAN.
/// Nothing here is sent anywhere.
public struct WiFiLink: Equatable, Sendable, Codable {
    /// The link's transmit rate in Mbit/s: the most this Mac can send over
    /// the air right now. Real throughput is about half to two thirds of it.
    public var rateMbps: Double?
    /// Signal strength in dBm, for example -52.
    public var rssi: Int?
    /// Noise in dBm, for example -92.
    public var noise: Int?
    /// "2.4 GHz", "5 GHz" or "6 GHz".
    public var band: String?
    public var channel: Int?

    public init(rateMbps: Double? = nil, rssi: Int? = nil, noise: Int? = nil, band: String? = nil, channel: Int? = nil) {
        self.rateMbps = rateMbps
        self.rssi = rssi
        self.noise = noise
        self.band = band
        self.channel = channel
    }

    /// Keeps the best of two readings: the rate moves with traffic, and the
    /// highest one seen is what the link can do.
    public func merged(with other: WiFiLink?) -> WiFiLink {
        guard let other else { return self }
        return WiFiLink(
            rateMbps: [rateMbps, other.rateMbps].compactMap { $0 }.max(),
            rssi: [rssi, other.rssi].compactMap { $0 }.max(),
            noise: noise ?? other.noise,
            band: band ?? other.band,
            channel: channel ?? other.channel
        )
    }

    /// Weak at -70 dBm and below, where Wi-Fi starts to slow.
    public var isWeak: Bool { (rssi ?? 0) <= -70 && rssi != nil }

    /// "Good", "Fair" or "Weak", from the signal strength.
    public var signalWord: String? {
        guard let rssi else { return nil }
        if rssi >= -60 { return "Good" }
        if rssi > -70 { return "Fair" }
        return "Weak"
    }

    /// "866 Mbit/s · 5 GHz", the link's row.
    public var summary: String? { summary(.bits) }

    /// The link's row in the chosen unit, so it compares with the download beside it.
    public func summary(_ unit: RateUnit) -> String? {
        guard let rateMbps, rateMbps > 0 else { return band }
        return [SpeedText.speedLine(rateMbps, unit: unit), band].compactMap { $0 }.joined(separator: " · ")
    }
}

/// How speeds are shown. Internet plans are sold in megabits a second;
/// browsers and Finder show downloads in megabytes a second. Eight of the
/// first make one of the second. The engine and AI tools always use Mbit/s.
public enum RateUnit: String, CaseIterable, Sendable {
    case bits
    case bytes

    /// The picker's words.
    public var title: String {
        switch self {
        case .bits: return "Mbit/s"
        case .bytes: return "MB/s"
        }
    }
}

extension LocalNetwork {
    /// The same network as `other`: the same interface, router and tunnel.
    /// Addresses aren't compared, since IPv6 privacy addresses change by the
    /// day on a network that hasn't.
    public func isSameNetwork(as other: LocalNetwork) -> Bool {
        interface == other.interface && router == other.router && tunnel == other.tunnel
    }
}

/// What the Mac knew about its own network while the test ran.
public struct SpeedContext: Equatable, Sendable {
    /// "Wi-Fi", "Ethernet", or nil.
    public var interfaceKind: String?
    /// The Mac sends internet traffic through a tunnel.
    public var throughTunnel: Bool
    /// dotquad.app flags the public IP as a VPN's.
    public var vpnAddress: Bool
    /// macOS marks the network as metered (a Personal Hotspot, say).
    public var metered: Bool
    public var wifi: WiFiLink?

    public init(interfaceKind: String? = nil, throughTunnel: Bool = false, vpnAddress: Bool = false,
                metered: Bool = false, wifi: WiFiLink? = nil) {
        self.interfaceKind = interfaceKind
        self.throughTunnel = throughTunnel
        self.vpnAddress = vpnAddress
        self.metered = metered
        self.wifi = wifi
    }

    public var onVPN: Bool { throughTunnel || vpnAddress }
}

/// The one thing worth saying about a result, most useful first.
public enum SpeedFinding: Equatable, Sendable {
    /// The test server refused the uploads.
    case uploadRefused
    /// Latency rose a lot under load.
    case bufferbloat(addedMs: Double)
    /// The download used most of what the Wi-Fi link can carry.
    case wifiLimit(rateMbps: Double)
    /// The signal is weak.
    case weakSignal(rssi: Int)
    /// The test ran through a VPN.
    case vpn
    /// Nothing wrong: the latency verdict.
    case verdict(SpeedGrade, addedMs: Double)

    /// Wi-Fi gives about half to two thirds of its link rate. A download at
    /// half the rate or more means the Wi-Fi, not the line, is likely the cap.
    public static let wifiShare = 0.5

    public static func best(_ result: SpeedResult, context: SpeedContext) -> SpeedFinding? {
        if result.uploadMbps == nil { return .uploadRefused }
        if result.grade == .poor, let added = result.addedMs { return .bufferbloat(addedMs: added) }
        if let rate = context.wifi?.rateMbps, rate > 0, result.downloadMbps >= rate * wifiShare {
            return .wifiLimit(rateMbps: rate)
        }
        if let wifi = context.wifi, wifi.isWeak, let rssi = wifi.rssi { return .weakSignal(rssi: rssi) }
        if context.onVPN { return .vpn }
        if let grade = result.grade, let added = result.addedMs { return .verdict(grade, addedMs: added) }
        return nil
    }

    /// A few words for the widget's last line, in Mbit/s.
    public var short: String { short(.bits) }

    /// A few words for the widget's last line.
    public func short(_ unit: RateUnit) -> String {
        switch self {
        case .uploadRefused: return "Upload wasn't measured"
        case .bufferbloat(let added): return "Slows a lot when busy: +\(SpeedText.ms(added)) ms"
        case .wifiLimit(let rate): return "Wi-Fi is likely the limit (\(SpeedText.speedLine(rate, unit: unit)) link)"
        case .weakSignal: return "Weak Wi-Fi signal"
        case .vpn: return "Measured through your VPN"
        case .verdict(let grade, _): return SpeedText.verdictTitle(grade)
        }
    }

    /// The full sentence, in Mbit/s, for AI apps.
    public var detail: String { detail(.bits) }

    /// The full sentence, for the details view, the tooltip and the HUD.
    public func detail(_ unit: RateUnit) -> String {
        switch self {
        case .uploadRefused:
            return "The test server didn't take uploads from Dotquad Lite this time, so only download and latency were measured. Try again later, or run the test on dotquad.app."
        case .bufferbloat(let added):
            return SpeedText.verdictText(.poor, added: added)
        case .wifiLimit(let rate):
            return "Your internet may be faster than this. Move closer to the router, or plug in with Ethernet, and test again. The Wi-Fi link runs at \(SpeedText.speedLine(rate, unit: unit)), and Wi-Fi delivers about half to two thirds of that."
        case .weakSignal(let rssi):
            return "Wi-Fi is slower and drops more often here. Move closer to the router, or away from walls and metal. The signal is \(SpeedText.dBm(rssi)); below about \u{2212}70 dBm is weak."
        case .vpn:
            return "Your Mac sends its traffic through a VPN, so this is the speed through the VPN. Turn it off and test again to compare."
        case .verdict(let grade, let added):
            return SpeedText.verdictText(grade, added: added)
        }
    }

    /// Whether it's drawn in Flag amber: something to fix.
    public var isWarning: Bool {
        switch self {
        case .bufferbloat: return true
        default: return false
        }
    }
}

public enum SpeedText {
    /// "94.2" Mbit/s under 10, "412" from 10, "1.24" Gbit/s from 1,000. In
    /// bytes, the same steps: "9.4" MB/s, "51" MB/s, "1.24" GB/s.
    public static func speed(_ mbps: Double, unit: RateUnit = .bits, locale: Locale = .current) -> (value: String, unit: String) {
        let value = unit == .bytes ? mbps / 8 : mbps
        let (small, large) = unit == .bytes ? ("MB/s", "GB/s") : ("Mbit/s", "Gbit/s")
        if value >= 1000 { return (number(value / 1000, digits: 2, locale: locale), large) }
        return (number(value, digits: value < 10 ? 1 : 0, locale: locale), small)
    }

    /// "412 Mbit/s".
    public static func speedLine(_ mbps: Double, unit: RateUnit = .bits) -> String {
        let s = speed(mbps, unit: unit)
        return "\(s.value) \(s.unit)"
    }

    /// How long ago a test ran: "Just now", "12 min ago", "3 hr ago", "2 days ago".
    public static func age(of date: Date, now: Date = Date()) -> String {
        let ago = LiteText.ago(date, now: now)
        return ago == "just now" ? "Just now" : ago
    }

    /// Where the result goes, said once beside it.
    public static let privacyLine =
        "Worked out on this Mac and never sent. Gone when Droppy quits."

    /// "8.4" under 10 ms, "23" from 10.
    public static func ms(_ value: Double, locale: Locale = .current) -> String {
        number(value, digits: value < 10 ? 1 : 0, locale: locale)
    }

    /// "-52 dBm", with a true minus sign.
    public static func dBm(_ value: Int) -> String {
        value < 0 ? "\u{2212}\(-value) dBm" : "\(value) dBm"
    }

    /// "1.2 GB", "340 MB".
    public static func bytes(_ count: Int) -> String {
        if count >= 1_000_000_000 { return number(Double(count) / 1e9, digits: 1, locale: .current) + " GB" }
        return "\(max(1, Int((Double(count) / 1e6).rounded()))) MB"
    }

    static func number(_ value: Double, digits: Int, locale: Locale) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: value)) ?? String(format: "%.\(digits)f", value)
    }

    public static func verdictTitle(_ grade: SpeedGrade) -> String {
        switch grade {
        case .good: return "Stays quick when busy"
        case .fair: return "Slows a little when busy"
        case .poor: return "Slows a lot when busy"
        }
    }

    public static func verdictText(_ grade: SpeedGrade, added: Double) -> String {
        // What it means and one step first; the measurement and its name after.
        let rose = "Latency rose \(ms(added)) ms while the line was full"
        switch grade {
        case .good: return "Calls and games stay smooth while someone is downloading. \(rose)."
        case .fair: return "Video calls may stutter while someone else uploads or downloads. \(rose)."
        case .poor:
            return "Calls and games may freeze while someone is downloading. In your router's settings, look for Smart Queue, SQM or QoS and turn it on. \(rose) (bufferbloat)."
        }
    }

    /// Before a test: how long, the most data it can use, and where the
    /// result goes. Three short lines in the widget; the server is in the
    /// stage's label and tooltip.
    public static func intro(caps: SpeedCaps, metered: Bool) -> String {
        metered
            ? "This network is metered: up to \(bytes(caps.total)). The result stays on this Mac."
            : "About 20 seconds, up to \(bytes(caps.total)). The result stays on this Mac."
    }

    /// What each number means, as the rows' help.
    public static let latencyHelp = "How long data takes to get there and back while the line is quiet. Lower is better: the median of 20 round trips."
    public static let jitterHelp = "How much latency varies from one round trip to the next. High jitter makes calls choppy."
    public static let underLoadHelp = "How much latency rises while the line is full. Under 30 ms is good, over 100 ms is poor."
    public static let wifiHelp = "The speed of the link between this Mac and the router, read from the Mac. Wi-Fi delivers about half to two thirds of it."

    /// The step under the live number.
    public static func step(_ phase: SpeedPhase?) -> String {
        switch phase {
        case .latency?: return "Measuring latency"
        case .download?: return "Downloading"
        case .upload?: return "Uploading"
        case nil: return "Starting"
        }
    }

    /// "Cloudflare IAD in Dulles, United States, about 40 km away".
    public static func routeLine(_ server: SpeedServer, km: Int?) -> String {
        let place = server.place().map { " in \($0)" } ?? ""
        let away = km.map { $0 == 0 ? ", in your area" : ", about \($0.formatted()) km away" } ?? ""
        return "Cloudflare \(server.colo)\(place)\(away)"
    }

    /// What the distance means for the round trip. Light in fibre covers about
    /// 100 km of round trip per millisecond.
    public static let kmPerMs = 100.0

    public static func distanceNote(km: Int?, rttMs: Double) -> String? {
        guard let km, rttMs > 0 else { return nil }
        let rtt = "\(ms(rttMs)) ms"
        let light = Double(km) / kmPerMs
        if light > rttMs * 1.1 && light >= 2 {
            return "That's too far for a latency of \(rtt), so your IP probably appears far from where you are. That's common on VPNs."
        }
        if light < 1 {
            return "It's close, so your \(rtt) latency comes from your own connection and network."
        }
        let lightMs = Int(light.rounded())
        return light / rttMs >= 0.5
            ? "The distance explains most of your \(rtt) latency."
            : "The distance explains about \(lightMs) ms of your \(rtt) latency. The rest is your own connection and network."
    }

    /// A plain-text copy of the result, as the website's Copy as text.
    /// Copies what the widget shows, in the same unit.
    public static func text(_ r: SpeedResult, context: SpeedContext? = nil, km: Int? = nil, unit: RateUnit = .bits) -> String {
        var lines = [
            "Download: \(speedLine(r.downloadMbps, unit: unit))",
            "Upload: \(r.uploadMbps.map { speedLine($0, unit: unit) } ?? "not measured")",
            "Latency: \(ms(r.rttMs)) ms (jitter \(ms(r.jitterMs)) ms)",
        ]
        if let added = r.addedMs, let grade = r.grade {
            lines.append("Latency under load: +\(ms(added)) ms (\(verdictTitle(grade).lowercased()))")
        }
        if let wifi = context?.wifi?.summary(unit) { lines.append("Wi-Fi link: \(wifi)") }
        if context?.onVPN == true { lines.append("Through a VPN") }
        if let server = r.server { lines.append("Measured to \(routeLine(server, km: km))") }
        let stamp = ISO8601DateFormatter().string(from: r.testedAt)
        lines.append("Dotquad Lite, \(stamp)")
        return lines.joined(separator: "\n")
    }

    /// The HUD after a test that finished while the widget was closed.
    public static func hudBody(_ r: SpeedResult, finding: SpeedFinding?, unit: RateUnit = .bits) -> String {
        let up = r.uploadMbps.map { ", up \(speedLine($0, unit: unit))" } ?? ""
        let first = "Down \(speedLine(r.downloadMbps, unit: unit))\(up), latency \(ms(r.rttMs)) ms."
        guard let finding else { return first }
        return first + " " + finding.short(unit) + "."
    }

    /// "↓ 412 Mbit/s", for the HUD's strip, where there's room for one number.
    public static func compact(_ r: SpeedResult, unit: RateUnit = .bits) -> String {
        "\u{2193} \(speedLine(r.downloadMbps, unit: unit))"
    }
}
