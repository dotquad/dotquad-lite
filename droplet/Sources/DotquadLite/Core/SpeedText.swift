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
    public var summary: String? {
        guard let rateMbps, rateMbps > 0 else { return band }
        let rate = SpeedText.speed(rateMbps)
        return [ "\(rate.value) \(rate.unit)", band ].compactMap { $0 }.joined(separator: " · ")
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

    /// A few words for the widget's last line.
    public var short: String {
        switch self {
        case .uploadRefused: return "Upload wasn't measured"
        case .bufferbloat(let added): return "Slows a lot when busy: +\(SpeedText.ms(added)) ms"
        case .wifiLimit(let rate):
            let r = SpeedText.speed(rate)
            return "Wi-Fi is likely the limit (\(r.value) \(r.unit) link)"
        case .weakSignal(let rssi): return "Weak Wi-Fi signal (\(SpeedText.dBm(rssi)))"
        case .vpn: return "Measured through your VPN"
        case .verdict(let grade, _): return SpeedText.verdictTitle(grade)
        }
    }

    /// The full sentence, for the tooltip, the HUD and AI apps.
    public var detail: String {
        switch self {
        case .uploadRefused:
            return "The test server didn't take uploads from Dotquad Lite this time, so only download and latency were measured. Try again later, or run the test on dotquad.app."
        case .bufferbloat(let added):
            return SpeedText.verdictText(.poor, added: added)
        case .wifiLimit(let rate):
            let r = SpeedText.speed(rate)
            return "This Mac's Wi-Fi link runs at \(r.value) \(r.unit), and Wi-Fi delivers about half to two thirds of that. Move closer to the router, or use Ethernet, to see what your line can do."
        case .weakSignal(let rssi):
            return "The Wi-Fi signal is \(SpeedText.dBm(rssi)). Below about -70 dBm, Wi-Fi slows down and drops more. Move closer to the router, or away from walls and metal."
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
    /// "94.2" Mbit/s under 10, "412" from 10, "1.24" Gbit/s from 1,000.
    public static func speed(_ mbps: Double, locale: Locale = .current) -> (value: String, unit: String) {
        if mbps >= 1000 { return (number(mbps / 1000, digits: 2, locale: locale), "Gbit/s") }
        return (number(mbps, digits: mbps < 10 ? 1 : 0, locale: locale), "Mbit/s")
    }

    /// "412 Mbit/s".
    public static func speedLine(_ mbps: Double) -> String {
        let s = speed(mbps)
        return "\(s.value) \(s.unit)"
    }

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
        let rose = "Latency rose \(ms(added)) ms while the line was full."
        switch grade {
        case .good: return rose + " Calls and games won't notice."
        case .fair: return rose + " Video calls may stutter while someone else uploads or downloads."
        case .poor:
            return rose + " That's bufferbloat: calls and games lag whenever the line is in use. Turning on SQM (smart queue management) in your router usually fixes it."
        }
    }

    /// Before a test: what it does and the most data it can use.
    public static func intro(caps: SpeedCaps, metered: Bool) -> String {
        metered
            ? "This network is metered. The test moves up to \(bytes(caps.total)), less on a slow line."
            : "About 20 seconds to Cloudflare's nearest location. A fast line moves up to \(bytes(caps.total))."
    }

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
            return "Your \(rtt) latency is quicker than light could cover that distance, so your IP probably appears far from where you are. That's common on VPNs."
        }
        if light < 1 {
            return "At that distance light needs under 1 ms there and back, so your \(rtt) latency is almost all your own connection and network."
        }
        let lightMs = Int(light.rounded())
        return light / rttMs >= 0.5
            ? "Light needs about \(lightMs) ms to go there and back, so distance explains most of your \(rtt) latency."
            : "Light needs about \(lightMs) ms to go there and back, so most of your \(rtt) latency is your own connection and network."
    }

    /// A plain-text copy of the result, as the website's Copy as text.
    public static func text(_ r: SpeedResult, context: SpeedContext? = nil, km: Int? = nil) -> String {
        var lines = [
            "Download: \(speedLine(r.downloadMbps))",
            "Upload: \(r.uploadMbps.map(speedLine) ?? "not measured")",
            "Latency: \(ms(r.rttMs)) ms (jitter \(ms(r.jitterMs)) ms)",
        ]
        if let added = r.addedMs, let grade = r.grade {
            lines.append("Latency under load: +\(ms(added)) ms (\(verdictTitle(grade).lowercased()))")
        }
        if let wifi = context?.wifi?.summary { lines.append("Wi-Fi link: \(wifi)") }
        if context?.onVPN == true { lines.append("Through a VPN") }
        if let server = r.server { lines.append("Measured to \(routeLine(server, km: km))") }
        let stamp = ISO8601DateFormatter().string(from: r.testedAt)
        lines.append("Dotquad Lite, \(stamp)")
        return lines.joined(separator: "\n")
    }

    /// The HUD after a test that finished while the widget was closed.
    public static func hudBody(_ r: SpeedResult, finding: SpeedFinding?) -> String {
        let up = r.uploadMbps.map { ", up \(speedLine($0))" } ?? ""
        let first = "Down \(speedLine(r.downloadMbps))\(up), latency \(ms(r.rttMs)) ms."
        guard let finding else { return first }
        return first + " " + finding.short + "."
    }

    /// "↓ 412 Mbit/s", for the HUD's strip, where there's room for one number.
    public static func compact(_ r: SpeedResult) -> String {
        "\u{2193} \(speedLine(r.downloadMbps))"
    }
}
