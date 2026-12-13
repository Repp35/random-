#!/usr/bin/env python3
"""Compile and exercise the real script against client APIs from a supplied dump.

python3 tests/run_ap_lab.py --dump /path/to/Phantom --luau /path/to/luau
The server reconstruction is never loaded. No Roblox/executor session is needed.
"""
import argparse
from pathlib import Path
import subprocess
import tempfile


def quote(text):
    separator = "="
    while "]" + separator + "]" in text:
        separator += "="
    return "[" + separator + "[" + text + "]" + separator + "]"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dump", required=True, type=Path)
    parser.add_argument("--luau", default="luau")
    parser.add_argument("--baseline", type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    dump = args.dump / "ReplicatedStorage"
    script = (root / "ap_lab.luau").read_text()
    compiler = Path(args.luau).with_name("luau-compile")
    subprocess.run([str(compiler), str(root / "ap_lab.luau")], check=True, stdout=subprocess.DEVNULL)

    # These members are the actual external contract of the rewritten script.
    contracts = {
        "TS/ClientAbilities.luau": ["Abilities"],
        "TS/Gameplay/GameBall.luau": ["GetBaseSpeed", "GetMaxSpeed", "GetKillDistance", "IsInClash", "ApplyClashPressure", "GetClashMinWindow"],
        "TS/Abilities/DeflectAbility.luau": ["Deflect", "LastDeflectCallAt", "ClickInstances", "IsCloseRally"],
        "TS/Abilities/FierceDeflect.luau": ["ActivateAndBlock", "FierceTime"],
        "TS/Abilities/AbilityBase.luau": ["IsOwnerAlive"],
        "TS/Abilities/CooldownAbility.luau": ["IsAvailable"],
        "TS/BallReplicator/BallReplicator.luau": ["history", "serverTime", "targetId", "flightTime", "syncData"],
        "TS/GameData.luau": ["GetFallback"],
        "TS/Gameplay/PracticeBot.luau": ["Find"],
        "Training/TrainingShared.luau": ["InBox", "GetBlockWindow", "MissCooldown", "DefaultCpsLimit"],
    }
    for name, members in contracts.items():
        content = (dump / name).read_text()
        for member in members:
            assert member in content, f"Dump API missing: {name}: {member}"
    print("PASS: client API contract in supplied dump", flush=True)

    replicator = (dump / "TS/BallReplicator/BallReplicator.luau").read_text()
    native = replicator.split("function Meta1:SimulateFrom(", 1)[1].split("\nfunction Meta1:", 1)[0]
    native = "function Meta1:SimulateFrom(" + native
    native_prelude = """
local GameBall, Vector3Utils = deps.ball, deps.vectors
local BallSpeedFeelModule, BallBounceModule, BallBoundsModule = deps.feel, deps.bounce, deps.bounds
local function unitOrFallback(v, fallback) return v.Magnitude > 0.01 and v.Unit or fallback end
local function moveTowards(a, b, distance) local d = b - a; return d.Magnitude <= distance and b or a + d.Unit * distance end
local function maxLeadFor(_) return 0.5 end
local function clampY(v) return v.Y >= 0 and v or Vector3.new(v.X, 0, v.Z) end
local Meta1 = {}
"""
    sources = {
        "vectors": (dump / "TS/Vector3Utils.luau").read_text(),
        "feel": (dump / "TS/BallReplicator/BallSpeedFeel.luau").read_text(),
        "training": (dump / "Training/TrainingShared.luau").read_text(),
        "deflect": (dump / "TS/Abilities/DeflectAbility.luau").read_text(),
    }
    baseline = args.baseline.read_text() if args.baseline else subprocess.check_output(
        ["git", "show", "75ee99fd8f7bb10f705b17112606e704f890b63e:ap_lab.luau"], cwd=root, text=True)
    definitions = "local BASELINE = " + quote(baseline) + "\nlocal SCRIPT = " + quote(script) + "\nlocal NATIVE = " + quote(native_prelude + native + "\nreturn Meta1") + "\nlocal SOURCES = {\n"
    definitions += "\n".join(key + " = " + quote(value) + "," for key, value in sources.items()) + "\n}\n"
    harness = Path(__file__).with_name("ap_lab.spec.luau").read_text()
    with tempfile.TemporaryDirectory(prefix="ap-lab-tests-") as directory:
        bundle = Path(directory) / "suite.luau"
        bundle.write_text(definitions + harness)
        subprocess.run([args.luau, str(bundle)], check=True)


if __name__ == "__main__":
    main()
