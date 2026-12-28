#!/usr/bin/env bash
set -euo pipefail

# Integrates KernelSU-Next + SUSFS4KSU v2.4.0 (gki-android12-5.10) + WildKernels v2.4.0 fix patches

KERNEL_PLATFORM_DIR="$1"
COMMON_DIR="$KERNEL_PLATFORM_DIR/common"
SUSFS_DIR="$2"
KERNEL_PATCHES_DIR="$3"
COMPAT_PY="$4"
KSUN_REF="${5:-5fcb1bab}"

echo "=== Step A: Add KernelSU-Next ($KSUN_REF) ==="
cd "$KERNEL_PLATFORM_DIR"
rm -rf KernelSU-Next KernelSU
curl -fsSL --retry 5 --retry-delay 5 "https://raw.githubusercontent.com/KernelSU-Next/KernelSU-Next/next/kernel/setup.sh" -o /tmp/ksun_setup.sh
bash /tmp/ksun_setup.sh "$KSUN_REF"
rm -f /tmp/ksun_setup.sh

KSUN_DIR="$KERNEL_PLATFORM_DIR/KernelSU-Next"
if [ ! -d "$KSUN_DIR/kernel" ]; then
  if [ -d "$COMMON_DIR/KernelSU-Next/kernel" ]; then
    KSUN_DIR="$COMMON_DIR/KernelSU-Next"
  else
    echo "ERROR: KernelSU-Next/kernel not found!"
    exit 1
  fi
fi

cd "$KSUN_DIR/kernel"
COMMITS_COUNT="$(/usr/bin/git rev-list --count HEAD 2>/dev/null || echo 3500)"
if [ "$COMMITS_COUNT" -lt 2684 ]; then
  BASE_VERSION=10200
else
  BASE_VERSION=30000
fi
KSU_VERSION=$((COMMITS_COUNT + BASE_VERSION))
echo "Computed KSU_VERSION=$KSU_VERSION (commits=$COMMITS_COUNT)"

if grep -qE '^DKSU_VERSION=' Makefile 2>/dev/null; then
  sed -i -E "s/^DKSU_VERSION=[^[:space:]]+/DKSU_VERSION=${KSU_VERSION}/" Makefile
elif [ -f Kbuild ]; then
  printf '\n# RMX3701: inject computed KSU_VERSION\nKSU_VERSION := %s\nKSU_VERSION_FALLBACK := %s\n' "$KSU_VERSION" "$KSU_VERSION" >> Kbuild
fi

if [ -f ksu.c ]; then
  sed -i 's/#if defined(CONFIG_STACKPROTECTOR) && (defined(CONFIG_ARM64) && !defined(CONFIG_STACKPROTECTOR_PER_TASK))/#if 0/' ksu.c
fi

cd "$KSUN_DIR"
KSU_SHA="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
echo "KernelSU-Next integrated: $KSU_SHA (KSU_VERSION=$KSU_VERSION)"

echo "=== Step B: Copy SUSFS4KSU files into kernel tree ==="
cp -f "$SUSFS_DIR/kernel_patches/fs/"* "$COMMON_DIR/fs/"
cp -f "$SUSFS_DIR/kernel_patches/include/linux/"* "$COMMON_DIR/include/linux/"

SUSFS_VER="$(grep '#define SUSFS_VERSION' "$COMMON_DIR/include/linux/susfs.h" | awk -F'"' '{print $2}')"
echo "Detected SUSFS_VERSION=$SUSFS_VER"

echo "=== Step C: Patch KernelSU-Next for SUSFS ($SUSFS_VER) ==="
cd "$KSUN_DIR"
patch -p1 --forward --batch < "$SUSFS_DIR/kernel_patches/KernelSU/10_enable_susfs_for_ksu.patch" || true

