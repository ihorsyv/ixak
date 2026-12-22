# IXAK

Two small offline tools, built by [Ihor SYVASH](https://cv-syvash.vercel.app) for his own use and shared as a portfolio piece:

- **IXAK for Mac** - hardware diagnostics, battery health and safe cache cleanup. Described below.
- **iXAK for iPhone** - finds duplicate photos, similar shots, screenshots and large videos to free up space in the photo library. In [`ios/`](ios/README.md).

Both work on the device only, with no accounts, telemetry or ads.

## iPhone app in short

- Finds duplicates (practically identical photos, even saved months apart) and series (similar but not identical shots taken within 5 minutes), and lists screenshots and videos over 100 MB.
- Shows each file full screen before you delete it. Nothing is ticked for deletion automatically.
- Shows separately how much space leaves this iPhone and how much only leaves iCloud.
- Marks files from the iCloud Shared Library and asks before deleting them, since that removes them for everyone.
- Deleted files go to Recently Deleted for 30 days, as with the Photos app.

It is not on the App Store and needs Xcode to install. Details, limits and build steps: [`ios/README.md`](ios/README.md).

## What the Mac app does

- **Summary** - the first screen: one row each for disk (free space, S.M.A.R.T.), battery, system protection (SIP, FileVault, Gatekeeper), and iPhone backups; rows that need attention come first and open the section where you can act. No score, and only what can be read without an administrator password
- **This Mac** - model and year, chip and CPU/GPU cores, memory and memory pressure, storage and S.M.A.R.T., displays, SIP/FileVault/Gatekeeper/firewall status, uptime; the serial number is hidden by default; a "Copy report" button
- **Diagnostics** - CPU stress test (all cores), RAM test (write + verify), disk speed test
- **Battery** - wear, charge cycles, temperature, read directly from IOKit system services
- **Cleanup** - scans app caches, logs, DerivedData, iOS DeviceSupport; deletes only to the Trash, with confirmation
- **Storage** - finds files and bundles over 200 MB in your home folder; `.app`/`.framework` and similar are shown as one item without digging inside; Photos/Music/TV/iMovie libraries are visible but cannot be selected for deletion
- **iPhone Backups** - lists iPhone/iPad backups that Finder made on this Mac (device, model, iOS version, date, size, encrypted or not) and marks the latest backup of each device; selected backups go to the Trash after a confirmation that names them. Nothing is selected automatically; iCloud backups are not touched. Needs Full Disk Access, since macOS protects the backup folder
- **Uninstall** - removes an app completely together with its leftovers in `~/Library`, plus a separate search for orphaned files (leftovers of apps already removed)
- **Autostart** - list of LaunchAgents/LaunchDaemons, with the option to disable and remove user entries
- **Permissions** - shows which apps are allowed to use the camera, the microphone and screen recording, with the date the permission was last changed, and marks grants whose app is no longer on this Mac. Read-only: to take a permission away it opens the matching System Settings pane. Needs Full Disk Access, since macOS keeps the list in protected files
- **Maintenance** - one-off maintenance commands: Spotlight reindex and DNS flush; each says when it helps and what happens after it
- **About** - version, build commit, manual update check with a link to the release page (on a button press, never in the background)

The whole interface is bilingual: an EN/RU switch in the top right corner of the window (`@AppStorage`, kept between launches).

Works fully offline: the network is used only when you press "Check for Updates".

To delete orphaned files inside other apps' sandbox containers (`~/Library/Containers/...`), IXAK needs Full Disk Access:
System Settings → Privacy & Security → Full Disk Access. Without it those files simply will not be deleted.
The iPhone Backups section needs the same access to read `~/Library/Application Support/MobileSync/Backup`, and the Permissions section to read the privacy databases (`TCC.db`); without it they say so and offer to open the settings.
Cleanup/Storage/Autostart only touch items the process can already access. Storage never looks inside iPhone backups (`~/Library/Application Support/MobileSync`): deleting one file there would break a backup, so backups are handled whole in their own section.

## Updates

Releases are published manually: GitHub → Actions → Release → Run workflow (from `main` only). The workflow
builds a `.pkg` and publishes it to GitHub Releases tagged `build-<commit>`, see `.github/workflows/release.yml`.
The "Check for Updates" button compares the commit of its own build with the latest release via the GitHub API
and offers an update only if the release is newer than the build. IXAK itself never downloads or installs
anything: "Open Release Page" opens the release in the browser, where the installer is downloaded and opened
by hand. The reason: the package is not signed with a trusted certificate, so the app cannot verify that a
downloaded file is genuine. Local builds with uncommitted changes (`-dirty`) do not offer updates.

## Privacy

### Mac

- Operator: Ihor SYVASH, private individual, Ukrainian citizen. Contact: sb.vost@gmail.com.
- The app works offline. No personal data or information about your Mac is sent anywhere.
- The network is used only by the "Check for Updates" button: two GitHub API requests (latest release and commit comparison). "Open Release Page" opens the page in the browser. No other data is sent.
- No telemetry, analytics, accounts or ads.
- The only thing stored locally is the selected interface language (`@AppStorage`).
- For iPhone backups the app reads only Info.plist (device name, model, iOS version, date) and Manifest.plist (encrypted or not). Serial number, IMEI and phone number in the same file are ignored (not shown or stored), and backup contents are never opened.
- To find orphaned files, the app reads only what the process can access. Full Disk Access is granted by you manually and can be revoked in macOS settings.
- Files are deleted to the Trash with confirmation. The app never deletes anything permanently.

### iPhone

- No network requests of its own. The portfolio link on the About screen opens in Safari only when tapped. When you open a photo or video that is stored only in iCloud, iOS downloads it through the Photos framework, as the Photos app would.
- Photo analysis (duplicates and series) runs on the device: a small image hash and Apple's Vision framework.
- Nothing is stored between launches, so nothing about your library stays in the app.
- Deleting always goes through the iOS confirmation dialog, and files go to Recently Deleted.

## Install (Mac)

Build it yourself (Xcode required):

```bash
git clone https://github.com/ihorsyv/ixak.git
cd ixak
./Scripts/build_app.sh release --universal
open build/IXAK.app
```

Or build a ready installer to move to another Mac:

```bash
./Scripts/build_installer.sh
```

This produces `build/IXAK Installer.pkg`, a regular `.pkg` that opens in the standard macOS installer ("Continue" → "Install" → password), puts `IXAK.app` in `/Applications`. It is a single file (not a folder), so it can be sent over Telegram/AirDrop as is, without zipping; a messenger has no execute bits to lose, which used to happen with the old `.app` installer.

### Installing (and updating)

The package is not signed with an Apple Developer certificate (ad-hoc only), so macOS blocks it on first open with "Apple could not verify..." (RU: «Apple не удалось подтвердить...»). Since macOS 15 the old right-click → "Open" trick no longer works; allow it in System Settings instead:

1. Open `IXAK.Installer.pkg`. When the warning appears, press **Done** (RU: «Готово»), not "Move to Trash".
2. Open **System Settings → Privacy & Security** (RU: «Конфиденциальность и безопасность») and scroll down to **Security** («Безопасность»).
3. Next to "“IXAK.Installer.pkg” was blocked to protect your Mac" press **Open Anyway** («Все равно открыть»), then confirm with your password or Touch ID. The button appears only for about an hour after step 1.
4. The standard installer opens: Continue → Install → password. IXAK lands in `/Applications`; open it from Launchpad or Finder.

Only allow a package you downloaded yourself from this repository's Releases page. Optional check: the release page lists each file's `sha256`; `shasum -a 256 ~/Downloads/IXAK.Installer.pkg` must print the same value. It confirms the file arrived intact from GitHub, not who built it.

If IXAK is running, the installer asks to close it before replacing the app.

The package has no install scripts: `IXAK.app` is signed ad-hoc and checked with `codesign --verify` at build time, so nothing runs with admin rights after it is copied to `/Applications`.

## Requirements

- Mac app: macOS 13+, Intel or Apple Silicon (built as a universal binary).
- iPhone app: iOS 27, Xcode and XcodeGen to build. See [`ios/README.md`](ios/README.md).
