#!/usr/bin/env python3
"""Generate dist.luau deterministically from the ordered Luau source files."""
from pathlib import Path
import re
import argparse

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--check", action="store_true", help="verify without writing")
args = parser.parse_args()

root = Path(__file__).resolve().parent
names = [line.strip() for line in (root / "modules_order.txt").read_text(encoding="utf-8").splitlines() if line.strip()]
if len(names) != len(set(names)) or any(not re.fullmatch(r"[a-z_]+\.luau", name) for name in names):
    raise SystemExit("Invalid module list")
if "context.luau" not in names or not names or names[-1] != "startup.luau":
    raise SystemExit("Runtime boundaries are missing")
available = {path.name for path in (root / "modules").glob("*.luau")}
if set(names) != available:
    raise SystemExit(f"Module inventory mismatch: unlisted={sorted(available - set(names))}, missing={sorted(set(names) - available)}")
sections = [(root / "updater.luau").read_text(encoding="utf-8").rstrip()]
for name in names:
    if name == "context.luau":
        sections.append("return (function()")
    sections.append((root / "modules" / name).read_text(encoding="utf-8").rstrip())
sections.append("end)()")
output = "\n\n".join(sections) + "\n"
destination = root / "dist.luau"
prefix, marker, _ = sections[0].partition("if loadedMarker ~= LOADER_MARKER then")
if not marker:
    raise SystemExit("Missing updater entry")
loader = root / "loader.luau"
entry = prefix.replace("-- [[ updater ]]", "-- [[ loader ]]") + """local chunk, revision, date, source = downloadLatest()
return chunk(LOADER_MARKER, date, revision, source)
"""
if args.check:
    if not loader.exists() or loader.read_text(encoding="utf-8") != entry:
        raise SystemExit("loader.luau is out of date")
    if not destination.exists() or destination.read_text(encoding="utf-8") != output:
        raise SystemExit("dist.luau is out of date; run build_dist.py")
    print("dist.luau is up to date")
else:
    loader.write_text(entry, encoding="utf-8")
    destination.write_text(output, encoding="utf-8")
    print(f"Built {destination} from {len(names)} modules")
