#!/usr/bin/env bash
# The report's CARLA evaluation from scratch, in a container on one NVIDIA GPU, with episode videos (as the team ran it).
#   1. CARLA map package snu_upper_eng_v3.3 (CARLA 0.9.16 build, Google Drive, sha256 checked) -> map/
#   2. docker image snu-tak-eval (docker/Dockerfile: ROS 2 Humble, the package's carla wheel, a torch venv for PlanT)
#   3. colcon build of ws/ inside the image
#   4. snu_taxi_eval harness/run_eval.sh (the team's one-command CARLA evaluation):
#        report      sampling planner (arm A0v2) + PlanT RL sim_v13h (arm PF)
#        rear_filter PlanT RL + rear TTC filter (arm PF, --rear-filter)
#      default (quick check, ~25 min): one config per set (G6 base, J17 J1 dt -1.5, W200 stand_dash, JP17 gap 7.5,
#        Bmatd gap 8) for both arms, and Bmatd gap 8 with the rear filter (PlanT fails it without, passes with);
#        result.md compares every judge label with the report's run.
#      FULL=1: the whole final set (211 configs), about 5 h per arm on an RTX 3090 Ti, videos ~40 GB per arm.
#      VIDEO=0: no videos.
#      Each folder gets share/result.md (success with 95 % CI, ride quality, judge labels vs the report's run,
#      every episode not ending SUCCESS) and share/versions.md (commits, map / checkpoint / config hashes).
# Labels: the judge's. The report's numbers also carry the team's video-review labels
# (ws/src/snu_taxi_eval/reference/final_20261207_manual_labels.csv: box contacts the collision sensor missed, walkers
# walking into the ego's side = EXCLUDED); to apply such labels to a rerun, put them in <run>/internal/runs/manual_labels.csv
# and run harness/eval_report.py report <run>. Note: a CARLA server already listening on port 3000 is used as is.
# Env: FULL (0), RUNS ("report rear_filter"), VIDEO (1), OUT (results/carla_rerun[_full]), MAP_ID / MAP_SHA (the package on Drive).
# GPU in docker: NVIDIA Container Toolkit. CDI (`sudo nvidia-ctk cdi generate --output=/var/run/cdi/nvidia.yaml`) is used
# when present: with plain --gpus all the container had no Vulkan ICD and the CARLA server did not start (checked 12-09).
set -eo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
RUNS=${RUNS:-report rear_filter}
OUT=${OUT:-$ROOT/results/carla_rerun$([ "${FULL:-0}" = 1 ] && echo _full)}
MAP=$ROOT/map/snu_upper_eng_v3.3
MAP_ID=${MAP_ID:-1flCF-jET96KujWgg3iU6JAhlvB0eTYQF}
MAP_SHA=${MAP_SHA:-87a9377870c07d796436937cefc79f7db9460b03b907ebd5e8ff5676ce46d7df}
IMG=snu-tak-eval:humble

# 1. map
if [ ! -x "$MAP/CarlaUE4.sh" ]; then
  mkdir -p map
  if [ ! -f map/snu_upper_eng_v3.3.tar.gz ]; then
    python3 -m pip install --user -q gdown
    python3 -m gdown "$MAP_ID" -O map/snu_upper_eng_v3.3.tar.gz
  fi
  echo "$MAP_SHA  map/snu_upper_eng_v3.3.tar.gz" | sha256sum -c
  mkdir -p "$MAP" && tar -xzf map/snu_upper_eng_v3.3.tar.gz -C "$MAP"
fi

# 2. image
if ! docker image inspect $IMG >/dev/null 2>&1; then
  cp "$MAP"/PythonAPI/carla/dist/carla-0.9.16-cp310-cp310-linux_x86_64.whl docker/
  cp ws/src/SNU_Tak/drivesim/requirements-train.txt docker/
  docker build -t $IMG docker
fi
if nvidia-ctk cdi list 2>/dev/null | grep -q "nvidia.com/gpu=all"; then
  GPU=(--device nvidia.com/gpu=all)
else
  echo "no CDI spec: using --gpus all with the host's Vulkan ICD (if the server does not start: nvidia-ctk cdi generate)"
  ICD=$(ls /usr/share/vulkan/icd.d/nvidia_icd.json /etc/vulkan/icd.d/nvidia_icd.json 2>/dev/null | head -1)
  GPU=(--gpus all ${ICD:+-v "$ICD:/etc/vulkan/icd.d/nvidia_icd.json:ro"})
fi
run() {  # run <name> <env> <command>
  docker rm -f "$1" >/dev/null 2>&1 || true
  docker run --rm --name "$1" --network host --ipc host --user "$(id -u):$(id -g)" -e HOME="$HOME" -e USER="$USER" \
    -v /etc/passwd:/etc/passwd:ro -v "$HOME:$HOME" -v "$ROOT:$ROOT" "${GPU[@]}" -e NVIDIA_DRIVER_CAPABILITIES=all \
    -e PLANTSIM_REAR_GUARD="$2" $IMG bash -c "$3"
}

# 3. workspace
[ -f ws/install/setup.bash ] || run snu_tak_build 0 \
  "source /opt/ros/humble/setup.bash && cd $ROOT/ws && colcon build --symlink-install "

# 4. eval (port 3000; one folder at a time; the same command resumes)
mkdir -p "$OUT"
V=$([ "${VIDEO:-1}" = 1 ] && echo --video)
for r in $RUNS; do
  case $r in
    report) opt="--arms A0v2,PF"; quick=(G6__base 'J17_J1__dt=-1\.5,v_o=6' 'W200__ped_mode=cross,ttc=1,profile=stand_dash,timing=conflict'
                                         'JP17__gap_s=7\.5' 'Bmatd__variant=gap8,gap_s=8,lead_mode=go') ;;
    rear_filter) opt="--arms PF --rear-filter"; quick=('Bmatd__variant=gap8,gap_s=8,lead_mode=go') ;;
    *) echo "unknown run $r"; exit 2 ;;
  esac
  if [ "${FULL:-0}" != 1 ]; then for c in "${quick[@]}"; do opt="$opt --only '^$c\$'"; done; fi
  echo "== CARLA eval $r: report in $OUT/$r/share/result.md"
  run snu_tak_eval_$r 0 "cd $ROOT/ws/src/snu_taxi_eval && mkdir -p results && harness/run_eval.sh $OUT/$r $opt $V \
      --server-dir $MAP --rl-python /opt/venvs/plant2/bin/python"
done
echo "done: $(ls "$OUT"/*/share/result.md)"
