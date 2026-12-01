# Image Preview Plus — Requirements Doc

Nov 30, 2026 · @Mathias

## Overview

Image Preview Plus is a fast, native macOS image viewer that sits between Apple's Preview and library tools like Lightroom: open a file instantly, flip through its folder, and do a few common jobs (rotate, crop, pick favorites, move the picks) without importing anything.

Preview is light but does almost nothing; even moving to the next image in a folder is awkward. Lightroom-style tools do everything but need an import step and a library. This app keeps Preview's open-and-go feel and adds only the features people reach for while culling a folder of photos.

**Target workflow:** open a folder of photos, swipe through quickly, star the good ones, then move or copy them somewhere (for post-processing, or to send to family).

**Goals**

- Opening, closing and next/previous feel instant.
- No import, no library, no database. The folder on disk is the source of truth.
- Learnable in a minute: buttons for the main actions, not nested menus.

**Non-goals**

- Image adjustments (exposure, brightness, color).
- Catalogs, tags, keywords, multiple rating levels.
- Support for older Macs or older macOS versions.

## Platform and tech constraints

Speed beats compatibility: build for the newest macOS on Apple Silicon only, in Swift, with GPU-composited rendering and no full Xcode install.

| Area | Requirement |
| --- | --- |
| OS | Current macOS release only (macOS 26). No backward compatibility. |
| Hardware | Apple Silicon only. No Intel build. |
| Language | Swift. AppKit for the image view and window (lowest overhead); SwiftUI is acceptable for the sidebar if it does not slow launch. |
| Rendering | Draw through Core Animation layers (GPU-composited). Zoom and pan are layer transforms, not redraws. |
| Decoding | Apple ImageIO for all formats (hardware-accelerated JPEG/HEIC). Decode downsampled to screen size for fit view; decode full resolution only when zoomed past fit. |
| Build | Swift Package Manager with the Xcode Command Line Tools only (`xcode-select --install`), no Xcode.app. A small script runs `swift build -c release`, assembles the `.app` bundle (Info.plist, icon) and ad-hoc signs it (`codesign -s -`). |
| Shaders | No `.metal` source files: the Metal compiler is not part of the Command Line Tools. If a custom shader is ever needed, compile it at runtime from a source string. |
| Sandbox | Run unsandboxed (personal build, not App Store). A sandboxed app opened on one file cannot read the rest of its folder, which breaks next/previous. |
| File types | Register as a viewer for all supported types so it can be set as the default app in Finder's Get Info. |

## Supported image formats

JPEG, PNG, HEIC, WebP and GIF are required; anything else macOS decodes for free is shown but gets no extra work.

| Format | View | Rotate | Crop / Save | Notes |
| --- | --- | --- | --- | --- |
| JPEG | Yes | Yes | Yes | Camera and web default. |
| PNG | Yes | Yes | Yes | Web downloads, screenshots. |
| HEIC / HEIF | Yes | Yes (stretch) | Yes (stretch) | iPhone default. Rotation uses the same metadata path as JPEG, so it is cheap to include. |
| WebP | Yes | No | Save As PNG/JPEG only | ImageIO decodes WebP but cannot write it. |
| GIF | Yes, animated | No | No | Play animation; first frame shown while loading. |
| AVIF, JPEG XL, TIFF, BMP | Yes, if ImageIO decodes it | No | No | Free via the system decoder; no dedicated testing. |
| WebM | No | No | No | WebM is a video format, out of scope. |

## Core viewing and navigation

Next and previous image is the most important feature in the app; everything else is secondary.

**Opening**

- Opening a single file shows it immediately, then loads the list of its folder in the background.
- Opening a folder (drag onto the Dock icon or File > Open) shows its first image.

**Folder order**

- Sort by file name using Finder-style natural order (`IMG_2.jpg` before `IMG_10.jpg`). Camera and phone names are already chronological, so no date sort is needed in v1.
- Only supported image files are listed; other files and subfolders are skipped.
- Watch the folder for changes (files added, removed, renamed) and update the list without losing the current image.

**Next / previous**

- Left and right arrow keys.
- Two-finger trackpad swipe left/right and Magic Mouse swipe.
- Optional on-screen arrows that appear on hover near the left and right edges.
- At the first or last image, stop (no wrap-around).
- Holding an arrow key skips through images; skipped images are not fully decoded.

**Zoom and pan**

- Default view is fit-to-window; images smaller than the window are shown at 100%, not enlarged.
- Pinch, Cmd +/−, and Cmd-scroll to zoom, centered on the cursor or pinch point.
- Zoom limits: smallest is fit-to-window, largest is 800% (sensible default, adjustable later).
- Double-click toggles between fit and 100%.
- When zoomed in, drag or scroll to pan; panning stops at the image edges.

## Performance: prefetch, cache, eviction

The next image should already be decoded by the time the user asks for it, while total memory stays under a fixed ceiling.

**Prefetch**

