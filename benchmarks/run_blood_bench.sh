#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BLOOD="${BLOOD:-$(command -v blood || echo "$HOME/.blood/bin/blood")}"
cd "$ROOT"
mkdir -p benchmarks/results .build dist/LiltBlood.app/Contents/MacOS dist/LiltBlood.app/Contents/Resources

[ -f .build/Lilt.icns ] || make -s .build/Lilt.icns
cp Info.plist dist/LiltBlood.app/Contents/
cp .build/Lilt.icns LICENSE NOTICE dist/LiltBlood.app/Contents/Resources/

APP_BIN="$ROOT/dist/LiltBlood.app/Contents/MacOS/Lilt"

# 1. Clean build time of FULL LiltBlood.app GUI binary (no obj cache), including the Swift bridge libraries
rm -f "$APP_BIN" .build/bench_blood blood/core/lib/libLiltProbe.a blood/app/lib/libLiltShell.a
t0=$(python3 -c 'import time; print(time.perf_counter())')
make -s blood-native
(cd blood && BLOOD_OBJ_CACHE=0 "$BLOOD" build lilt_app.main --opt 3 -o "$APP_BIN")
codesign --force --sign - --options runtime dist/LiltBlood.app
codesign --verify --strict dist/LiltBlood.app
t1=$(python3 -c 'import time; print(time.perf_counter())')
CLEAN_BUILD_S=$(python3 -c "print(round($t1 - $t0, 4))")

# 2. Incremental build time of FULL LiltBlood.app (touch core/src/model.blood)
touch blood/core/src/model.blood
t0=$(python3 -c 'import time; print(time.perf_counter())')
(cd blood && "$BLOOD" build lilt_app.main --opt 3 -o "$APP_BIN")
codesign --force --sign - --options runtime dist/LiltBlood.app
t1=$(python3 -c 'import time; print(time.perf_counter())')
INCR_BUILD_S=$(python3 -c "print(round($t1 - $t0, 4))")

# 3. Full test cycle (core + zero-alloc budget + headless UI tests) after touching model.blood
touch blood/core/src/model.blood
t0=$(python3 -c 'import time; print(time.perf_counter())')
(cd blood && "$BLOOD" test >/dev/null)
t1=$(python3 -c 'import time; print(time.perf_counter())')
UNIT_TEST_S=$(python3 -c "print(round($t1 - $t0, 4))")

# 4. Build core benchmark runner
(cd blood && "$BLOOD" build lilt_bench.main --opt 3 -o "$ROOT/.build/bench_blood")

# 5. Sizes (apples-to-apples FULL GUI .app binary & bundle, plus core-only binary)
APP_BIN_BYTES=$(python3 -c "import os; print(os.path.getsize('$APP_BIN'))")
APP_BUNDLE_BYTES=$(du -sk dist/LiltBlood.app | awk '{print $1 * 1024}')
CORE_BIN_BYTES=$(python3 -c "import os; print(os.path.getsize('.build/bench_blood'))")

# 6. Run core benchmark + parity runner
CORE_BENCH_JSON="$(.build/bench_blood benchmarks/fixtures/nettop_500.csv)"

# 7. Run headless UI frame render benchmark on the shipping LiltBlood.app binary
UI_BENCH_JSON="$("$APP_BIN" --bench-ui)"

python3 - <<PY > benchmarks/results/blood_result.json
import json, platform, subprocess

core = json.loads('''$CORE_BENCH_JSON''')
ui = json.loads('''$UI_BENCH_JSON''')
cpu = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
ncpu = int(subprocess.check_output(["sysctl", "-n", "hw.ncpu"], text=True).strip())
mem = int(subprocess.check_output(["sysctl", "-n", "hw.memsize"], text=True).strip())
macos = subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip()
blood_ver = subprocess.check_output(["$BLOOD", "--version"], text=True).splitlines()[0].strip()

core["environment"] = {
    "cpu": cpu,
    "cores": ncpu,
    "ram_bytes": mem,
    "arch": platform.machine(),
    "macos_version": macos,
    "toolchain": blood_ver,
}
core["build_and_size"] = {
    "clean_build_s": float("$CLEAN_BUILD_S"),
    "incremental_build_s": float("$INCR_BUILD_S"),
    "unit_test_s": float("$UNIT_TEST_S"),
    "app_binary_bytes": int("$APP_BIN_BYTES"),
    "app_bundle_bytes": int("$APP_BUNDLE_BYTES"),
    "core_binary_bytes": int("$CORE_BIN_BYTES"),
}
core["ui_benchmarks"] = ui
print(json.dumps(core, indent=2, sort_keys=True))
PY

echo "Saved benchmarks/results/blood_result.json"
