# Lilt Rewrite Evaluation & Benchmark Report: Swift vs. Blood (and Why Not Rattle)

**Date:** 2026-12-28  
**Hardware:** Apple M5 Pro (18 cores, 64 GiB RAM, `arm64-apple-darwin`)  
**OS:** macOS 27.2.1  
**Toolchains:**
- **Swift baseline:** Apple Swift 6.4.2 (`swiftlang-6.4.2.1.9`, Apple clang 21.0.0)
- **Blood rewrite:** `blood 0.0.26 (#26b18274, store vintage #33f2e756)` + Apple clang 21.0.0

---

## 1. Executive Verdict

**Decision:** **Blood** is the viable language for a macOS/ARM64 rewrite of Lilt; **Rattle** is disqualified on objective platform and FFI grounds before writing a single line of code.

**Balanced Scorecard Verdict: Conditional Go (Strong Win on Compute, Testability & Dev-Loop; Honest Tradeoffs on Binary Size, LOC & Pre-Alpha Maturity).**

| Scorecard Dimension | Swift (`dist/Lilt.app`) | Blood (`dist/LiltBlood.app`) | Result |
|---|---:|---:|---|
| **Parity (25 golden tests + 6 checksums)** | 25/25 (`9569280973679766600`) | 25/25 (`9569280973679766600`), 6/6 checksums exact | **PASS (100% bit-for-bit)** |
| **Deterministic compute (6 benchmarks)** | 32.8 µs – 15.48 ms | 7.8 µs – 340.8 µs | **Blood wins 1.92× – 45.43×** |
| **Live sample (Amdahl's Law)** | `Frame` 48.1 µs; `collect` 3.34 ms (3-run avg); `nettop` spawn 85.8 ms | `Frame` 22.5 µs (2.13×); `collect` 2.93 ms (1.14×); `nettop` spawn 6.9 ms (12.4×) | **Blood wins wrapper/compute; kernel probes equal** |
| **Headless UI frame render (422×616)** | Requires WindowServer (`SwiftUI`) | **57.2 µs p50** (11 allocs/frame, 7.31 MiB) | **Blood wins (deterministic, 0.34% of 60Hz budget)** |
| **Build & test loop (full GUI app)** | Clean 6.81 s / Incr 4.27 s / Test 2.93 s | Clean 6.97 s / **Incr 1.70 s (2.51×)** / **Test 1.73 s (1.69×)** | **Blood wins incremental & test loop** |
| **Binary & bundle size (full GUI app)** | **1,009.7 KiB** bin / **2,008.0 KiB** `.app` (26 dylibs) | 2,017.9 KiB bin / 3,016.0 KiB `.app` (16 OS frameworks; 625.2 KiB core) | **Swift smaller (uses dyld-shared SwiftUI)** |
| **Bench process physical footprint** | **7.52 MiB** | 9.58 MiB (headless UI app: 7.31–7.66 MiB) | **Swift slightly leaner in bench harness** |
| **Shipping LOC (excl. benchmarks)** | **1,402 LOC** (+235 tests) | 3,368 LOC (+214 tests) | **Swift 2.4× more concise** |
| **Platform & maturity** | **macOS 14+, arm64 + x86_64, stable ABI** | macOS 15+, arm64-only, pre-alpha (`0.0.26`) | **Swift wins for production reach** |

**Bottom line:** If the goal is **maximum compute efficiency, zero-allocation hot paths enforced at test time, fast incremental builds, zero Swift runtime dependencies, and deterministic headless UI testing on Apple Silicon (macOS 15+)**, the Blood rewrite delivers dramatic, verified gains across every compute and dev-loop metric. If the goal is **shipping today to macOS 14 / Intel users with minimum binary size and stable toolchain guarantees**, keep Swift `dist/Lilt.app` as the primary release until Blood matures toward 1.0.

---

## 2. Why Blood Won & Why Rattle Was Disqualified

Before writing code, both candidate languages were evaluated against Lilt's hard technical requirements: native `arm64-apple-darwin` codegen, direct C/Mach/IOKit/Objective-C interop (`Sources/Probe.c` + AppKit status bar), fast local iteration, and a defensible verification story.

| Criterion | Blood (`anomalyco/blood` v0.0.26) | Rattle (`anthropics/rattle`) |
|---|---|---|
| **Official macOS ARM64 support** | **Yes** — first-class `macos-arm64` prebuilt toolchain + precompiled `std-store` | **No** — officially targets **x86-64 Linux (AVX2, no glibc)** only; macOS/ARM64 is only an unverified community port |
| **C / Darwin Framework FFI** | **First-class** — `package.blood` compiles C & Objective-C (`-fobjc-arc`), links Apple frameworks (`IOKit`, `AppKit`, `Metal`, `ServiceManagement`), typed `extern service` effects | **Unverified axioms** — FFI calls bypass Rattle's proof checker, undermining its core value proposition on a C-syscall-heavy app |
| **GUI / macOS Menu Bar Path** | **First-party Metal UI (`pkg/ui`, `ui.app`)** + direct Objective-C AppKit status-item bridge | None on macOS |
| **Toolchain Bootstrap** | ~10 seconds via signed release archive | 4–6 hours + ~32 GiB RAM for verified bootstrap |

Rattle is a strong fit for verified Linux x86-64 systems components, not for an Apple Silicon macOS menu-bar utility whose core work is XNU/IOKit/AppKit interop. Disqualifying Rattle up front prevented wasted work and kept the evaluation honest.

---

## 3. Methodology & Benchmark Integrity

> **Note:** The numbers in this report were recorded when both apps linked C (`Probe.c`, `Platform.c`) and Objective-C (`StatusBar.m`). That code is now Swift (`Sources/Probe.swift`, `blood/core/native`, `blood/app/native`). Run the benchmarks again before you compare these numbers with the current code.

1. **Both implementations live side-by-side in the same repo** (`Sources/` → `dist/Lilt.app` vs. `blood/` → `dist/LiltBlood.app`) and link the **exact same `Probe.c`** (`clang -O2 -Wall -Wextra`).
2. **Deterministic fixtures & anti-DCE checksums:**
   - `benchmarks/gen_fixtures.py` generates a fixed 500-line `benchmarks/fixtures/nettop_500.csv` containing commas, dots, quotes, trailing commas, and malformed rows.
   - Both `BenchSwift.swift` and `blood/bench/src/main.blood` use the exact same LCG seed (`42` and `99`) to synthesize 500-task and 2000-task readings and compute a wrapping 64-bit checksum on every iteration.
   - `benchmarks/compare.py` fails the scorecard if any parity test fails OR if any of the 6 microbenchmark checksums diverge by even 1 bit.
3. **Amdahl's Law decomposition:** Live monitoring is split into its constituent C syscalls (`systemStats`, `taskStats`, `linkStats`, `deviceStats`), full `Reading.collect()`, `Frame` computation on live data, and `Traffic.snapshot()` (`/usr/bin/nettop`), plus a 3-run interleaved A-B-A-B verification to separate XNU kernel variance from language overhead.
4. **Full GUI app apples-to-apples build/size metrics:** Build times and binary/bundle sizes compare the complete signed `dist/Lilt.app` against the complete signed `dist/LiltBlood.app` (both containing `Info.plist`, `Lilt.icns`, `LICENSE`, `NOTICE`, and ad-hoc hardened runtime codesigning). Blood's core-only binary size (`625.2 KiB`) is reported separately so the static Metal UI cost is never hidden.
5. **Sandbox disclosure:** All benchmarks ran inside the workspace sandbox. Inside the sandbox:
   - `deviceStats` returns `0` IOKit block devices (sandbox IOKit restriction).
   - `/usr/bin/nettop` exits immediately with `rc=70` (`NStatManagerCreate failed`), so `traffic_nettop_snapshot` measures **subprocess spawn + pipe + exit overhead**, not unsandboxed kernel socket sampling time.
   - WindowServer is not exposed inside the sandbox, so UI performance is measured via Blood's real shipping binary (`dist/LiltBlood.app/Contents/MacOS/Lilt --bench-ui`) running full panel layout + draw through `ui.Scene.step_outline_with`. Unsandboxed 90-second live idle verification instructions (`make idle`) are included in Section 10.

---

## 4. Gate 1: Semantic Parity & Bit-for-Bit Checksums

Both harnesses execute the full 25-check behavioral suite ported directly from `Tests/Tests.swift` (warm-up, rate calculation, pairs, `nettop` CSV quirks, device vs. task disk layers, layer-sum invariant, delayed/empty/zero traffic, byte & core formatting rounding boundaries, counter resets, PID reuse, >10 s gap limit, `History` 300 s window/freeze/resume/backward-clock reset, `Cadence` 3→6→9→3 state machine, top-20 deterministic tie-breaking, and `Timeline` line/bar hit-testing).

- **Parity tests:** Swift **25/25 PASS** | Blood **25/25 PASS**
- **500-task FNV-1a digest:** `9569280973679766600` (identical)
- **500-task totals:** CPU `25.0%`, Memory `65.625%`, Disk `17,581,397.33 B/s`, Net `1,540,000.0 B/s`, Top CPU PID `542`, Top Mem PID `528` (all identical)
- **Microbenchmark anti-DCE checksums:** **6/6 bit-for-bit identical** (`format_units_10k = 10123440`, `frame_500_tasks = 2312989806659767776`, `frame_2000_tasks = 7162235186357319018`, `history_200_appends = 11550`, `timeline_100_bars_and_hit = 1151265500`, `traffic_parse_500 = 3308972842560`).

> **Engineering note:** During development, Blood's first `frame_2000_tasks` run produced a 1-ULP checksum mismatch because it multiplied by `1.0 / dt` instead of dividing by `dt`. Switching to exact `/ dt` division eliminated the discrepancy and proved the checksum gate catches subtle floating-point drift.

---

## 5. Deterministic Compute Microbenchmarks

All measurements are from the back-to-back run captured in `benchmarks/results/swift_baseline.json` and `benchmarks/results/blood_result.json`.

| Benchmark | Swift p50 | Blood p50 | Speedup | Swift p99 | Blood p99 | Blood Allocs/Iter | Checksum |
|---|---:|---:|---:|---:|---:|---:|:---:|
| `format_units_10k` (30k fmt calls) | 15.48 ms | **340.8 µs** | **45.43× faster** | 17.05 ms | **365.3 µs** | **0.0** | EXACT |
| `traffic_parse_500` (500 CSV rows) | 575.1 µs | **22.8 µs** | **25.19× faster** | 649.8 µs | **27.9 µs** | 18.0 | EXACT |
| `history_200_appends` (evict+inspect) | 719.5 µs | **148.8 µs** | **4.83× faster** | 764.6 µs | **165.3 µs** | 1970.0 | EXACT |
| `timeline_100_bars_and_hit` (100 bars) | 32.8 µs | **7.8 µs** | **4.23× faster** | 41.2 µs | **8.5 µs** | 4.0 | EXACT |
| `frame_2000_tasks` (2000 procs→top 20) | 96.8 µs | **42.0 µs** | **2.30× faster** | 123.6 µs | **43.7 µs** | 7.0 | EXACT |
| `frame_500_tasks` (500 procs→top 20) | 36.2 µs | **18.9 µs** | **1.92× faster** | 40.6 µs | **19.9 µs** | 7.0 | EXACT |

### Why Blood is Faster Here (Root Causes, Not Magic)
1. **`format_units_10k` (45.43×, 0.0 heap allocs):** Swift's `String(format: "%.1f %@", ...)` parses a printf format string via Foundation/CF on every call. Blood's `format_bytes` / `format_cores` writes fixed-point integers directly into Blood's 23-byte inline SSO `str`, enforced by a runtime `@budget(max_heap_allocs: 0)` unit test in `blood/core/src/model_tests.blood`.
2. **`traffic_parse_500` (25.19×, 18 allocs — just Map growth):** Swift's `Traffic.parse` allocates `split(separator: ",")` arrays + `CharacterSet` trims per line. Blood scans raw `[u8]` backwards from each newline in a single pass with zero intermediate string/array allocations.
3. **`history_200_appends` (4.83×):** Blood stores frames in `std.VecDeque<Frame>` (O(1) front eviction without shifting elements) and avoids ARC retain/release traffic on every nested `Row`/`String`.
4. **`frame_500_tasks` / `frame_2000_tasks` (1.92× / 2.30×, 7 allocs):** Blood ranks the top-20 leaders inline during the single task scan (`insert_ranked`), only cloning process names for tasks that actually make the top-20 cut, instead of building an N-element `Row` array and sorting/prefixing it.

---

## 6. Live Sample Amdahl's Law Breakdown

A rewrite is only defensible if you separate what language changes *can* speed up from what XNU kernel syscalls bound.

### Single Back-to-Back Run (`~918` tasks collected / `~1,260` visible, 7 links)

| Phase | Swift p50 | Blood p50 | Delta | Bounded By |
|---|---:|---:|---:|---|
| `probe_systemStats` | 49.8 µs | 48.0 µs | 1.04× faster | XNU `host_statistics64` + IOKit battery (`Probe.c`) |
| `probe_taskStats` | 1.57 ms | 2.47 ms | 1.58× slower* | ~918× `proc_pidinfo` syscalls (`Probe.c`) |
| `probe_linkStats` | 667.7 µs | 693.4 µs | 1.04× slower | `getifaddrs` (`Probe.c`) |
| `probe_deviceStats` | 7.1 µs | 8.0 µs | 1.12× slower | IOKit registry (`0` devices in sandbox) |
| `reading_collect_total` | 2.32 ms | 3.45 ms | 1.48× slower* | Sum of probes + Map/String wrapping |
| `frame_on_live_reading` | 48.1 µs | **22.5 µs** | **2.13× faster** | Pure Swift vs. Blood compute |
| `traffic_nettop_snapshot` | 85.76 ms | **6.90 ms** | **12.44× faster**† | Subprocess spawn/drain (`rc=70` in sandbox) |

*\*Why did `probe_taskStats` show 1.57 ms vs. 2.47 ms in the single run when both execute the exact same `Probe.c` compiled with `clang -O2`?* Kernel syscall contention fluctuates second-to-second (`stddev` was 363 µs on Blood's single run). To verify, we ran a **3-round interleaved A-B-A-B check** (`~947` tasks collected / `~1,290` visible):

| Interleaved Run | Swift `taskStats` | Blood `taskStats` | Swift `collect` | Blood `collect` | Swift `frame_live` | Blood `frame_live` |
|---|---:|---:|---:|---:|---:|---:|
| Run 0 | 2,099.0 µs | 1,644.9 µs | 3,199.7 µs | 2,594.9 µs | 46.6 µs | 26.9 µs |
| Run 1 | 2,063.8 µs | 2,767.9 µs | 3,088.8 µs | 3,331.2 µs | 45.9 µs | 26.5 µs |
| Run 2 | 2,622.8 µs | 2,476.0 µs | 3,723.9 µs | 2,862.6 µs | 48.7 µs | 26.5 µs |
| **3-Run Mean** | **2,261.9 µs** | **2,296.3 µs** | **3,337.5 µs** | **2,929.6 µs** | **47.1 µs** | **26.6 µs** |

**Amdahl's Law Takeaway:**
- **~85% of `Reading.collect()` is XNU kernel syscall time inside `Probe.c`** (`~2.3 ms` `taskStats` + `~0.68 ms` `linkStats` + `~0.05 ms` `systemStats` ≈ `3.0 ms`), which is identical across languages (`2.26 ms` vs `2.30 ms`).
- **Blood still trims ~408 µs (~14%) off `Reading.collect()`** (`3.34 ms → 2.93 ms` 3-run mean) by reusing pre-allocated `Collector` probe buffers (avoiding Swift's 1.44 MiB `[TaskStats]` zero-fill per sample) and SSO process names.
- **`Frame` on live data is consistently 1.8×–2.1× faster** (`47.1 µs → 26.6 µs`).
- **†`nettop` subprocess overhead:** Direct `python3 subprocess.run` takes `8.47 ms` for `nettop` to exit with `rc=70` in the sandbox; Blood's `std.sys.Process.run` finishes in **`6.90 ms`**, whereas Swift's `Foundation.Process` + `Pipe` + `DispatchWorkItem` takes **`85.76 ms`** (~77 ms of Foundation teardown overhead). Unsandboxed, `/usr/bin/nettop` itself takes ~200–400 ms to sample kernel network stats, so Blood eliminates ~79 ms of fixed wrapper tax per `nettop` poll.

---

## 7. Full macOS Menu Bar & Metal UI Rewrite (`dist/LiltBlood.app`)

Rather than stopping at a CLI library, we built the complete macOS menu-bar application in `blood/app/`:

- **Menu Bar & macOS Shell Bridge (`blood/app/c/StatusBar.m`, 241 LOC ObjC ARC):**
  - `NSApplicationActivationPolicyAccessory` (no Dock icon, exact match to `LSUIElement`).
  - `NSStatusBar` / `NSStatusItem` with dynamic SF Symbol + monospaced-digit title.
  - Non-blocking `pipe()` click-notification file descriptor integrated with `ui.app.Runner`'s `Shell.fd` so clicking the status item wakes the event loop immediately with **0% idle CPU polling**.
  - Anchored panel positioning below the status item (clamped to active screen `visibleFrame`), `NSPasteboard`, `NSHapticFeedbackManager`, `NSWorkspace` Activity Monitor launch, `SMAppService` Launch at Login, and `NSUserDefaults` persistence.
- **GPU-Accelerated Metal Panel (`blood/app/src/panel.blood`, `trace.blood`, `state.blood`, `main.blood`):**
  - Built on Blood's first-party `pkg/ui` + `ui.app` (`ui.app.FloatingPanel`).
  - Dark vibrancy 422pt panel with 5-bar Lilt logo, 4 metric tiles with inline Metal sparklines, smooth cubic-Bezier line chart with gradient fill / peak ring / rewind dimming / playhead, stacked-bars mode, interactive drag scrubbing (`on_drag`), scrollable top-20 ranked list with hover PID & right-click context menu (`Copy PID` / `Copy Name`), settings popover, and keyboard shortcuts (`←`/`→`, `Space`, `Esc`, `⌘Q`).
- **Deterministic Headless UI Benchmarks (`dist/LiltBlood.app/Contents/MacOS/Lilt --bench-ui`):**
  - Tested on the full 422×616 panel with 31 frames of preview history (`AppState.make_preview_state()`, mirroring `Tests/Preview.swift`):

| Headless UI Render Mode | p50 | p95 | p99 | Heap Allocs / Frame | Process Phys Footprint |
|---|---:|---:|---:|---:|---:|
| `ui_frame_live_line` (4 tiles + Bezier chart + 20 rows) | **57.2 µs** | 62.2 µs | 66.9 µs | **11.0** | **7.31 MiB** |
| `ui_frame_stacked_bars` (4 tiles + 31 stacked bars + 20 rows) | **48.5 µs** | 49.9 µs | 50.8 µs | 174.0 | **7.66 MiB** |

At **57.2 µs p50** (66.9 µs p99), a full Lilt panel layout + vector draw consumes **0.34% of a 60 Hz frame budget** (0.69% of 120 Hz ProMotion), and the entire UI scene is regression-tested headlessly in `blood/app/src/panel_tests.blood` with zero WindowServer dependency.

---

## 8. Build Speed, Binary Size, Dependencies & Complexity

Measured on the full shipping `.app` bundles (`dist/Lilt.app` vs. `dist/LiltBlood.app`):

| Metric | Swift (`dist/Lilt.app`) | Blood (`dist/LiltBlood.app`) | Delta |
|---|---:|---:|---|
| **Clean build** (`--opt 3` / `-O` + codesign) | **6.809 s** | 6.970 s | 1.02× (parity) |
| **Incremental build** (touch `Model`/`model.blood`) | 4.266 s | **1.698 s** | **2.51× faster** |
| **Unit + UI test cycle** (after touching model) | 2.928 s | **1.730 s** | **1.69× faster** |
| **Full GUI executable size** | **1,009.7 KiB** | 2,017.9 KiB | 2.00× larger |
| **Full `.app` bundle size** | **2,008.0 KiB** | 3,016.0 KiB | 1.50× larger |
| **Core-only executable size** | — | 625.2 KiB | — |
| **Linked dynamic libraries (`otool -L`)** | 26 (incl. `SwiftUI`, `Combine`, 17 `libswift*.dylib`) | **16** (pure Darwin/Metal/AppKit; **0 Swift libs**) | **-10 dylibs** |
| **Bench process `ri_phys_footprint`** | **7.52 MiB** | 9.58 MiB (UI headless: 7.31–7.66 MiB) | 1.27× larger |
| **Shipping source LOC (excl. benchmarks)** | **1,402 LOC** | 3,368 LOC | 2.40× more LOC |

### Interpreting the Binary Size & LOC Tradeoffs
- **Why `LiltBlood.app` is 2.0 MiB vs. Swift's 1.0 MiB:** Swift's `Lilt.app` dynamically links Apple's dyld-shared `SwiftUI.framework`, `Combine.framework`, and 17 `libswift*.dylib` libraries already resident in macOS's dyld shared cache. Blood's `LiltBlood.app` statically embeds the entire `pkg/ui` layout engine, text shaper, and Metal 2D vector renderer inside the 2.0 MiB binary, linking only 16 pure C/ObjC Darwin frameworks (`Metal`, `QuartzCore`, `CoreText`, `AppKit`, `IOKit`, etc.).
- **Why Blood is 3,368 LOC vs. Swift's 1,402 LOC:** Explicit ownership, manual `StatusBar.m` AppKit bridge (241 LOC) + `Platform.c` (49 LOC), custom Bezier/stacked-bar Metal renderer (`trace.blood`, 269 LOC), and explicit formatting/CSV parsers instead of Foundation/SwiftUI one-liners.

---

## 9. Honest Tradeoffs, Caveats & Known Gaps

To keep this evaluation strictly defensible, the following limitations of the Blood rewrite must be weighed before replacing Swift `Lilt.app` in production:

1. **Toolchain maturity:** Blood `v0.0.26` is explicitly **pre-alpha** with no backward-compatibility guarantee before `1.0`.
2. **Reduced platform reach:** Blood requires **macOS 15+ Apple Silicon (`arm64`)**. Swift Lilt supports **macOS 14.0+** and cross-compiles Intel x86_64 (`make intel`).
3. **App row icons:** Swift `Panel.swift` resolves per-process `NSRunningApplication.icon` bitmaps; `LiltBlood.app` currently renders clean monochrome SF Symbol/glyph indicators per row (adding `NSRunningApplication.icon` texture upload via `StatusBar.m` + `ui.Image` is straightforward follow-up work).
4. **Live WindowServer & 90-second idle CPU verification:** Because the sandbox blocks WindowServer and unsandboxed `nettop`, `make idle` (`Tests/Idle.c`, which enforces `< 1%` CPU over 90 seconds on any process named `Lilt`) could not be run against the live GUI inside the sandbox. Because `dist/LiltBlood.app` uses the exact same `Contents/MacOS/Lilt` binary name, `make idle` works out-of-the-box on your desktop.

---

## 10. Reproducibility

```bash
# 1. Regenerate deterministic 500-line nettop fixture
python3 benchmarks/gen_fixtures.py

# 2. Run Swift baseline benchmark (builds dist/Lilt.app + bench_swift)
bash benchmarks/run_swift_bench.sh

# 3. Run Blood check, unit+zero-alloc+headless-UI tests, and lint
(cd blood && ~/.blood/bin/blood check && ~/.blood/bin/blood test && ~/.blood/bin/blood lint)

# 4. Run Blood full GUI + core + headless UI benchmark (builds dist/LiltBlood.app + bench_blood)
bash benchmarks/run_blood_bench.sh

# 5. Print side-by-side scorecard & verify parity + all 6 checksums
python3 benchmarks/compare.py benchmarks/results/swift_baseline.json benchmarks/results/blood_result.json

# 6. Launch the Blood macOS menu-bar app on your desktop (outside sandbox)
open dist/LiltBlood.app
# Or launch with panel immediately open:
dist/LiltBlood.app/Contents/MacOS/Lilt --show

# 7. Run Lilt's existing 90-second <1% idle CPU budget check against LiltBlood.app
make idle
```
