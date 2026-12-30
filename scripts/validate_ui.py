#!/usr/bin/env python3
"""
End-to-end UI validation suite for Lilt (Blood rewrite).

Layers:
  1. Blood workspace check + unit/GPU/layout tests + lint (`blood check/test/lint`)
  2. Real GPU FrameBuffer dump (`Lilt --validate-gpu`) -> 2x Retina PNG rasterizer
     + pixel-level quartile coverage assertions across main chart & 4 tile sparklines
  3. Live macOS process & window anchor verification (`--live`):
     - NSApplicationActivationPolicyAccessory (policy == 1, no Dock icon)
     - Floating panel onscreen at top menu bar (Y <= 60, W == 422, H == 616)
"""

import argparse
import json
import math
import os
import struct
import subprocess
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BLOOD_DIR = ROOT / "blood"
BLOOD_BIN = Path.home() / ".blood" / "bin" / "blood"
APP_BIN = ROOT / "dist" / "LiltBlood.app" / "Contents" / "MacOS" / "Lilt"


def lin_to_srgb_u8(val: float) -> int:
    v = max(0.0, min(1.0, val))
    if v <= 0.0031308:
        s = v * 12.92
    else:
        s = 1.055 * (v ** (1.0 / 2.4)) - 0.055
    return max(0, min(255, int(round(s * 255.0))))


