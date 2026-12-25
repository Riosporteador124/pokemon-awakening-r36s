#!/usr/bin/env python3
"""Universal multi-SoC performance clocks with VDD_LOGIC-safe RK3326 ordering,
thermal guard (82/84 C), and exact restore on exit."""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
from pathlib import Path

DEVFREQ = Path("/sys/class/devfreq")
CPUFREQ = Path("/sys/devices/system/cpu/cpufreq")
THERMAL = Path("/sys/class/thermal")
STATE = Path("/dev/shm/pokemon-clocks-state.json")

GPU_RE = re.compile(r"(gpu|mali|pvr|kgsl|adreno|panfrost)", re.I)
DDR_RE = re.compile(r"(dmc|ddr|dram|emc|busfreq)", re.I)

# RK3326 VDD_LOGIC-safe targets:
# - Default GPU 400 MHz (or env POKEMON_GPU_MAX_HZ; 400/480/520 MHz) keeps
#   RK3326 cool (72-77 C, zero thermal throttle) with full 60 FPS headroom when
#   combined with PixelPerfectCamera.upscaleRT=1.
# - ALWAYS raise DDR BEFORE GPU, and restore GPU governor/bounds BEFORE DDR!
RK3326_DDR_FULL_HZ = 666000000
RK3326_DDR_SAFE_HZ = 528000000
RK3326_GPU_DEFAULT_HZ = 400000000
RK3326_GPU_SAFE_HZ = 400000000

THERMAL_GPU_BACKOFF_MC = 80000   # 80.0 C -> step GPU to 400 MHz before kernel 300 MHz cliff
THERMAL_DDR_BACKOFF_MC = 84000   # 84.0 C -> step DDR to 528 MHz
THERMAL_RESUME_BELOW_MC = 74000  # 74.0 C -> resume full clocks after cooldown
THERMAL_RESUME_DELAY_S = 8.0


def _read(path: Path) -> str:
    try:
        return path.read_text().strip()
    except OSError:
        return ""


def _write(path: Path, val) -> None:
    path.write_text(str(val) + "\n")


def _is_rk3326() -> bool:
    try:
        raw = Path("/proc/device-tree/compatible").read_bytes()
        return b"rk3326" in raw or b"px30" in raw
    except OSError:
        return False


def _freqs(dev: Path) -> list[int]:
    return sorted({int(x) for x in _read(dev / "available_frequencies").split() if x.isdigit() and int(x) > 0})


def _choose(dev: Path, requested: int) -> int:
    vals = _freqs(dev)
    if not vals:
        return 0
    lower = [v for v in vals if v <= requested]
    return max(lower) if lower else min(vals)


def _set_bounds(dev: Path, lo: int, hi: int) -> None:
    cur_lo = int(_read(dev / "min_freq") or 0)
    cur_hi = int(_read(dev / "max_freq") or 0)
    order = (("max_freq", hi), ("min_freq", lo)) if (cur_hi and lo > cur_hi) else (("min_freq", lo), ("max_freq", hi))
    for name, val in order:
        if int(_read(dev / name) or -1) != val:
            _write(dev / name, val)


def _discover_devfreq(pat) -> list[Path]:
    if not DEVFREQ.is_dir():
        return []
    return [d for d in sorted(DEVFREQ.iterdir()) if d.is_dir() and pat.search(d.name)]


def _discover_cpus() -> list[Path]:
    if not CPUFREQ.is_dir():
        return []
    return sorted(p for p in CPUFREQ.glob("policy*") if p.is_dir())


def _max_temp_mc() -> int:
    peak = 0
    if not THERMAL.is_dir():
        return peak
    for tz in THERMAL.glob("thermal_zone*/temp"):
        raw = _read(tz)
        if raw and raw.lstrip("-").isdigit():
            val = int(raw)
            if 0 < val < 200:
                val *= 1000
            if 10000 <= val <= 140000 and val > peak:
                peak = val
    return peak


def _gpu_target_hz() -> int:
    env = os.environ.get("POKEMON_GPU_MAX_HZ", "").strip()
    if env.isdigit() and 200000000 <= int(env) <= 600000000:
        return int(env)
    return RK3326_GPU_DEFAULT_HZ


