#!/usr/bin/env python3
"""Check that the bundled script can run through loadstring().

loadstring() runs one chunk with no module system: `require` and `script.Parent`
do not exist there. The bundler removes both; this check makes sure none sneak back in.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

DEFAULT = Path(__file__).resolve().parents[1] / "dist" / "AdaptAI.lua"
MAX_BYTES = 2_000_000


def problems(src: str) -> list[str]:
    found = []
    if re.search(r"\bscript\.Parent", src):
        found.append("uses script.Parent (not available under loadstring)")
    if re.search(r"(?<![\w.])require\s*\(", src):
        found.append("calls require() (not available under loadstring)")
    if '__require("entrypoint")' not in src:
        found.append("missing the entrypoint call at the end")
    if len(src.encode("utf-8")) > MAX_BYTES:
        found.append(f"larger than {MAX_BYTES} bytes")
    return found


def main() -> int:
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT
    src = path.read_text(encoding="utf-8")
    bad = problems(src)
    if bad:
        print(f"FAIL {path}:")
        for p in bad:
            print("  -", p)
        return 1
    print(f"OK   {path} is loadstring-safe ({len(src.splitlines())} lines, {len(src.encode('utf-8'))} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
