#!/usr/bin/env bash
# The report's CARLA evaluation from scratch on one NVIDIA GPU, with episode videos (as the team ran it). No sudo:
#   1. ROS 2 Humble as a conda env (env/ros_humble.yml, RoboStack), the policy env (ws/src/SNU_Tak tools/setup_env.sh)
#   2. CARLA map package snu_upper_eng_v3.3 (CARLA 0.9.16 build, Google Drive, sha256 checked) -> map/; its carla wheel
#   3. colcon build of ws/ (+ derived_object_msgs from source at a pinned commit: not on RoboStack; the RViz panel is
#      skipped: the evaluation runs without RViz)
#   4. snu_taxi_eval harness/run_eval.sh (the team's one-command CARLA evaluation), CARLA server on the host GPU:
#        report      sampling planner (arm A0v2) + PlanT RL sim_v13h (arm PF)
#        rear_filter PlanT RL + rear TTC filter (arm PF, --rear-filter)
#      default (quick check, 3 episodes, ~8 min): the bus-stop departure Bmatd gap 8 s for the sampling planner
#        (passes), PlanT (hits the bus coming from behind, as in the report) and PlanT + rear filter (waits, passes);
#        result.md compares the judge labels with the report's run.
#      FULL=1: the whole final set (211 configs), about 5 h per arm on an RTX 3090 Ti, videos ~40 GB per arm.
#      VIDEO=0: no videos. Each folder gets share/result.md (success with 95 % CI, ride quality, judge labels vs the
#      report's run, every episode not ending SUCCESS) and share/versions.md (commits, map / checkpoint hashes).
# Labels: the judge's. The report's numbers also carry the team's video-review labels
# (ws/src/snu_taxi_eval/reference/final_20261207_manual_labels.csv); to apply such labels to a rerun, put them in
# <run>/internal/runs/manual_labels.csv and run harness/eval_report.py report <run>.
# A CARLA server already listening on port 3000 is used as is.
# Env: FULL (0), RUNS ("report rear_filter"), VIDEO (1), OUT (results/carla_rerun[_full]), ENV / ROS_ENV (conda envs
# snu_tak / snu_tak_ros), MAP_ID / MAP_SHA (the package on Drive). DOCKER=1: the same in the docker image
# (docker/Dockerfile; needs docker + the NVIDIA Container Toolkit with a CDI spec, i.e. sudo once).
set -eo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
RUNS=${RUNS:-report rear_filter}
SUFFIX=""; [ "${FULL:-0}" = 1 ] && SUFFIX=_full
OUT=${OUT:-$ROOT/results/carla_rerun$SUFFIX}
MAP=$ROOT/map/snu_upper_eng_v3.3
MAP_ID=${MAP_ID:-1flCF-jET96KujWgg3iU6JAhlvB0eTYQF}
MAP_SHA=${MAP_SHA:-87a9377870c07d796436937cefc79f7db9460b03b907ebd5e8ff5676ce46d7df}
ENV=${ENV:-snu_tak}
ROS_ENV=${ROS_ENV:-snu_tak_ros}
command -v conda >/dev/null || { [ -x "$HOME/miniconda3/bin/conda" ] && export PATH=$HOME/miniconda3/bin:$PATH; }
eval "$(conda shell.bash hook)"

# 1. environments
conda env list | grep -qE "^$ENV[[:space:]]" || ENV=$ENV NO_SMOKE=1 ws/src/SNU_Tak/tools/setup_env.sh
if [ "${DOCKER:-0}" != 1 ]; then
  conda env list | grep -qE "^$ROS_ENV[[:space:]]" || conda env create -q -n "$ROS_ENV" -f env/ros_humble.yml
fi

# 2. map
if [ ! -x "$MAP/CarlaUE4.sh" ]; then
  mkdir -p map
  if [ ! -f map/snu_upper_eng_v3.3.tar.gz ]; then
    if [ "${DOCKER:-0}" = 1 ]; then
      docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$ROOT/map:/map" python:3.10-slim sh -c \
        "pip install -q --no-warn-script-location gdown && python -m gdown $MAP_ID -O /map/snu_upper_eng_v3.3.tar.gz"
    else
      conda run -n "$ROS_ENV" gdown "$MAP_ID" -O map/snu_upper_eng_v3.3.tar.gz
    fi
  fi
  echo "$MAP_SHA  map/snu_upper_eng_v3.3.tar.gz" | sha256sum -c
  mkdir -p "$MAP" && tar -xzf map/snu_upper_eng_v3.3.tar.gz -C "$MAP"
fi
WHEEL=$MAP/PythonAPI/carla/dist/carla-0.9.16-cp310-cp310-linux_x86_64.whl

