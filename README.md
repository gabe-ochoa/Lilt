<p align="center"><img src="docs/images/Icon.png" width="92" alt=""></p>
<h1 align="center">Lilt</h1>
<p align="center"><strong>Rewind a slowdown from your Mac’s menu bar.</strong></p>
<p align="center">
  <a href="https://github.com/gabe-ochoa/Lilt/actions/workflows/ci.yml"><img alt="macOS build and tests" src="https://github.com/gabe-ochoa/Lilt/actions/workflows/ci.yml/badge.svg"></a>
  <br>
  <a href="#build-and-run">Build and run</a> · <a href="docs/metrics.md">How measurements work</a> · <a href="CONTRIBUTING.md">Contribute</a>
</p>

Your Mac stalls for ten seconds. By the time you open Activity Monitor, the spike is gone. Lilt keeps five minutes of readings with the process rankings from each sample. Click **Peak** to see what was busy, then switch metrics without losing the moment.

<p align="center">
  <img src="docs/images/Live.png" width="47%" alt="Lilt showing a live CPU chart and ranked processes">
  <img src="docs/images/Rewind.png" width="47%" alt="Rewind at 9:00:24 showing Xcode using 3.34 CPU cores">
  <br><sub>Live and rewind views with sample data.</sub>
</p>

## Build and run

Lilt is a source preview for macOS 14 and later. Use a recent Swift 6 toolchain from Xcode or the Command Line Tools. There are no package dependencies. Run `xcode-select --install` first if the tools are missing.

```sh
git clone https://github.com/gabe-ochoa/Lilt.git
cd Lilt
make
open dist/Lilt.app
```

Click the CPU reading in the menu bar. Allow two samples for rates to appear. To keep Lilt, quit it, move the app to Applications and reopen it before enabling Launch at login. The local build is ad hoc signed. There is no notarized download yet.

## Find the bottleneck

| Question | Where to look |
| --- | --- |
| Which app used the CPU? | **CPU** ranks processes in cores. A value of 1.50 means one and a half logical cores. |
| What occupied memory? | **Memory** shows process footprints. Stacked bars separate anonymous, wired and compressed memory. |
| Who is uploading? | **Network → Processes** ranks transfers by combined throughput. Switch to **Interfaces** for adapter totals. |
| Which drive was busy? | **Disk → Devices** shows reads and writes by disk. **Processes** shows the work macOS attributed to each process. |

Choose Line or [Stacked bars](docs/images/Bars.png) from the ellipsis menu, or use the chart button. Pin the panel while reproducing an issue. Drag the chart to inspect a sample, use the arrow keys to step through history, and press Space to pause or resume. Amber marks the selected time while the menu bar stays live.

Hover over a process for its PID. Right-click to copy the name or PID. Check the current process in Activity Monitor before acting on a historical PID.

## Privacy and limits

Lilt keeps samples in memory, sends no telemetry and requires no administrator access. It uses macOS process summaries and device counters. It does not inspect packet contents. macOS can hide processes and some transfers finish between samples. [Measurement details](docs/metrics.md) explain why totals can differ.

## Development

Run `make test verify` to exercise the collector, build the app and check the extracted ZIP. See the [contribution guide](CONTRIBUTING.md), [security policy](SECURITY.md) and [changelog](CHANGELOG.md).

Copyright 2026 Gabe Ochoa. Licensed under [Apache-2.0](LICENSE).
