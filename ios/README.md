# iXAK for iPhone

A personal iPhone app that frees up storage in the photo library. Not on the App Store.

Everything runs on the device. Nothing is sent anywhere.

## What it does

- **Similar photos** - bursts and near duplicates taken within 5 minutes of each other (Vision feature prints). Nothing is ticked automatically: you tick what to delete, or use "tick all but the first" on a group. Unticked means kept.
- **Screenshots**
- **Large videos** (100 MB and up), biggest first. Videos whose size iOS has not reported yet are counted and listed as "not checked", not guessed.
- Sizes are shown twice: what leaves this iPhone, and the full size including iCloud.
- Files in the iCloud Shared Library get a badge. Deleting them asks first, since it removes them for every participant.

Deleting moves files to Recently Deleted (30 days); the space on the iPhone comes back when that album is emptied, and the app says so. It asks again if a similar-photos group would lose every frame.

## Caveats

- Two flags come from private properties, which would not pass App Store review: `participatesInLibraryScope` on `PHAsset` (Shared Library) and `locallyAvailable` on `PHAssetResource` (is the file on this iPhone). Both are checked with `responds(to:)` on each object (Photos returns private subclasses, so a class-level check is wrong). If a future iOS drops them, the app shows only the full size and says on screen that it cannot tell Shared Library files apart. File sizes use the public `dataSize` (iOS 27).
- With limited photo access only the chosen photos are scanned; the app says so.
- Similar photos are only compared with neighbours in time. A copy saved a month later is not found.

## Removed: blurry shots

A "Blurry shots" category (variance of the Laplacian) was dropped: it found 2 photos on a real library, and each fix for false positives (panoramas, iCloud-only previews) uncovered another. Suggesting sharp photos for deletion is the worst mistake this app can make.

## Removed for now: video compression

An earlier build could re-encode large videos to 1080p HEVC. It is not in this version: every review round found another kind of video it could damage (Shared Library, Cinematic, hidden, edited), and with iCloud storage optimisation the saved size could be wrong. It may come back once the open items in [`docs/BACKLOG.md`](../docs/BACKLOG.md) are solved.

## Build and install

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The `.xcodeproj` is generated, not committed.

The signing team is not in the repo. Put yours in `ios/Local.xcconfig` (ignored by git):

```sh
cd ios
echo 'DEVELOPMENT_TEAM = <your Team ID>' > Local.xcconfig
xcodegen generate
open CleanerPhone.xcodeproj
```

From the command line, with the iPhone connected and Developer Mode on:

```sh
xcodebuild -project CleanerPhone.xcodeproj -scheme CleanerPhone \
  -destination 'id=<device UDID>' -allowProvisioningUpdates -derivedDataPath build build
xcrun devicectl device install app --device <device UDID> build/Build/Products/Debug-iphoneos/CleanerPhone.app
```

With a free Apple ID the signature lasts 7 days. The About screen shows the expiry date, and the home screen warns 2 days before.

The icon and the in-app logo are drawn by `Scripts/generate_icon.swift` (run it from `ios/`), using the same hedgehog paths as the Mac app.

Requires iOS 27.
