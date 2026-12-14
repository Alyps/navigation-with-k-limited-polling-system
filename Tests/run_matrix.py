"""Run the physical A/B experiment from the Godot project. Standard library only."""
import argparse
import csv
from itertools import product
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def direction_stats(prefix, row, scene):
    """Report registration-to-admission waits separately for each side."""
    hub = row.get("traffic") == "LOWER_UPPER"
    if not hub and row.get("traffic") != "CROSS_WING":
        return []
    hall = scene == "GrandHall"
    split = 6 if hub and not hall else 4
    labels = ("lower_to_upper", "upper_to_lower") if hub else ("left_to_right", "right_to_left")
    registered = [{}, {}]
    waits = [[], []]
    exits = [0, 0]
    cleared = set()
    seen = [set(), set()]
    with Path(prefix + "_events.csv").open(encoding="utf-8", newline="") as stream:
        for event in csv.DictReader(stream):
            src, dst = int(event["source"]), int(event["target"])
            side = int(src >= split)
            if side == int(dst >= split):
                raise ValueError(f"Forbidden trip {src}->{dst} in {prefix}")
            token, tick = event["token"], int(event["tick"])
            kind = event["event"]
            if kind == "register":
                registered[side][token] = tick
                seen[side].add((src, dst))
            elif kind == "admit":
                waits[side].append((tick - registered[side][token]) / int(row["hz"]))
            elif kind == "clear":
                # GrandHall has six street edges followed by seven gate edges.
                bottleneck = 6 + max(src, dst) if hall else 12
                if int(event["edge"]) != bottleneck:
                    continue
                positive = bool(side) if hub else not side
                if int(event["sign"]) != (1 if positive else -1) or token in cleared:
                    raise ValueError(f"Invalid bottleneck traversal in {prefix}, token {token}")
                cleared.add(token)
            elif kind == "exit":
                if token not in cleared:
                    raise ValueError(f"Missing bottleneck traversal in {prefix}, token {token}")
                exits[side] += 1
    if sum(exits) != int(row["exits"]):
        raise ValueError(f"Exit count mismatch in {prefix}")
    result = []
    for side, label in enumerate(labels):
        times = sorted(waits[side])
        result.append(dict(trial=Path(prefix).name, direction=label, pairs=len(seen[side]),
                           registered=len(registered[side]), admitted=len(times), exits=exits[side],
                           wait_mean_s=round(sum(times)/len(times), 3) if times else "",
                           wait_p95_s=round(times[(95*len(times)-1)//100], 3) if times else ""))
    return result


def write_rows(path, records):
    with path.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=records[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(records)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=shutil.which("godot") or
                        shutil.which("godot.windows.opt.tools.64.exe"))
    parser.add_argument("--out", type=Path, default=ROOT / ".godot" / "polling")
    parser.add_argument("--scenes", nargs="+", default=["MultiDoorRooms"],
                        choices=["MultiDoorRooms", "MainStreet", "Hexagon", "Hospital", "MainStreetHub", "HospitalCross", "Diamond", "GrandHall"])
    parser.add_argument("--agents", type=int, nargs="+", default=[10, 20, 30, 40, 50])
    parser.add_argument("--k", type=int, nargs="+", default=[1, 2, 3, 5, 10])
    parser.add_argument("--k-max-b", type=int, default=5, help="Polling B limit, negative for unlimited")
    parser.add_argument("--seeds", type=int, nargs="+", default=list(range(10)))
    parser.add_argument("--seconds", type=int, default=240)
    parser.add_argument("--no-yield", action="store_true")
    args = parser.parse_args()
    if not args.godot or args.seconds < 1 or any(n < 1 or n > 50 for n in args.agents + args.k):
        parser.error("Provide --godot, positive seconds and agents/K in 1..50")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    records = []
    directions = []
    for scene, n, k, seed, mode in product(args.scenes, args.agents, args.k, args.seeds, "ab"):
        name = f"{scene}_{mode}_n{n}_k{k}_seed{seed}_s{args.seconds}_yield{int(not args.no_yield)}"
        name += f"_kb{args.k_max_b}" if mode == "b" else "_primary"
        prefix = (out / name).as_posix()
        summary = Path(prefix + "_summary.csv")
        if not summary.exists():
            command = [args.godot, "--headless", "--fixed-fps", "60", "--log-file",
                       prefix + ".log", "--quit-after", str(args.seconds * 60 + 120),
                       "res://TestScenes/MultiDoorRooms.tscn", "--", f"--scene={scene}", "--benchmark",
                       f"--mode={mode}", f"--agents={n}", f"--seed={seed}", f"--k={k}",
                       f"--k-max-b={args.k_max_b}", f"--seconds={args.seconds}", "--speed=360", f"--csv={prefix}"]
            if args.no_yield:
                command.append("--no-yield")
            subprocess.run(command, cwd=ROOT, check=True, timeout=max(90, 3 * args.seconds))
        with summary.open(encoding="utf-8", newline="") as stream:
            row, = csv.DictReader(stream)
        if (float(row["seconds"]) != args.seconds or int(row["errors"]) or
                "ERROR:" in Path(prefix + ".log").read_text(encoding="utf-8")):
            raise RuntimeError(f"Invalid trial: {name}. Inspect the log and retry in a fresh directory.")
        directions.extend(direction_stats(prefix, row, scene))
        records.append({"scene": scene, **row})
        print(name, "exits", row["exits"], "max gap", row["max_gap_s"], flush=True)
    write_rows(out / "matrix.csv", records)
    if directions:
        write_rows(out / "directions.csv", directions)


if __name__ == "__main__":
    main()