FIX_DIR="$KERNEL_PATCHES_DIR/next/susfs_fix_patches/$SUSFS_VER"
if [ -d "$FIX_DIR" ]; then
  while IFS= read -r rej; do
    [ -z "$rej" ] && continue
    base="$(basename "$rej" .rej)"
    fixfile="$FIX_DIR/fix_${base}.patch"
    if [ -f "$fixfile" ]; then
      echo "  Applying fix patch for rejected file $base: $fixfile"
      patch -p1 --forward --batch < "$fixfile"
      rm -f "$rej"
    else
      echo "  WARNING: No fix patch found for $base ($fixfile)"
      cat "$rej"
    fi
  done < <(find ./kernel -maxdepth 3 -name "*.rej" | sort)

  if [ -f "$FIX_DIR/overwrite_hook_mode.patch" ]; then
    echo "  Applying overwrite_hook_mode.patch"
    patch -p1 --forward --batch < "$FIX_DIR/overwrite_hook_mode.patch" || true
  fi
  if [ -f "$FIX_DIR/ksu_toolkit.patch" ]; then
    echo "  Applying ksu_toolkit.patch"
    patch -p1 --forward --batch < "$FIX_DIR/ksu_toolkit.patch" || true
  fi
fi

REMAIN_KSU_REJ="$(find ./kernel -name '*.rej' | sort)"
if [ -n "$REMAIN_KSU_REJ" ]; then
  echo "ERROR: Unresolved rejects in KernelSU-Next:"
  echo "$REMAIN_KSU_REJ"
  for r in $REMAIN_KSU_REJ; do echo "--- $r ---"; cat "$r"; done
  exit 1
fi

echo "=== Step D: Patch kernel tree with 50_add_susfs_in_gki-android12-5.10.patch ==="
cd "$COMMON_DIR"
find . -name "*.rej" -o -name "*.orig" -delete
COMPAT_STATE="/tmp/susfs-compat-state.json"
SUBLEVEL="$(awk -F= '/^SUBLEVEL/{gsub(/ /,"",$2); print $2}' Makefile)"
echo "Running apply_kernel_compat.py stage 1 (kmi=android12-5.10, sublevel=$SUBLEVEL, soc=waipio)..."
python3 "$COMPAT_PY" --stage 1 --root "$COMMON_DIR" --kmi android12-5.10 --sublevel "$SUBLEVEL" --soc waipio --state "$COMPAT_STATE"

MAIN_PATCH="$SUSFS_DIR/kernel_patches/50_add_susfs_in_gki-android12-5.10.patch"
if patch --dry-run --forward --batch -p1 < "$MAIN_PATCH" >/tmp/susfs_dryrun.log 2>&1; then
  echo "Main SUSFS patch applies cleanly!"
  patch --forward --batch --no-backup-if-mismatch -p1 < "$MAIN_PATCH"
else
  echo "Main SUSFS patch has conflicts (expected on 5.10.276/OPLUS):"
  cat /tmp/susfs_dryrun.log
  FIX_MAIN="$KERNEL_PATCHES_DIR/next/susfs_fix_patches/$SUSFS_VER/fix_50_add_susfs_in_gki-android12-5.10.patch"
  patch --forward --batch --no-backup-if-mismatch -p1 < "$MAIN_PATCH" || true
  if [ -f "$FIX_MAIN" ]; then
    echo "Applying companion fix patch: $FIX_MAIN"
    patch --forward --batch --no-backup-if-mismatch -p1 < "$FIX_MAIN" || true
  fi
  REMAIN_REJ="$(find . -name '*.rej' | sort)"
  if [ -n "$REMAIN_REJ" ]; then
    # Deterministic fix for fs/stat.c vfs_statx (5.10.276 added `if (error) goto out_path;` between vfs_getattr and stat->mnt_id)
    if [ -f "fs/stat.c.rej" ] && [ "$(echo "$REMAIN_REJ" | wc -l)" -eq 1 ]; then
      echo "Applying deterministic SUSFS v2.4.0 fix for fs/stat.c vfs_statx..."
      python3 - << 'PYEOF'