def write_png(path: Path, w: int, h: int, rgb: bytearray) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    raw = bytearray()
    stride = w * 3
    for y in range(h):
        raw.append(0)
        raw.extend(rgb[y * stride : (y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def blend_pixel(buf: bytearray, w: int, h: int, px: int, py: int, sr: float, sg: float, sb: float, sa: float) -> None:
    if px < 0 or py < 0 or px >= w or py >= h or sa <= 0.0:
        return
    idx = (py * w + px) * 3
    # Inputs are linear-premultiplied sRGB; composite over linear background
    inv = max(0.0, 1.0 - sa)
    dr = (buf[idx] / 255.0) ** 2.2
    dg = (buf[idx + 1] / 255.0) ** 2.2
    db = (buf[idx + 2] / 255.0) ** 2.2
    buf[idx] = lin_to_srgb_u8(sr + dr * inv)
    buf[idx + 1] = lin_to_srgb_u8(sg + dg * inv)
    buf[idx + 2] = lin_to_srgb_u8(sb + db * inv)


def rasterize_scenario(sc: dict, out_png: Path, scale: int = 2) -> tuple[bytearray, int, int]:
    w = int(round(sc["width"] * scale))
    h = int(round(sc["height"] * scale))
    buf = bytearray([14, 17, 22] * (w * h))

    # 1. Quads (exact GPU QuadInst rects)
    for q in sc["quads"]:
        a = q["a"]
        if a <= 0.001 and q["bw"] <= 0.0:
            continue
        x0 = max(0, int(math.floor(q["x"] * scale)))
        y0 = max(0, int(math.floor(q["y"] * scale)))
        x1 = min(w, int(math.ceil((q["x"] + q["w"]) * scale)))
        y1 = min(h, int(math.ceil((q["y"] + q["h"]) * scale)))
        sr, sg, sb = q["r"], q["g"], q["b"]
        if a > 0.001:
            for py in range(y0, y1):
                for px in range(x0, x1):
                    blend_pixel(buf, w, h, px, py, sr, sg, sb, a)
        if q["bw"] > 0.0:
            bw_px = max(1, int(round(q["bw"] * scale)))
            for py in range(y0, y1):
                for px in range(x0, x1):
                    if px < x0 + bw_px or px >= x1 - bw_px or py < y0 + bw_px or py >= y1 - bw_px:
                        blend_pixel(buf, w, h, px, py, 0.85, 0.85, 0.85, 0.85)

    # 2. Triangles (exact GPU TriInsts)
    for t in sc["tris"]:
        a = t["a"]
        if a <= 0.001:
            continue
        ax, ay = t["ax"] * scale, t["ay"] * scale
        bx, by = t["bx"] * scale, t["by"] * scale
        cx, cy = t["cx"] * scale, t["cy"] * scale
        minx = max(0, int(math.floor(min(ax, bx, cx))))
        maxx = min(w - 1, int(math.ceil(max(ax, bx, cx))))
        miny = max(0, int(math.floor(min(ay, by, cy))))
        maxy = min(h - 1, int(math.ceil(max(ay, by, cy))))
        denom = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        if abs(denom) < 1e-6:
            continue
        sr, sg, sb = t["r"], t["g"], t["b"]
        for py in range(miny, maxy + 1):
            fy = py + 0.5
            for px in range(minx, maxx + 1):
                fx = px + 0.5
                w1 = ((by - cy) * (fx - cx) + (cx - bx) * (fy - cy)) / denom
                w2 = ((cy - ay) * (fx - cx) + (ax - cx) * (fy - cy)) / denom
                w3 = 1.0 - w1 - w2
                if w1 >= -1e-3 and w2 >= -1e-3 and w3 >= -1e-3:
                    blend_pixel(buf, w, h, px, py, sr, sg, sb, a)

    # 3. Quadratic Bezier strokes (exact GPU StrokeInsts)
    for s in sc["strokes"]:
        a = s["a"]
        if a <= 0.001:
            continue
        x0, y0 = s["x0"] * scale, s["y0"] * scale
        cx, cy = s["cx"] * scale, s["cy"] * scale
        x2, y2 = s["x2"] * scale, s["y2"] * scale
        rad = max(1, int(round(s["hw"] * scale)))
        sr, sg, sb = s["r"], s["g"], s["b"]
        steps = max(8, int(math.hypot(x2 - x0, y2 - y0) * 1.5))
        for k in range(steps + 1):
            t = k / steps
            u = 1.0 - t
            px = int(round(u * u * x0 + 2 * u * t * cx + t * t * x2))
            py = int(round(u * u * y0 + 2 * u * t * cy + t * t * y2))
            for dy in range(-rad, rad + 1):
                for dx in range(-rad, rad + 1):
                    if dx * dx + dy * dy <= rad * rad + 1:
                        blend_pixel(buf, w, h, px + dx, py + dy, sr, sg, sb, a)

    write_png(out_png, w, h, buf)
    return buf, w, h


def count_lit_pixels(buf: bytearray, w: int, h: int, rx: float, ry: float, rw: float, rh: float, scale: int) -> int:
    # A pixel is "lit" (chart signal, not dark panel bg or faint 10% grid line) when
    # its max RGB channel clearly exceeds the dark background + subtle grid brightness.
    x0 = max(0, int(round(rx * scale)))
    y0 = max(0, int(round(ry * scale)))
    x1 = min(w, int(round((rx + rw) * scale)))
    y1 = min(h, int(round((ry + rh) * scale)))
    lit = 0
    for py in range(y0, y1):
        row = py * w * 3
        for px in range(x0, x1):
            idx = row + px * 3
            r, g, b = buf[idx], buf[idx + 1], buf[idx + 2]
            # Colored signal (green/blue/purple/amber) or bright highlight
            sat = max(r, g, b) - min(r, g, b)
            luma = max(r, g, b)
            if sat >= 18 or luma >= 85:
                lit += 1
    return lit


def run_blood_suite() -> bool:
    print("==> [1/3] Running Blood workspace check, unit/GPU/layout tests, and lint...")
    native = subprocess.run(["make", "-s", "blood-native"], cwd=ROOT, capture_output=True, text=True)
    if native.returncode != 0:
        print("FAIL: make blood-native")
        print(native.stdout)
        print(native.stderr)
        return False
    for sub in (["check"], ["test"], ["lint"]):
        cmd = [str(BLOOD_BIN), *sub]
        res = subprocess.run(cmd, cwd=BLOOD_DIR, capture_output=True, text=True)
        if res.returncode != 0:
            print(f"FAIL: {' '.join(cmd)}")
            print(res.stdout)
            print(res.stderr)
            return False
        print(f"  PASS: blood {' '.join(sub)}")
    return True


def run_gpu_visual_suite(out_dir: Path) -> bool:
    print("==> [2/3] Dumping real GPU FrameBuffers & running pixel-level visual assertions...")
    if not APP_BIN.exists():
        print(f"FAIL: {APP_BIN} not found (build dist/LiltBlood.app first)")
        return False

    out_dir.mkdir(parents=True, exist_ok=True)
    res = subprocess.run([str(APP_BIN), "--validate-gpu"], capture_output=True, text=True)
    if res.returncode != 0:
        print(f"FAIL: --validate-gpu exited {res.returncode}: {res.stderr}")
        return False

    suite = json.loads(res.stdout)
    all_ok = True
    scale = 2

    for sc in suite["scenarios"]:
        name = sc["name"]
        png_path = out_dir / f"{name}.png"
        buf, w, h = rasterize_scenario(sc, png_path, scale=scale)
        mc = sc["main_chart"]
        margin = 7.0
        px, py = mc["x"] + margin, mc["y"] + margin
        pw, ph = mc["w"] - 2 * margin, mc["h"] - 2 * margin
        qw = pw / 4.0
        quartiles = [count_lit_pixels(buf, w, h, px + q * qw, py, qw, ph, scale) for q in range(4)]

        # Check all 4 tile sparklines (left half & right half)
        spark_ok = len(sc["sparklines"]) == 4
        spark_halves = []
        for sp in sc["sparklines"]:
            sx, sy = sp["x"] + 1.0, sp["y"] + 1.0
            sw, sh = sp["w"] - 2.0, sp["h"] - 2.0
            lh = count_lit_pixels(buf, w, h, sx, sy, sw / 2.0, sh, scale)
            rh = count_lit_pixels(buf, w, h, sx + sw / 2.0, sy, sw / 2.0, sh, scale)
            spark_halves.append((lh, rh))
            if lh == 0 or rh == 0:
                spark_ok = False

        lint_ok = len(sc["lint_findings"]) == 0
        q_ok = all(c > 0 for c in quartiles)
        node_ok = sc["slab_nodes"] < 480
        ok = lint_ok and q_ok and spark_ok and node_ok

        status = "PASS" if ok else "FAIL"
        print(
            f"  {status}: {name:16s} | nodes={sc['slab_nodes']:3d} "
            f"| quads={len(sc['quads']):4d} tris={len(sc['tris']):5d} strokes={len(sc['strokes']):4d} "
            f"| Q={quartiles} | sparks={spark_halves} | lint={len(sc['lint_findings'])}"
        )
        if not ok:
            all_ok = False
            if not lint_ok:
                print(f"    lint_findings: {sc['lint_findings']}")
            if not q_ok:
                print(f"    main chart missing lit pixels in quartile(s): {quartiles}")
            if not spark_ok:
                print(f"    tile sparkline missing lit pixels: {spark_halves}")

    print(f"  Rendered 2x GPU validation PNGs -> {out_dir}")
    return all_ok


def run_live_macos_suite(out_dir: Path) -> bool:
    print("==> [3/3] Checking live macOS LiltBlood.app process, Dock policy, and top-bar anchor...")
    swift_probe = r"""
import AppKit
import CoreGraphics
import Foundation

var out: [String: Any] = [:]
let apps = NSWorkspace.shared.runningApplications.filter {
    $0.executableURL?.path.contains("LiltBlood.app") == true
}
if let app = apps.first {
    out["pid"] = app.processIdentifier
    out["activationPolicy"] = app.activationPolicy.rawValue
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let wins = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier }
    if let w = wins.first, let b = w[kCGWindowBounds as String] as? [String: Any] {
        out["windowNumber"] = w[kCGWindowNumber as String] ?? 0
        out["bounds"] = b
    }
}
if let main = NSScreen.main {
    out["screenWidth"] = main.frame.width
    out["screenHeight"] = main.frame.height
    out["menuBarHeight"] = main.frame.maxY - main.visibleFrame.maxY
}
let data = try JSONSerialization.data(withJSONObject: out, options: [])
print(String(data: data, encoding: .utf8)!)
"""
    res = subprocess.run(["swift", "-e", swift_probe], capture_output=True, text=True)
    if res.returncode != 0:
        print(f"FAIL: live macOS probe failed: {res.stderr}")
        return False

    info = json.loads(res.stdout.strip())
    if "pid" not in info:
        print("FAIL: LiltBlood.app is not running")
        return False

    policy = info.get("activationPolicy")
    menu_h = info.get("menuBarHeight", 30.0)
    bounds = info.get("bounds")
    print(f"  PID={info['pid']} policy={policy} (1=Accessory) menuBarH={menu_h} bounds={bounds}")

    ok = True
    if policy != 1:
        print(f"  FAIL: expected activationPolicy == 1 (Accessory, no Dock icon), got {policy}")
        ok = False
    if not bounds:
        print("  FAIL: floating panel window is not onscreen (launch with --args --show to inspect)")
        ok = False
    else:
        w = bounds.get("Width", 0)
        h = bounds.get("Height", 0)
        y = bounds.get("Y", 9999)
        if abs(w - 422) > 2 or abs(h - 616) > 2:
            print(f"  FAIL: unexpected panel size {w}x{h} (expected 422x616)")
            ok = False
        if y > menu_h + 24:
            print(f"  FAIL: panel Y={y} is not anchored near top menu bar (menuBarH={menu_h})")
            ok = False

    if ok and "windowNumber" in info:
        shot = out_dir / "live_window.png"
        sc = subprocess.run(
            ["screencapture", "-x", "-o", "-l", str(info["windowNumber"]), str(shot)],
            capture_output=True,
            text=True,
        )
        if sc.returncode == 0 and shot.exists() and shot.stat().st_size > 0:
            print(f"  Captured live macOS screenshot -> {shot}")
    return ok


def main() -> int:
    parser = argparse.ArgumentParser(description="Lilt Blood UI validation suite")
    parser.add_argument("--out-dir", default="/tmp/lilt_ui_validation", help="Directory for rendered PNGs")
    parser.add_argument("--live", action="store_true", help="Also verify the live running LiltBlood.app window")
    parser.add_argument("--skip-blood", action="store_true", help="Skip blood check/test/lint")
    args = parser.parse_args()

    out_dir = Path(args.out_dir)
    ok = True
    if not args.skip_blood:
        ok = run_blood_suite() and ok
    ok = run_gpu_visual_suite(out_dir) and ok
    if args.live:
        ok = run_live_macos_suite(out_dir) and ok

    print("\n" + ("ALL VALIDATION CHECKS PASSED" if ok else "VALIDATION FAILED"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
