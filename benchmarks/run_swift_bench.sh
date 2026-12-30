#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
mkdir -p benchmarks/results .build

python3 benchmarks/gen_fixtures.py >/dev/null

# 1. Clean build time (Lilt app)
rm -f .build/bench_swift .build/tests dist/Lilt.app/Contents/MacOS/Lilt
t0=$(python3 -c 'import time; print(time.perf_counter())')
make -s all
t1=$(python3 -c 'import time; print(time.perf_counter())')
CLEAN_BUILD_S=$(python3 -c "print(round($t1 - $t0, 4))")

# 2. Incremental build time (touch Model.swift, rebuild app)
touch Sources/Model.swift
t0=$(python3 -c 'import time; print(time.perf_counter())')
make -s all
t1=$(python3 -c 'import time; print(time.perf_counter())')
INCR_BUILD_S=$(python3 -c "print(round($t1 - $t0, 4))")

# 3. Unit test compile + run time
rm -f .build/tests
t0=$(python3 -c 'import time; print(time.perf_counter())')
make -s unit >/dev/null
t1=$(python3 -c 'import time; print(time.perf_counter())')
UNIT_TEST_S=$(python3 -c "print(round($t1 - $t0, 4))")

# 4. Binary & bundle sizes
APP_BIN="dist/Lilt.app/Contents/MacOS/Lilt"
BIN_BYTES=$(python3 -c "import os; print(os.path.getsize('$APP_BIN'))")
APP_BYTES=$(du -sk dist/Lilt.app | awk '{print $1 * 1024}')

# 5. Compile and run Swift benchmark + parity harness (-O, identical flags to Makefile)
ARCH="$(uname -m)"
swiftc -target "${ARCH}-apple-macos14.0" -swift-version 5 -O \
  -module-cache-path .build/cache \
  -import-objc-header Sources/Probe.h \
  -framework IOKit \
  benchmarks/swift/BenchSwift.swift Sources/Model.swift Sources/Traffic.swift Sources/Probe.swift \
  -o .build/bench_swift

CORE_BENCH_JSON="$(.build/bench_swift benchmarks/fixtures/nettop_500.csv)"

# 6. Merge metadata + build metrics + core bench JSON
python3 - <<PY > benchmarks/results/swift_baseline.json
import json, platform, subprocess

core = json.loads('''$CORE_BENCH_JSON''')
cpu = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
ncpu = int(subprocess.check_output(["sysctl", "-n", "hw.ncpu"], text=True).strip())
mem = int(subprocess.check_output(["sysctl", "-n", "hw.memsize"], text=True).strip())
macos = subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip()
swift_ver = subprocess.check_output(["swift", "--version"], text=True).splitlines()[0].strip()

core["environment"] = {
    "cpu": cpu,
    "cores": ncpu,
    "ram_bytes": mem,
    "arch": platform.machine(),
    "macos_version": macos,
    "toolchain": swift_ver,
}
core["build_and_size"] = {
    "clean_build_s": float("$CLEAN_BUILD_S"),
    "incremental_build_s": float("$INCR_BUILD_S"),
    "unit_test_s": float("$UNIT_TEST_S"),
    "app_binary_bytes": int("$BIN_BYTES"),
    "app_bundle_bytes": int("$APP_BYTES"),
}
print(json.dumps(core, indent=2, sort_keys=True))
PY

echo "Saved benchmarks/results/swift_baseline.json"
