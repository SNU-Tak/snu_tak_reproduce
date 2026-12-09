#!/usr/bin/env bash
# SNU-Tak final report: one command on a clean checkout reproduces the quantitative tables and GIFs.
#
#   ./reproduce.sh           simulator tables + GIFs (one NVIDIA GPU, ~40 min) and the CARLA tables from the report
#                            runs' per-episode labels (snu_taxi_eval reference/)           -> results/
#   ./reproduce.sh --carla   the same, then reruns the CARLA evaluation in a container with episode videos on one
#                            bus-stop departure for all three planners (map download, docker build, ~8 min + setup)
#                            and compares every label with the report's run              -> results/carla_rerun/
#   ./reproduce.sh --carla-full   the whole final set (211 configs) instead, ~5 h per planner -> results/carla_rerun_full/
#
# Needs: an NVIDIA GPU with its driver; Miniconda + git-lfs from scripts/install_prereqs.sh (no sudo). Everything else,
# ROS 2 Humble for --carla included, is installed as conda envs by the scripts. Env: ENV (conda env name, default snu_tak), CUDA (torch wheels; default cu124, cu128 on RTX 50, detected).
set -eo pipefail
cd "$(dirname "$0")"
ROOT=$PWD
command -v conda >/dev/null || { [ -x "$HOME/miniconda3/bin/conda" ] && export PATH=$HOME/miniconda3/bin:$PATH; }
command -v git-lfs >/dev/null || { echo "git-lfs is needed: scripts/install_prereqs.sh"; exit 1; }
git submodule update --init --recursive
git -C ws/src/SNU_Tak lfs pull                       # trained weights + held-out eval windows

# 1. environment (conda env with torch, the vendored PolicyFlow; checked by a 1-minute CPU smoke test)
command -v conda >/dev/null || { [ -x "$HOME/miniconda3/bin/conda" ] && export PATH=$HOME/miniconda3/bin:$PATH; }
command -v conda >/dev/null || { echo "conda is needed: scripts/install_prereqs.sh"; exit 1; }
eval "$(conda shell.bash hook)"
ENV=${ENV:-snu_tak}
conda env list | grep -qE "^$ENV[[:space:]]" || ENV=$ENV ws/src/SNU_Tak/tools/setup_env.sh
conda activate "$ENV"

# 2. simulator: stage table, planner row, per-category breakdown, GIFs (fixed seeds, batch 512)
SAMPLING_PLANNER_ROOT=$ROOT/ws/src ws/src/SNU_Tak/tools/repro/reproduce.sh
mkdir -p results/simulator
cp -r ws/src/SNU_Tak/results/repro/. results/simulator/

# 3. CARLA tables (success per set with 95 % CI, McNemar, failure causes, ride quality) and Fig. 2 from the report runs'
#    per-episode labels and moving samples
#    (ws/src/snu_taxi_eval/reference/final_20261207*.csv: judge labels + the team's video-review labels)
(cd ws/src/snu_taxi_eval && python3 harness/final_tally.py --fig "$ROOT/results/success_per_set.png") | tee results/tables_carla.txt
# rear TTC filter ablation (Sec. IV-E): PlanT + filter on the same final set, success per set
(cd ws/src/snu_taxi_eval && echo && echo "== Ablation: PlanT + rear TTC filter" && python3 harness/final_tally.py \
  --labels reference/final_20261207_rear_filter.csv --metrics "" --samples "" --causes "") | tee -a results/tables_carla.txt
# CARLA column of the checkpoint table (Table III): the same 10 scenes for each training stage and the planner
python3 - ws/src/snu_taxi_eval/reference/checkpoint_fail_scenes.csv <<'PY' | tee -a results/tables_carla.txt
import collections, csv, sys
n = collections.OrderedDict()
for r in csv.DictReader(open(sys.argv[1])):
    k = n.setdefault(r["row"], [0, 0]); k[0] += r["label"] == "SUCCESS"; k[1] += 1
print("\n== CARLA, 10 failure scenes per checkpoint (Table III)")
for row, (ok, total) in n.items():
    print(f"{row:28s} {ok}/{total}")
PY

# Fig. 1: every scenario segment of the final set on the campus loop. No CARLA server: the map's OpenDRIVE (assets/,
# from the CARLA package) is read with the CARLA Python API's offline carla.Map (PyPI carla 0.9.15, installed into
# results/.cache, the conda envs are not touched)
mkdir -p results/.cache && gzip -dc assets/snu_eng_upper.xodr.gz > results/.cache/snu_eng_upper.xodr
[ -d results/.cache/carla/carla ] || pip install -q --no-deps --target results/.cache/carla carla==0.9.15
(cd ws/src/snu_taxi_eval && PYTHONPATH="$ROOT/results/.cache/carla" SNU_TAXI_XODR="$ROOT/results/.cache/snu_eng_upper.xodr" \
  python3 harness/draw_overview_all.py --out "$ROOT/results/overview_all.png")

# 4. optional: the CARLA evaluation itself
[ "$1" = --carla ] && scripts/carla_eval.sh
[ "$1" = --carla-full ] && FULL=1 scripts/carla_eval.sh
echo "done: results/simulator/tables.md, results/simulator/gif/, results/tables_carla.txt, results/success_per_set.png, results/overview_all.png"
