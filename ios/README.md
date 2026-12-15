# iXAK for iPhone

A personal iPhone app that frees up storage in the photo library. Not on the App Store.

Everything runs on the device. Nothing is sent anywhere.

## What it does

- **Similar photos** - bursts and near duplicates taken within 5 minutes of each other (Vision feature prints). The biggest file in each group is kept by default; you can pick another one in the full-screen viewer.
- **Screenshots**
- **Large videos** (100 MB and up) - delete, or re-encode to 1080p HEVC. Only plain videos are compressed: personal library, not hidden, no edits in Photos, no special capture mode (any media subtype at all). Everything else is skipped with a reason. Of those, a video is marked "will shrink" only if it is 4K or above about 16 Mbit/s. iPhone 1080p HEVC (6-12 Mbit/s) does not get smaller, so it is skipped before anything is downloaded from iCloud.
- **Blurry shots** - variance of the Laplacian on a small grayscale copy.
- Sizes are shown twice: what leaves this iPhone, and the full size including iCloud.
- Files in the iCloud Shared Library get a badge and are never compressed. Replacing one would delete it for every participant, and the copy would land in the personal library.

Deleting moves files to Recently Deleted (30 days). Compression replaces all originals in one Photos change, so a single "Don't Allow" leaves everything untouched.

## Caveats

- Two flags come from private properties, which would not pass App Store review: `participatesInLibraryScope` on `PHAsset` (Shared Library) and `locallyAvailable` on `PHAssetResource` (is the file on this iPhone). Both are checked with `responds(to:)` first. If a future iOS drops them, the Shared Library badge disappears and only the full size is shown, without the "on iPhone" split. File sizes use the public `dataSize` (iOS 27).
- Similar photos are only compared with neighbours in time. A copy saved a month later is not found.
- Compressed videos lose their album membership, captions and keywords.
- If there is not enough free space for one video, only that video is skipped.
- "Stop" finishes the current video, then throws away every copy made so far. Nothing is replaced.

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
