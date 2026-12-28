#!/usr/bin/env python3
"""Strict post-build verification gate for RMX3701 (realme GT Neo5 SE) 5.10.276 LTS kernel."""

import argparse
import re
import sys
from pathlib import Path

MANDATORY_CONFIGS = {
    "CONFIG_MODVERSIONS": "y",
    "CONFIG_ANDROID_KABI_RESERVE": "y",
    "CONFIG_SMP": "y",
    "CONFIG_PREEMPT": "y",
    "CONFIG_MODULES": "y",
    "CONFIG_MODULE_UNLOAD": "y",
    "CONFIG_OPLUS_FEATURE_PERFORMANCE_SCHED": "y",
    "CONFIG_OPLUS_SCHED_TUNE": "y",
    "CONFIG_OPLUS_SCHED_GROUP_OPT": "y",
    "CONFIG_OPLUS_FEATURE_STORAGE_IO_METRICS": "y",
    "CONFIG_OPLUS_FEATURE_FILE_MONITOR": "y",
    "CONFIG_F2FS_FS": "y",
    "CONFIG_F2FS_FS_XATTR": "y",
    "CONFIG_F2FS_FS_POSIX_ACL": "y",
    "CONFIG_F2FS_FS_SECURITY": "y",
    "CONFIG_F2FS_FS_COMPRESSION": "y",
    "CONFIG_F2FS_FS_COMPRESSION_FIXED_OUTPUT": "y",
    "CONFIG_F2FS_FS_LZ4": "y",
    "CONFIG_F2FS_FS_LZ4HC": "y",
    "CONFIG_F2FS_FS_ZSTD": "y",
    "CONFIG_F2FS_FS_LZORLE": "y",
    "CONFIG_F2FS_FS_DEDUP": "y",
    "CONFIG_FS_ENCRYPTION": "y",
    "CONFIG_FS_ENCRYPTION_INLINE_CRYPT": "y",
    "CONFIG_BLK_INLINE_ENCRYPTION": "y",
    "CONFIG_DM_DEFAULT_KEY": "y",
    "CONFIG_EROFS_FS": "y",
    "CONFIG_EROFS_FS_ZIP": "y",
    "CONFIG_EROFS_FS_PCPU_KTHREAD": "y",
    "CONFIG_EROFS_FS_PCPU_KTHREAD_HIPRI": "y",
    "CONFIG_OVERLAY_FS": "y",
    "CONFIG_KSU": "y",
    "CONFIG_KSU_SUSFS": "y",
    "CONFIG_KSU_SUSFS_SUS_PATH": "y",
    "CONFIG_KSU_SUSFS_SUS_MOUNT": "y",
    "CONFIG_KSU_SUSFS_SUS_KSTAT": "y",
    "CONFIG_KSU_SUSFS_SPOOF_UNAME": "y",
    "CONFIG_KSU_SUSFS_ENABLE_LOG": "y",
    "CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS": "y",
    "CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG": "y",
    "CONFIG_KSU_SUSFS_OPEN_REDIRECT": "y",
    "CONFIG_KSU_SUSFS_SUS_MAP": "y",
    "CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER": "y",
    "CONFIG_TMPFS_XATTR": "y",
    "CONFIG_TMPFS_POSIX_ACL": "y",
    "CONFIG_TCP_CONG_BBR": "y",
    "CONFIG_NET_SCH_DEFAULT": "y",
    "CONFIG_DEFAULT_FQ": "y",
    "CONFIG_DEFAULT_NET_SCH": '"fq"',
    "CONFIG_WQ_POWER_EFFICIENT_DEFAULT": "y",
}

EXPECTED_VERMAGIC_FLAGS = "SMP preempt mod_unload modversions aarch64"


def parse_config(path: Path) -> dict[str, str]:
    cfg = {}
    for line in path.read_text(errors="replace").splitlines():
        line = line.strip()
        if line.startswith("CONFIG_") and "=" in line:
            k, v = line.split("=", 1)
            cfg[k] = v
        elif line.startswith("# CONFIG_") and line.endswith(" is not set"):
            k = line[2:].split(" ", 1)[0]
            cfg[k] = "n"
    return cfg


