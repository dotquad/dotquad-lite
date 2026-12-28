//
//  IPChange.swift
//  DotquadLite
//
//  Deciding when an address changed, and what the alert says. No DroppyKit,
//  so the tests check every case.
//
//  Only a change between two known answers counts: the first answer after
//  Droppy starts, or after lookups are turned on, is not a change.
//

import Foundation

/// An alert to show, as words. The Droplet shows it as a HUD in the island
/// or as a notification, as the user chose.
public struct IPAlert: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case publicIP = "public-ip"
        case localIP = "local-ip"
        case vpn = "vpn"
        case internet = "internet"
        /// A speed test that finished while its widget was closed.
        case speed = "speed-test"
        /// The test button in Settings: nothing to copy or open.
        case test = "test"
    }

    public let kind: Kind
    public let title: String
    public let body: String
    /// An SF Symbol for the HUD and the notification.
    public let symbol: String
    /// A few words for the HUD's strip, where there's room for little else:
    /// "VPN on", "New IP".
    public let short: String
    /// Whether it's a warning, such as the VPN going off or no internet.
    public let isWarning: Bool
    /// The address the alert is about, for Copy. Nil when it names none, as
    /// a VPN alert does before dotquad.app has answered: then there's no Copy.
    public let address: String?
    /// A network's sign-in page, when the alert asks the user to sign in.
    public let signInPage: URL?
    /// Drawn in Flag amber. The colour is the status, as on the chip and the
    /// map's pin: a VPN is amber and no VPN is teal. Other alerts are amber
    /// when they warn.
    public var isAmber: Bool { kind == .vpn ? !isWarning : isWarning }

    public init(kind: Kind, title: String, body: String, symbol: String, short: String, isWarning: Bool = false,
                address: String? = nil, signInPage: URL? = nil) {
        self.kind = kind
        self.title = title
        self.body = body
        self.symbol = symbol
        self.short = short
        self.isWarning = isWarning
        self.address = address
        self.signInPage = signInPage
    }

    static func vpnOn(_ body: String, address: String? = nil) -> IPAlert {
        IPAlert(kind: .vpn, title: "VPN is on", body: body, symbol: "lock.shield", short: "VPN on", address: address)
    }

    static func vpnOff(_ body: String, address: String? = nil) -> IPAlert {
        IPAlert(kind: .vpn, title: "VPN is off", body: body, symbol: "lock.open", short: "VPN off", isWarning: true, address: address)
    }
}

public enum IPChange {
    /// The alert for a new public answer, or nil when nothing the user asked
    /// about changed. `ipChanges` and `vpnChanges` are their two switches.
    /// When the VPN turned off or on and the user asked about that, the VPN
    /// is what the alert says: it's the one people care about.
    ///
    /// `vpnAnnounced` is true when the Mac's own tunnel already said the VPN
    /// changed a moment ago, so dotquad.app's flag doesn't say it twice.
    public static func publicAlert(
        old: LiteMe?,
        new: LiteMe,
        ipChanges: Bool = true,
        vpnChanges: Bool = true,
        vpnAnnounced: Bool = false
    ) -> IPAlert? {
        guard let old, old.ip != new.ip || old.vpn != new.vpn || old.relay != new.relay else { return nil }
        let details = [LiteText.shortPlace(new), new.owner].compactMap { $0 }.joined(separator: " · ")
        let move = old.ip == new.ip ? new.ip : "\(old.ip) → \(new.ip)"
        let body = details.isEmpty ? move : "\(move)\n\(details)"

        // A relay such as Cloudflare WARP counts: websites see its address, not this Mac's.
        if vpnChanges, !vpnAnnounced, old.hidesAddress, new.vpn == false, new.relay == nil { return .vpnOff(body, address: new.ip) }
        if vpnChanges, !vpnAnnounced, !old.hidesAddress, new.hidesAddress { return .vpnOn(body, address: new.ip) }
        guard ipChanges, old.ip != new.ip else { return nil }
        return IPAlert(kind: .publicIP, title: "Public IP changed", body: body, symbol: "network", short: "New IP", address: new.ip)
    }

    /// The alert for the Mac starting or stopping sending internet traffic
    /// through a tunnel, or nil. Read from the Mac, so it needs no lookup, and it
    /// works for a VPN dotquad.app doesn't know, such as one you run yourself.
    /// `old` is the last network the Mac was online with.
    public static func tunnelAlert(old: LocalNetwork?, new: LocalNetwork?) -> IPAlert? {
        guard let old, let new, old.isTunnel != new.isTunnel else { return nil }
        if new.isTunnel {
            return .vpnOn("Internet traffic goes through \(new.tunnelName) now.")
        }
        let back = [new.kind, new.address].compactMap { $0 }.joined(separator: " · ")
        return .vpnOff(back.isEmpty ? "Traffic no longer goes through the VPN." : "Back on \(back)")
    }

    /// Whether the Mac moved to another network: another interface, address
    /// or router, a VPN connecting or dropping, or switching servers. The
    /// public IP may have changed with it, so it's worth asking again. A
    /// change of DNS servers alone isn't a move.
    public static func moved(from old: LocalNetwork, to new: LocalNetwork) -> Bool {
        old.interface != new.interface || old.ipv4 != new.ipv4 || old.ipv6 != new.ipv6 || old.router != new.router
            || old.tunnel != new.tunnel || old.tunnelIPv4 != new.tunnelIPv4
    }

    /// The VPN alert with the public IP dotquad.app saw before and after,
    /// once the new answer is in. Unchanged when there's no new answer.
    public static func withPublic(_ alert: IPAlert, before: LiteMe?, after: LiteMe?) -> IPAlert {
        guard let after else { return alert }
        let line: String
        if let before, before.ip == after.ip {
            line = "Public IP still \(after.ip)"
        } else if let before {
            line = "\(before.ip) → \(after.ip)"
        } else {
            line = "Public IP \(after.ip)"
        }
        let details = [LiteText.shortPlace(after), after.owner].compactMap { $0 }.joined(separator: " · ")
        return IPAlert(
            kind: alert.kind,
            title: alert.title,
            body: details.isEmpty ? line : "\(line)\n\(details)",
            symbol: alert.symbol,
            short: alert.short,
            isWarning: alert.isWarning,
            address: after.ip
        )
    }

    /// The alert for a new local address, or nil. Going offline, coming back
    /// with the same address, or a VPN's tunnel taking over the primary
    /// interface isn't a change: the tunnel has its own alert. A tunnel beside
    /// the primary interface, like WARP's, leaves its address alone, so
    /// changes still count.
    public static func localAlert(old: LocalNetwork?, new: LocalNetwork?) -> IPAlert? {
        guard let old, !old.primaryIsTunnel, let before = old.address,
              let new, !new.primaryIsTunnel, let after = new.address, before != after else { return nil }
        let place = new.kind ?? new.interface
        return IPAlert(
            kind: .localIP,
            title: "Local IP changed",
            body: "\(before) → \(after)\n\(place)" + (new.router.map { " · router \($0)" } ?? ""),
            symbol: new.symbol,
            short: "New local IP",
            address: after
        )
    }

    /// What the test button shows, so the user can see alerts work.
    public static let test = IPAlert(
        kind: .test,
        title: "Dotquad Lite alerts work",
        body: "This is how a change of IP or VPN shows.",
        symbol: "checkmark.circle",
        short: "Test"
    )
}
