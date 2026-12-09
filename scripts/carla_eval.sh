#!/usr/bin/env bash
# The report's CARLA evaluation from scratch, in a container on one NVIDIA GPU, with episode videos (as the team ran it).
#   1. CARLA map package snu_upper_eng_v3.3 (CARLA 0.9.16 build, Google Drive, sha256 checked) -> map/
#   2. docker image snu-tak-eval (docker/Dockerfile: ROS 2 Humble, the package's carla wheel, a torch venv for PlanT)
#   3. colcon build of ws/ inside the image
#   4. snu_taxi_eval harness/run_all.sh, final set (211 configs) for each run:
#        sampling_A0v2         sampling planner (arm A0v2)
#        plant_PF              PlanT RL sim_v13h (arm PF)
#        plant_PF_rear_filter  PlanT RL + rear TTC filter (arm PF, PLANTSIM_REAR_GUARD=1)
#      about 5 h per run on an RTX 3090 Ti, videos ~40 GB per run (VIDEO=0: none, ~2.5 h)
#   5. harness/review_episodes.py + episode_metrics.py per run, then harness/final_tally.py (success with 95 % CI, ride)
# Labels: the judge's. The shipped results/carla/*.csv also carry the team's video-review labels (box contacts the
# collision sensor missed, walkers walking into the ego's side = EXCLUDED); add such labels to <run dir>/manual_labels.csv
# (config_id,arm,label,note) and rerun this script to apply them (finished episodes are skipped).
# Env: RUNS (default all three), VIDEO (1), OUT (results/carla_rerun/logs), MAP_ID / MAP_SHA (the package on Drive).
# GPU in docker: NVIDIA Container Toolkit. CDI (`sudo nvidia-ctk cdi generate --output=/var/run/cdi/nvidia.yaml`) is used
# when present: with plain --gpus all the container had no Vulkan ICD and the CARLA server did not start (checked 12-09).
set -eo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
RUNS=${RUNS:-sampling_A0v2 plant_PF plant_PF_rear_filter}
OUT=${OUT:-$ROOT/results/carla_rerun/logs}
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

# 4. eval (port 3000; one run at a time)
mkdir -p "$OUT"
V=$([ "${VIDEO:-1}" = 1 ] && echo --record-video)
for r in $RUNS; do
  case $r in
    sampling_A0v2) arm=A0v2; guard=0 ;;
    plant_PF) arm=PF; guard=0 ;;
    plant_PF_rear_filter) arm=PF; guard=1 ;;
    *) echo "unknown run $r"; exit 2 ;;
  esac
  [ -f "$OUT/$r/run_all.log" ] && grep -q ALL_DONE "$OUT/$r/run_all.log" && continue
  echo "== CARLA eval $r (arm $arm, rear filter $guard): progress in $OUT/$r/run_all.log"
  run snu_tak_eval_$r $guard "cd $ROOT/ws/src/snu_taxi_eval && mkdir -p results && harness/run_all.sh $OUT/$r $arm $V \
      --server-dir $MAP --set-arg rl_python=/opt/venvs/plant2/bin/python"
done

# 5. labels and tables
mkdir -p results/carla_rerun
for r in $RUNS; do
  run snu_tak_review 0 "cd $ROOT/ws/src/snu_taxi_eval && python3 harness/review_episodes.py $OUT/$r > $OUT/$r/review.txt \
    && python3 harness/episode_metrics.py $OUT/$r/episode_metrics.csv $OUT/$r \
    && python3 harness/final_tally.py --labels $OUT/$r/episodes_reviewed.csv --metrics $OUT/$r/episode_metrics.csv" \
    | tee "results/carla_rerun/$r.tally.txt"
done