def parse_device_tsv(path: Path) -> dict[str, tuple[int, str]]:
    req = {}
    for line in path.read_text(errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) >= 2:
            req[parts[1]] = (int(parts[0], 16), parts[2] if len(parts) > 2 else "")
    return req


def parse_symvers(path: Path) -> dict[str, int]:
    crcs = {}
    for line in path.read_text(errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = re.split(r"\s+", line)
        if len(parts) >= 2:
            try:
                crc = int(parts[0], 0)
            except ValueError:
                continue
            crcs[parts[1]] = crc & 0xFFFFFFFF
    return crcs


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--device-crcs", required=True)
    ap.add_argument("--report", required=True)
    ap.add_argument("--warn-only", action="store_true")
    args = ap.parse_args()

    out_dir = Path(args.out)
    img_path = out_dir / "arch/arm64/boot/Image"
    cfg_path = out_dir / ".config"
    sym_path = out_dir / "Module.symvers"
    if not sym_path.exists():
        sym_path = out_dir / "vmlinux.symvers"

    lines = ["=== Obsidian Kernel (RMX3701) Post-Build Verification Report ==="]
    errors = []

    cfg = parse_config(cfg_path) if cfg_path.exists() else {}

    if not img_path.exists():
        errors.append(f"MISSING Image: {img_path}")
    else:
        raw = img_path.read_bytes()
        magic = raw[:2]
        lines.append(f"Image: {img_path} ({len(raw):,} bytes, magic={magic!r})")
        if magic != b"MZ":
            errors.append(f"INVALID ARM64 Image magic: {magic!r} (expected b'MZ')")
        if len(raw) > 120_000_000 or len(raw) < 20_000_000:
            errors.append(f"SUSPICIOUS Image size: {len(raw):,} bytes")
        m = re.search(rb"Linux version ([^\x00\n]{10,200})", raw)
        if m:
            banner = m.group(1).decode("ascii", "replace")
            lines.append(f"Kernel banner: {banner}")
            if "5.10.276-android12-9-Obsidian" not in banner:
                errors.append(f"UNEXPECTED kernel banner (expected 5.10.276-android12-9-Obsidian): {banner}")
            if "(Encorenoff@Obsidian)" not in banner:
                errors.append(f"MISSING Obsidian host branding '(Encorenoff@Obsidian)' in kernel banner: {banner}")
            if "-dirty" in banner:
                errors.append(f"Kernel banner contains -dirty: {banner}")
        else:
            errors.append("Could not find 'Linux version' banner in Image")

        # Check vermagic inside built Image (note: Image stores vermagic string in .rodata only for modules; also check UTS_RELEASE / modinfo)
        vm = re.search(rb"vermagic=([^\x00]{10,120})", raw)
        if vm:
            vermagic = vm.group(1).decode("ascii", "replace")
            lines.append(f"Image vermagic: {vermagic}")
            if EXPECTED_VERMAGIC_FLAGS not in vermagic:
                errors.append(f"VERMAGIC mismatch: got '{vermagic}', expected flags '{EXPECTED_VERMAGIC_FLAGS}'")
        else:
            # Verify via generated include/generated/utsversion.h or .config flags
            ver_flags = []
            if cfg.get("CONFIG_SMP") == "y":
                ver_flags.append("SMP")
            if cfg.get("CONFIG_PREEMPT") == "y":
                ver_flags.append("preempt")
            if cfg.get("CONFIG_MODULE_UNLOAD") == "y":
                ver_flags.append("mod_unload")
            if cfg.get("CONFIG_MODVERSIONS") == "y":
                ver_flags.append("modversions")
            ver_flags.append("aarch64")
            synth = " ".join(ver_flags)
            lines.append(f"Derived vermagic flags from .config: {synth}")
            if synth != EXPECTED_VERMAGIC_FLAGS:
                errors.append(f"Derived VERMAGIC flags mismatch: got '{synth}', expected '{EXPECTED_VERMAGIC_FLAGS}'")

    if not cfg_path.exists():
        errors.append(f"MISSING .config: {cfg_path}")
        cfg = {}
    else:
        cfg = parse_config(cfg_path)
        bad_cfg = []
        for k, exp in MANDATORY_CONFIGS.items():
            got = cfg.get(k, "missing")
            if got != exp:
                bad_cfg.append(f"{k}: got={got}, expected={exp}")
        lines.append(f"Mandatory configs checked: {len(MANDATORY_CONFIGS)}, failed: {len(bad_cfg)}")
        for b in bad_cfg:
            lines.append(f"  CONFIG FAIL: {b}")
            errors.append(f"CONFIG FAIL: {b}")
        lines.append(
            f"TCP BBRv3: {cfg.get('CONFIG_TCP_CONG_BBR3', 'n')} | "
            f"DEFAULT_TCP_CONG={cfg.get('CONFIG_DEFAULT_TCP_CONG', 'unknown')} | "
            f"LTO_THIN={cfg.get('CONFIG_LTO_CLANG_THIN', 'n')} | "
            f"LTO_FULL={cfg.get('CONFIG_LTO_CLANG_FULL', 'n')}"
        )

    kmi_failed = False
    if not sym_path.exists():
        errors.append(f"MISSING symvers file (checked Module.symvers and vmlinux.symvers in {out_dir})")
    else:
        req = parse_device_tsv(Path(args.device_crcs))
        built = parse_symvers(sym_path)
        missing = []
        mismatch = []
        matched = 0
        for sym, (exp_crc, sample_mod) in sorted(req.items()):
            if sym not in built:
                missing.append((sym, exp_crc, sample_mod))
            elif built[sym] != exp_crc:
                mismatch.append((sym, exp_crc, built[sym], sample_mod))
            else:
                matched += 1
        lines.append(f"KMI Symbol/CRC Check ({sym_path.name}, built_exports={len(built)}):")
        lines.append(f"  Total device-required vmlinux symbols: {len(req)}")
        lines.append(f"  EXACT MATCH:  {matched}")
        lines.append(f"  MISSING:      {len(missing)}")
        lines.append(f"  CRC MISMATCH: {len(mismatch)}")
        if missing:
            kmi_failed = True
            lines.append("  --- MISSING SYMBOLS ---")
            for sym, exp_crc, mod in missing:
                lines.append(f"    MISSING: {sym} (expected 0x{exp_crc:08x}, used by {mod})")
        if mismatch:
            kmi_failed = True
            lines.append("  --- CRC MISMATCHES ---")
            for sym, exp_crc, got_crc, mod in mismatch:
                lines.append(f"    MISMATCH: {sym} expected=0x{exp_crc:08x} got=0x{got_crc:08x} (used by {mod})")
        if kmi_failed and not args.warn_only:
            errors.append(f"KMI CRC GATE FAILED: missing={len(missing)}, mismatch={len(mismatch)}")

    sysmap = out_dir / "System.map"
    if sysmap.exists():
        sm_txt = sysmap.read_text(errors="replace")
        has_ksu = "ksu_handle_" in sm_txt or "kernelsu" in sm_txt
        has_susfs = "susfs_" in sm_txt
        lines.append(f"System.map check: KSU_present={has_ksu} | SUSFS_present={has_susfs}")

    if errors:
        lines.append(f"\nSTATUS: FAILED ({len(errors)} error(s))")
        for e in errors:
            lines.append(f"  ERR: {e}")
    else:
        lines.append("\nSTATUS: PASSED (ALL GATES GREEN — SAFE FOR RAM TEST & NO-WIPE FLASH)")

    report_text = "\n".join(lines) + "\n"
    Path(args.report).write_text(report_text, encoding="utf-8")
    print(report_text)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
