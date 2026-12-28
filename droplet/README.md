# Dotquad Lite

Shows your Mac's public IP on Droppy's shelf: where it appears to be, the network that owns it, and whether it's a VPN or hosting address. Beside it, your Mac's side of the network: the local IP, the router and the DNS servers. A Speed Test widget measures your line. Everything else opens on [dotquad.app](https://dotquad.app).

How to use it, with troubleshooting: the [user guide](https://dotquad.app/apps/lite/).

## What it shows

- **My IP widget.** On the left, your public IP, the country's flag and where it appears to be, a VPN, Relay, Hosting or No VPN chip (Relay for Cloudflare WARP and iCloud Private Relay), and the network's owner and ASN. In the middle, a dotted world map with a pin where your IP appears: teal for an ordinary address, amber for a VPN, relay or hosting address. On the right, your Mac's interface (Wi-Fi or Ethernet) with its local IP, the router and the DNS servers. The header copies the public IP, opens Look Up and opens the full lookup on dotquad.app. Beside another widget it shows the IP, the VPN dot and the local IP.
- **Look Up widget.** A second shelf widget with one field: type an IP, a domain or a link and press Return, and it opens the right tool on dotquad.app (the IP lookup, the domain's report card or the link checker). Look Up does the same as Return; DNS Records, Grade Domain and Check Link pick a tool yourself, and Checkup and VPN Test open those tests. ⌃⌥D opens it from anywhere; change the shortcut on Droppy's Shortcuts page. Results open in your browser, never in the notch.
- **Speed Test widget.** Press Start Test: in about 20 seconds it measures download and upload in Mbit/s, latency (the round-trip time) and jitter, and how much latency rises while the line is busy, to Cloudflare's nearest location at speed.dotquad.app. It measures the same way as the speed test on [dotquad.app](https://dotquad.app/speed-test/). While it runs, the middle of the widget draws the test: a route from you to the server with a dot for each round trip, packets that stream from the server while downloading and to it while uploading, and speed over time under it, turning amber when latency rises more than 100 ms under load. Then one line says what matters most: that latency rises a lot when busy (bufferbloat), with the router setting that usually fixes it, that Wi-Fi is likely the limit, that the Wi-Fi signal is weak, or that the test ran through a VPN. On Wi-Fi it reads this Mac's link rate, signal and band to say so; that stays on this Mac. The result is worked out on this Mac and never sent: dotquad.app only counts that a test ran. **Show Details** (ⓘ) opens the whole result in the shelf: the finding in full with its fix, every number, where the server is and what its distance means for latency, and how long ago the test ran, with Copy, the speed test on dotquad.app, and Test Again. A result from before the Mac moved to another network says "Tested on another network". Copy copies the result as text. Speeds show in Mbit/s, the unit internet plans use, or in MB/s if you pick that in settings. With the shelf closed, the live reading stays in the island, and a test that ends with the widget closed shows its result as a HUD. A shortcut, with no keys until you set them on Droppy's Shortcuts page, runs a test from anywhere.
- **Command Center tile.** Your IP as the tile's title, with a shield when it's a VPN, or No internet while it's out. Press it for the map, the public IP and its status, then the local IP, the router and the DNS servers, each copyable.
- **VPN live activity.** Off until you turn it on: while your VPN is on, an amber shield and the country your IP appears in stay in the island, like Now Playing, and a click opens My IP. It's a status, so Droppy's own activities, timers and downloads come first.
- **Lock screen.** Off until you turn it on: a row on Droppy's lock screen with VPN on or No VPN and the country your IP appears in, or No internet while it's out. Your IP shows there only with a second switch, also off, since anyone near your screen can read it.
- **No internet.** Off until you turn it on: an alert when Wi-Fi or Ethernet is connected but nothing loads, or a network wants you to sign in, with a button that opens its sign-in page, then Back online; and a live activity while it's out. To check, Dotquad Lite asks captive.apple.com, the page macOS itself uses, after network changes and every 2 minutes (every 15 seconds while out). Nothing about you is sent. For a Mac that's fully offline, Droppy's own No internet HUD says so.
- **Alerts.** Three switches in Dotquad Lite's settings, all off until you turn them on: when your public IP changes, when your VPN turns on or off, and when your Mac's local IP changes. A VPN counts when your Mac sends internet traffic through it, including VPNs like Cloudflare WARP that leave Wi-Fi as the main connection (read from the Mac, so it works with lookups off and with a VPN you run yourself) or when dotquad.app recognizes your public IP as a VPN's. **Show alerts as** picks how they appear, in Droppy's terms: a **HUD** shows in the island for a few seconds, like Caps Lock; a **notification** waits in Droppy's banners, with Copy and Open, and follows Focus and Show notifications. When Droppy can't show the one you picked, Dotquad Lite uses the other. **Show Test Alert** in settings checks that alerts can show.
- **Tools for AI apps.** With Droppy's MCP server on, AI apps can call `my_public_ip`, `am_i_on_vpn`, `my_local_network` and `speed_test`. They're answered from your Mac, so "my IP" is yours, not the AI app's server, and the speed test measures your line. `my_local_network` works with lookups off: it reads the Mac and sends nothing. `am_i_on_vpn` checks the Mac's own tunnel too, so with lookups off it still says whether everything goes through a VPN. `speed_test` runs a test (about 20 seconds), or hands back the last one when it's under 10 minutes old.

The location is where Dotquad's IP data places the address, which is what websites act on. Other sites use other data and may place it differently. With a VPN on, it's the VPN's location.

The VPN dot is amber on a VPN or hosting address and teal otherwise. Amber means VPN everywhere: the chip, the map's pin, the live activity and the VPN alert. It's hollow while dotquad.app's privacy detection lists are still loading.

## Turning it on

Dotquad Lite sends nothing to dotquad.app until you agree, or until you start a speed test. The No internet switches have their own check, off until you turn one on: it asks captive.apple.com, not dotquad.app. The local half of the widget (local IP, router, DNS) works from the start, because it's read from your Mac and never sent. The first time you open the widget, it says what it sends and offers **Turn On**. You can switch it off anytime in Droppy Settings, Dotquad Lite, "Look up my public IP". Switching it off also forgets the last answer.

## Privacy

- **What's sent:** one request to `https://api.dotquad.app/lite/me`, which answers with your IP's place to about 11 km (0.1°) for the map, never finer than the city it names. dotquad.app sees your public IP, as any website you visit does, and a `User-Agent: DotquadLite/<version>` header used to count requests. No account, key, cookie or device ID.
- **When:** only while the widget or the tile is on screen, at most once every 5 minutes (a minute after a request that failed, or when you press Try Again), plus once after your network changes (after a random wait of up to 30 seconds). With public IP or VPN alerts on, that after-a-change request goes out even when the widget is closed, and once when Droppy starts. An AI app's tool call also asks, using the same 5-minute limit.
- **Speed test:** only when you start one, or an AI app you allowed in Droppy runs `speed_test`. First one request to `https://api.dotquad.app/lite/speed` for a pass that counts the test; then test data to and from `speed.dotquad.app`, Cloudflare's nearest location: files down, random data up, which the server counts and throws away. A fast line moves up to 1.3 GB, a metered one up to 520 MB, and one address can run 20 tests a day. The result is worked out on your Mac, kept in memory until Droppy quits, and never sent. dotquad.app sees one request a test, which it counts, as the daily limit needs; the count is kept in memory per address and day, not with a result. Some speed tests keep each result with your IP address, or publish it; this one has no result to keep. Your Wi-Fi link rate, signal and band are read from your Mac with CoreWLAN; the network's name isn't read, so no Location permission is needed.
- **No internet check:** only with the No internet alert or live activity on, each off by default and separate from lookups. It asks `http://captive.apple.com/hotspot-detect.html`, the page macOS itself checks when it joins a network, after network changes and every 2 minutes (every 15 seconds while the internet is out). It sends nothing about you, and dotquad.app isn't involved.
- **What's never sent:** your local IP, router and DNS servers, and your Wi-Fi details. They're read from your Mac to show them, and only an AI app you allowed in Droppy can ask for them.
- **What's kept:** nothing about you, on your Mac or on the server, beyond a count of requests. The last answer lives in memory only and is gone when Droppy quits.

## Permissions

- `network-client`: to ask dotquad.app, and for the speed test.
- `menu-bar`: for the Command Center tile.
- `clipboard-write`: for Copy.
- `hud`: for alerts shown as a HUD in the island, and a speed test's result.
- `expanded-surface`: for a speed test's details, opened from the widget or its HUD.
- `notch-banner`: for alerts shown as a notification.
- `lock-screen`: for the lock screen row, if you turn it on.
- `global-shortcuts`: for the shortcut that opens Look Up.
- `shelf-write`: to open the shelf on the Look Up widget.

## Credits

- **Map:** the dot map is sampled from [Natural Earth](https://www.naturalearthdata.com)'s 1:110m land (public domain), through [world-atlas](https://github.com/topojson/world-atlas) (ISC).
- **IP data:** [IPinfo](https://ipinfo.io) (CC BY-SA 4.0) and [DB-IP](https://db-ip.com) (CC BY 4.0), used by dotquad.app to answer lookups. None of it ships in the Droplet.
- **No third-party code.** Full details in [NOTICE.md](NOTICE.md).

## License

MIT for the source code. The Dotquad name, logo and icon aren't covered; see [NOTICE.md](NOTICE.md).