# 3. workspace (+ derived_object_msgs, pinned)
D=ws/src/_deps/astuff_sensor_msgs
if [ ! -d "$D" ]; then
  git clone -q https://github.com/astuff/astuff_sensor_msgs.git "$D"
  git -C "$D" checkout -q dafcfc1
  for p in "$D"/*/; do [ "$(basename "$p")" = derived_object_msgs ] || touch "$p/COLCON_IGNORE"; done
fi
SKIP=(--packages-ignore snu_taxi_rviz_panels)   # RViz panel: not built (no OpenGL dev libs needed); bringup only exec-depends on it

if [ "${DOCKER:-0}" = 1 ]; then
  IMG=snu-tak-eval:humble
  if ! docker image inspect $IMG >/dev/null 2>&1; then
    cp "$WHEEL" docker/ && cp ws/src/SNU_Tak/drivesim/requirements-train.txt docker/
    docker build -t $IMG docker
  fi
  if nvidia-ctk cdi list 2>/dev/null | grep -q "nvidia.com/gpu=all"; then
    GPU=(--device nvidia.com/gpu=all)
  else    # without CDI the container had no Vulkan ICD and the CARLA server did not start (12-09)
    ICD=$(ls /usr/share/vulkan/icd.d/nvidia_icd.json /etc/vulkan/icd.d/nvidia_icd.json 2>/dev/null | head -1)
    GPU=(--gpus all ${ICD:+-v "$ICD:/etc/vulkan/icd.d/nvidia_icd.json:ro"})
  fi
  run() {  # run <command>
    docker run --rm --network host --ipc host --user "$(id -u):$(id -g)" -e HOME="$HOME" -e USER="$USER" \
      ${SNU_TAXI_TIMING_DIR:+-e SNU_TAXI_TIMING_DIR="$SNU_TAXI_TIMING_DIR"} \
      -v /etc/passwd:/etc/passwd:ro -v "$HOME:$HOME" -v "$ROOT:$ROOT" "${GPU[@]}" -e NVIDIA_DRIVER_CAPABILITIES=all \
      $IMG bash -c "source /opt/ros/humble/setup.bash && $1"
  }
  RLPY=/opt/venvs/plant2/bin/python
  [ -f ws/install/setup.bash ] || run "cd $ROOT/ws && colcon build --symlink-install ${SKIP[*]}"
else
  # a shell with the system ROS sourced (e.g. from ~/.bashrc) would load /opt/ros's rclpy over the conda env's
  unset PYTHONPATH AMENT_PREFIX_PATH CMAKE_PREFIX_PATH COLCON_PREFIX_PATH $(compgen -v | grep '^ROS_')
  strip() { tr : '\n' <<<"$1" | grep -v '^/opt/ros' | paste -sd:; }
  PATH=$(strip "$PATH"); LD_LIBRARY_PATH=$(strip "${LD_LIBRARY_PATH:-}"); export PATH LD_LIBRARY_PATH
  conda activate "$ROS_ENV"
  python -c "import carla" 2>/dev/null || pip install -q "$WHEEL"
  run() { bash -c "$1"; }
  RLPY=$(conda run -n "$ENV" which python)
  [ -f ws/install/setup.bash ] || (cd ws && colcon build --symlink-install "${SKIP[@]}" --cmake-args -DBUILD_TESTING=OFF \
      -DPython3_EXECUTABLE="$CONDA_PREFIX/bin/python" -DPython3_FIND_STRATEGY=LOCATION)
fi

# 4. eval (port 3000; one folder at a time; the same command resumes)
mkdir -p "$OUT"
V=""; [ "${VIDEO:-1}" = 1 ] && V=--video
for r in $RUNS; do
  case $r in
    report) opt="--arms A0v2,PF"; quick=('Bmatd__variant=gap8,gap_s=8,lead_mode=go') ;;
    rear_filter) opt="--arms PF --rear-filter"; quick=('Bmatd__variant=gap8,gap_s=8,lead_mode=go') ;;
    *) echo "unknown run $r"; exit 2 ;;
  esac
  if [ "${FULL:-0}" != 1 ]; then for c in "${quick[@]}"; do opt="$opt --only '^$c\$'"; done; fi
  echo "== CARLA eval $r: report in $OUT/$r/share/result.md"
  export SNU_TAXI_TIMING_DIR=$OUT/$r/timing     # decision-cycle compute time per planner node (Sec. IV-F)
  run "cd $ROOT/ws/src/snu_taxi_eval && mkdir -p results && harness/run_eval.sh $OUT/$r $opt $V \
      --server-dir $MAP --rl-python $RLPY"
done
# decision-cycle times on this machine (the report's: Core Ultra 7 270K Plus, RTX 5090); the first 5 cycles of
# each node process (CUDA warm-up at rest) are left out
python3 - "$OUT" <<'PY' | tee "$OUT/timing.txt"
import glob, os, statistics, sys
for node in ("sampling", "rl"):
    ms = []
    for f in glob.glob(os.path.join(sys.argv[1], "*", "timing", f"{node}_planner_*.csv")):
        ms += [float(x) for x in open(f).read().split()][5:]
    if ms:
        ms.sort()
        print(f"{node} planner: {len(ms)} cycles, median {statistics.median(ms):.1f} ms, "
              f"p99 {ms[min(len(ms) - 1, int(0.99 * len(ms)))]:.1f} ms")
PY
echo "done: $(ls "$OUT"/*/share/result.md) $OUT/timing.txt"
