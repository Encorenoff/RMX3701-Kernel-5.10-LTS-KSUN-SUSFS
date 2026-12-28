# RMX3701 (realme GT Neo5 SE) — Linux 5.10.276 LTS + KernelSU-Next + SUSFS v2.4.0

Custom GKI/OPLUS kernel build pipeline for **realme GT Neo5 SE (`RMX3701` / `RMX3700`)** on **RealmeUI 7 `16.0.5.1600(EX01)`** (Android 16, `waipio`/`taro`).

## What it does
- **Base:** `OnePlusOSS/android_kernel_common_oneplus_sm8475` (`oneplus/sm8475_b_16.0.0_ace_2`, `5.10.236` Android 16 OPLUS kernel — includes `CONFIG_F2FS_FS_DEDUP` & `CONFIG_F2FS_FS_COMPRESSION_FIXED_OUTPUT`).
- **Upstream LTS:** Merges Google AOSP `android12-5.10-lts` up to final EOL **`5.10.276`** (including `f2fs` `lookup_mode=perf`).
- **Root:** `KernelSU-Next` (inline hooks, compatible with `ksud 3.4.2 uapi: 5`).
- **Stealth:** `simonpunk/susfs4ksu` (`gki-android12-5.10`, latest v2.4.0) + WildKernels v2.4.0 fix patches.
- **Optimizations:** BBRv3 TCP congestion control, `fq`/`cake` qdiscs, Sultan `schedutil`/`fair`/`rcu_unbound`, F2FS congestion & fsync tuning, memory/string ops (`memcmp`, `clear_page`), idle/s2idle/wakelock battery savings, logspam silencing.
- **Safety Gate:** `scripts/verify_build.py` checks **all 3,027 exact vmlinux symbol CRCs** extracted from the 519 stock `.ko` modules on `RMX3701_16.0.5.1600(EX01)` (`vendor_boot` + `vendor_dlkm`), plus all mandatory F2FS/FBE/EROFS/OPLUS/KSU/SUSFS flags and `vermagic`.
- **No-wipe flash:** Leaves `/data` (F2FS + inlinecrypt + lz4 + dedup), `/` & `/vendor` (EROFS), `vendor_dlkm`, and `vbmeta` untouched.