- After the current image is on screen, decode the next 2 images and the previous 1 in the background, favoring the direction the user is moving.
- Prefetch decodes at screen size (downsampled), not full resolution.
- Cancel prefetch work that is no longer needed (for example, when the user jumps far ahead in the browser).
- The first image opened may load without prefetch; every step after it should hit the cache.

**Cache and eviction**

- Keep decoded images in an LRU cache limited by bytes, not count: default ceiling is the smaller of 1 GB or 10% of physical memory.
- Never evict the current image or the images just ahead and behind it.
- Listen for system memory-pressure warnings and drop everything except the current image when they arrive.
- Thumbnails for the sidebar use a separate, smaller cache (default 100 MB).

**Targets (24 MP JPEG on an M-series Mac)**

| Action | Target |
| --- | --- |
| Launch to first image visible | under 300 ms |
| Next/previous, image already prefetched | under 16 ms (one frame) |
| Next/previous, not prefetched | under 150 ms |
| Idle memory with cache full | under the cache ceiling plus about 100 MB |

## Sidebar

A collapsible right-hand sidebar, hidden by default, holds two tabs: Info and Browser. It opens and closes with a toolbar button and a shortcut, and remembers its width.

**Info tab** shows, for the current image:

- File: name, folder path, size, format, pixel dimensions, color profile, created and modified dates.
- Camera (EXIF): make, model, lens, focal length, aperture, shutter speed, ISO, date taken.
- Location: GPS coordinates, if present.
- A small preview of the image at the top.
- Fields that are missing are hidden, not shown as empty.

**Browser tab** shows the images in the current folder:

- A vertical list or grid of thumbnails in folder order; clicking one opens it.
- The current image is highlighted and kept in view as the user navigates.
- Starred images show a star badge.
- A filter toggle: All / Starred only.
- Actions for starred images live here (see Actions on starred images).
- Thumbnails load lazily for visible rows only, using embedded camera thumbnails when present. If thumbnails turn out too costly, fall back to a file-name list.
- Stretch, only if cheap: go up one folder level or into a subfolder.

## Rotation

Two toolbar buttons rotate the image 90° counter-clockwise or clockwise, and the change is saved automatically and losslessly with no confirmation dialog.

