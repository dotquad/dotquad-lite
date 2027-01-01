## [1.4.2] - 2026-12-31

- New Dotquad logo in the creator picture.

## [1.4.1] - 2026-12-28

- Needs Droppy 17 or later: earlier versions can't load Dotquad Lite.

## [1.4.0] - 2026-12-28

- Turning lookups on: the notice and Turn On button now fit on every Mac, and Settings shows what lookups send beside the switch.
- Try Again after a lookup that failed, and a shorter wait before the next try. An old answer says "Couldn't refresh" with its age.
- Alerts copy the address they show. Copy is gone when there's no address, and a network that wants you to sign in gets an Open Sign-In Page button.
- Speed test results say what it means and what to do first, with the numbers after.
- A VPN is amber everywhere: the live activity and the "VPN is on" alert were teal.
- In Look Up, the highlighted button does what Return does. DNS Records is its own button.
- Long IPv6 addresses use two lines, short labels no longer end in "…", and Settings starts with My IP and has shorter notes.
- Steadier speed test results, measured the same way as the updated speed test on dotquad.app. Downloads run 6 transfers at once instead of 4. The result is the speed the line held for most of the test, so one slow transfer near the end no longer pulls it down. Uploads no longer read up to twice the real speed when macOS sends them one after another. The live reading no longer jumps high on the first small files.

## [1.3.0] - 2026-12-05

- `am_i_on_vpn` now checks this Mac's own tunnel as well as dotquad.app, so it agrees with the VPN shield. `vpn` is true when either says so, and it answers with lookups off from the tunnel alone. New fields: `through_tunnel`, `tunnel`, `vpn_address` (dotquad.app's answer, which `vpn` used to be) and `note` when the public IP couldn't be checked.
- The VPN chip, dot and map pin on the My IP widget and the Command Center tile say VPN while your Mac sends everything through a VPN's tunnel, including one dotquad.app doesn't know, such as one you run yourself.

## [1.2.0] - 2026-12-01

- A Relay chip when dotquad.app sees your public IP as a Cloudflare WARP or iCloud Private Relay exit. A relay counts as a VPN for the shield, the VPN alert and the speed test, and the AI tools return it as `relay`.
- The VPN alert, the VPN shield and the speed test's VPN note now catch VPNs that route the internet through their tunnel while Wi-Fi stays the main connection, such as Cloudflare WARP. The alert names WARP. Local IP alerts keep working while one is on.
- Speed test details: Show Details (ⓘ) on the Speed Test widget, or a click on the HUD a test shows when it ends, opens the whole result in the shelf: the finding in full with its fix, every number, the server and what its distance means for latency, and how long ago the test ran. The widget's link to the speed test on dotquad.app moves there.
- A "Show speeds in" setting: Mbit/s, the unit internet plans use, or MB/s, the one browsers and Finder use for downloads. It applies to the widget, the island, the HUD, the details and Copy. AI apps still get Mbit/s.
- A result from before the Mac moved to another network says "Tested on another network" instead of a finding that no longer applies.
- The Speed Test widget, settings and Store description now say where the result goes: worked out on this Mac and never sent.

## [1.1.0] - 2026-11-29

- A Speed Test widget: download, upload, latency and jitter to Cloudflare's nearest location at speed.dotquad.app, measured the same way as the speed test on dotquad.app, and how much latency rises while the line is busy, graded as on the website. While it runs, a route from you to the server with a dot for each round trip, packets that stream with the traffic, and speed over time, turning amber when latency rises more than 100 ms under load. Copy as text, and open the speed test on dotquad.app.
- On Wi-Fi, the test reads this Mac's link rate, signal and band, and says when Wi-Fi is likely the limit or the signal is weak. That stays on this Mac.
- On a metered network (a Personal Hotspot, or Low Data Mode) the test moves at most 520 MB, against 1.3 GB on a fast line. On a VPN it says the result is through the VPN.
- While a test runs with the shelf closed, its live reading stays in the island; when it ends with the widget closed, the result shows as a HUD with Copy and Open.
- A `speed_test` tool for AI apps, which hands back the last result when it's under 10 minutes old, and a shortcut action to run a test from anywhere (no keys until you set them).

## [1.0.0] - 2026-11-25

- The My IP shelf widget, in Droppy's own widget layout: your public IP with its country's flag, where it appears to be, the network's owner and ASN, and a VPN, Hosting or No VPN chip; a dotted world map with a pin where it appears; and your Mac's local IP, router and DNS servers.
- A Command Center tile with your IP as its title, and the map, the public and the local details inside.
- `my_public_ip`, `am_i_on_vpn` and `my_local_network` tools for AI apps, through Droppy's MCP server.
- Alerts, off until you turn them on: when your public IP changes, when your VPN turns on or off, and when your local IP changes. The VPN alert reads the Mac's own tunnel, so it works for any VPN that carries all traffic. Turning a VPN on or off, or switching servers, checks your public IP again within seconds, and the VPN alert says the new IP. Shown as a HUD in the island or as a notification, as you choose, using the other when Droppy can't show the one you picked, with a test button in settings.
- A VPN live activity, off until you turn it on: while your VPN is on, a shield and the country your IP appears in stay in the island.
- No internet, off until you turn it on: an alert when you're connected but nothing loads or a network wants a sign-in, Back online when it returns, and a live activity while it's out. Plain offline is left to Droppy's own No internet HUD.
- A lock screen row, off until you turn it on: VPN on or No VPN and your country, or No internet. Your IP only with a second switch.
- A Look Up widget: type an IP, a domain or a link and it opens the right tool on dotquad.app, with buttons for the network checkup and the VPN test. ⌃⌥D opens it from anywhere.
- Public lookups are off until you turn them on, and ask dotquad.app only while the widget or tile is on screen, at most once every 5 minutes. Local details are read from your Mac and never sent.
