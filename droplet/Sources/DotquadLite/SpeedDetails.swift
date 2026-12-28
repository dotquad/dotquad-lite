//
//  SpeedDetails.swift
//  DotquadLite
//
//  The speed test's details: a takeover of the shelf that shows what the
//  widget can only summarise. Opened from the widget's ⓘ button and from the
//  HUD a test shows when it ends with the widget closed.
//
//      Speed Test                                  ⎘  ↗  [Test Again]
//      ↓ 412 Mbit/s   ↑ 38.2 Mbit/s                     12 min ago
//      You ●·· ·· ·· ·· ·· ·· ·· ·· ·· ·· ·· ·· ·· ·· ·· ·· ●  IAD
//      ╱‾‾‾‾╲___╱‾‾‾‾‾‾‾‾‾‾╲___________
//      Slows a lot when busy
//      Latency rose 140 ms while the line was full. That's bufferbloat…
//      ─────────────────────────────────────────────────────────────
//      Latency      12 ms        │ Wi-Fi link   866 Mbit/s · 5 GHz
//      Jitter      1.2 ms        │ Server       IAD · Dulles
//      Under load  +140 ms       │ Data used    1.2 GB
//      Cloudflare IAD in Dulles, United States, about 40 km away. …
//      🔒 Worked out on this Mac and never sent. Gone when Droppy quits.
//
//  The website can't show this result, because it never leaves the Mac, so
//  the notch is the one place the whole of it can be read. The website's own
//  test is a click away (↗) for running one in a browser.
//
//  It asks the host for as little as it can: the widget row steps aside and
//  the shelf doesn't close under the reader, but a click outside or a swipe
//  still closes it.
//
//  ExpandedSurfaceBox (DroppyKit 1.24.0) gives the surface the shelf's
//  widget layout. It's optional API, so Lite keeps kit.minAPI 1.23.0: the
//  module is weak-linked and the box is used only on a host that has it,
//  with a plain frame before that.
//

import SwiftUI
@_weakLinked import DroppyKit

private enum SpeedDetailsSize {
    static let width: CGFloat = 560
    static let height: CGFloat = 360
}

extension DotquadLiteDroplet: ExpandedSurfaceHosting, ExpandedSurfaceProviding {
    static let speedDetailsID: ExpandedSurfaceID = "speed-details"

    public var expandedSurfaceProvider: (any ExpandedSurfaceProviding)? { self }

    public var expandedSurfaces: [ExpandedSurfaceDescriptor] {
        [
            ExpandedSurfaceDescriptor(
                id: Self.speedDetailsID,
                title: "Speed test details",
                systemImage: "gauge.with.dots.needle.67percent",
                suppresses: [.shelfWidgets, .autoCollapse]
            ),
        ]
    }

    public func makeExpandedSurfaceView(_ id: ExpandedSurfaceID, context: ExpandedSurfaceContext) -> AnyView {
        guard id == Self.speedDetailsID else { return AnyView(EmptyView()) }
        let details = SpeedDetails(droplet: self, isPreview: context.isPreview)
        if DroppyKitBuild.apiVersion >= SemanticVersion(1, 24, 0) {
            return AnyView(ExpandedSurfaceBox(context: context) { details })
        }
        return AnyView(
            details
                .frame(width: context.availableSize.width, height: context.availableSize.height, alignment: .topLeading)
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        )
    }

    public func expandedSurfaceSize(_ id: ExpandedSurfaceID, fitting proposal: ExpandedSurfaceSizeProposal) -> CGSize? {
        guard id == Self.speedDetailsID else { return nil }
        return CGSize(
            width: min(proposal.maximumSize.width, max(proposal.standardSize.width, SpeedDetailsSize.width)),
            height: min(proposal.maximumSize.height, SpeedDetailsSize.height)
        )
    }

    /// Opens the details. Falls back to the widget when Droppy refuses.
    func showSpeedDetails() {
        // As DroppyKit's ExpandedSurfaces guide presents one.
        let shown = host?.notchSurface.presentExpandedSurface(
            ExpandedSurfacePresentationRequest(surfaceID: Self.speedDetailsID, opensShelf: true)
        )
        if shown == nil { showSpeedTest() }
    }
}

