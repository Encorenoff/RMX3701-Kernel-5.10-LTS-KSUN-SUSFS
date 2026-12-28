#!/usr/bin/env bash
set -euo pipefail

# Applies curated KMI-safe gaming, network (BBRv3), F2FS, memory, and battery/deep-sleep optimizations

COMMON_DIR="$1"
KP="$2"
REPORT="${3:-$(pwd)/optimization_report.txt}"

cd "$COMMON_DIR"
: > "$REPORT"
echo "=== Optimization Patches Report ===" | tee -a "$REPORT"

try_patch() {
  local label="$1"
  local file="$2"
  shift 2 || true
  if [ ! -f "$file" ]; then
    echo "[MISSING] $label ($file)" | tee -a "$REPORT"
    return 0
  fi
  if patch --dry-run --forward --batch -p1 "$@" < "$file" >/dev/null 2>&1; then
    patch --forward --batch --no-backup-if-mismatch -p1 "$@" < "$file" >/dev/null
    echo "[APPLIED] $label" | tee -a "$REPORT"
  else
    echo "[SKIPPED] $label (context mismatch on 5.10.276 OPLUS)" | tee -a "$REPORT"
  fi
}

try_first_candidate() {
  local label="$1"
  shift
  for c in "$@"; do
    [ -f "$c" ] || continue
    if patch --dry-run --forward --batch -p1 < "$c" >/dev/null 2>&1; then
      patch --forward --batch --no-backup-if-mismatch -p1 < "$c" >/dev/null
      echo "[APPLIED] $label ($(basename "$c"))" | tee -a "$REPORT"
      return 0
    fi
  done
  echo "[SKIPPED] $label (no matching candidate)" | tee -a "$REPORT"
}

echo "--- Network & BBRv3 ---" | tee -a "$REPORT"
try_patch "BBRv3 (android12-5.10-lts)" "$KP/common/bbrv3/0001-net-tcp-backport-BBRv3-to-android12-5.10-lts.patch"
if ! grep -qF 'int proc_dou8vec_minmax(' ./include/linux/sysctl.h 2>/dev/null; then
  try_patch "sysctl_add_proc_dou8vec_minmax" "$KP/common/bbrv3/sysctl_add_proc_dou8vec_minmax.patch"
  try_patch "sysctl_fix_data-races_in_proc_dou8vec_minmax" "$KP/common/bbrv3/sysctl_fix_data-races_in_proc_dou8vec_minmax.patch"
fi
try_patch "increase_sk_mem_packets" "$KP/common/increase_sk_mem_packets.patch"
try_patch "IPv6_NAT_FIX" "$KP/common/IPv6_NAT_FIX.patch"

echo "--- CPU / Scheduler / Memory ---" | tee -a "$REPORT"
try_first_candidate "schedutil_5.10 (Sultan)" "$KP/common/schedutil_5.10.patch" "$KP"/common/schedutil_5.10_*.patch
try_first_candidate "fair_5.10 (Sultan)" "$KP/common/fair_5.10.patch" "$KP"/common/fair_5.10_*.patch
try_first_candidate "cpufreq_force_schedutil_5.10" "$KP/common/cpufreq_force_schedutil_5.10.patch" "$KP"/common/cpufreq_force_schedutil_5.10_*.patch
try_patch "use_unlikely_wrap_cpufreq" "$KP/common/use_unlikely_wrap_cpufreq.patch"
try_patch "adjust_cpu_scan_order" "$KP/common/adjust_cpu_scan_order.patch"
try_patch "minimise_wakeup_time" "$KP/common/minimise_wakeup_time.patch"
try_patch "disable_cache_hot_buddy" "$KP/common/disable_cache_hot_buddy.patch"
try_patch "optimized_mem_operations" "$KP/common/optimized_mem_operations.patch"
try_patch "mem_opt_prefetch" "$KP/common/mem_opt_prefetch.patch"
try_patch "int_sqrt" "$KP/common/int_sqrt.patch"
# file_struct_8bytes_align skipped if it breaks exported VFS CRCs — verify first!
echo "[SKIPPED] file_struct_8bytes_align (guarding struct file KMI CRC)" | tee -a "$REPORT"

if [ -f "$KP/common/optimise_memcmp.patch" ]; then
  sed -e 's/SYM_FUNC_START(__pi_memcmp)/SYM_FUNC_START_WEAK_PI(memcmp)/' \
      -e 's/SYM_FUNC_END(__pi_memcmp)/SYM_FUNC_END_PI(memcmp)/' \
      -e 's/SYM_FUNC_ALIAS_WEAK(memcmp, __pi_memcmp)/EXPORT_SYMBOL_NOKASAN(memcmp)/' \
      "$KP/common/optimise_memcmp.patch" > /tmp/memcmp_510.patch
  try_patch "optimise_memcmp (5.10)" /tmp/memcmp_510.patch
  rm -f /tmp/memcmp_510.patch
fi
if [ -f "$KP/common/clear_page_16bytes_align.patch" ]; then
  sed -e 's/SYM_FUNC_START_PI(clear_page)/SYM_FUNC_START_PI(__pi_clear_page)/' \
      "$KP/common/clear_page_16bytes_align.patch" > /tmp/clear_page_510.patch
  try_patch "clear_page_16bytes_align (5.10)" /tmp/clear_page_510.patch -F3
  rm -f /tmp/clear_page_510.patch
fi

echo "--- Storage / F2FS / VFS ---" | tee -a "$REPORT"
try_patch "f2fs_reduce_congestion" "$KP/common/f2fs_reduce_congestion.patch"
try_patch "f2fs_enlarge_min_fsync_blocks" "$KP/common/f2fs_enlarge_min_fsync_blocks.patch"
try_patch "reduce_cache_pressure" "$KP/common/reduce_cache_pressure.patch"
try_patch "reduce_gc_thread_sleep_time" "$KP/common/reduce_gc_thread_sleep_time.patch"
try_patch "increase_ext4_default_commit_age" "$KP/common/increase_ext4_default_commit_age.patch"
try_first_candidate "kernfs_stackbuf_5.10" "$KP/common/kernfs_stackbuf_5.10.patch" "$KP"/common/kernfs_stackbuf_5.10_*.patch

echo "--- Battery / Idle / Deep Sleep ---" | tee -a "$REPORT"
try_first_candidate "rcu_unbound_5.10 (Sultan)" "$KP/common/rcu_unbound_5.10.patch" "$KP"/common/rcu_unbound_5.10_*.patch
try_patch "avoid_extra_s2idle_wake_attempts" "$KP/common/avoid_extra_s2idle_wake_attempts.patch"
try_patch "reduce_pci_pme_wakeups" "$KP/common/reduce_pci_pme_wakeups.patch"
try_patch "reduce_freeze_timeout" "$KP/common/reduce_freeze_timeout.patch"
try_patch "add_timeout_wakelocks_globally" "$KP/common/add_timeout_wakelocks_globally.patch"
try_patch "silence_irq_cpu_logspam" "$KP/common/silence_irq_cpu_logspam.patch"
try_patch "silence_system_logspam" "$KP/common/silence_system_logspam.patch"

echo "=== Optimization Summary ===" | tee -a "$REPORT"
echo "Applied: $(grep -c '^\[APPLIED\]' "$REPORT" || true) | Skipped: $(grep -c '^\[SKIPPED\]' "$REPORT" || true)" | tee -a "$REPORT"
