# InkNotes Stylus Latency Baseline & Measurement Protocol

This document defines **InkNotes'** reproducible methodology and baseline numbers for measuring **stylus pen-to-pixel latency**, complementing the pure-Dart geometry micro-benchmarks in [`tool/benchmark_incremental_outline.dart`](../tool/benchmark_incremental_outline.dart).

> **Ink Pipeline Lock:** All latency instrumentation in [`lib/core/diagnostics/stylus_latency_tracker.dart`](../lib/core/diagnostics/stylus_latency_tracker.dart) is strictly opt-in, carries **zero overhead when inactive**, and makes **zero modifications** to the locked `lib/core/ink_engine/pipeline/` directory (`streamline = 0.0` zero-lag default).

---

## 1. End-to-End Glass-to-Ink Latency Decomposition

Total perceived pen-to-pixel latency on a tablet or pen display is the sum of five sequential stages:

```text
[1. Digitizer + OS Input]  +  [2. VSync Wait]  +  [3. Flutter Build/Paint]  +  [4. GPU Raster]  +  [5. Compositor + Display Scanout]
   (hardware / OS driver)       vsyncOverhead           buildDuration           rasterDuration        (OS swapchain + panel refresh)
   <-- unobservable in Dart --> <------------- measured by StylusLatencyTracker ------------->  <------- measured via 240 fps camera ------->
```

### What `StylusLatencyTracker` Measures (Monotonic Clock Domains)

[`StylusLatencyTracker`](../lib/core/diagnostics/stylus_latency_tracker.dart) observes active stylus events globally via `GestureBinding.instance.pointerRouter.addGlobalRoute` and pairs active frames with Flutter's `SchedulerBinding.instance.addTimingsCallback` (`FrameTiming`).

Every metric stays strictly within its own monotonic clock domain (never subtracting wall-clock `DateTime.now()` from `FrameTiming` timestamps):

| Metric | Clock Domain & Formula | Meaning |
| :--- | :--- | :--- |
| `vsyncOverhead` | `FrameTiming.vsyncOverhead` (`buildStart - vsyncStart`) | Delay between VSync signal and Flutter UI build start. |
| `build` | `FrameTiming.buildDuration` (`buildFinish - buildStart`) | Dart UI + `CanvasController` + ink outline + display-list recording time. |
| `raster` | `FrameTiming.rasterDuration` (`rasterFinish - rasterStart`) | Engine/GPU rasterization time for the active layer. |
| `totalSpan` | `FrameTiming.totalSpan` (`rasterFinish - vsyncStart`) | Complete Flutter frame time from VSync start to raster finish. |
| `pointerToBuildFinish` | Single monotonic `Stopwatch` (`postFrameCallback - earliestStylusEvent`) | Time from the earliest stylus `PointerDown`/`PointerMove` queued for the frame until the end of that frame's build/paint pass. |
| `pointerToRasterFinish` | `pointerToBuildFinish + max(0, FramePhase.rasterFinish - FramePhase.buildFinish)` | Monotonic software pen-to-raster-finish estimate combining same-clock `Stopwatch` input-to-build time with same-clock `FrameTiming` post-build raster time. |

---

## 2. Running the Reproducible Software Harness

Run the automated E2E latency benchmark on any supported desktop or Android device:

```bash
# Windows (primary locally verified host)
flutter test integration_test/stylus_latency_benchmark_test.dart -d windows

# Android device or emulator
flutter test integration_test/stylus_latency_benchmark_test.dart -d <android-device-id>

# Linux desktop
flutter test integration_test/stylus_latency_benchmark_test.dart -d linux
```

> **Debug vs. Profile builds:** `flutter test integration_test/...` builds in **Debug** mode by default (JIT + assertions enabled), which inflates `build` and `raster` timings relative to AOT `--profile` / `--release` builds. Always record the build mode (`debug` vs `profile`) alongside measured numbers. For real-device AOT frame timing checks, run with `--profile` on a physical Android tablet or desktop host.

The harness (`integration_test/stylus_latency_benchmark_test.dart`) executes:
1. **Warm-up:** 3 discarded strokes to warm up JIT, shaders, and layout caches.
2. **Scenario A — Short Cursive Strokes:** `12 × 36` stylus points at `120 Hz` input cadence (`8.33 ms` spacing, `streamline = 0.0`), simulating rapid note-taking letters.
3. **Scenario B — Continuous Long Stroke:** `1 × 600` stylus points at `120 Hz` cadence, exercising `IncrementalStrokeOutlineBuilder`'s `O(1)` live chunk baking (`chunkSamples = 32`).

---

## 3. Measured Software Baseline

### Environment
- **Host:** Windows x64 (`Windows 11`), Flutter `3.50.1` (`stable`), Dart `3.14.0`
- **Build Mode:** `debug` (`flutter test integration_test/stylus_latency_benchmark_test.dart -d windows`)
- **Ink Pipeline:** Default zero-lag path (`streamline = 0.0`, Fountain Pen, `chunkSamples = 32`)

### Scenario A — Short Cursive Strokes (`12 × 36` pts @ `120 Hz`)
- Active frames: `228` | Stylus pointer events: `432` | Frames `> 16.67 ms` (60 Hz): `32` | Frames `> 8.33 ms` (120 Hz): `228`