struct SpeedDetails: View {
    @ObservedObject var droplet: DotquadLiteDroplet
    @ObservedObject var speed: SpeedSession
    let isPreview: Bool
    @Environment(\.dropletWidgetLayout) private var layout
    @State private var isCountedVisible = false
    @State private var copied = false

    init(droplet: DotquadLiteDroplet, isPreview: Bool) {
        self.droplet = droplet
        speed = droplet.speed
        self.isPreview = isPreview
    }

    private var metrics: DroppyWidgetMetrics { layout?.metrics ?? .single }
    private var unit: RateUnit { droplet.speedUnit }
    private var tint: Color { speed.underLoad ? LiteColor.flag : LiteColor.signal }

    var body: some View {
        ShelfWidgetScaffold("Speed Test", systemImage: "gauge.with.dots.needle.67percent") {
            if speed.result != nil && !speed.isRunning {
                copyButton
                Button { droplet.open(HandOff.speedTest) } label: { Image(systemName: "arrow.up.right") }
                    .help("Open the speed test on dotquad.app")
                    .accessibilityLabel("Open on dotquad.app")
            }
            startStop
        } content: {
            VStack(alignment: .leading, spacing: DroppySpacing.md) {
                headline
                SpeedStage(
                    speed: speed,
                    ink: layout?.foreground ?? AdaptiveColors.notchSurfacePrimaryText,
                    youLabel: speed.context?.onVPN == true ? "Your VPN" : "You"
                )
                .frame(height: 72)
                finding
                Rectangle()
                    .fill(AdaptiveColors.notchSurfaceTertiaryText.opacity(0.35))
                    .frame(height: 1)
                numbers
                route
                Label(SpeedText.privacyLine, systemImage: "lock")
                    .droppyWidgetText(.caption)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // Counts as a speed view, so a test that ends here doesn't also show a HUD.
        .onAppear { syncVisibility(true) }
        .onDisappear { syncVisibility(false) }
    }

    private func syncVisibility(_ mounted: Bool) {
        let active = mounted && !isPreview
        guard active != isCountedVisible else { return }
        isCountedVisible = active
        if active { droplet.speedViewDidAppear() } else { droplet.speedViewDidDisappear() }
    }

    // MARK: Controls

    private var startStop: some View {
        let running = speed.isRunning
        let title = running ? "Stop" : speed.result == nil && speed.problem == nil ? "Start Test" : "Test Again"
        let symbol = running ? "stop.fill" : speed.result == nil && speed.problem == nil ? "play.fill" : "arrow.clockwise"
        return Button {
            if running { speed.stop() } else { speed.start() }
        } label: {
            Label(title, systemImage: symbol).lineLimit(1).fixedSize()
        }
        .buttonStyle(DroppyWashButtonStyle(tone: running ? .neutral : .accent(LiteColor.signal)))
        .disabled(isPreview || !droplet.networkGranted)
        .help(droplet.networkGranted ? title : "Droppy has network access switched off for Dotquad Lite.")
        .accessibilityLabel(title)
    }

    private var copyButton: some View {
        Button {
            guard droplet.copySpeedResult() else { return }
            copied = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .disabled(!droplet.copyGranted)
        .help(droplet.copyGranted ? "Copy as text" : "Clipboard access is off for Dotquad Lite in Droppy Settings.")
        .accessibilityLabel(copied ? "Copied" : "Copy as text")
    }

    // MARK: The reading

    /// Download and upload side by side, live or final, and how old the result is.
    private var headline: some View {
        HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.lg) {
            if speed.isRunning {
                figure(phaseSymbol, mbps: speed.phase.flatMap { speed.mbps[$0] }, label: SpeedText.step(speed.phase))
                Spacer(minLength: 0)
                SpeedProgressBar(fraction: speed.fraction, tint: tint)
                    .frame(width: 140)
            } else if let r = speed.result {
                figure("arrow.down", mbps: r.downloadMbps, label: "Download")
                figure("arrow.up", mbps: r.uploadMbps, label: "Upload")
                Spacer(minLength: 0)
                if let at = speed.finishedAt {
                    Text(SpeedText.age(of: at))
                        .droppyWidgetText(.caption)
                        .lineLimit(1)
                        .help("Tested \(at.formatted(date: .abbreviated, time: .shortened))")
                }
            } else {
                Text(speed.problem ?? SpeedText.intro(caps: speed.caps, metered: droplet.pathMetered))
                    .droppyWidgetText(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var phaseSymbol: String? {
        switch speed.phase {
        case .download?: return "arrow.down"
        case .upload?: return "arrow.up"
        default: return nil
        }
    }

    @ViewBuilder
    private func figure(_ symbol: String?, mbps: Double?, label: String) -> some View {
        let reading: (value: String, unit: String) = {
            if speed.isRunning, speed.phase == .latency {
                return (speed.idleRttMs.map { SpeedText.ms($0) } ?? "–", "ms")
            }
            return mbps.map { SpeedText.speed($0, unit: unit) } ?? ("–", "")
        }()
        HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.xsm) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: metrics.captionTextSize + 1, weight: .bold))
                    .foregroundStyle(tint)
            }
            SpeedFigure(text: reading.value, size: metrics.figureTextSize)
            Text(reading.unit).droppyWidgetText(.secondary).lineLimit(1)
        }
        .animation(.snappy, value: reading.value)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(reading.value) \(reading.unit)")
    }

    /// The finding in full, which the widget can only fit a few words of.
    @ViewBuilder
    private var finding: some View {
        if speed.isRunning {
            Text(SpeedText.step(speed.phase))
                .droppyWidgetText(.secondary)
        } else if let finding = speed.finding {
            VStack(alignment: .leading, spacing: 2) {
                Text(speed.onAnotherNetwork ? "Tested on another network" : finding.short(unit))
                    .font(.system(size: metrics.captionTextSize + 1, weight: .semibold))
                    .foregroundStyle(finding.isWarning && !speed.onAnotherNetwork ? LiteColor.flag : AdaptiveColors.notchSurfacePrimaryText)
                Text(speed.onAnotherNetwork
                     ? "The Mac has moved to another network since. Test again to measure this one."
                     : finding.detail(unit))
                    .droppyWidgetText(.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: The numbers

    private var numbers: some View {
        let r = speed.result
        let latency = (r?.rttMs ?? speed.idleRttMs).map { "\(SpeedText.ms($0)) ms" } ?? "–"
        let jitter = (r?.jitterMs ?? speed.liveJitterMs).map { "\(SpeedText.ms($0)) ms" } ?? "–"
        let added = (r?.addedMs ?? speed.liveAddedMs).map { "+\(SpeedText.ms($0)) ms" } ?? "–"
        let server = (r?.server ?? speed.server).map { $0.city ?? $0.colo }
        return HStack(alignment: .top, spacing: DroppySpacing.lg) {
            VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                ShelfWidgetValueRow("Latency", value: latency, systemImage: "timer")
                    .help(SpeedText.latencyHelp)
                ShelfWidgetValueRow("Jitter", value: jitter, systemImage: "waveform.path")
                    .help(SpeedText.jitterHelp)
                ShelfWidgetValueRow("Latency under load", value: added, systemImage: "chart.line.uptrend.xyaxis")
                    .help(SpeedText.underLoadHelp)
            }
            .frame(maxWidth: .infinity)
            Rectangle()
                .fill(AdaptiveColors.notchSurfaceTertiaryText.opacity(0.35))
                .frame(width: 1)
            VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                ShelfWidgetValueRow("Wi-Fi link", value: speed.context?.wifi?.summary(unit) ?? "–", systemImage: "wifi")
                    .help(SpeedText.wifiHelp)
                ShelfWidgetValueRow("Server", value: server ?? "–", systemImage: "server.rack")
                ShelfWidgetValueRow("Data used", value: r.map { SpeedText.bytes($0.downloadBytes + $0.uploadBytes) } ?? "–", systemImage: "arrow.up.arrow.down")
            }
            .frame(maxWidth: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Whether the finding is something to act on. It gets the room then.
    private var explainsProblem: Bool {
        guard let finding = speed.finding, !speed.onAnotherNetwork else { return false }
        if case .verdict = finding { return false }
        return true
    }

    /// Where it measured to, and what the distance means for the latency:
    /// the second part only when there's no problem to explain above.
    @ViewBuilder
    private var route: some View {
        if let server = speed.result?.server ?? speed.server {
            let note = explainsProblem ? nil : speed.result.flatMap { SpeedText.distanceNote(km: speed.distanceKm, rttMs: $0.rttMs) }
            Text([SpeedText.routeLine(server, km: speed.distanceKm) + ".", note].compactMap { $0 }.joined(separator: " "))
                .droppyWidgetText(.caption)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