- Buttons are always visible in the toolbar; shortcuts Cmd-L (left) and Cmd-R (right).
- The view rotates instantly; the file is written in the background.
- Several presses in a row are combined into one write (debounced, about 1 second after the last press, or when the user moves to another image).
- **JPEG and HEIC:** change only the EXIF Orientation tag (via ImageIO's copy-image-source API). Pixel data is untouched, so there is no quality loss and no need to match the original encoder settings. All modern apps honor this tag.
- **PNG:** rotate the pixels and re-encode. PNG is lossless, so nothing is lost.
- Other formats: rotate buttons are disabled.
- Writes are atomic (write a temp file, then swap it in) so a crash never leaves a broken file. File modification date updates; created date is kept.
- If the file is read-only or the write fails, show a small non-blocking notice and keep the rotated view.

## Crop mode

A free-form crop: drag handles to frame the keep area, see the exact pixel size, then Save or Save As.

**Entering and leaving**

- A Crop button in the toolbar (shortcut C) enters crop mode; Esc or Cancel leaves without changes.
- Navigation to other images is disabled while in crop mode.

**Interaction**

- The crop rectangle starts at the full image.
- The area outside the rectangle is dimmed; the kept area stays at full brightness.
- Corner handles move freely in both directions.
- Edge handles (middle of each side) move only that side, in one direction.
- Dragging inside the rectangle moves it without resizing.
- The rectangle cannot go outside the image.

**Size readout**

- A bottom bar shows the crop size in pixels (for example, `3024 × 3024`) and its aspect ratio (for example, `1:1`), updating live while dragging. This lets the user hit a ratio by eye without an aspect lock.
- No aspect-ratio lock in v1. Add later only if it is trivial.

**Saving**

- Top-right buttons: **Save** and **Save As…**.
- Save overwrites the original after a confirmation dialog (with a "Don't ask again" option).
- Save As opens the standard save panel, defaulting to `<name>-cropped.<ext>` in the same folder.
- Cropping re-encodes the image. JPEG saves at quality 0.92 by default (see open questions); PNG is lossless; HEIC saves as HEIC.
- WebP and other read-only formats offer Save As only, to PNG or JPEG.
- Metadata (EXIF, color profile) is kept; pixel dimensions are updated.
- The crop applies to the image as displayed, so a rotated image crops correctly.

## Starring and the per-folder sidecar file

One star marker per image, toggled with a single button or key, saved in a small hidden JSON file inside the folder.

- A star button in the toolbar and the S key toggle the star on the current image.
- The star state is visible on the image view (filled star in the toolbar) and in the Browser tab.
- Only one marker type in v1: starred or not. No colors or rating levels.

**Sidecar file**

- File name: `.imagepreviewplus.json` in the image folder. Created only when the first image is starred.
- Loaded automatically when a folder is opened.
- Written atomically after every change.
- If the folder is not writable (read-only volume, network share), store the same data in the app's Application Support folder, keyed by the folder path.
- Images are matched by file name. Renaming a file outside the app loses its star; that is acceptable in v1.

Proposed format:

```json
{
  "version": 1,
  "starred": ["IMG_0412.HEIC", "IMG_0419.HEIC"]
}
```

## Actions on starred images

Three actions apply to all starred images in the folder; the default is a one-click move into a `Selected` subfolder, which is instant because nothing is copied.

| Action | What it does | Why |
| --- | --- | --- |
| **Move to "Selected"** (primary button) | Creates `Selected/` inside the current folder if needed and moves the starred files into it. | Same-volume move is a rename: instant, even on slow media. |
| **Move to…** | Folder picker, then moves the starred files there. | Hand off to another project folder. |
| **Copy to…** | Folder picker, then copies the starred files there. Originals stay. | Send picks to a USB stick or a shared folder. |

Rules for all actions:

- No delete action of any kind, including "delete the rest". Destructive bulk actions are out of scope.
- Never overwrite: on a name clash, add a suffix (`IMG_0412 (1).HEIC`).
- Copies and cross-volume moves run in the background with a progress bar and a Cancel button, since slow media can take minutes.
- After a move, the moved files leave the folder list and their entries are removed from the sidecar. If the current image was moved, show the next one.
- Buttons are disabled when nothing is starred; their labels show the count ("Move 12 to Selected").
- Stretch: "Reveal in Finder" after the action finishes.

## Window behavior, shortcuts and defaults

The window is a plain image canvas with a slim toolbar, and it behaves like any well-made Mac app: it remembers its size, resizes smoothly and supports full screen.

- Window size and position are remembered between launches.
- Resizing the window keeps the view mode: fit stays fit; an explicit zoom level stays the same and keeps the same point centered.
- Moving to another image resets to fit-to-window.
- Full screen (Ctrl-Cmd-F) hides the toolbar until the pointer reaches the top edge.
- The title shows the file name and position in the folder (for example, `IMG_0412.HEIC — 14 of 230`).
- Dark gray canvas background by default; follows the system light/dark setting for chrome.
- Toolbar, left to right: Rotate left, Rotate right, Crop, Star, Sidebar toggle.

| Action | Shortcut |
| --- | --- |
| Next / previous image | Right / Left arrow, or swipe |
| First / last image | Home / End |
| Zoom in / out | Cmd + / Cmd −, pinch, Cmd-scroll |
| Fit to window | Cmd 0 |
| Actual size (100%) | Cmd 1 |
| Toggle fit / 100% | Double-click |
| Rotate left / right | Cmd L / Cmd R |
| Crop mode | C (Esc to cancel) |
| Star / unstar | S |
| Toggle sidebar | Cmd Option S |
| Full screen | Ctrl Cmd F |

## Out of scope and future ideas

v1 is viewing, rotate, crop, star and move/copy; everything below is deliberately left out.

**Out of scope for v1**

- Image adjustments: exposure, brightness, contrast, color, filters.
- Delete, "delete the rest", or any other bulk destructive action.
- Multiple marker types, colors or star ratings.
- Aspect-ratio lock in crop mode.
- Rotation or editing for WebP, GIF, AVIF and other formats beyond JPEG, PNG and HEIC.
- Video (including WebM) and RAW editing.
- Libraries, catalogs, import steps, recursive folder views.
- Intel Macs and older macOS versions.

**Future ideas**

- More sidebar tabs, such as basic exposure adjustments.
- Aspect-ratio presets for crop (1:1, 4:3, 16:9).
- Folder navigation in the Browser tab (up a level, into subfolders).
- Sort by date taken.

## Acceptance criteria and open questions

v1 is done when the culling workflow runs start to finish on a folder of 500 iPhone photos with no visible wait between images.

**Acceptance criteria**

- [ ] Builds with `swift build` and the Command Line Tools only; script produces a launchable, signed `.app`.
- [ ] Opens JPEG, PNG, HEIC, WebP and animated GIF; double-clicking a file in Finder opens it when set as default.
- [ ] Arrow keys and swipes step through a 500-image folder in name order, prefetched steps under 16 ms.
- [ ] Memory stays under the cache ceiling while stepping through the whole folder.
- [ ] Rotating a JPEG or HEIC changes only its orientation tag; file is otherwise byte-identical in pixel data.
- [ ] Crop shows live pixel size and ratio; Save asks before overwriting; Save As writes a new file.
- [ ] Stars survive closing and reopening the folder, via `.imagepreviewplus.json`.
- [ ] "Move to Selected" moves all starred files and never overwrites an existing file.
- [ ] Sidebar is hidden on first launch and remembers its state and width afterwards.

**Open questions**

- JPEG crop quality: is a fixed 0.92 fine, or should the app estimate the original's quality from its quantization tables?
- Zoom on next image: reset to fit (current spec), or keep the zoom level and position for comparing similar shots?
- Should Save after crop keep a one-step undo (back up the original until the app quits)?
- Is the `Selected` folder name right, or should the user be asked once and remembered?
