//
//  MCPTools.swift
//  DotquadLite
//
//  Four tools for AI apps, answered from this Mac. Dotquad's remote MCP
//  server can't answer them: there, "my IP" is the AI app's server, and a
//  speed test would measure the AI app's line, not this one.
//
//  The public IP tools follow the same opt-in and the same 5-minute reuse as
//  the widget. my_local_network reads the Mac and sends nothing.
//  speed_test runs a test from this Mac (about 20 seconds), or hands back
//  one from the last 10 minutes, so a chatty AI app can't run test after test.
//

import Foundation
@_weakLinked import DroppyKit

extension DotquadLiteDroplet: MCPToolProviding {
    /// No arguments: a JSON object with no properties.
    private static let noArguments = #"{"type":"object","properties":{},"additionalProperties":false}"#

    public var mcpTools: [DropletMCPTool] {
        [
            DropletMCPTool(
                name: "my_public_ip",
                title: "My public IP",
                summary: "Returns this Mac's public IP address as dotquad.app sees it: the IP, city and country it appears to be in, the network's ASN and owner, whether it's a VPN or hosting address, and the relay it comes through, such as Cloudflare WARP. Takes no arguments. Needs Dotquad Lite's lookups turned on.",
                inputSchemaJSON: Self.noArguments
            ),
            DropletMCPTool(
                name: "am_i_on_vpn",
                title: "Am I on a VPN",
                summary: "Says whether this Mac is on a VPN, from two checks: whether the Mac sends everything through a VPN's tunnel (read from the Mac, so it catches a VPN you run yourself), and whether dotquad.app knows its public IP as a VPN's (which catches a VPN on the router). Returns vpn (true when either check says so, or the address is a relay's; false; or null when unknown), through_tunnel and tunnel (the tunnel's name, such as Cloudflare WARP or utun4), vpn_address (dotquad.app's answer), relay (such as Cloudflare WARP or iCloud Private Relay, or null), hosting (whether the address is in a hosting range), the network's name and ASN, and a note when the public IP couldn't be checked. A VPN that carries only some traffic doesn't show as a tunnel. Takes no arguments. The tunnel check works with lookups off; the public IP check needs Dotquad Lite's lookups turned on.",
                inputSchemaJSON: Self.noArguments
            ),
            DropletMCPTool(
                name: "speed_test",
                title: "Speed test",
                summary: "Measures this Mac's internet connection to Cloudflare's nearest location: download and upload in Mbit/s, latency and jitter in ms, and how much latency rises while the line is busy (bufferbloat), with a plain-language finding such as a Wi-Fi link that limits the result. Takes about 20 seconds and can move up to 1.3 GB, less on a slow or metered network. Returns the last result instead when one is under 10 minutes old. Takes no arguments. Works with lookups off.",
                inputSchemaJSON: Self.noArguments
            ),
            DropletMCPTool(
                name: "my_local_network",
                title: "My local network",
                summary: "Returns this Mac's side of the network, read from the Mac without sending anything: the interface in use (for example Wi-Fi, en0), its local IPv4 and global IPv6 addresses, the router and the DNS servers. Takes no arguments. Works with lookups off.",
                inputSchemaJSON: Self.noArguments
            ),
        ]
    }

    public func performMCPTool(named name: String, argumentsJSON: String) async throws -> String {
        guard ["my_public_ip", "am_i_on_vpn", "my_local_network", "speed_test"].contains(name) else {
            throw DotquadLiteToolError.unknownTool(String(name.prefix(64)))
        }
        try Self.requireNoArguments(argumentsJSON)
        if name == "speed_test" { return try await speedTestAnswer() }
        if name == "am_i_on_vpn" { return try await vpnAnswer() }
        if name == "my_local_network" {
            await refreshLocalNetworkNow()
            guard let local = localNetwork else { throw ToolMessage("This Mac isn't connected to a network.") }
            return try Self.json([
                "interface": local.interface,
                "interface_kind": local.kind,
                "ipv4": local.ipv4,
                "ipv6": local.ipv6,
                "router": local.router,
                "dns": local.dns,
                "source": "this Mac",
            ])
        }
        let me: LiteMe
        do {
            me = try await currentAnswer()
        } catch let error as LiteError {
            throw ToolMessage(error.message)
        }
        let body: [String: Any?] = [
            "ip": me.ip,
            "city": me.city,
            "country": me.country,
            "country_name": LiteText.countryName(me.country, locale: Locale(identifier: "en_US")),
            "asn": me.asn,
            "owner": me.owner,
            "vpn": me.vpn,
            "relay": me.relay,
            "hosting": me.hosting,
            "source": "dotquad.app",
        ]
        return try Self.json(body)
    }

