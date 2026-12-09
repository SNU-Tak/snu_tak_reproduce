#!/usr/bin/env python3
"""CARLA eval tables of the report from per-episode label tables (one CSV per run, the format of
snu_taxi_eval harness/review_episodes.py --write-ref: set,scenario_id,config_id,arm,label,judge_label,review_note).

  scripts/carla_tables.py results/carla > results/tables_carla.md

Official statistics as in snu_taxi_eval (README "통계 전 검토"): the final set's configs (the config CSVs that
harness/run_all.sh runs), minus the LOOP demo lap and EXCLUDED rows (a walker walking into the ego's side);
SIM_ERROR rows (the harness, not the planner, failed) leave the denominator and are listed.
Run names (CSV file names) map to table columns in RUNS order; unknown names are appended."""
import collections
import csv
import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
EVAL = os.path.join(HERE, "..", "ws", "src", "snu_taxi_eval")
SETS = [("straight", "straight_v33_v7", "Straight / slope"), ("junction", "jct_v33_v7", "Junction"),
        ("pedestrian", "ped_v33_v2", "Pedestrian"), ("junction_pedestrian", "jp_v33_v2", "Junction + ped."),
        ("bus_stop", "bus_v33_v3", "Bus stop")]
RUNS = {"sampling_A0v2": "Sampling planner (A0)", "plant_PF": "PlanT RL sim_v13h",
        "plant_PF_rear_filter": "PlanT RL + rear TTC filter"}


def final_configs():
    out = {}
    for s, csv_name, _ in SETS:
        for r in csv.DictReader(open(os.path.join(EVAL, "configs", f"{csv_name}.csv"))):
            out[r["config_id"]] = s
    return out


def main():
    cfg = final_configs()
    files = sorted(glob.glob(os.path.join(sys.argv[1] if len(sys.argv) > 1 else "results/carla", "*.csv")))
    if not files:
        print("no per-episode label tables (results/carla/*.csv)")
        return
    names = [n for n in RUNS if any(os.path.basename(f)[:-4] == n for f in files)]
    names += [os.path.basename(f)[:-4] for f in files if os.path.basename(f)[:-4] not in names]
    stats, notes = {}, []
    for name in names:
        rows = {r["config_id"]: r for r in csv.DictReader(open(os.path.join(os.path.dirname(files[0]), name + ".csv")))}
        missing = [c for c in cfg if c not in rows]
        per = collections.defaultdict(lambda: [0, 0])
        fails, simerr = collections.Counter(), []
        for c, s in cfg.items():
            r = rows.get(c)
            if r is None or r["scenario_id"] == "LOOP" or r["label"] == "EXCLUDED":
                continue
            if r["label"] == "SIM_ERROR":
                simerr.append(c)
                continue
            per[s][1] += 1
            per[s][0] += r["label"] == "SUCCESS"
            if r["label"] != "SUCCESS":
                fails[(s, r["label"])] += 1
        stats[name] = per
        notes.append((name, missing, simerr, fails))
    head = "| Set | " + " | ".join(RUNS.get(n, n) for n in names) + " |"
    print("## CARLA eval set v2, final set (strict success, one run per config)\n")
    print(head)
    print("|---|" + "---|" * len(names))
    tot = {n: [0, 0] for n in names}
    for s, _, label in SETS:
        cells = []
        for n in names:
            ok, k = stats[n][s]
            tot[n][0] += ok
            tot[n][1] += k
            cells.append(f"{ok} / {k}")
        print(f"| {label} | " + " | ".join(cells) + " |")
    print("| **Total** | " + " | ".join(f"**{ok} / {k} ({100 * ok / max(k, 1):.1f} %)**" for ok, k in tot.values()) + " |")
    print("\nGate: strict success >= 90.6 %.\n")
    for name, missing, simerr, fails in notes:
        print(f"- {RUNS.get(name, name)}: failures " + (", ".join(f"{s} {l} {k}" for (s, l), k in sorted(fails.items())) or "none")
              + (f"; SIM_ERROR (left out) {len(simerr)}" if simerr else "")
              + (f"; NOT RUN {len(missing)}: {', '.join(missing[:5])}" if missing else ""))


if __name__ == "__main__":
    main()