| Metric (ms) | p50 | p95 | p99 | max | mean |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `vsyncOverhead` | 0.79 | 2.75 | 13.60 | 21.94 | 1.22 |
| `build` | 1.83 | 3.34 | 9.75 | 13.01 | 2.20 |
| `raster` | 9.08 | 10.94 | 12.03 | 12.71 | 9.20 |
| `totalSpan` | 12.89 | 20.07 | 30.99 | 53.12 | 14.00 |
| `pointerToBuildFinish` | 6.69 | 12.28 | 18.74 | 50.42 | 7.15 |
| `pointerToRasterFinish` | 16.79 | 23.13 | 30.84 | 101.48 | 17.73 |

### Scenario B — Continuous Long Stroke (`600` pts @ `120 Hz`, live chunk baking)
- Active frames: `301` | Stylus pointer events: `600` | Frames `> 16.67 ms` (60 Hz): `32` | Frames `> 8.33 ms` (120 Hz): `301`

| Metric (ms) | p50 | p95 | p99 | max | mean |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `vsyncOverhead` | 0.74 | 1.58 | 1.97 | 14.60 | 0.88 |
| `build` | 1.05 | 2.25 | 2.73 | 3.58 | 1.05 |
| `raster` | 9.78 | 12.03 | 13.06 | 13.84 | 9.88 |
| `totalSpan` | 13.03 | 18.31 | 21.66 | 26.14 | 13.35 |
| `pointerToBuildFinish` | 6.65 | 8.59 | 14.12 | 17.30 | 6.85 |
| `pointerToRasterFinish` | 17.72 | 23.53 | 30.14 | 36.33 | 18.27 |

**Key Observations:**
- Dart UI `build` stays flat (`p50 = 1.05 ms`, `p99 = 2.73 ms` even in Debug mode!) across a 600-point continuous stroke, confirming `O(1)` incremental live chunk baking prevents frame-time growth on long strokes.
- The dominant contributor to software `pointerToRasterFinish` (`~17 ms` p50 in Debug) is frame rasterization (`~9–10 ms` in Debug) plus VSync pacing (`~6.7 ms` `pointerToBuildFinish`, roughly half a 60 Hz frame period).
- Future post-`1.0` latency reductions would target OS-level low-latency front-buffer rendering / predictive stylus APIs (Android `MotionEvent` prediction / `GLFrontBufferedRenderer`, Windows DirectInk) rather than altering the already-microsecond Dart geometry pipeline.

---

## 4. Standardized 240 fps High-Speed Camera Protocol (Real Hardware)

Because Dart cannot observe digitizer scan delay, OS compositor buffering, or panel pixel response, real hardware reports for [`docs/DEVICE_MATRIX.md`](DEVICE_MATRIX.md) use a simple, repeatable **240 fps smartphone camera protocol** (`4.17 ms/frame` resolution):

### Equipment & App Settings
1. **Camera:** Any smartphone capable of **240 fps slow-motion video** (1080p or 720p; avoid 60 fps as its `16.67 ms` granularity is too coarse). Place the phone on a tripod or steady stand perpendicular to the tablet screen.
2. **InkNotes build:** Official Release build (e.g., `1.0.0-rc.1`), **not** Debug mode.
3. **Canvas settings:**
   - Open a fresh A4 notebook with **Grid** or **Engineering Grid 5×5** template (white paper, `100%` zoom).
   - Select **Pen Slot 1 (Ballpoint or Fountain Pen)**, `baseWidth = 3.0`, **`streamline = 0.0`** (zero-lag default).
   - Keep screen brightness `>= 70%` and disable screen recording while filming (screen capture adds compositor latency).
   - Record the device's active **display refresh rate** (`60 Hz`, `90 Hz`, `120 Hz`, or `144 Hz`).

### Capture & Counting Procedure
1. Start 240 fps recording.
2. Draw **at least 5 steady, brisk straight strokes** (roughly `15–25 cm/s`, ~10–15 cm long) crossing clearly visible vertical grid lines.
3. Step through the 240 fps video frame by frame (e.g., VLC `E` key, Photos scrubber, or `ffmpeg` frame dump):
   - **Frame $F_0$ (Physical Crossing):** The exact frame where the physical stylus nib crosses a chosen vertical grid line.
   - **Frame $F_1$ (Visual Ink Arrival):** The first frame where the rendered ink tip visibly reaches or crosses that same vertical grid line.
4. Compute latency per trial:
   $$\text{Latency (ms)} = (F_1 - F_0) \times \frac{1000}{240} \approx (F_1 - F_0) \times 4.17\text{ ms}$$
5. Repeat across **5+ trials** and report the **median** and **min–max range** (for example: `37.5 ms median (33–42 ms, 120 Hz, streamline=0.0)`), optionally accompanied by the physical distance gap in millimeters if preferred.

### Submitting Your Measurements
Share your hardware measurements using the [**Hardware & Stylus Report**](../.github/ISSUE_TEMPLATE/device_report.yml) issue template so results can be added to [`docs/DEVICE_MATRIX.md`](DEVICE_MATRIX.md).
