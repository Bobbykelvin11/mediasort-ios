# MediaSort (unsigned iOS IPA)

Automatically organizes and **labels** your saved photos and videos by the app they came from — WhatsApp, Snapchat, TikTok, Instagram, X (Twitter), Telegram, Facebook, CapCut, Safari/Downloads, Screenshots, Screen Recordings and Camera — and files them into matching albums in iPhone Photos.

## Features
- **Source detection engine** (`Shared/SourceDetector.swift`): filename patterns (WA0…, IMG-…-WA…, Snapchat-…, v0904…, lv_0_…, FB_IMG_…, RPReplay_…), PHAsset subtypes (screenshots, HDR/Portrait/Slo-mo), EXIF/TIFF/IPTC/PNG metadata, QuickTime metadata (software/encoder/comment) and existing source-app album membership. Custom keyword rules run first.
- **Album sorter** (`MediaSort/Services/MediaOrganizer.swift`): one-tap *Sort Entire Library* with live progress and per-app breakdown, live auto-sort via `PHPhotoLibraryChangeObserver`, background auto-sort via `BGAppRefreshTask` (`com.bobbymedia.mediasort.autosort`). Optional album prefix (`MediaSort · WhatsApp`).
- **Labels**: colour-coded source pills on every item, manual re-label (moves the item between albums), and *Save copy with label badge* (burns a corner badge onto a photo copy).
- **Share → MediaSort** extension: share photos/videos from any app, it auto-detects the app from links/filenames (or you pick), saves straight into that album and records the label in the App Group store.
- 4 tabs: Albums, Labeled feed, Rules, Activity.

## Honest iOS limits
iOS does not tell apps which app saved a photo. Detection relies on filenames, metadata and albums the apps create. Apps that strip everything (often WhatsApp/Snapchat saves named `IMG_1234.JPG`) land in **Unlabeled** — tap and pick a label once. Share → MediaSort is the 100% reliable path. Background runs are scheduled by iOS.

## Signing
Unsigned IPA from GitHub Actions (`.github/workflows/build-ipa.yml`). When signing keep the **PlugIns** folder and the App Group `group.com.bobbymedia.mediasort` (bundle IDs `com.bobbymedia.mediasort` / `com.bobbymedia.mediasort.share`). Without the App Group the extension still saves into albums; labels sync when the app opens.
