# Backlog

## Build and release
- `--build-system native` (Scripts/build_app.sh) is deprecated in Swift 6.4. When it
  is removed the build fails; find a replacement that still records the real SDK version.
- `.github/workflows/release.yml` pins neither the runner image nor the Xcode version, so
  the SDK of a published release can differ from the one tested locally.

## UI
- AboutView still uses `fixedSize(horizontal: false, vertical: true)`, which blanked the
  Uninstall section. It sits inside a Form there; not reproduced.

## Maintenance
- `runPrivileged` escapes only `"` before putting the command into an AppleScript string, not `\`. Safe today (constant commands without backslashes), but a future command with `\` would change before it runs as root. Escape `\` first, then `"` (review 2026-12-22).

## iPhone Backups
- A device backup folder that is itself a symlink is skipped (not a directory by resourceValues). Finder does not create these; listing them would need care, since trashing the link frees no space (review 2026-12-22).

## Summary
- S.M.A.R.T. is read from `diskutil info -plist /` (the APFS volume). It returns "Verified" on the dev Mac (Apple Silicon, macOS 26.6), but on other Macs the key may be missing; the row then says nothing about S.M.A.R.T. If that turns out common, resolve the physical store (`APFSPhysicalStores`, then `diskutil info <disk>`) (review 2026-12-22).
- Time Machine row (age of the last backup) was dropped in review: the layout of /Library/Preferences/com.apple.TimeMachine.plist (`Destinations[].SnapshotDates`) could not be checked, the dev Mac has no Time Machine, and any guess either says "not set up" wrongly or never flags an old backup. Bring it back only after reading the file on a Mac where Time Machine is set up; do not use `tmutil latestbackup`, it tries to mount the backup disk (review 2026-12-22).
- SIP in a custom configuration reads as "could not check" instead of its own wording.
- `diskutil` is run without a timeout; a hung tool would keep the S.M.A.R.T. read open.
- The iPhone-backup size is walked again on every re-check (at most once per minute); cache it if big backup sets feel slow.

## Autostart

- Programs named by a bare name (found through PATH or WorkingDirectory), `~` paths and `BundleProgram` are not resolved; their rows show "Could not check the signature". Resolving them would need launchd's own lookup rules.
- Signature checks run one after another in one task; if badges ever feel slow, run them concurrently.
- An Apple Development (free) certificate passes the "chain leads to Apple" test and reads as "Signed: name". A separate "development certificate" kind would tell it from Developer ID.
- The "Apple tool with arguments" rule covers /bin, /usr/bin, /sbin, /usr/sbin only; add /usr/libexec if a real entry shows up.
- Signature checks are not cancelled when a newer scan starts, and a rescan clears the badges until they are recomputed; carry them over by URL and check `Task.isCancelled`.

## Permissions
- Apple helper clients (`com.apple.*`) that have a TCC row but no registered `.app` show "App not found on this Mac". Harmless wording, but it could read as a stale grant; treat them separately if a real entry shows up (review 2026-12-22).
- When the same app and service have rows with equal `last_modified` in both databases, the first read wins (user database). Prefer the non-allowed row on a tie (review 2026-12-22).
- The "Changed" label is chosen with a language ternary instead of `BilingualLabel`; switch it if the language mechanism changes (review 2026-12-22).
- Only full access (`auth_value` 2) is listed; limited access and denials are not shown. Not verified per service on other macOS versions.
- If one of the two databases fails, the whole list is withheld on purpose: screen recording lives only in the system database, so a partial list would claim "nobody has it".

## Uninstall (rare cases)
- Removing only the preferences file of an orphan hides its other folders from the next scan.
- Two different apps with the same name can share one ~/Library folder.
- Folder symlinks and apps nested deeper than three levels are not scanned.

## iOS app (ios/)
- Scan results go stale when the library changes in Photos: register a PHPhotoLibraryChangeObserver and drop missing ids from the result (review 2026-12-15).
- Video compression is parked outside the repository (a local branch). Open before it can return: count savings by bytes on this iPhone (an iCloud-only original grows local use) and say space frees after Recently Deleted is emptied; re-fetch originals before commit so one vanished video does not drop the batch; clean leftover .mov files in tmp on launch; take the export error text from PHImageErrorKey (review 2026-12-15).
- Large categories (thousands of screenshots): each thumbnail runs PHAsset.fetchAssets on the main thread. Fetch a category's assets once and pass PHAsset down (review 2026-12-15).
- Thumbnail requests are not cancelled when a cell scrolls away (keep the PHImageRequestID, cancel in withTaskCancellationHandler); selectedItems is recomputed several times per render. Both matter only with thousands of files (review 2026-12-15).
- Duplicates on iCloud-optimised libraries: the thumbnail used for the hash can be a degraded preview, so identical photos may hash differently. Skip degraded images or note the limit (review 2026-12-15).
- "On iPhone" total is overstated when iOS answered locallyAvailable for only part of an item's resources; count only fully known items in the local figure (review 2026-12-15).
- Series list keeps gaps in group numbers after duplicates are removed; the duplicate confirmation pass shows no progress and re-requests thumbnails and feature prints already computed in the main loop (review 2026-12-15).
- Duplicate pair search compares all pairs inside each hash bucket (O(n^2/16) per band); a library of ~50k photos with skewed hashes could make the 80-90% stretch slow. Progress ranges (photos 0-0.8, duplicates 0.8-0.9) are not weighted by real cost. Kept copy of a duplicate group is hidden from Large videos and Series by design (review 2026-12-15).
- "On iPhone" figure mixes items with known local size and items where it is unknown (Item.freed falls back to full size); pre-existing, see localKnown (review 2026-12-15).
- Row labels and hints say "личных"/"won't touch Shared Library files" even when `sharedKnown` is false (iOS without the private property); the idle timer reset is unconditional rather than restoring the previous value; no unit tests for the iOS pure logic (nearHashPairs, anchorGroups, ScanResult.removing, dHash thresholds): extract into a testable target (review 2026-12-15).
- Documents category: classification runs on every non-screenshot photo with the 256 px thumbnail (below the classifier's native input), and the progress bar has no separate step for it. Accepted on a 7.5k library; measure on 10k+ and try a larger thumbnail for classification only if documents are missed (review 2026-12-22).
- Undeletable assets (synced from a computer via Finder/iTunes): neither the month review nor the scanner checks canPerform(.delete), so one such file in a batch makes deleteAssets fail for the whole batch with a generic error. Not reachable with iCloud Photos on (sync is disabled then). Fix candidates (includeAssetSourceTypes = .typeUserLibrary, or filtering by canPerform) must first be checked on a device not to hide Shared Library files (review 2026-12-22).
- Bursts in the scanner: default PHFetchOptions return only a burst's representative frame, so Similar/Duplicates/Screenshots may show one card for a whole burst, and deleting it may remove every frame while the size covers one file. Not verified on a device. The month review skips bursts for this reason (review 2026-12-22).
- Kept copy of a duplicate group is hidden from Large videos and Series (by design); Series group numbers keep gaps; idle timer reset is unconditional; progress ranges are not weighted by real cost. Video duplicate stage has a 120 s budget and 5 s per-request timeout (review 2026-12-15).