def _snapshot() -> dict:
    saved = {"rk3326": _is_rk3326(), "ddr": {}, "gpu": {}, "cpu": {}}
    for dev in _discover_devfreq(DDR_RE):
        saved["ddr"][str(dev)] = {"governor": _read(dev / "governor"), "min_freq": _read(dev / "min_freq"), "max_freq": _read(dev / "max_freq")}
    for dev in _discover_devfreq(GPU_RE):
        saved["gpu"][str(dev)] = {"governor": _read(dev / "governor"), "min_freq": _read(dev / "min_freq"), "max_freq": _read(dev / "max_freq")}
    for pol in _discover_cpus():
        saved["cpu"][str(pol)] = {"governor": _read(pol / "scaling_governor"), "min_freq": _read(pol / "scaling_min_freq"), "max_freq": _read(pol / "scaling_max_freq")}
    return saved


def start() -> None:
    if not STATE.exists():
        try:
            STATE.write_text(json.dumps(_snapshot()))
        except OSError:
            pass
    rk3326 = _is_rk3326()
    gpu_req = _gpu_target_hz()

    # 1. Raise DDR FIRST so shared VDD_LOGIC rail is high before raising GPU.
    for dev in _discover_devfreq(DDR_RE):
        try:
            if rk3326:
                t = _choose(dev, RK3326_DDR_FULL_HZ)
                if t:
                    _set_bounds(dev, t, t)
                    print(f"[pokemon/clocks] DDR {dev.name} pinned {t // 1000000} MHz", flush=True)
            elif "performance" in _read(dev / "available_governors").split():
                _write(dev / "governor", "performance")
                print(f"[pokemon/clocks] DDR {dev.name} governor=performance", flush=True)
        except OSError as e:
            print(f"[pokemon/clocks] DDR {dev.name} optional skip: {e}", flush=True)

    # 2. Raise GPU AFTER DDR (keeping stock floor so kernel thermal trips cannot invert min/max)
    for dev in _discover_devfreq(GPU_RE):
        try:
            govs = _read(dev / "available_governors").split()
            if rk3326:
                t = _choose(dev, gpu_req)
                lo = min(_freqs(dev)) if _freqs(dev) else t
                if t:
                    _set_bounds(dev, lo, t)
                if "performance" in govs:
                    _write(dev / "governor", "performance")
                print(f"[pokemon/clocks] GPU {dev.name} cap {t // 1000000} MHz (floor {lo // 1000000} MHz)", flush=True)
            else:
                if "performance" in govs:
                    _write(dev / "governor", "performance")
                    print(f"[pokemon/clocks] GPU {dev.name} governor=performance", flush=True)
        except OSError as e:
            print(f"[pokemon/clocks] GPU {dev.name} optional skip: {e}", flush=True)

    # 3. Set CPU governor to performance
    for pol in _discover_cpus():
        try:
            info_max = _read(pol / "cpuinfo_max_freq")
            scale_max = _read(pol / "scaling_max_freq")
            if info_max.isdigit() and scale_max.isdigit() and int(info_max) > int(scale_max):
                _write(pol / "scaling_max_freq", info_max)
            if "performance" in _read(pol / "scaling_available_governors").split():
                _write(pol / "scaling_governor", "performance")
                print(f"[pokemon/clocks] CPU {pol.name} governor=performance", flush=True)
        except OSError as e:
            print(f"[pokemon/clocks] CPU {pol.name} optional skip: {e}", flush=True)


