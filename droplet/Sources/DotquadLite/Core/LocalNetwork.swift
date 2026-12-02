//
//  LocalNetwork.swift
//  DotquadLite
//
//  This Mac's side of the network: the interface it's using, its local
//  addresses, the router and the DNS servers. Read from the Mac itself, so
//  nothing is sent and no consent is needed.
//
//  The primary interface, the router and the DNS servers come from the
//  System Configuration store (what System Settings, Network shows); the
//  addresses from getifaddrs. Which interface carries internet traffic comes
//  from the kernel's route lookup, by connecting a UDP socket to a public
//  address, which sends nothing.
//

import Foundation
import SystemConfiguration

/// The network this Mac is on, as the Mac sees it.
public struct LocalNetwork: Codable, Equatable, Sendable {
    /// The BSD name, for example "en0".
    public let interface: String
    /// What System Settings calls it, for example "Wi-Fi" or "Ethernet".
    public let kind: String?
    public let ipv4: String?
    /// A global IPv6 address, when the network gives one. Never link-local.
    public let ipv6: String?
    public let router: String?
    public let dns: [String]
    /// The tunnel that carries internet traffic when it isn't the primary
    /// interface, for example "utun3" for Cloudflare WARP, which routes
    /// through its tunnel without becoming the primary interface.
    public let tunnel: String?
    /// The tunnel's own IPv4 address, which names some VPNs.
    public let tunnelIPv4: String?

    public init(
        interface: String, kind: String?, ipv4: String?, ipv6: String?, router: String?, dns: [String],
        tunnel: String? = nil, tunnelIPv4: String? = nil
    ) {
        self.interface = interface
        self.kind = kind
        self.ipv4 = ipv4
        self.ipv6 = ipv6
        self.router = router
        self.dns = dns
        self.tunnel = tunnel
        self.tunnelIPv4 = tunnelIPv4
    }

    /// The local address to show and copy: IPv4 first.
    public var address: String? { ipv4 ?? ipv6 }

    /// Whether the Mac sends internet traffic through a tunnel: the primary
    /// interface is a VPN's (utun, ipsec, ppp), or a VPN routes the internet
    /// through its own tunnel beside it, as Cloudflare WARP does. A VPN that
    /// only carries its own network's traffic, such as a work VPN or
    /// Tailscale without an exit node, doesn't count.
    public var isTunnel: Bool { primaryIsTunnel || tunnel != nil }

    /// Whether the primary interface itself is a tunnel, so its address is
    /// the tunnel's and not the network's.
    public var primaryIsTunnel: Bool { Self.isTunnel(interface) }

    /// The tunnel to name in an alert: "Cloudflare WARP" when it's WARP's,
    /// otherwise its BSD name.
    public var tunnelName: String {
        if tunnelIPv4 == Self.warpIPv4 { return "Cloudflare WARP" }
        return tunnel ?? interface
    }

    /// The address Cloudflare WARP gives its tunnel unless an organization
    /// sets its own.
    static let warpIPv4 = "172.16.0.2"

    /// Whether a BSD name is a tunnel's.
    public static func isTunnel(_ bsd: String) -> Bool {
        ["utun", "ipsec", "ppp", "tun", "tap", "wg"].contains { bsd.hasPrefix($0) }
    }

    /// An SF Symbol for the interface.
    public var symbol: String {
        switch kind?.lowercased() {
        case let k? where k.contains("wi-fi") || k.contains("wifi") || k.contains("airport"): return "wifi"
        case let k? where k.contains("ethernet") || k.contains("thunderbolt") || k.contains("usb"): return "cable.connector"
        case let k? where k.contains("iphone"): return "iphone"
        case "vpn": return "lock.shield"
        default: return "network"
        }
    }

    /// "Wi-Fi · en0", or the BSD name alone.
    public var interfaceLabel: String {
        guard let kind, !kind.isEmpty else { return interface }
        return "\(kind) · \(interface)"
    }
}

// MARK: - Reading

/// Where the reads run: System Configuration and getifaddrs can block, and
/// Droppy's main thread is the notch's.
private let readQueue = DispatchQueue(label: "app.dotquad.lite.local-network", qos: .utility)

public extension LocalNetwork {
    /// `read()` on a queue of its own, never the caller's thread. For the
    /// Droplet, which runs on the main actor.
    static func readInBackground() async -> LocalNetwork? {
        await withCheckedContinuation { continuation in
            readQueue.async { continuation.resume(returning: read()) }
        }
    }

    /// The network on the primary interface, or nil when the Mac is offline.
    /// Blocking: call `readInBackground()` from the main actor.
    static func read() -> LocalNetwork? {
        let store = SCDynamicStoreCreate(nil, "app.dotquad.lite" as CFString, nil, nil)
        let ipv4State = store.flatMap { SCDynamicStoreCopyValue($0, "State:/Network/Global/IPv4" as CFString) } as? [String: Any]
        let ipv6State = store.flatMap { SCDynamicStoreCopyValue($0, "State:/Network/Global/IPv6" as CFString) } as? [String: Any]
        let dnsState = store.flatMap { SCDynamicStoreCopyValue($0, "State:/Network/Global/DNS" as CFString) } as? [String: Any]

        guard let primary = (ipv4State?["PrimaryInterface"] ?? ipv6State?["PrimaryInterface"]) as? String else {
            return nil
        }
        let all = interfaceAddresses()
        let addresses = all[primary] ?? []
        let tunnel = isTunnel(primary) ? nil : internetTunnel(all)
        return LocalNetwork(
            interface: primary,
            kind: interfaceKinds()[primary] ?? (isTunnel(primary) ? "VPN" : nil),
            ipv4: pickIPv4(addresses),
            ipv6: pickIPv6(addresses),
            router: (ipv4State?["Router"] as? String) ?? (ipv6State?["Router"] as? String).flatMap(Self.usefulIPv6),
            dns: (dnsState?["ServerAddresses"] as? [String] ?? []).filter { !$0.isEmpty },
            tunnel: tunnel,
            tunnelIPv4: tunnel.flatMap { all[$0] }.flatMap(pickIPv4)
        )
    }

