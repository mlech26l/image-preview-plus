# 🖼️ Image Preview Plus

**A fast, lightweight, native macOS image viewer for the 90% of workflows Apple Preview can't handle — without the weight of a photo library.**

macOS's built-in **Preview** opens quickly, but lacks everyday basics: flipping to the next image in a folder is awkward, there's no folder thumbnail browser, and there's no way to mark favorites while reviewing a shoot. On the other end, tools like Lightroom, Apple Photos, or DigiKam are heavy and force you into import steps, catalogs, and databases.

**Image Preview Plus** stays as light and instant as Preview, while adding just the features people actually reach for: effortless folder browsing, smooth zoom & pan, lossless rotation, free-form cropping, one-key starring, and safe batch moving/copying of your picks.

![Image Preview Plus — Main Viewer and Info Inspector](docs/images/viewer-info.png)

---

## ⚡ Why Image Preview Plus?

| Feature | Apple Preview | Lightroom / Photos | **Image Preview Plus** |
| --- | :---: | :---: | :---: |
| Instant open, no import or database | ✅ | ❌ | ✅ |
| Flip through a folder with `←` `→` or swipe | ⚠️ Awkward | ✅ | ✅ |
| Folder thumbnail browser | ❌ | ✅ | ✅ |
| Star favorites & move picks to a folder | ❌ | ⚠️ Heavy catalog | ✅ `.imagepreviewplus.json` |
| Lossless JPEG/HEIC rotation & free-form crop | ⚠️ Limited | ✅ | ✅ |
| Native AppKit + GPU-composited rendering | ✅ | ⚠️ Mixed | ✅ |

---

## 📂 Built for Fast Folder Culling

Open any single image or drop a folder onto the app — it displays the first image immediately, scans the rest of the folder in Finder-style natural order (`IMG_2.jpg` before `IMG_10.jpg`), and prefetches neighboring images in the background so stepping through hundreds of photos feels instantaneous.

![Image Preview Plus — Folder Browser and Culling Actions](docs/images/folder-browser.png)

### ✨ Key Features

- **⚡ Instant folder browsing**: Open one file and immediately step through its entire folder with arrow keys, two-finger trackpad swipes, Magic Mouse swipes, or hover arrows. Live folder watching tracks external additions, renames, and removals without losing your place.
- **🔍 GPU-composited zoom & pan**: Zoom with mouse scroll wheel, trackpad pinch, `⌘`/`⌃`-scroll, or Chrome/Firefox-style keyboard shortcuts (`⌘+` / `⌘=` / `⌘−` / `⌘0`). Decodes downsampled to screen size for instant stepping and seamlessly upgrades to full resolution when zoomed in.
- **🔄 Lossless rotation**: Press `⌘L` or `⌘R` to rotate instantly. JPEG and HEIC files update only their orientation tag via Apple ImageIO (`CGImageDestinationCopyImageSource`) so pixel data is untouched; PNGs rotate losslessly. Rapid presses coalesce into a single atomic background write that preserves file creation dates.
- **✂️ Free-form crop mode (`C`)**: Drag corner or edge handles with a dimmed surround, rule-of-thirds guides, and a live pixel size & aspect ratio readout (`3024 × 3024 • 1:1`). Overwrite safely with **Save** (confirmation with *"Don't ask again"*) or export a new file with **Save As…** while preserving EXIF and color profiles.
- **⭐ Starring without a database (`S`)**: Toggle stars on your favorite shots and filter the Browser to **Starred** only. Picks are saved atomically in a tiny hidden `.imagepreviewplus.json` inside the folder (created only when you star your first photo, with automatic fallback to Application Support on read-only volumes).
- **📦 Safe one-click culling**: Move starred photos into a `Selected/` subfolder (instant same-volume rename), **Move to…**, or **Copy to…** with progress bar, cancellation, and **Reveal in Finder**. Never deletes files and never overwrites name collisions (`IMG_0412 (1).HEIC`).
- **🗂️ Collapsible sidebar (`⌥⌘S`)**: Hidden on first launch, remembers its open state and width. Houses both the **Info** tab (file details, EXIF camera/lens/exposure data, GPS coordinates with Apple Maps link) and the **Browser** tab (lazy thumbnails, filter, and batch actions).

---

## 🧩 Supported Formats

| Format | View | Lossless Rotate | Crop / Save |
| --- | :---: | :---: | :---: |
| **JPEG** | ✅ | ✅ EXIF tag only | ✅ Save & Save As |
| **PNG** | ✅ | ✅ Lossless pixels | ✅ Save & Save As |
| **HEIC / HEIF** | ✅ | ✅ Orientation tag only | ✅ Save & Save As |
| **WebP** | ✅ | ❌ | ⚠️ Save As PNG / JPEG |
| **GIF** | ✅ Animated | ❌ | ❌ |
| **AVIF, JPEG XL, TIFF, BMP** | ✅ via ImageIO | ❌ | ⚠️ Save As PNG / JPEG |

---

## ⌨️ Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Open image or folder | `⌘O` |
| Copy image to clipboard | `⌘C` |
| Next / previous image | `→` / `←` or two-finger swipe |
| First / last image | `Home` / `End` |
| Zoom in / out | `⌘+` / `⌘=` / `⌘−`, mouse wheel, pinch, `⌘`/`⌃`-scroll |
| Reset zoom (fit to window) | `⌘0` |
| Actual size (100%) | `⌘1` |
| Toggle fit / 100% | Double-click |
| Rotate left / right | `⌘L` / `⌘R` |
| Crop mode | `C` (`Esc` to cancel) |
| Star / unstar | `S` |
| Toggle sidebar | `⌥⌘S` |
| Full screen | `⌃⌘F` |

---

## 🛠️ Build & Install

### Requirements

- **💻 Apple Silicon Mac** (`arm64`)
- **🍎 macOS 26** or newer
- **🧰 Xcode Command Line Tools** (`xcode-select --install`) — no full Xcode.app install needed

### Build the `.app` bundle

```bash
git clone https://github.com/mlech26l/image-preview-plus.git
cd image-preview-plus
./scripts/build-app.sh
```

This compiles the optimized `arm64` release binary with Swift Package Manager, generates the app icon, assembles `build/Image Preview Plus.app`, and ad-hoc signs it.

### Run or install

```bash
# Run directly
open "build/Image Preview Plus.app"

# Or copy to /Applications
cp -R "build/Image Preview Plus.app" /Applications/
```

### Set as default image viewer in Finder

1. Select a `.jpg`, `.png`, `.heic`, `.webp`, or `.gif` file in Finder and press **`⌘I`** (*Get Info*).
2. Under **Open with**, select **Image Preview Plus**.
3. Click **Change All…**.

---

## 🏗️ Architecture & Testing

Image Preview Plus is written in pure Swift with zero third-party dependencies:

- **`Sources/ImagePreviewPlusCore`**: Reusable core engine — Apple ImageIO decoding, directional background prefetching (`+2 / -1`), byte-capped LRU cache (`min(1 GB, 10% RAM)` + separate `100 MB` thumbnail cache) with memory-pressure eviction, `DispatchSource` folder watching, atomic EXIF/PNG rotation, cropping, sidecar persistence, and collision-free file transfers.
- **`Sources/ImagePreviewPlus`**: Pure AppKit UI using GPU-composited `CALayer` transforms for zero-redraw zoom, pan, and instant rotation preview.

Run the Swift Testing suite:

```bash
swift test --enable-swift-testing --disable-xctest
```

---

## 📄 License

MIT License — see [LICENSE](LICENSE) for details.