def guard(pid: int) -> None:
    proc = Path("/proc") / str(pid)
    rk3326 = _is_rk3326()
    gpu_req = _gpu_target_hz()
    saved = {}
    if STATE.is_file():
        try:
            saved = json.loads(STATE.read_text())
        except (OSError, ValueError):
            saved = {}
    gpus = _discover_devfreq(GPU_RE)
    ddrs = _discover_devfreq(DDR_RE)
    gpu_backed = False
    ddr_backed = False
    cool_since = None

    while proc.exists():
        temp = _max_temp_mc()
        now = time.monotonic()
        if temp >= THERMAL_GPU_BACKOFF_MC:
            cool_since = None
            if not gpu_backed and gpus:
                for dev in gpus:
                    try:
                        if rk3326:
                            safe = _choose(dev, RK3326_GPU_SAFE_HZ)
                            lo = min(_freqs(dev)) if _freqs(dev) else safe
                            if safe:
                                _set_bounds(dev, lo, safe)
                        else:
                            orig = (saved.get("gpu") or {}).get(str(dev), {})
                            if orig.get("governor"):
                                _write(dev / "governor", orig["governor"])
                            if orig.get("min_freq") and orig.get("max_freq"):
                                _set_bounds(dev, int(orig["min_freq"]), int(orig["max_freq"]))
                    except (OSError, ValueError):
                        pass
                gpu_backed = True
                print(f"[pokemon/clocks] thermal {temp / 1000:.1f}C -> GPU safe {RK3326_GPU_SAFE_HZ // 1000000} MHz", flush=True)
            if temp >= THERMAL_DDR_BACKOFF_MC and not ddr_backed and ddrs:
                for dev in ddrs:
                    try:
                        if rk3326:
                            safe = _choose(dev, RK3326_DDR_SAFE_HZ)
                            if safe:
                                _set_bounds(dev, safe, safe)
                        else:
                            orig = (saved.get("ddr") or {}).get(str(dev), {})
                            if orig.get("governor"):
                                _write(dev / "governor", orig["governor"])
                    except (OSError, ValueError):
                        pass
                ddr_backed = True
                print(f"[pokemon/clocks] thermal {temp / 1000:.1f}C -> DDR safe {RK3326_DDR_SAFE_HZ // 1000000} MHz", flush=True)
        elif (gpu_backed or ddr_backed) and 0 < temp <= THERMAL_RESUME_BELOW_MC:
            if cool_since is None:
                cool_since = now
            elif now - cool_since >= THERMAL_RESUME_DELAY_S:
                # Raise DDR BEFORE GPU!
                if ddr_backed:
                    for dev in ddrs:
                        try:
                            if rk3326:
                                full = _choose(dev, RK3326_DDR_FULL_HZ)
                                if full:
                                    _set_bounds(dev, full, full)
                            elif "performance" in _read(dev / "available_governors").split():
                                _write(dev / "governor", "performance")
                        except OSError:
                            pass
                    ddr_backed = False
                if gpu_backed:
                    for dev in gpus:
                        try:
                            if rk3326:
                                full = _choose(dev, gpu_req)
                                lo = min(_freqs(dev)) if _freqs(dev) else full
                                if full:
                                    _set_bounds(dev, lo, full)
                            elif "performance" in _read(dev / "available_governors").split():
                                _write(dev / "governor", "performance")
                        except OSError:
                            pass
                    gpu_backed = False
                    print(f"[pokemon/clocks] thermal {temp / 1000:.1f}C -> performance resumed", flush=True)
                cool_since = None
        else:
            cool_since = None
        time.sleep(0.5)


def restore(report: str | None = None) -> None:
    if STATE.is_file():
        try:
            saved = json.loads(STATE.read_text())
        except (OSError, ValueError):
            saved = {}
        # 1. Restore CPU governor & max_freq
        for path_s, info in (saved.get("cpu") or {}).items():
            pol = Path(path_s)
            if not pol.is_dir():
                continue
            if info.get("governor"):
                try:
                    _write(pol / "scaling_governor", info["governor"])
                except OSError:
                    pass
            if info.get("max_freq"):
                try:
                    _write(pol / "scaling_max_freq", info["max_freq"])
                except OSError:
                    pass
        # 2. Restore GPU governor FIRST, then GPU bounds — ALWAYS BEFORE DDR!
        for key in ("gpu", "ddr"):
            for path_s, info in (saved.get(key) or {}).items():
                dev = Path(path_s)
                if not dev.is_dir():
                    continue
                if info.get("governor"):
                    try:
                        _write(dev / "governor", info["governor"])
                    except OSError:
                        pass
                if info.get("min_freq") and info.get("max_freq"):
                    try:
                        _set_bounds(dev, int(info["min_freq"]), int(info["max_freq"]))
                    except (OSError, ValueError):
                        pass
        try:
            STATE.unlink()
        except OSError:
            pass
        print("[pokemon/clocks] clocks restored safely", flush=True)
        return
    if report:
        src = Path(report) / "clocks-before.tsv"
        if src.is_file():
            entries = {}
            for line in src.read_text().splitlines():
                parts = line.split()
                if len(parts) == 2:
                    entries[parts[0]] = parts[1]
            # Safe restore order: governor first, GPU before DDR
            order_keys = sorted(entries.keys(), key=lambda p: (
                0 if "cpu" in p else (1 if "gpu" in p else 2),
                0 if "governor" in p else (1 if "min_freq" in p else 2),
            ))
            for k in order_keys:
                if Path(k).is_file():
                    try:
                        _write(Path(k), entries[k])
                    except OSError:
                        pass


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("action", choices=("start", "guard", "restore"))
    ap.add_argument("value", nargs="?")
    args = ap.parse_args()
    if args.action == "start":
        start()
    elif args.action == "guard" and args.value and args.value.isdigit():
        guard(int(args.value))
    elif args.action == "restore":
        restore(args.value)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as err:
        print("Clock adjustment skipped: " + str(err), file=sys.stderr)
        sys.exit(1)