from pathlib import Path
p = Path("fs/stat.c")
txt = p.read_text(encoding="utf-8")
old = """retry:
\terror = user_path_at(dfd, filename, lookup_flags, &path);
\tif (error)
\t\tgoto out;

\terror = vfs_getattr(&path, stat, request_mask, flags);
\tif (error)
\t\tgoto out_path;
\tstat->mnt_id = real_mount(path.mnt)->mnt_id;"""
new = """retry:
#ifdef CONFIG_KSU_SUSFS
\tfname = getname_flags(filename, lookup_flags, NULL);

\tif (likely(susfs_is_current_proc_no_su()))
\t\tgoto orig_flow;

\tif (static_branch_likely(&ksu_su_compat_enabled)) {
\t\tif (unlikely(__ksu_is_allow_uid_for_current(current_uid().val)))
\t\t\tksu_handle_stat(&dfd, &fname, &flags);
\t}

orig_flow:
\terror = filename_lookup(dfd, fname, lookup_flags, &path, NULL);
\t// no putname(fname) here as filename_lookup() has it done for us already;
#else
\terror = user_path_at(dfd, filename, lookup_flags, &path);
#endif // #ifdef CONFIG_KSU_SUSFS
\tif (error)
\t\tgoto out;

\terror = vfs_getattr(&path, stat, request_mask, flags);
\tif (error)
\t\tgoto out_path;
#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT
\tif (stat->result_mask & (STATX_SUS_KSTAT_FUSE | STATX_SUS_KSTAT)) {
\t\tstat->result_mask &= ~(STATX_SUS_KSTAT_FUSE | STATX_SUS_KSTAT);
\t\tgoto bypass_orig_flow;
\t}
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_KSTAT
\tstat->mnt_id = real_mount(path.mnt)->mnt_id;
#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT
bypass_orig_flow:
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_KSTAT"""
assert old in txt, "Expected vfs_statx block not found in fs/stat.c!"
txt = txt.replace(old, new, 1)
p.write_text(txt, encoding="utf-8")
print("Patched fs/stat.c vfs_statx cleanly!")
PYEOF
      rm -f fs/stat.c.rej
      REMAIN_REJ="$(find . -name '*.rej' | sort)"
    fi
  fi
  if [ -n "$REMAIN_REJ" ]; then
    echo "=== UNRESOLVED SUSFS REJECTS ==="
    for r in $REMAIN_REJ; do
      echo "--- $r ---"
      cat "$r"
    done
    exit 3
  fi
fi

echo "Running apply_kernel_compat.py stage 2..."
python3 "$COMPAT_PY" --stage 2 --root "$COMMON_DIR" --kmi android12-5.10 --sublevel "$SUBLEVEL" --soc waipio --state "$COMPAT_STATE"

if [ -f "$KERNEL_PATCHES_DIR/common/hide_adb_jdwp_sockets.patch" ]; then
  if patch --dry-run --forward --batch -p1 < "$KERNEL_PATCHES_DIR/common/hide_adb_jdwp_sockets.patch" >/dev/null 2>&1; then
    patch --forward --batch -p1 < "$KERNEL_PATCHES_DIR/common/hide_adb_jdwp_sockets.patch"
    echo "Applied hide_adb_jdwp_sockets.patch"
  else
    echo "Skipped hide_adb_jdwp_sockets.patch (context mismatch)"
  fi
fi

echo "SUCCESS: KernelSU-Next ($KSU_SHA, v$KSU_VERSION) + SUSFS ($SUSFS_VER) applied cleanly!"
echo "KSU_VERSION=$KSU_VERSION" >> "${GITHUB_ENV:-/dev/null}"
echo "KSU_SHA=$KSU_SHA" >> "${GITHUB_ENV:-/dev/null}"
echo "SUSFS_VER=$SUSFS_VER" >> "${GITHUB_ENV:-/dev/null}"