    /// Public addresses to ask the kernel about. Nothing is sent to them.
    private static let probes = ["8.8.8.8", "2001:4860:4860::8888"]

    /// The tunnel that carries traffic to the internet, if any: the
    /// interface the kernel picks for a public address, when it's a tunnel's.
    private static func internetTunnel(_ addresses: [String: [String]]) -> String? {
        for probe in probes {
            guard let source = sourceAddress(toward: probe) else { continue }
            if let name = owner(of: source, in: addresses), isTunnel(name) { return name }
        }
        return nil
    }

    /// The interface an address belongs to.
    static func owner(of address: String, in addresses: [String: [String]]) -> String? {
        let bare = { (a: String) in a.split(separator: "%", maxSplits: 1).first.map(String.init) ?? a }
        let wanted = bare(address).lowercased()
        return addresses.first { $0.value.contains { bare($0).lowercased() == wanted } }?.key
    }

    /// The local address the kernel would send from to reach `host`.
    /// Connecting a UDP socket only looks up the route; no packet leaves.
    private static func sourceAddress(toward host: String) -> String? {
        var storage = sockaddr_storage()
        let length: socklen_t
        let family: Int32
        if host.contains(":") {
            var sin6 = sockaddr_in6()
            sin6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sin6.sin6_family = sa_family_t(AF_INET6)
            sin6.sin6_port = in_port_t(53).bigEndian
            guard inet_pton(AF_INET6, host, &sin6.sin6_addr) == 1 else { return nil }
            withUnsafeBytes(of: sin6) { raw in
                withUnsafeMutableBytes(of: &storage) { $0.copyMemory(from: raw) }
            }
            length = socklen_t(MemoryLayout<sockaddr_in6>.size)
            family = AF_INET6
        } else {
            var sin = sockaddr_in()
            sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sin.sin_family = sa_family_t(AF_INET)
            sin.sin_port = in_port_t(53).bigEndian
            guard inet_pton(AF_INET, host, &sin.sin_addr) == 1 else { return nil }
            withUnsafeBytes(of: sin) { raw in
                withUnsafeMutableBytes(of: &storage) { $0.copyMemory(from: raw) }
            }
            length = socklen_t(MemoryLayout<sockaddr_in>.size)
            family = AF_INET
        }
        let fd = socket(family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let connected = withUnsafePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
        }
        guard connected == 0 else { return nil }
        var local = sockaddr_storage()
        var localLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let named = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &localLength) }
        }
        guard named == 0 else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let ok = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, localLength, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            }
        }
        return ok == 0 ? String(cString: host) : nil
    }

    /// Every interface's addresses, by BSD name, as strings.
    private static func interfaceAddresses() -> [String: [String]] {
        var result: [String: [String]] = [:]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return result }
        defer { freeifaddrs(head) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let sa = entry.ifa_addr else { continue }
            let family = Int32(sa.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(sa, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            result[name, default: []].append(String(cString: host))
        }
        return result
    }

    /// "Wi-Fi", "Ethernet" and so on, by BSD name.
    private static func interfaceKinds() -> [String: String] {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var result: [String: String] = [:]
        for interface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
            if let name = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? {
                result[bsd] = name
            }
        }
        return result
    }
}

// MARK: - Picking addresses

public extension LocalNetwork {
    /// The first usable IPv4 address: not loopback, not self-assigned.
    static func pickIPv4(_ addresses: [String]) -> String? {
        addresses.first { address in
            guard address.contains("."), !address.contains(":") else { return false }
            return !address.hasPrefix("127.") && !address.hasPrefix("169.254.")
        }
    }

    /// The first global IPv6 address, preferring a stable one over a
    /// temporary one when both are listed (getifaddrs lists the stable first).
    static func pickIPv6(_ addresses: [String]) -> String? {
        addresses.lazy.compactMap(usefulIPv6).first
    }

    /// The address without its zone, or nil for loopback, link-local and
    /// unique-local (fc00::/7) addresses, which say nothing outside the LAN.
    static func usefulIPv6(_ address: String) -> String? {
        guard address.contains(":") else { return nil }
        let bare = String(address.split(separator: "%", maxSplits: 1).first ?? "")
        let lower = bare.lowercased()
        if lower == "::1" || lower == "::" { return nil }
        if lower.hasPrefix("fe8") || lower.hasPrefix("fe9") || lower.hasPrefix("fea") || lower.hasPrefix("feb") { return nil }
        if lower.hasPrefix("fc") || lower.hasPrefix("fd") { return nil }
        return bare
    }
}
