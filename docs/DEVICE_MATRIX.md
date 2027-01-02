# InkNotes Hardware & Device Compatibility Matrix (`1.0.0-rc.1`)

This matrix tracks verified real-world stylus, digitizer, and platform behavior across **Windows**, **Android**, **Linux**, and **macOS** ahead of **InkNotes `1.0.0`**.

> **How to contribute a device report:** Run the [10-Minute `1.0.0-rc.1` Tester Checklist](#3-10-minute-100-rc1-tester-checklist) on your hardware and submit results via the [**Hardware & Stylus Report**](https://github.com/paoloojs/inknotes/issues/new?template=device_report.yml) issue template.

---

## 1. Platform Support Status

| Platform | Status | CI & Verification Notes |
| :--- | :---: | :--- |
| **Windows (x64)** | ✅ Primary | Locally verified primary development target. Full test suite, canonical golden visual baselines, E2E flows, and debug/release builds verified on every PR/release. |
| **Android (`arm64-v8a`)** | ✅ Supported | Release APK (`arm64-v8a`, R8-minified) + Kotlin JUnit intent tests + Android Emulator E2E suite on `ubuntu-latest` KVM. Real-device stylus reports collected below for `1.0.0-rc.1`. |
| **Linux (x64)** | ⚠️ Community-Verified | Pre-built `.AppImage` and `.tar.gz` built on `ubuntu-latest`. Pure-Dart core & POSIX paths verified in CI; X11/Wayland digitizer coverage relies on community hardware reports. |
| **macOS (Apple Silicon / Intel)** | 🧪 **Experimental** | **Explicitly Experimental until CI & App Sandbox verification are complete.** `macos-latest` CI runners are not currently acquired on this repository's GitHub account, builds are unsigned/unnotarized (Gatekeeper bypass required), and macOS App Sandbox entitlements / Apple Pencil Sidecar / Wacom drivers have not yet been verified on physical macOS hardware. |

### Matrix Status Legend
- `✅ Verified` — Tested on physical hardware with expected behavior.
- `⚠️ Partial` — Works with known hardware/OS caveats documented in Notes.
- `❌ Blocked` — Broken or unusable on this device; tracked by an open issue.
- `🧪 Experimental` — Best-effort build; not yet CI- or hardware-verified.
- `⬜ Untested` — Awaiting `1.0.0-rc.1` community tester reports.

---

## 2. Stylus & Digitizer Matrix

| Device & OS | Stylus / Protocol | Palm Rejection & Cooldown | Barrel / Side Button | Pressure & Tilt | Latency (240 fps / Perceived) | PDF, Split View & Sync | Tested Build | Status | Notes |
| :--- | :--- | :---: | :---: | :---: | :--- | :---: | :---: | :---: | :--- |
| **Windows x64 Desktop (Reference)**<br>Windows 11 | Mouse / Synthetic Stylus | ✅ | ✅ | ✅ (sim/HW) | `16.8 ms` p50 software (`Debug`, see [LATENCY_BASELINE.md](LATENCY_BASELINE.md)) | ✅ | `0.9.6` / `f1` | ✅ Verified | Reference CI & local verification host; hardware pen tablets tested separately below. |
| **Lenovo Idea Tab 11**<br>Android 16 | Active / Capacitive Stylus (hover) | ⚠️ | ⬜ | ⬜ | ⬜ *(240 fps report pending)* | ⬜ | `v1.0.0` → `v1.0.1` → `v1.0.2` → `v1.0.3` → `v1.0.4` → `v1.0.5` *(re-test)* | ⚠️ Partial | Field-tested on `v1.0.0`; fixes landed in `v1.0.1` (#44, #45, #46), `v1.0.2` (#48), `v1.0.3` (#50, #51), `v1.0.4` (#53, #54), and `v1.0.5` (#56, #57) and ready for re-test on the `v1.0.5` APK: hover + palm rejection, stabilized 2-finger pinch-zoom without involuntary undo/spikes or hover stalls, 3-finger Redo during post-stylus cooldown, cross-page handoff (pen/highlighter/eraser/laser), Zoombox priority & parity, Two-Page Spread & Whiteboard parity, stroke raster cache & PDF/Android SAF export hardening, Sticky Notes/TextBox drag vs editing & rich-text stability, universal Lasso OBB rotation across all selections, Internal Links, Read-Only Mode enforcement, concurrent content-addressed sync, recursive library folders/backups, storage/security hardening, Android 15/16 `singleTask` intent bridge & desktop native hardening, LaTeX edge cases, narrow-viewport UI responsiveness & localization, native `TextPainter`/`ui.Codec` cleanup, async `LocalLogService`, and hot-path performance. |
| **Samsung Galaxy Tab S Series**<br>(S7 / S8 / S9 / S10, One UI / Android 13–15) | S Pen (Wacom EMR) | ⬜ | ⬜ | ⬜ | ⬜ *(240 fps report wanted)* | ⬜ | — | ⬜ Untested | Verify `kPrimaryStylusButton` hold/latch, hover palm cooldown (`1100 ms`), and DeX / Split View compact toolbar. |
| **Lenovo Tab P / M / Yoga Series**<br>(Android 12–14) | Lenovo Precision Pen 2/3 (AES / WGP / USI) | ⬜ | ⬜ | ⬜ | ⬜ *(240 fps report wanted)* | ⬜ | — | ⬜ Untested | Verify Bluetooth/USI `KeyEvent` side-button latch and `pressureMin..pressureMax` normalization. |
| **Microsoft Surface Pro / Go / Laptop Studio**<br>(Windows 11) | Surface Pen / Slim Pen 2 (MPP) | ⬜ | ⬜ | ⬜ | ⬜ *(240 fps report wanted)* | ⬜ | — | ⬜ Untested | Verify tail-end `invertedStylus` eraser, barrel button latch, and 120 Hz Dynamic Refresh Rate. |
| **Xiaomi Pad 6 / 6S Pro / 7**<br>(HyperOS / Android 13–15) | Xiaomi Smart Pen Gen 2 (Active BT) | ⬜ | ⬜ | ⬜ | ⬜ *(240 fps report wanted)* | ⬜ | — | ⬜ Untested | Verify secondary button mapping, `ACTION_VIEW` PDF intent via MIUI/HyperOS Files, and palm cooldown. |
| **Google Pixel Tablet / ChromeOS**<br>(Android 14–15) | USI 2.0 Stylus | ⬜ | ⬜ | ⬜ | ⬜ *(240 fps report wanted)* | ⬜ | — | ⬜ Untested | Verify USI 2.0 pressure curve and multi-instance Split View. |
| **Linux Desktop (X11 & Wayland)**<br>(Ubuntu / Fedora / Arch) | Wacom Intuos / Wacom One (EMR) | ⬜ | ⬜ | ⬜ | ⬜ *(240 fps report wanted)* | ⬜ | — | ⬜ Untested | Report session type (`X11` vs `Wayland`), `AppImage` vs `.tar.gz`, and `libsecret` credential storage. |
| **macOS (Apple Silicon / Intel)**<br>(macOS 14–15) | Wacom / Trackpad / Sidecar | 🧪 | 🧪 | 🧪 | 🧪 *(Experimental)* | 🧪 | — | 🧪 Experimental | Explicitly experimental until macOS CI runners, App Sandbox permissions, and real hardware are verified. |

---

## 3. 10-Minute `1.0.0-rc.1` Tester Checklist

Please run through this concise checklist on your device before submitting a hardware report:

### A. Core Writing & Stylus Ergonomics
- [ ] **Create & Persist:** Create a new notebook, draw 5–10 strokes with varying pressure (`streamline = 0.0`), tap **Back**, fully force-close and relaunch InkNotes, and verify all strokes reload identically.
- [ ] **Pressure & Tilt:** Enable Diagnostics bar (Tuning popover → *Input diagnostics*), verify `HW` (hardware pressure) vs `Sim`, inspect raw range `[min..max]`, and test Fountain Pen / Brush Pen / Pencil thickness response.
- [ ] **Palm Rejection & Cooldown:** Enable Palm Rejection in Settings (default `1100 ms` cooldown). Rest your palm on the screen while writing with the stylus; confirm zero stray palm marks and smooth 2-finger pinch-zoom / pan after lifting the pen.
- [ ] **Barrel / Side Button & Tail Eraser:** Test holding the stylus side button (configured to Eraser or Lasso in Settings → *Stylus & Touch Gestures*), verify the non-blocking latch badge appears and releases cleanly, and test inverted tail eraser if your stylus has one.
- [ ] **Multi-Finger Gestures:** Test 2-finger tap (`Undo`) and 3-finger tap (`Redo`) without triggering accidental pinch-zoom shifts.

### B. PDF, Layout & Power Workflows
- [ ] **PDF Import & Export:** Import a multi-page PDF, annotate with Pen + Highlighter (confirm highlighter renders beneath pen ink with zero lift-off jump), export to PDF, and open the exported PDF in an external viewer.
- [ ] **Android Intents *(Android only)*:** Share or open a `.pdf` and an image from another app (Files / Browser / Mail) into InkNotes and confirm clean import & opening.
- [ ] **Split View / Compact Toolbar *(Tablets)*:** Open InkNotes in Android Split-Screen (`width < 680 px`) and verify the 2-row compact toolbar and overflow menu remain unobstructed.
- [ ] **Zoombox & Two-Page Spread:** Toggle Zoombox (test writing + auto-advance) and Two-Page Spread View (test writing on both left and right pages).

### C. Offline-First Sync & Latency
- [ ] **Backup / Sync:** Export a `.inkpack` archive or run a Local Folder / Syncthing sync pass and confirm clean completion with zero errors.
- [ ] **Latency Observation:** Note perceived ink responsiveness (`60 Hz` / `90 Hz` / `120 Hz`), and optionally attach a **240 fps camera measurement** following [`docs/LATENCY_BASELINE.md`](LATENCY_BASELINE.md#4-standardized-240-fps-high-speed-camera-protocol-real-hardware).
