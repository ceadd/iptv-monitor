<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="IPTV Monitor icon">
</p>

<h1 align="center">IPTV Monitor</h1>

<p align="center">
  <b>Never get caught by an expired IPTV account again.</b><br>
  Keeps an eye on your Xtream Codes accounts: status, expiry, connections and who's watching. Free, open source, and made for the Mac.
</p>

<p align="center">
  <a href="https://github.com/ceadd/iptv-monitor/releases/latest"><b>⬇︎ Download for Mac</b></a>
  &nbsp;·&nbsp; Apple Silicon &amp; Intel · macOS 14+
  &nbsp;·&nbsp; Made by CEADD (Chad L)
  &nbsp;·&nbsp; <a href="#-support-iptv-monitor">☕ Donate</a>
</p>

## ☕ Support IPTV Monitor

> **IPTV Monitor is free, with no ads, no tracking, and no subscription. It's built and maintained by one person in their spare time.**
>
> If it's saved you from a surprise expired account, or shown you someone else was using your line, consider sending a few bucks in Bitcoin. Every donation, however small, keeps updates coming: new fixes, support for more panels, and an Apple developer membership so macOS stops warning on first launch.
>
> **Bitcoin:** `bc1qcz9j8l67glnq72xmxn82gctz2pc2wapq05cnyw`
>
> <details><summary>Show QR code</summary><br><img src="docs/images/bitcoin-qr.png" width="200" alt="Bitcoin QR code for bc1qcz9j8l67glnq72xmxn82gctz2pc2wapq05cnyw"></details>
>
> Not into crypto? A ⭐ on this repo helps more people find it, and that's free.

<p align="center">
  <img src="docs/screenshots/dashboard-light.png" alt="IPTV Monitor dashboard" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/dashboard-dark.png" alt="Dark mode" width="420">
  <img src="docs/screenshots/activity.png" alt="Recent activity popover" width="300">
</p>

<p align="center">
  <img src="docs/screenshots/edit-account.png" alt="Edit account" width="420">
  <img src="docs/screenshots/settings.png" alt="Settings" width="400">
</p>

<sub>Screenshots use fictional demo accounts (`.example` domains). Regenerate them with `swift run Screenshots`.</sub>

## Features

- **Status at a glance**: Active, Expired, Banned, or Problem
- **Expiry date**, with a warning when it's 14 days away or less
- **Connections** in use vs. allowed, plus each account's created date
- **Latency** of the provider's panel
- **Last online**: when the account was last in use, with its last 10 sessions
- **Runs in the background** on the interval you choose (5 min – 24 h), even with the window minimized or closed. Quit (⌘Q) stops it.
- **Gentle on providers**: one account at a time, with a pause in between
- **Updates itself** from GitHub releases

## Install

1. Download the latest `IPTV-Monitor-x.y.z.zip` from [Releases](../../releases) and unzip it.
2. Drag **IPTV Monitor.app** into **Applications**.
3. Open Terminal and run this once, so macOS doesn't block the first launch:
   ```bash
   xattr -cr "/Applications/IPTV Monitor.app"
   ```
   The app is open source but isn't notarized by Apple yet (that needs a paid developer account,
   which donations go toward). Without this step macOS shows an "unidentified developer" warning.
   If you skip it, right-click the app → **Open** → **Open** once instead.

Updates installed from inside the app clear this automatically, so you only ever do it once.

Requires macOS 14 Sonoma or later, on Apple Silicon or Intel.

## Updates

IPTV Monitor checks GitHub for a new release when it launches and once a day after that. You
can turn this off in Settings. You can also check any time with **IPTV Monitor → Check for
Updates…** or the button in Settings.

When an update is found, a banner and a dialog show what's new. **Install & Relaunch**:

1. downloads the release zip from GitHub over HTTPS,
2. checks it is IPTV Monitor at the expected version, with an intact signature,
3. swaps it in place and relaunches.

Your accounts, passwords and settings aren't touched.

## Build from source

You need Xcode 16 or later, or just the Command Line Tools with Swift 6.

```bash
git clone https://github.com/ceadd/iptv-monitor.git
cd iptv-monitor
./build.sh            # → build/IPTV Monitor.app and dist/IPTV-Monitor-<version>.zip
./build.sh --install  # also copies it to /Applications
```

Run the tests with `swift test`.

## Privacy

- Everything happens on your Mac. There's no server, no analytics, and no account.
- Account details are saved in `~/Library/Application Support/IPTV Monitor/accounts.json`.
  **Passwords are stored in your macOS Keychain**, never in that file.
- Each check makes the same login request a player app makes
  (`player_api.php?username=…&password=…`), sent straight from your connection to your provider.
  Requests identify as VLC.

## How checks stay reliable

- **Player-like requests.** Each check uses Apple's own networking stack and a VLC user-agent, so
  panels see an ordinary player.
- **Retries with backoff.** Timeouts, dropped connections and server errors (5xx/429) get up to
  3 attempts. A definite answer (wrong password, blocked) is never retried, to avoid hammering
  your provider.
- **No false alarms.** One failed check keeps the last good data on screen with a small
  "retrying" note. A card only turns to **Problem** after 2 failures in a row. A rejected login
  shows right away.
- **Gentle on providers.** Accounts are checked one at a time with a pause in between (5 s by
  default, adjustable in Settings), and the minimum interval is 5 minutes.
- **Messy panels handled.** Self-signed certificates, plain `http://`, and panels that send
  numbers as strings all work.

## FAQ

**"Blocked by the server"**: the panel answered with HTTP 403 or a web page (often Cloudflare)
instead of account data. Some providers only allow their own apps or certain regions. Try the
exact server URL your player app uses.

**"Login rejected"**: the server is reachable but didn't accept the username/password.

**macOS asks to allow Keychain access after an update**: each build is signed ad-hoc, so macOS
treats it as a new app. Click **Always Allow**.

**Moving from the old browser-based IPTV Monitor?** Your accounts are imported automatically the
first time you open the app. The old data file is renamed to
`iptv_monitor_data.imported.json`. It still holds plain-text passwords, so delete it once you've
checked everything came across.

## Contributing

Issues and pull requests are welcome. The code is split into:

- `Sources/IPTVMonitorCore`: networking, parsing, scheduling, storage (all unit-tested)
- `Sources/IPTVMonitor`: the SwiftUI app

## License

MIT © 2026 CEADD
