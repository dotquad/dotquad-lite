//
//  ShelfWidget.swift
//  DotquadLite
//
//  The My IP widget, on Droppy's own widget layout (the one Pomodoro and
//  System Stats use), so its spacing, type and controls match theirs.
//
//  Alone on the shelf, public on the left and this Mac's side on the right:
//
//      My IP                                       ⎘  ⌕  ↗
//      203.0.113.7            ·:·::●:·  │ Wi-Fi    192.168.1.23 ⎘
//      🇳🇱 Amsterdam  [VPN]    ·::·:·:·  │ Router    192.168.1.1
//      M247 Europe · AS9009    ·:  ·:    │ DNS         1.1.1.1 +1
//
//  The map is the world in dots with a pin where the IP appears, in the
//  status color.
//
//  Beside another widget: the IP, the VPN dot and the local IP.
//
//  The local half is read from the Mac and sends nothing, so it shows
//  before the user turns lookups on.
//

import SwiftUI
@_weakLinked import DroppyKit

/// The widget's content heights: Droppy adds its own insets.
private enum MyIPSize {
    static let singleWidth: CGFloat = 560
    static let singleHeight: CGFloat = 112
    static let splitWidth: CGFloat = 210
    static let splitHeight: CGFloat = 76
}

extension DotquadLiteDroplet: ShelfWidgetCompositionProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: "my-ip",
                title: "My IP",
                systemImage: "network",
                layoutTraits: ShelfWidgetLayoutTraits(
                    single: ShelfWidgetModeSize(width: MyIPSize.singleWidth, contentHeight: MyIPSize.singleHeight),
                    split: ShelfWidgetModeSize(width: MyIPSize.splitWidth, contentHeight: MyIPSize.splitHeight),
                    header: .standard
                ),
                searchKeywords: ["ip", "public ip", "local ip", "router", "dns", "vpn", "location", "network", "asn", "dotquad"]
            ),
            lookUpDescriptor,
            speedDescriptor,
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        if id == Self.lookUpWidgetID { return AnyView(LookUpWidget(droplet: self)) }
        if id == Self.speedWidgetID { return AnyView(SpeedWidget(droplet: self, isPreview: layout.isPreview)) }
        return AnyView(MyIPWidget(droplet: self, isPreview: layout.isPreview))
    }
}

private struct MyIPWidget: View {
    @ObservedObject var droplet: DotquadLiteDroplet
    let isPreview: Bool
    @Environment(\.dropletWidgetLayout) private var layout
    @State private var isCountedVisible = false

    private var metrics: DroppyWidgetMetrics { layout?.metrics ?? .single }
    private var isSplit: Bool { layout?.isSplit ?? false }
    /// The map's height: a little over half the content, so it sits between
    /// the header and the card's bottom with room to breathe.
    private var mapHeight: CGFloat { (layout?.contentSize.height ?? MyIPSize.singleHeight) * 0.56 }

