//
//  SpeedWidget.swift
//  DotquadLite
//
//  The Speed Test widget, on Droppy's own widget layout, in the My IP
//  widget's three columns: the reading, a stage, and the numbers behind it.
//
//      Speed Test                                   ⎘  ⓘ  [Test Again]
//      ↓ 412 Mbit/s       You ●·· ·· ··●  IAD  │ Latency      12 ms
//      ↑ 38.2 Mbit/s      ╱‾‾‾‾╲___╱‾‾‾‾‾      │ Jitter      1.2 ms
//      Stays quick when busy                   │ Under load   +8 ms
//
//  The stage is the test as it happens, and every motion stands for
//  something measured (the website's live view, kept calm for the Mac):
//
//  - a dot goes out to the server and back for each round trip;
//  - packets stream from the server while downloading and to it while
//    uploading, denser and quicker the faster the line;
//  - the server's halo pulses with the traffic;
//  - under it, speed over time, download solid and upload dashed, on one
//    scale that eases to new peaks;
//  - when latency under load rises more than 100 ms over idle, the route,
//    the packets and the chart turn Flag amber.
//
//  At rest the stage is still. Reduce Motion stills it while a test runs
//  too: the numbers, colours and words carry everything.
//
//  Beside another widget: the live figure, then the result, and one line.
//
//  ⓘ opens the details (SpeedDetails.swift): everything the widget only
//  summarises, with the website's speed test one click further.
//

import SwiftUI
@_weakLinked import DroppyKit

private enum SpeedSize {
    static let singleWidth: CGFloat = 560
    static let singleHeight: CGFloat = 112
    static let splitWidth: CGFloat = 210
    static let splitHeight: CGFloat = 76
}

extension DotquadLiteDroplet {
    static let speedWidgetID: ShelfWidgetID = "speed-test"
    static let speedShortcutID = "speed-test"

    var speedDescriptor: ShelfWidgetDescriptor {
        ShelfWidgetDescriptor(
            id: Self.speedWidgetID,
            title: "Speed Test",
            systemImage: "gauge.with.dots.needle.67percent",
            layoutTraits: ShelfWidgetLayoutTraits(
                single: ShelfWidgetModeSize(width: SpeedSize.singleWidth, contentHeight: SpeedSize.singleHeight),
                split: ShelfWidgetModeSize(width: SpeedSize.splitWidth, contentHeight: SpeedSize.splitHeight),
                header: .standard
            ),
            searchKeywords: [
                "speed", "speed test", "internet speed", "bandwidth", "download", "upload",
                "latency", "jitter", "bufferbloat", "wifi", "mbps", "dotquad",
            ]
        )
    }

    /// Opens the shelf on the speed test. Falls back to the website's when
    /// Droppy refuses.
    func showSpeedTest() {
        guard let host else { return }
        if !host.shelf.open(revealing: Self.speedWidgetID) { open(HandOff.speedTest) }
    }

    /// The shortcut: opens the widget and starts a test. No default keys, so
    /// it never takes one from another app; the user sets it on Droppy's
    /// Shortcuts page. AI apps see it as an action too.
    func registerSpeedShortcut() {
        host?.shortcuts.register(
            id: Self.speedShortcutID,
            title: "Run a speed test",
            defaultShortcut: nil,
            handler: { [weak self] in
                self?.showSpeedTest()
                self?.speed.start()
            }
        )
    }

    /// The end of a test. A success tick, the island hands back, and when no
    /// speed test widget is on screen, the result as a HUD with Copy and Open.
    func speedDidFinish(_ result: SpeedResult) {
        host?.feedback.play(.success)
        updateActivity()
        guard speedViews == 0 else { return }
        let finding = speed.finding
        show(IPAlert(
            kind: .speed,
            title: "Speed test done",
            body: SpeedText.hudBody(result, finding: finding, unit: speedUnit),
            symbol: "gauge.with.dots.needle.67percent",
            short: SpeedText.compact(result, unit: speedUnit),
            isWarning: finding?.isWarning ?? false
        ))
    }

    func speedViewDidAppear() { speedViews += 1 }
    func speedViewDidDisappear() { speedViews = max(0, speedViews - 1) }
}

