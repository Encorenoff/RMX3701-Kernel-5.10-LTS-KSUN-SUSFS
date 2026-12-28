#!/usr/bin/env bash
set -euo pipefail

# Merges pinned AOSP android12-5.10-lts (final 5.10.276 LTS) into OnePlusOSS sm8475_b_16.0.0_ace_2 (5.10.236 OPLUS A16)

COMMON_DIR="${1:-$(pwd)/kernel_platform/common}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORT_FILE="${2:-$(pwd)/upstream_merge_report.txt}"
CONFLICTS_DIFF="$(dirname "$REPORT_FILE")/upstream_conflicts.diff"

TARGET_AOSP_SHA="5d61024e7d2e8ef69dfa5406dd20dc91c28b7f95"
EXPECTED_MERGE_BASE="e36db2ad7aaa112419a5ce3baaf2cba4ca95490c"

cd "$COMMON_DIR"
echo "=== Current base HEAD ==="
BASE_SHA="$(git rev-parse HEAD)"
BASE_VER="$(awk -F= '/^(VERSION|PATCHLEVEL|SUBLEVEL)/{gsub(/ /,"",$2); printf "%s.",$2}' Makefile | sed 's/\.$//')"
echo "Base: $BASE_VER ($BASE_SHA)" | tee "$REPORT_FILE"

if ! git remote get-url aosp >/dev/null 2>&1; then
  git remote add aosp https://android.googlesource.com/kernel/common
fi

# Ensure merge-base is present in OnePlusOSS shallow history
for step in 1 2 3 4; do
  if git cat-file -e "${EXPECTED_MERGE_BASE}^{commit}" 2>/dev/null; then
    echo "Verified merge-base commit exists in OnePlusOSS history." | tee -a "$REPORT_FILE"
    break
  fi
  echo "Deepening OnePlusOSS history (attempt $step) to reach merge-base..." | tee -a "$REPORT_FILE"
  git fetch --deepen=100 origin oneplus/sm8475_b_16.0.0_ace_2 || git fetch --unshallow origin oneplus/sm8475_b_16.0.0_ace_2 || true
done

echo "=== Fetching AOSP android12-5.10-lts (pinned $TARGET_AOSP_SHA, no blobless filter) ==="
git fetch --shallow-since="2025-01-01" --no-tags aosp refs/heads/android12-5.10-lts:refs/remotes/aosp/android12-5.10-lts
MERGE_BASE="$(git merge-base HEAD "$TARGET_AOSP_SHA" || true)"
if [ -z "$MERGE_BASE" ]; then
  echo "Deepening AOSP fetch to 2024-06-01 to find merge-base..." | tee -a "$REPORT_FILE"
  git fetch --shallow-since="2024-06-01" --no-tags aosp refs/heads/android12-5.10-lts:refs/remotes/aosp/android12-5.10-lts
  MERGE_BASE="$(git merge-base HEAD "$TARGET_AOSP_SHA" || true)"
fi
if [ -z "$MERGE_BASE" ]; then
  echo "Deepening AOSP fetch to 2023-06-01..." | tee -a "$REPORT_FILE"
  git fetch --shallow-since="2023-06-01" --no-tags aosp refs/heads/android12-5.10-lts:refs/remotes/aosp/android12-5.10-lts
  MERGE_BASE="$(git merge-base HEAD "$TARGET_AOSP_SHA" || true)"
fi

echo "Target AOSP android12-5.10-lts: $TARGET_AOSP_SHA" | tee -a "$REPORT_FILE"
echo "Merge base: ${MERGE_BASE:-NONE}" | tee -a "$REPORT_FILE"
if [ -z "$MERGE_BASE" ]; then
  echo "ERROR: Could not locate merge-base between OnePlusOSS and AOSP!" | tee -a "$REPORT_FILE"
  exit 1
fi

git config user.name "RMX3701 Builder"
git config user.email "builder@rmx3701.local"

echo "Running git merge --no-commit --no-ff -X patience $TARGET_AOSP_SHA ..." | tee -a "$REPORT_FILE"
if git merge --no-commit --no-ff -X patience "$TARGET_AOSP_SHA" 2>&1 | tee -a "$REPORT_FILE"; then
  echo "CLEAN MERGE: 0 conflicts!" | tee -a "$REPORT_FILE"
else
  CONFLICTS="$(git diff --name-only --diff-filter=U | sort)"
  CCOUNT="$(printf '%s\n' "$CONFLICTS" | sed '/^$/d' | wc -l)"
  echo "CONFLICT_COUNT=$CCOUNT" | tee -a "$REPORT_FILE"
  printf '%s\n' "$CONFLICTS" | tee -a "$REPORT_FILE"

  python3 "$SCRIPT_DIR/resolve_upstream_conflicts.py" "$COMMON_DIR" "$REPORT_FILE"

  REMAIN="$(git diff --name-only --diff-filter=U | sort)"
  RCOUNT="$(printf '%s\n' "$REMAIN" | sed '/^$/d' | wc -l)"
  if [ "$RCOUNT" -gt 0 ]; then
    echo "ERROR: $RCOUNT unresolved conflicts remain!" | tee -a "$REPORT_FILE"
    printf '%s\n' "$REMAIN" | tee -a "$REPORT_FILE"
    git diff --diff-filter=U > "$CONFLICTS_DIFF" || true
    echo "Saved full conflict diff to $CONFLICTS_DIFF ($(wc -l < "$CONFLICTS_DIFF") lines)" | tee -a "$REPORT_FILE"
    exit 2
  fi
fi

# Double-check NO conflict markers exist in any resolved file
for f in $(git diff --cached --name-only); do
  [ -f "$f" ] || continue
  if grep -qE '^(<<<<<<< |>>>>>>> )' "$f"; then
    echo "ERROR: Stray conflict marker in $f!" | tee -a "$REPORT_FILE"
    exit 2
  fi
done

git commit --no-edit -m "UPSTREAM: Merge AOSP android12-5.10-lts ($TARGET_AOSP_SHA)" || true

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
