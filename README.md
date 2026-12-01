# IXAK

A small offline macOS utility: hardware diagnostics, battery health and safe cache cleanup.

Built by [Ihor SYVASH](https://cv-syvash.vercel.app). A personal tool, shared as a portfolio piece.

## What it does

- **This Mac** - model and year, chip and CPU/GPU cores, memory and memory pressure, storage and S.M.A.R.T., displays, SIP/FileVault/Gatekeeper/firewall status, uptime; the serial number is hidden by default; a "Copy report" button
- **Diagnostics** - CPU stress test (all cores), RAM test (write + verify), disk speed test
- **Battery** - wear, charge cycles, temperature, read directly from IOKit system services
- **Cleanup** - scans app caches, logs, DerivedData, iOS DeviceSupport; deletes only to the Trash, with confirmation
- **Storage** - finds files and bundles over 200 MB in your home folder; `.app`/`.framework` and similar are shown as one item without digging inside; Photos/Music/TV/iMovie libraries are visible but cannot be selected for deletion
- **Uninstall** - removes an app completely together with its leftovers in `~/Library`, plus a separate search for orphaned files (leftovers of apps already removed)
- **Autostart** - list of LaunchAgents/LaunchDaemons, with the option to disable and remove user entries
- **Maintenance** - one-off maintenance commands: Spotlight reindex, DNS flush, memory purge, font cache rebuild
- **About** - version, build commit, manual update check with a link to the release page (on a button press, never in the background)

The whole interface is bilingual: an EN/RU switch in the top right corner of the window (`@AppStorage`, kept between launches).

Works fully offline: the network is used only when you press "Check for Updates".

To delete orphaned files inside other apps' sandbox containers (`~/Library/Containers/...`), IXAK needs Full Disk Access:
System Settings → Privacy & Security → Full Disk Access. Without it those files simply will not be deleted.
Cleanup/Storage/Autostart only touch items the process can already access; this limit applies only to Uninstall → Orphaned files.

## Updates

Releases are published manually: GitHub → Actions → Release → Run workflow (from `main` only). The workflow
builds a `.pkg` and publishes it to GitHub Releases tagged `build-<commit>`, see `.github/workflows/release.yml`.
The "Check for Updates" button compares the commit of its own build with the latest release via the GitHub API
and offers an update only if the release is newer than the build. IXAK itself never downloads or installs
anything: "Open Release Page" opens the release in the browser, where the installer is downloaded and opened
by hand. The reason: the package is not signed with a trusted certificate, so the app cannot verify that a
downloaded file is genuine. Local builds with uncommitted changes (`-dirty`) do not offer updates.

## Privacy

- Operator: Ihor SYVASH, private individual, Ukrainian citizen. Contact: sb.vost@gmail.com.
- The app works offline. No personal data or information about your Mac is sent anywhere.
- The network is used only by the "Check for Updates" button: two GitHub API requests (latest release and commit comparison). "Open Release Page" opens the page in the browser. No other data is sent.
- No telemetry, analytics, accounts or ads.
- The only thing stored locally is the selected interface language (`@AppStorage`).
- To find orphaned files, the app reads only what the process can access. Full Disk Access is granted by you manually and can be revoked in macOS settings.
- Files are deleted to the Trash with confirmation. The app never deletes anything permanently.

## Install

Build it yourself (Xcode required):

```bash
git clone https://github.com/ihorsyv/ixak.git
cd ixak/ixak-mac-utility
./Scripts/build_app.sh release --universal
open build/IXAK.app
```

Or build a ready installer to move to another Mac:

```bash
./Scripts/build_installer.sh
```

This produces `build/IXAK Installer.pkg`, a regular `.pkg` that opens in the standard macOS installer ("Continue" → "Install" → password), puts `IXAK.app` in `/Applications`. It is a single file (not a folder), so it can be sent over Telegram/AirDrop as is, without zipping; a messenger has no execute bits to lose, which used to happen with the old `.app` installer.

The package is not signed with an Apple Developer certificate (ad-hoc only), so on first open macOS shows the Gatekeeper warning "Apple cannot verify...". The recipient only needs to do this once: right-click the file → "Open" → "Open", then the standard installer runs, no Terminal needed.

The package has no install scripts: `IXAK.app` is signed ad-hoc and checked with `codesign --verify` at build time, so nothing runs with admin rights after it is copied to `/Applications`.

## Requirements

macOS 13+, Intel or Apple Silicon (built as a universal binary).