    var body: some View {
        ShelfWidgetScaffold("My IP", systemImage: "network") {
            if isSplit {
                CopyButton(droplet: droplet, target: shownResult == nil ? .localIP : .publicIP)
            } else {
                CopyButton(droplet: droplet, target: .publicIP)
                Button {
                    droplet.openLookUp()
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("Look up an IP, domain or link on dotquad.app")
                .accessibilityLabel("Look Up")
                Button {
                    droplet.openOnWebsite()
                } label: {
                    Image(systemName: "arrow.up.right")
                }
                .help("Open on dotquad.app")
                .accessibilityLabel("Open on dotquad.app")
            }
        } content: {
            DropletWidgetComposition {
                single
            } split: {
                split
            }
        }
        .onAppear { syncVisibility(true) }
        .onDisappear { syncVisibility(false) }
    }

    /// Previews never fetch: only a widget someone is looking at does.
    private func syncVisibility(_ mounted: Bool) {
        let active = mounted && !isPreview
        guard active != isCountedVisible else { return }
        isCountedVisible = active
        if active { droplet.viewDidAppear() } else { droplet.viewDidDisappear() }
    }

    /// The answer, when lookups are on and there is one.
    private var shownResult: LiteMe? {
        droplet.lookupsOn ? droplet.result : nil
    }

    // MARK: Alone

    /// Whether the card is much taller than the shelf's, as a large Command
    /// Center card is. Then the map goes on top, the public IP under it and
    /// this Mac's side under that, each at full width.
    private var isTall: Bool {
        (layout?.contentSize.height ?? 0) > MyIPSize.singleHeight * 1.5
    }

    @ViewBuilder
    private var single: some View {
        if isTall { tall } else { wide }
    }

    private var tall: some View {
        let size = layout?.contentSize ?? CGSize(width: MyIPSize.singleWidth, height: MyIPSize.singleHeight * 2)
        let aspect = CGFloat(WorldDots.rows.count) / CGFloat(WorldDots.columns)
        let mapH = min(size.height * 0.36, size.width * aspect)
        return VStack(alignment: .leading, spacing: DroppySpacing.md) {
            DotMap(
                me: shownResult,
                ink: layout?.foreground ?? AdaptiveColors.notchSurfacePrimaryText,
                inkOpacity: shownResult == nil ? 0.14 : 0.26,
                tunnel: droplet.tunnelOn
            )
            .frame(width: mapH / aspect, height: mapH)
            .frame(maxWidth: .infinity)
            publicColumn
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle()
                .fill(AdaptiveColors.notchSurfaceTertiaryText.opacity(0.35))
                .frame(height: 1)
            localColumn
                .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private var wide: some View {
        HStack(alignment: .center, spacing: DroppySpacing.md) {
            publicColumn
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            // Until lookups are on the map has nothing to show, and the
            // notice and its button need the room.
            if droplet.lookupsOn {
                DotMap(
                    me: shownResult,
                    ink: layout?.foreground ?? AdaptiveColors.notchSurfacePrimaryText,
                    inkOpacity: shownResult == nil ? 0.14 : 0.26,
                    tunnel: droplet.tunnelOn
                )
                .frame(width: mapHeight * CGFloat(WorldDots.columns) / CGFloat(WorldDots.rows.count), height: mapHeight)
            }
            Rectangle()
                .fill(AdaptiveColors.notchSurfaceTertiaryText.opacity(0.35))
                .frame(width: 1)
                .padding(.vertical, 4)
            localColumn
                .frame(width: (layout?.contentSize.width ?? MyIPSize.singleWidth) * 0.36)
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private var publicColumn: some View {
        if !droplet.lookupsOn {
            VStack(alignment: .leading, spacing: DroppySpacing.sm) {
                Text(LiteText.consentNotice)
                    .droppyWidgetText(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Turn On") { droplet.setLookupsOn(true) }
                    .buttonStyle(DroppyWashButtonStyle(tone: .accent(LiteColor.signal), size: 28))
            }
        } else {
            publicText
        }
    }

    @ViewBuilder
    private var publicText: some View {
        if !droplet.networkGranted {
            caption("Droppy has network access switched off for Dotquad Lite.")
        } else if let me = droplet.result {
            VStack(alignment: .leading, spacing: 3) {
                IPFigure(text: me.ip, size: metrics.figureTextSize)
                HStack(spacing: DroppySpacing.xsm) {
                    if let place = LiteText.place(me) {
                        let flag = LiteText.flag(me.country)
                        ViewThatFits(in: .horizontal) {
                            placeText([flag, place])
                            placeText([flag, LiteText.shortPlace(me)])
                            Text(LiteText.shortPlace(me) ?? "").droppyWidgetText(.secondary).lineLimit(1)
                        }
                        .help("\(place). \(LiteText.locationTooltip)")
                    }
                    StatusChip(me: me, tunnel: droplet.tunnelOn, size: metrics.captionTextSize)
                }
                if let line = droplet.staleNote ?? LiteText.network(me) {
                    Text(line)
                        .droppyWidgetText(.caption)
                        .lineLimit(1)
                        .help(droplet.lastError?.message ?? "")
                }
            }
        } else if let error = droplet.lastError {
            VStack(alignment: .leading, spacing: DroppySpacing.sm) {
                caption(error.message)
                Button("Try Again", systemImage: "arrow.clockwise") { droplet.retry() }
                    .buttonStyle(DroppyWashButtonStyle(tone: .neutral, size: 28))
                    .disabled(!droplet.canRetry)
            }
        } else {
            caption("Looking up your IP…")
        }
    }

    private func placeText(_ parts: [String?]) -> some View {
        Text(parts.compactMap { $0 }.joined(separator: " "))
            .droppyWidgetText(.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .droppyWidgetText(.secondary)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var localColumn: some View {
        if let local = droplet.localNetwork {
            VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                HStack(spacing: DroppySpacing.xsm) {
                    ShelfWidgetValueRow(local.kind ?? local.interface, value: local.address ?? "No address", systemImage: local.symbol)
                        .help(local.interfaceLabel)
                    CopyButton(droplet: droplet, target: .localIP, diameter: 20)
                        // Taller than the row: keep the three rows even.
                        .padding(.vertical, -3)
                }
                ShelfWidgetValueRow("Router", value: local.router ?? "None", systemImage: "wifi.router")
                ShelfWidgetValueRow("DNS", value: LiteText.dnsSummary(local.dns) ?? "None", systemImage: "point.3.connected.trianglepath.dotted")
                    .help(local.dns.joined(separator: ", "))
            }
        } else {
            ShelfWidgetValueRow("Network", value: "Offline", systemImage: "wifi.slash")
        }
    }

    // MARK: Beside another widget

    /// Whether a narrow card has far more height than the shelf gives, as a
    /// Command Center card does. Then the map and the place join the IP.
    private var isRoomySplit: Bool {
        (layout?.contentSize.height ?? 0) > MyIPSize.splitHeight * 1.4
    }

    @ViewBuilder
    private var split: some View {
        if isRoomySplit { roomySplit } else { compactSplit }
    }

    private var roomySplit: some View {
        let size = layout?.contentSize ?? CGSize(width: MyIPSize.splitWidth, height: MyIPSize.splitHeight * 2)
        let aspect = CGFloat(WorldDots.rows.count) / CGFloat(WorldDots.columns)
        let mapH = min(size.height * 0.4, size.width * aspect)
        return VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            DotMap(
                me: shownResult,
                ink: layout?.foreground ?? AdaptiveColors.notchSurfacePrimaryText,
                inkOpacity: shownResult == nil ? 0.14 : 0.26,
                tunnel: droplet.tunnelOn
            )
            .frame(width: mapH / aspect, height: mapH)
            .frame(maxWidth: .infinity)
            if let me = shownResult {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: DroppySpacing.xsm) {
                        VPNDot(me: me, tunnel: droplet.tunnelOn)
                        IPFigure(text: me.ip, size: metrics.figureTextSize)
                    }
                    HStack(spacing: DroppySpacing.xsm) {
                        if let place = LiteText.shortPlace(me) {
                            placeText([LiteText.flag(me.country), place])
                        }
                        StatusChip(me: me, tunnel: droplet.tunnelOn, size: metrics.captionTextSize)
                    }
                    if let local = droplet.localNetwork {
                        Text(droplet.staleNote ?? "\(local.kind ?? local.interface) · \(local.address ?? "no address")")
                            .droppyWidgetText(.caption)
                            .lineLimit(1)
                    }
                }
            } else {
                compactSplit
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var compactSplit: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let me = shownResult {
                HStack(spacing: DroppySpacing.xsm) {
                    VPNDot(me: me, tunnel: droplet.tunnelOn)
                    IPFigure(text: me.ip, size: metrics.figureTextSize)
                }
                Text(splitCaption(me))
                    .droppyWidgetText(.caption)
                    .lineLimit(1)
            } else if let address = droplet.localNetwork?.address {
                IPFigure(text: address, size: metrics.figureTextSize)
                Text(droplet.lookupsOn ? "Local IP · \(droplet.lastError?.short ?? "looking up public IP…")" : "Local IP · public IP is off")
                    .droppyWidgetText(.caption)
                    .lineLimit(1)
                    .help(droplet.lookupsOn ? droplet.lastError?.message ?? "" : "")
            } else {
                Text("Offline")
                    .droppyWidgetText(.title)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private func splitCaption(_ me: LiteMe) -> String {
        if let stale = droplet.staleNote { return stale }
        if let local = droplet.localNetwork?.address { return "\(LiteText.chip(me, tunnel: droplet.tunnelOn)) · Local \(local)" }
        return LiteText.chip(me, tunnel: droplet.tunnelOn)
    }
}

/// An address in the readout's type (rounded semibold, monospaced digits),
/// smaller and on two lines when a long IPv6 address needs them.
private struct IPFigure: View {
    let text: String
    let size: CGFloat
    @Environment(\.dropletShelfWidgetTextColor) private var textColor
    @Environment(\.dropletWidgetLayout) private var layout

    private var isLong: Bool { text.count > 21 }

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: isLong ? max(12, size * 0.6) : size, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(textColor ?? layout?.foreground ?? AdaptiveColors.notchSurfacePrimaryText)
            .lineLimit(isLong ? 2 : 1)
            .minimumScaleFactor(isLong ? 0.8 : 0.6)
            .fixedSize(horizontal: false, vertical: isLong)
            .help(isLong ? text : "")
            .contentTransition(.numericText())
            .textSelection(.enabled)
    }
}