struct SpeedWidget: View {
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
    private var isSplit: Bool { layout?.isSplit ?? false }
    private var size: CGSize { layout?.contentSize ?? CGSize(width: SpeedSize.singleWidth, height: SpeedSize.singleHeight) }
    private var tint: Color { speed.underLoad ? LiteColor.flag : LiteColor.signal }
    private var unit: RateUnit { droplet.speedUnit }

    var body: some View {
        ShelfWidgetScaffold("Speed Test", systemImage: "gauge.with.dots.needle.67percent") {
            if isSplit {
                startStop(labelled: false)
            } else {
                if speed.result != nil && !speed.isRunning {
                    copyButton
                    Button { droplet.showSpeedDetails() } label: { Image(systemName: "info.circle") }
                        .disabled(isPreview)
                        .help("Show details")
                        .accessibilityLabel("Show details")
                }
                startStop(labelled: true)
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

    private func syncVisibility(_ mounted: Bool) {
        let active = mounted && !isPreview
        guard active != isCountedVisible else { return }
        isCountedVisible = active
        if active { droplet.speedViewDidAppear() } else { droplet.speedViewDidDisappear() }
    }

    // MARK: Controls

    /// Start Test, Stop while it runs, Test Again after. Start is the one
    /// action the widget is for, so it takes the accent.
    @ViewBuilder
    private func startStop(labelled: Bool) -> some View {
        let running = speed.isRunning
        let title = running ? "Stop" : speed.result == nil && speed.problem == nil ? "Start Test" : "Test Again"
        let symbol = running ? "stop.fill" : speed.result == nil && speed.problem == nil ? "play.fill" : "arrow.clockwise"
        let button = Button {
            if running { speed.stop() } else { speed.start() }
        } label: {
            if labelled {
                Label(title, systemImage: symbol).lineLimit(1).fixedSize()
            } else {
                Image(systemName: symbol)
            }
        }
        .disabled(isPreview || !droplet.networkGranted)
        .help(droplet.networkGranted ? title : "Droppy has network access switched off for Dotquad Lite.")
        .accessibilityLabel(title)
        if running {
            button
        } else {
            button.buttonStyle(DroppyWashButtonStyle(tone: .accent(LiteColor.signal)))
        }
    }

    /// Copy as text, morphing to a checkmark for 1.6 s.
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

    // MARK: Alone

    private var isTall: Bool { size.height > SpeedSize.singleHeight * 1.5 }

    @ViewBuilder
    private var single: some View {
        if isTall { tall } else { wide }
    }

    private var wide: some View {
        HStack(alignment: .center, spacing: DroppySpacing.md) {
            readout
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            stage
                .frame(width: size.width * 0.27, height: size.height * 0.62)
            Rectangle()
                .fill(AdaptiveColors.notchSurfaceTertiaryText.opacity(0.35))
                .frame(width: 1)
                .padding(.vertical, 4)
            numbers(extended: false)
                .frame(width: size.width * 0.32)
        }
        .frame(maxHeight: .infinity)
    }

    /// A large Command Center card: the stage on top, then the reading, then
    /// every number, the Wi-Fi link and the server included.
    private var tall: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.md) {
            stage
                .frame(height: min(size.height * 0.26, 80))
            readout
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle()
                .fill(AdaptiveColors.notchSurfaceTertiaryText.opacity(0.35))
                .frame(height: 1)
            // The Wi-Fi link, the server and the data used when they fit.
            ViewThatFits(in: .vertical) {
                numbers(extended: true)
                numbers(extended: false)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private var stage: some View {
        SpeedStage(
            speed: speed,
            ink: layout?.foreground ?? AdaptiveColors.notchSurfacePrimaryText,
            youLabel: speed.context?.onVPN == true ? "Your VPN" : "You"
        )
        .help(stageHelp)
    }

    private var stageHelp: String {
        guard let server = speed.result?.server ?? speed.server else {
            return "Measured between this Mac and Cloudflare's nearest location, at speed.dotquad.app."
        }
        var lines = [SpeedText.routeLine(server, km: speed.distanceKm)]
        if let result = speed.result, let note = SpeedText.distanceNote(km: speed.distanceKm, rttMs: result.rttMs) {
            lines.append(note)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: The reading

    @ViewBuilder
    private var readout: some View {
        if speed.isRunning {
            live
        } else if let result = speed.result {
            done(result)
        } else if let problem = speed.problem {
            caption(problem)
        } else if !droplet.networkGranted {
            caption("Droppy has network access switched off for Dotquad Lite.")
        } else {
            caption(SpeedText.intro(caps: speed.caps, metered: droplet.pathMetered))
        }
    }

    /// The step's big live number, easing to each reading, and the progress.
    private var live: some View {
        VStack(alignment: .leading, spacing: 3) {
            liveFigure
            Text(SpeedText.step(speed.phase))
                .droppyWidgetText(.caption)
                .lineLimit(1)
            SpeedProgressBar(fraction: speed.fraction, tint: tint)
                .frame(maxWidth: 180)
        }
    }

    private var liveFigure: some View {
        let reading: (value: String, unit: String)
        switch speed.phase {
        case .download?, .upload?:
            let mbps = speed.phase.flatMap { speed.mbps[$0] } ?? 0
            reading = SpeedText.speed(mbps, unit: unit)
        case .latency?:
            reading = (speed.idleRttMs.map { SpeedText.ms($0) } ?? "–", "ms")
        case nil:
            reading = ("–", "")
        }
        return HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.xsm) {
            if speed.phase == .download || speed.phase == .upload {
                Image(systemName: speed.phase == .download ? "arrow.down" : "arrow.up")
                    .font(.system(size: metrics.captionTextSize + 1, weight: .bold))
                    .foregroundStyle(tint)
            }
            SpeedFigure(text: reading.value, size: metrics.figureTextSize)
            Text(reading.unit)
                .droppyWidgetText(.secondary)
                .lineLimit(1)
        }
        .animation(.snappy, value: reading.value)
    }

    private func done(_ result: SpeedResult) -> some View {
        let down = SpeedText.speed(result.downloadMbps, unit: unit)
        let up = result.uploadMbps.map { SpeedText.speed($0, unit: unit) }
        let finding = speed.finding
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.xsm) {
                Image(systemName: "arrow.down")
                    .font(.system(size: metrics.captionTextSize + 1, weight: .bold))
                    .foregroundStyle(LiteColor.signal)
                SpeedFigure(text: down.value, size: metrics.figureTextSize)
                Text(down.unit).droppyWidgetText(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Download \(down.value) \(down.unit)")
            HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.xsm) {
                Image(systemName: "arrow.up")
                    .font(.system(size: metrics.captionTextSize + 1, weight: .bold))
                    .foregroundStyle(LiteColor.signal.opacity(0.75))
                Text(verbatim: up.map { "\($0.value) \($0.unit)" } ?? "–")
                    .droppyWidgetText(.title)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(up.map { "Upload \($0.value) \($0.unit)" } ?? "Upload not measured")
            // A result from another network no longer describes this line:
            // say so before anything about it.
            if speed.onAnotherNetwork {
                Text("Tested on another network")
                    .font(.system(size: metrics.captionTextSize, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .help(ageHelp)
            } else if let finding {
                Text(finding.short(unit))
                    .font(.system(size: metrics.captionTextSize, weight: .medium))
                    .foregroundStyle(finding.isWarning ? LiteColor.flag : AdaptiveColors.notchSurfaceSecondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .help(finding.detail(unit))
            }
        }
    }

    private var ageHelp: String {
        let age = speed.finishedAt.map { "Tested \(SpeedText.age(of: $0).lowercased()). " } ?? ""
        return age + "The Mac has moved to another network since. Test again to measure this one."
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .droppyWidgetText(.secondary)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The numbers

    /// Latency, jitter and latency under load, filling in as they're measured.
    /// The tall card adds the Wi-Fi link, the server and the data moved.
    @ViewBuilder
    private func numbers(extended: Bool) -> some View {
        let r = speed.result
        let latency = (r?.rttMs ?? speed.idleRttMs).map { "\(SpeedText.ms($0)) ms" } ?? "–"
        let jitter = (r?.jitterMs ?? speed.liveJitterMs).map { "\(SpeedText.ms($0)) ms" } ?? "–"
        let added = (r?.addedMs ?? speed.liveAddedMs).map { "+\(SpeedText.ms($0)) ms" } ?? "–"
        VStack(alignment: .leading, spacing: metrics.rowSpacing) {
            ShelfWidgetValueRow("Latency", value: latency, systemImage: "timer")
                .help("Latency (the round-trip time) while the line is idle: the median of 20 round trips.")
            ShelfWidgetValueRow("Jitter", value: jitter, systemImage: "waveform.path")
                .help("How much latency varies from one round trip to the next.")
            ShelfWidgetValueRow("Under load", value: added, systemImage: "chart.line.uptrend.xyaxis")
                .help(underLoadHelp)
            if extended {
                if let wifi = speed.context?.wifi, let summary = wifi.summary(unit) {
                    ShelfWidgetValueRow("Wi-Fi link", value: summary, systemImage: "wifi")
                        .help(wifiHelp(wifi))
                }
                if let server = speed.result?.server ?? speed.server {
                    ShelfWidgetValueRow("Server", value: [server.colo, server.city].compactMap { $0 }.joined(separator: " · "), systemImage: "server.rack")
                }
                if let r {
                    ShelfWidgetValueRow("Data used", value: SpeedText.bytes(r.downloadBytes + r.uploadBytes), systemImage: "arrow.up.arrow.down")
                }
            }
        }
    }

    private var underLoadHelp: String {
        if let r = speed.result, let grade = r.grade, let added = r.addedMs {
            return SpeedText.verdictText(grade, added: added)
        }
        return "How much latency rises while the line is full. Under 30 ms is good, over 100 ms is poor."
    }

    private func wifiHelp(_ wifi: WiFiLink) -> String {
        var parts = ["This Mac's Wi-Fi link rate, read from the Mac. Wi-Fi delivers about half to two thirds of it."]
        if let rssi = wifi.rssi, let word = wifi.signalWord { parts.append("Signal \(SpeedText.dBm(rssi)) (\(word.lowercased())).") }
        if let channel = wifi.channel { parts.append("Channel \(channel).") }
        return parts.joined(separator: " ")
    }

    // MARK: Beside another widget

    private var isRoomySplit: Bool { size.height > SpeedSize.splitHeight * 1.4 }

    @ViewBuilder
    private var split: some View {
        if isRoomySplit {
            VStack(alignment: .leading, spacing: DroppySpacing.sm) {
                stage
                    .frame(height: min(size.height * 0.4, 72))
                compactSplit
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            compactSplit
        }
    }

    private var compactSplit: some View {
        VStack(alignment: .leading, spacing: 2) {
            if speed.isRunning {
                liveFigure
                Text(SpeedText.step(speed.phase))
                    .droppyWidgetText(.caption)
                    .lineLimit(1)
                SpeedProgressBar(fraction: speed.fraction, tint: tint)
            } else if let r = speed.result {
                let down = SpeedText.speed(r.downloadMbps, unit: unit)
                HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.xsm) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: metrics.captionTextSize, weight: .bold))
                        .foregroundStyle(LiteColor.signal)
                    SpeedFigure(text: down.value, size: metrics.figureTextSize)
                    Text(down.unit).droppyWidgetText(.caption).lineLimit(1)
                }
                Text("\u{2191} \(r.uploadMbps.map { SpeedText.speedLine($0, unit: unit) } ?? "–") · \(SpeedText.ms(r.rttMs)) ms")
                    .droppyWidgetText(.caption)
                    .lineLimit(1)
            } else {
                Text(speed.problem == nil ? "Not run yet" : "Didn't finish")
                    .droppyWidgetText(.title)
                Text(speed.problem ?? "Download, upload and latency")
                    .droppyWidgetText(.caption)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

/// A speed in the readout's type: rounded semibold, monospaced digits, rolling
/// to each new value.
struct SpeedFigure: View {
    let text: String
    let size: CGFloat
    @Environment(\.dropletShelfWidgetTextColor) private var textColor
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(textColor ?? layout?.foreground ?? AdaptiveColors.notchSurfacePrimaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
    }
}

/// A thin progress line across the whole test, in the status colour.
struct SpeedProgressBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AdaptiveColors.notchSurfaceTertiaryText.opacity(0.3))
                Capsule().fill(tint)
                    .frame(width: max(3, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 3)
        .animation(.easeOut(duration: 0.25), value: fraction)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

// MARK: - The stage

/// The route and the chart. Drawn every frame while a test runs and the
/// widget is on screen (DroppyWidgetTimeline pauses on a closed shelf), and
/// once at rest.
struct SpeedStage: View {
    @ObservedObject var speed: SpeedSession
    let ink: Color
    let youLabel: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    /// Eased values carried from frame to frame. A reference, so drawing a
    /// frame never invalidates the view.
    @State private var motion = StageMotion()

    var body: some View {
        Group {
            if speed.isRunning && !reduceMotion {
                DroppyWidgetTimeline(every: 1.0 / 30) { now in
                    canvas(now: now)
                }
            } else {
                canvas(now: Date())
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let server = speed.result?.server ?? speed.server else { return "Route to Cloudflare's nearest location" }
        return "Route to Cloudflare \(server.colo)"
    }

    private func canvas(now: Date) -> some View {
        // Amber while latency under load is high, and after a test that graded poor.
        let poor = !speed.isRunning && speed.result?.grade == .poor
        let resolvedTint = speed.underLoad || poor ? LiteColor.flag : LiteColor.signal
        let serverName = (speed.result?.server ?? speed.server)?.colo ?? "Cloudflare"
        return Canvas { context, size in
            motion.step(now: now, speed: speed, reduceMotion: reduceMotion)
            let routeY: CGFloat = 6
            let you = CGPoint(x: 5, y: routeY)
            let server = CGPoint(x: size.width - 5, y: routeY)
            let active = speed.isRunning || speed.result != nil

            // The route.
            var line = Path()
            line.move(to: you)
            line.addLine(to: server)
            context.stroke(line, with: .color(active ? resolvedTint.opacity(0.45) : ink.opacity(0.22)), lineWidth: 1)

            // Round trips: a dot out to the server and back for each.
            if speed.isRunning && !reduceMotion {
                for start in motion.pingDots {
                    let t = now.timeIntervalSince(start) / StageMotion.pingSeconds
                    guard t >= 0, t <= 1 else { continue }
                    let along = t < 0.5 ? t * 2 : (1 - t) * 2
                    let x = you.x + (server.x - you.x) * along
                    let dot = CGRect(x: x - 1.8, y: routeY - 1.8, width: 3.6, height: 3.6)
                    context.fill(Path(ellipseIn: dot), with: .color(resolvedTint.opacity(0.9)))
                }
            }

            // Packets: from the server while downloading, to it while uploading.
            if speed.isRunning, !reduceMotion, let phase = speed.phase, phase != .latency {
                let mbps = max(0, speed.mbps[phase] ?? 0)
                let count = Int(min(9, max(3, 3 + log2(1 + mbps / 25))))
                let rate = 0.45 + 0.3 * log10(1 + mbps)  // trips a second
                let t = now.timeIntervalSinceReferenceDate * rate
                for i in 0..<count {
                    let p = (t + Double(i) / Double(count)).truncatingRemainder(dividingBy: 1)
                    let along = phase == .download ? 1 - p : p
                    let x = you.x + (server.x - you.x) * along
                    // Fade in and out at the ends, so nothing pops.
                    let fade = min(1, min(p, 1 - p) * 6)
                    let dot = CGRect(x: x - 1.5, y: routeY - 1.5, width: 3, height: 3)
                    context.fill(Path(ellipseIn: dot), with: .color(resolvedTint.opacity(0.95 * fade)))
                }
            }

            // The server, with a halo that pulses with the traffic.
            if speed.isRunning && !reduceMotion {
                let mbps = speed.phase.flatMap { speed.mbps[$0] } ?? 0
                let period = speed.phase == .latency ? 1.6 : max(0.55, 1.4 - 0.25 * log10(1 + mbps))
                let pulse = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                let r = 3.5 + 6 * pulse
                let halo = CGRect(x: server.x - r, y: server.y - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: halo), with: .color(resolvedTint.opacity(0.3 * (1 - pulse))))
            }
            let serverDot = CGRect(x: server.x - 3.5, y: server.y - 3.5, width: 7, height: 7)
            context.fill(Path(ellipseIn: serverDot), with: .color(active ? resolvedTint : ink.opacity(0.35)))
            let youDot = CGRect(x: you.x - 3, y: you.y - 3, width: 6, height: 6)
            context.fill(Path(ellipseIn: youDot), with: .color(ink.opacity(active ? 0.85 : 0.35)))

            // Labels under the two ends.
            let labelFont = Font.system(size: 9, weight: .semibold)
            context.draw(
                Text(youLabel).font(labelFont).foregroundColor(ink.opacity(0.55)),
                at: CGPoint(x: you.x - 3, y: routeY + 9), anchor: .topLeading
            )
            context.draw(
                Text(serverName).font(labelFont).foregroundColor(ink.opacity(0.55)),
                at: CGPoint(x: server.x + 3, y: routeY + 9), anchor: .topTrailing
            )

            // Speed over time, under the route.
            let chart = CGRect(x: 0, y: routeY + 24, width: size.width, height: max(8, size.height - routeY - 26))
            drawChart(context, in: chart, tint: resolvedTint, now: now)
        }
    }

    private func drawChart(_ context: GraphicsContext, in rect: CGRect, tint: Color, now: Date) {
        // The baseline: dashed and faint at rest.
        var base = Path()
        base.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        base.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        context.stroke(base, with: .color(ink.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))

        let points = speed.points
        guard !points.isEmpty, motion.scale > 0 else { return }
        // The latency phase is the first tenth of the test and has no speed:
        // the chart spans the rest.
        func x(_ fraction: Double) -> CGFloat {
            rect.minX + rect.width * CGFloat(min(1, max(0, (fraction - 0.1) / 0.9)))
        }
        func y(_ mbps: Double) -> CGFloat {
            rect.maxY - rect.height * CGFloat(min(1, max(0, mbps / motion.scale)))
        }

        for phase in [SpeedPhase.download, .upload] {
            var series = points.filter { $0.phase == phase }
            guard !series.isEmpty else { continue }
            // The newest reading glides in rather than jumping.
            if speed.isRunning, speed.phase == phase, let last = series.last {
                series[series.count - 1] = SpeedSession.Point(fraction: last.fraction, mbps: motion.head, phase: phase)
            }
            // Each phase takes off from zero.
            let startX = x(phase == .download ? 0.1 : 0.55)
            var stroke = Path()
            stroke.move(to: CGPoint(x: startX, y: rect.maxY))
            for p in series { stroke.addLine(to: CGPoint(x: x(p.fraction), y: y(p.mbps))) }
            var fill = stroke
            fill.addLine(to: CGPoint(x: x(series.last!.fraction), y: rect.maxY))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(
                Gradient(colors: [tint.opacity(phase == .download ? 0.28 : 0.18), tint.opacity(0)]),
                startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)
            ))
            context.stroke(
                stroke, with: .color(tint.opacity(phase == .download ? 1 : 0.8)),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: phase == .upload ? [3, 2] : [])
            )
        }
    }
}

/// The stage's eased values, stepped once a frame.
private final class StageMotion {
    static let pingSeconds = 0.7
    /// The chart's top, in Mbit/s, easing toward a little over the peak.
    private(set) var scale = 0.0
    /// The live reading as drawn, easing toward the latest.
    private(set) var head = 0.0
    /// When each recent round trip's dot set out.
    private(set) var pingDots: [Date] = []
    private var lastPingSeen: Date?
    private var lastFrame: Date?
    private var lastPoints = 0

    @MainActor
    func step(now: Date, speed: SpeedSession, reduceMotion: Bool) {
        let peak = speed.points.map(\.mbps).max() ?? 0
        let target = peak > 0 ? peak * 1.15 : 0
        let latest = speed.points.last?.mbps ?? 0
        let dt = lastFrame.map { min(0.25, max(0, now.timeIntervalSince($0))) } ?? 1
        lastFrame = now
        // Ease over about a quarter of a second; jump when still or reduced.
        let k = reduceMotion || !speed.isRunning ? 1 : 1 - exp(-dt / 0.22)
        scale = scale <= 0 || target < scale * 0.5 ? target : scale + (target - scale) * k
        if speed.points.count < lastPoints { head = 0 }
        lastPoints = speed.points.count
        head = head + (latest - head) * k
        if let ping = speed.lastPing?.at, ping != lastPingSeen {
            lastPingSeen = ping
            pingDots.append(ping)
        }
        pingDots.removeAll { now.timeIntervalSince($0) > Self.pingSeconds }
        if pingDots.count > 6 { pingDots.removeFirst(pingDots.count - 6) }
    }
}
