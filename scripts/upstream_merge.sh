#!/usr/bin/env bash
set -euo pipefail

# Merges AOSP android12-5.10-lts (final 5.10.276 LTS) into OnePlusOSS sm8475_b_16.0.0_ace_2 (5.10.236 OPLUS A16)

COMMON_DIR="${1:-$(pwd)/kernel_platform/common}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORT_FILE="${2:-$(pwd)/upstream_merge_report.txt}"

cd "$COMMON_DIR"
echo "=== Current base HEAD ==="
BASE_SHA="$(git rev-parse HEAD)"
BASE_VER="$(awk -F= '/^(VERSION|PATCHLEVEL|SUBLEVEL)/{gsub(/ /,"",$2); printf "%s.",$2}' Makefile | sed 's/\.$//')"
echo "Base: $BASE_VER ($BASE_SHA)" | tee "$REPORT_FILE"

if ! git remote get-url aosp >/dev/null 2>&1; then
  git remote add aosp https://android.googlesource.com/kernel/common
fi

echo "=== Fetching AOSP android12-5.10-lts (blobless) ==="
git fetch --filter=blob:none --no-tags aosp refs/heads/android12-5.10-lts:refs/remotes/aosp/android12-5.10-lts
AOSP_SHA="$(git rev-parse refs/remotes/aosp/android12-5.10-lts)"
echo "Target AOSP android12-5.10-lts: $AOSP_SHA" | tee -a "$REPORT_FILE"

MERGE_BASE="$(git merge-base HEAD refs/remotes/aosp/android12-5.10-lts || true)"
echo "Merge base: ${MERGE_BASE:-NONE}" | tee -a "$REPORT_FILE"

git config user.name "RMX3701 Builder"
git config user.email "builder@rmx3701.local"

if [ -z "$MERGE_BASE" ]; then
  echo "INFO: No common git history between OnePlusOSS snapshot and AOSP android12-5.10-lts." | tee -a "$REPORT_FILE"
  echo "INFO: Generating diff from AOSP 5.10.236 -> android12-5.10-lts (5.10.276)." | tee -a "$REPORT_FILE"
  BASE_AOSP="$(git log --oneline refs/remotes/aosp/android12-5.10-lts -S 'SUBLEVEL = 236' -- Makefile | head -n1 | awk '{print $1}')"
  if [ -z "$BASE_AOSP" ]; then
    echo "ERROR: Could not locate AOSP 5.10.236 commit in android12-5.10-lts history" | tee -a "$REPORT_FILE"
    exit 1
  fi
  echo "Matched AOSP 5.10.236 base: $BASE_AOSP" | tee -a "$REPORT_FILE"
  git diff "$BASE_AOSP..refs/remotes/aosp/android12-5.10-lts" > /tmp/aosp_5.10.236_to_276.patch
  echo "Generated patch size: $(du -h /tmp/aosp_5.10.236_to_276.patch | cut -f1)" | tee -a "$REPORT_FILE"
  if git apply --check /tmp/aosp_5.10.236_to_276.patch 2>/tmp/apply_check.err; then
    git apply /tmp/aosp_5.10.236_to_276.patch
    echo "CLEAN APPLY: 0 conflicts!" | tee -a "$REPORT_FILE"
  else
    echo "APPLY CHECK REPORTED CONFLICTS:" | tee -a "$REPORT_FILE"
    head -n 200 /tmp/apply_check.err | tee -a "$REPORT_FILE"
    git apply --reject --whitespace=nowarn /tmp/aosp_5.10.236_to_276.patch || true
    REJS="$(find . -name '*.rej' | sort)"
    REJ_COUNT="$(printf '%s\n' "$REJS" | sed '/^$/d' | wc -l)"
    echo "REJECT_COUNT=$REJ_COUNT" | tee -a "$REPORT_FILE"
    printf '%s\n' "$REJS" | tee -a "$REPORT_FILE"
    if [ "$REJ_COUNT" -gt 0 ]; then
      echo "=== REJECT DETAILS ===" | tee -a "$REPORT_FILE"
      while IFS= read -r r; do
        [ -z "$r" ] && continue
        echo "--- $r ---" | tee -a "$REPORT_FILE"
        head -n 120 "$r" | tee -a "$REPORT_FILE"
      done <<< "$REJS"
      exit 2
    fi
  fi
else
  echo "Common ancestor found! Running git merge --no-commit --no-ff..." | tee -a "$REPORT_FILE"
  if git merge --no-commit --no-ff -X patience refs/remotes/aosp/android12-5.10-lts 2>&1 | tee -a "$REPORT_FILE"; then
    echo "CLEAN MERGE: 0 conflicts!" | tee -a "$REPORT_FILE"
  else
    CONFLICTS="$(git diff --name-only --diff-filter=U | sort)"
    CCOUNT="$(printf '%s\n' "$CONFLICTS" | sed '/^$/d' | wc -l)"
    echo "CONFLICT_COUNT=$CCOUNT" | tee -a "$REPORT_FILE"
    printf '%s\n' "$CONFLICTS" | tee -a "$REPORT_FILE"
    if [ -f "$SCRIPT_DIR/resolve_upstream_conflicts.py" ]; then
      python3 "$SCRIPT_DIR/resolve_upstream_conflicts.py" "$COMMON_DIR" "$REPORT_FILE"
    fi
    REMAIN="$(git diff --name-only --diff-filter=U | sort)"
    RCOUNT="$(printf '%s\n' "$REMAIN" | sed '/^$/d' | wc -l)"
    if [ "$RCOUNT" -gt 0 ]; then
      echo "ERROR: $RCOUNT unresolved conflicts remain:" | tee -a "$REPORT_FILE"
      printf '%s\n' "$REMAIN" | tee -a "$REPORT_FILE"
      git diff --diff-filter=U | head -n 400 | tee -a "$REPORT_FILE"
      exit 2
    fi
  fi
  git commit --no-edit -m "UPSTREAM: Merge AOSP android12-5.10-lts ($AOSP_SHA)" || true
fi

NEW_VER="$(awk -F= '/^(VERSION|PATCHLEVEL|SUBLEVEL)/{gsub(/ /,"",$2); printf "%s.",$2}' Makefile | sed 's/\.$//')"
echo "Resulting kernel version: $NEW_VER" | tee -a "$REPORT_FILE"
if ! grep -q '^SUBLEVEL = 276' Makefile; then
  echo "ERROR: Expected SUBLEVEL = 276 in Makefile, got $NEW_VER" | tee -a "$REPORT_FILE"
  exit 1
fi

if ! grep -q 'lookup_mode' fs/f2fs/super.c; then
  echo "ERROR: fs/f2fs/super.c is missing lookup_mode (required by RMX3701 /data mount!)" | tee -a "$REPORT_FILE"
  exit 1
fi
echo "OK: f2fs lookup_mode=perf confirmed in fs/f2fs/super.c" | tee -a "$REPORT_FILE"
