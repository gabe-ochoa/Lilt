# Contributing to Lilt

Start with a slowdown or a measurement that surprised you. For a bug, include a short reproduction, macOS version, chip and the selected time range. For a new feature, explain what decision the extra information would help someone make.

## Work locally

Build on macOS with a recent Swift 6 toolchain. Fork the repository, create a topic branch and keep the change focused. Quit your running copy before replacing the app.

| Command | Purpose |
| --- | --- |
| `make` | Build and locally sign the menu bar app. |
| `make unit` | Run deterministic checks for counter arithmetic, history, charts and process identity. |
| `make live` | Compare a short CPU workload against the process clock and probe local collectors. Restricted environments may skip nettop. CI requires a parsed sample. |
| `make verify` | Package, extract and check the executable, license, notice and signature. |
| `make preview` | Build the sample-data renderer. Open `.build/LiltRender.app` to write images under `.build`. |
| `make intel` | Cross-compile the Intel executable. This does not exercise an Intel Mac. |
| `make blood-native` | Build the Swift libraries that the Blood app links. |
| `make idle` | With one Lilt running and its panel closed, measure 90 seconds of CPU including exited children. This local check targets less than 1% of a core. |

## Where changes go

* `Sources/Probe.swift` reads Mach, process and I/O Registry counters for both apps. Keep ownership of buffers and handles explicit. `Sources/Probe.h` holds only the shared struct layouts; keep it in step with `blood/core/src/probe.blood`.
* `blood/core/native` and `blood/app/native` hold the Swift code that the Blood app links. Run `make blood-native` after changing it, and before `blood build` or `blood test`.
* `Sources/Traffic.swift` collects network summaries and device counters. Avoid collecting endpoints, file paths or command arguments.
* `Sources/Model.swift` calculates intervals and retains the corresponding rankings. Exercise missing readings, counter resets and PID reuse when changing collectors.
* `Sources/App.swift` owns the sampling queue and status item. `Sources/Panel.swift` renders the selected sample.

## Before opening a pull request

Run `make test verify`. Open the app, wait for two samples, inspect a peak, switch metrics and return to live. Check both chart styles and both breakdowns for Network and Disk. For UI changes, use sample data for screenshots. Describe anything you could not test.

Respect other contributors and their privacy by keeping feedback specific to the work. Never include raw process lists, account credentials or personal paths in an issue or pull request.
