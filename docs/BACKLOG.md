# Backlog

## Build and release
- `--build-system native` (Scripts/build_app.sh) is deprecated in Swift 6.4. When it
  is removed the build fails; find a replacement that still records the real SDK version.
- `.github/workflows/release.yml` pins neither the runner image nor the Xcode version, so
  the SDK of a published release can differ from the one tested locally.

## UI
- AboutView still uses `fixedSize(horizontal: false, vertical: true)`, which blanked the
  Uninstall section. It sits inside a Form there; not reproduced.

## Uninstall (rare cases)
- Removing only the preferences file of an orphan hides its other folders from the next scan.
- Two different apps with the same name can share one ~/Library folder.
- Folder symlinks and apps nested deeper than three levels are not scanned.

## iOS app (ios/)
- Scan results go stale when the library changes in Photos: register a PHPhotoLibraryChangeObserver and drop missing ids from the result (review 2026-12-15).
