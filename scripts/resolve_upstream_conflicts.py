#!/usr/bin/env python3
"""Deterministically resolves known upstream merge conflicts (5.10.236 -> 5.10.276 LTS)
using pre-audited files in resolved_conflicts/.

Any unexpected conflict NOT covered by resolved_conflicts/ is left unmerged and dumped
in full so upstream_merge.sh fails loudly.
"""

import shutil
import subprocess
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) < 3:
        print("Usage: resolve_upstream_conflicts.py <common_dir> <report_file>")
        return 1

    common_dir = Path(sys.argv[1])
    report_file = Path(sys.argv[2])
    repo_root = Path(__file__).resolve().parent.parent
    resolved_root = repo_root / "resolved_conflicts"

    res = subprocess.run(
        ["git", "diff", "--name-only", "--diff-filter=U"],
        cwd=common_dir,
        capture_output=True,
        text=True,
        check=True,
    )
    unmerged = [line.strip() for line in res.stdout.splitlines() if line.strip()]

    log_lines = [f"resolve_upstream_conflicts.py: {len(unmerged)} unmerged file(s)"]
    for rel in unmerged:
        src = resolved_root / rel
        dst = common_dir / rel
        if src.is_file():
            # Verify no conflict markers in our resolved file
            txt = src.read_text(encoding="utf-8", errors="replace")
            for mk in ("<<<<<<<", ">>>>>>>", "\n=======\n"):
                if mk in txt:
                    log_lines.append(f"  ERROR: conflict marker {mk!r} found in {src}")
                    break
            else:
                shutil.copyfile(src, dst)
                subprocess.run(["git", "add", rel], cwd=common_dir, check=True)
                log_lines.append(f"  RESOLVED: {rel}")
                continue
        else:
            log_lines.append(f"  UNRESOLVED (no file in resolved_conflicts/): {rel}")

    with report_file.open("a", encoding="utf-8") as f:
        f.write("\n".join(log_lines) + "\n")
    print("\n".join(log_lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
