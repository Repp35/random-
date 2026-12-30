#!/usr/bin/env python3
"""Generate dist.luau deterministically from the ordered Luau source files."""
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parent
names = [line.strip() for line in (root / "modules_order.txt").read_text(encoding="utf-8").splitlines() if line.strip()]
if len(names) != len(set(names)) or any(not re.fullmatch(r"[a-z_]+\.luau", name) for name in names):
    raise SystemExit("Invalid module list")
if "context.luau" not in names or not names or names[-1] != "startup.luau":
    raise SystemExit("Runtime boundaries are missing")
sections = [(root / "updater.luau").read_text(encoding="utf-8").rstrip()]
for name in names:
    if name == "context.luau":
        sections.append("return (function()")
    sections.append((root / "modules" / name).read_text(encoding="utf-8").rstrip())
sections.append("end)()")
output = "\n\n".join(sections) + "\n"
destination = root / "dist.luau"
if "--check" in sys.argv:
    if not destination.exists() or destination.read_text(encoding="utf-8") != output:
        raise SystemExit("dist.luau is out of date; run build_dist.py")
    print("dist.luau is up to date")
else:
    destination.write_text(output, encoding="utf-8")
    print(f"Built {destination} from {len(names)} modules")
