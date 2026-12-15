# iXAK for iPhone

A personal iPhone app that frees up storage in the photo library. Not on the App Store.

Everything runs on the device. Nothing is sent anywhere.

## What it does

- **Duplicates** - practically identical photos anywhere in the library, also copies saved months apart. A 64-bit difference hash of a 9x8 grayscale copy (within 10 bits) only picks candidates, up to 20 per photo; each match is then confirmed by Vision feature-print distance and the aspect ratio, so two shots of one scene are not taken for copies. Shots taken 0.001 to 10 seconds apart are never copies (burst frames). Plain and nearly plain frames (sky, a wall, a black shot) are not hashed. Videos are matched by duration (within 0.1 s), aspect ratio and three frames (10%, 50%, 90%) compared by Vision; videos stored only in iCloud are skipped. The best file comes first: most pixels, then biggest, then earliest.
- **Series** - similar but not identical shots taken within 5 minutes of each other (Vision feature prints). Photos already listed as duplicates are not repeated here.
- Nothing is ticked automatically: you tick what to delete, or use "all but the first" on a group. Unticked means kept.
- **Screenshots**
- **Large videos** (100 MB and up), biggest first. Videos whose size iOS has not reported yet are counted and listed as "not checked", not guessed.
- Sizes are shown twice: what leaves this iPhone, and the full size including iCloud.
- Files in the iCloud Shared Library get a badge. "All but the first" skips them; a separate "...and shared" button ticks them too. Counts and totals cover personal files only, with "shared N more" shown next to them. Deleting shared files always asks first, since it removes them for every participant.

Deleting moves files to Recently Deleted (30 days); the space on the iPhone comes back when that album is emptied, and the app says so. It asks again if a group of duplicates or a series would lose every copy or frame.

## Caveats

- Two flags come from private properties, which would not pass App Store review: `participatesInLibraryScope` on `PHAsset` (Shared Library) and `locallyAvailable` on `PHAssetResource` (is the file on this iPhone). Both are checked with `responds(to:)` on each object (Photos returns private subclasses, so a class-level check is wrong). If a future iOS drops them, the app shows only the full size and says on screen that it cannot tell Shared Library files apart. File sizes use the public `dataSize` (iOS 27).
- With limited photo access only the chosen photos are scanned; the app says so.
- Series are only compared with neighbours in time. Duplicates are not, but their hashes must be within 10 of 64 bits and each pair is confirmed by Vision and aspect ratio: a cropped or heavily filtered copy is not found, and a photo with more than 20 near-hash neighbours is only checked against 20 of them.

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