    /// This Mac's tunnel and dotquad.app's answer for the public IP. The
    /// tunnel is enough on its own, so a failed or switched-off lookup only
    /// adds a note.
    private func vpnAnswer() async throws -> String {
        let local = await refreshLocalNetworkNow()
        let tunnel = local?.isTunnel == true
        var me: LiteMe?
        var note: String?
        do {
            me = try await currentAnswer()
        } catch let error as LiteError {
            note = error.message
        } catch {
            note = (error as? LocalizedError)?.errorDescription ?? "The public IP couldn't be checked."
        }
        return try Self.json([
            "vpn": tunnel || me?.hidesAddress == true ? true : me?.vpn,
            "through_tunnel": tunnel,
            "tunnel": tunnel ? local?.tunnelName : nil,
            "vpn_address": me?.vpn,
            "relay": me?.relay,
            "hosting": me?.hosting,
            "network": me?.owner,
            "asn": me?.asn,
            "note": note,
            "source": me == nil ? "this Mac" : "this Mac and dotquad.app",
        ])
    }

    /// A result under 10 minutes old, or a new test.
    private func speedTestAnswer() async throws -> String {
        guard networkGranted else { throw DotquadLiteToolError.networkRefused }
        let result: SpeedResult
        if !speed.isRunning, let last = speed.result, Date().timeIntervalSince(last.testedAt) < 600 {
            result = last
        } else {
            result = try await speed.runForTool()
        }
        let context = speed.context
        let finding = speed.finding
        var body: [String: Any?] = [
            "download_mbps": result.downloadMbps,
            "upload_mbps": result.uploadMbps,
            "latency_ms": result.rttMs,
            "jitter_ms": result.jitterMs,
            "latency_downloading_ms": result.loadedDownloadMs,
            "latency_uploading_ms": result.loadedUploadMs,
            "latency_added_under_load_ms": result.addedMs,
            "under_load_grade": result.grade?.rawValue,
            "finding": finding?.detail,
            "server": result.server.map { SpeedText.routeLine($0, km: speed.distanceKm) },
            "data_used_mb": (result.downloadBytes + result.uploadBytes) / 1_000_000,
            "tested_at": ISO8601DateFormatter().string(from: result.testedAt),
            "interface": context?.interfaceKind,
            "through_vpn": context?.onVPN,
            "metered_network": context?.metered,
            "source": "this Mac, to speed.dotquad.app",
        ]
        if let wifi = context?.wifi {
            body["wifi_link_mbps"] = wifi.rateMbps
            body["wifi_signal_dbm"] = wifi.rssi
            body["wifi_band"] = wifi.band
        }
        return try Self.json(body)
    }

    private static func json(_ body: [String: Any?]) throws -> String {
        let object = body.mapValues { $0 ?? NSNull() }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    /// Arguments come from a model and are untrusted: accept only `{}`.
    private static func requireNoArguments(_ json: String) throws {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" { return }
        guard trimmed.utf8.count <= 4096,
              let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)),
              let dictionary = object as? [String: Any],
              dictionary.isEmpty
        else { throw DotquadLiteToolError.unexpectedArguments }
    }
}

/// An error whose text is the whole message the AI app sees.
struct ToolMessage: Error, CustomStringConvertible, LocalizedError {
    let description: String
    init(_ text: String) { description = text }
    var errorDescription: String? { description }
}

extension DotquadLiteToolError: LocalizedError {
    var errorDescription: String? { description }
}
