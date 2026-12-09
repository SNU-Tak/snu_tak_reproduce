# SNU-Tak 최종 보고서 재현

SNU 공대 캠퍼스 자율주행 택시(SNU-Tak) 최종 보고서의 정량 결과를 한 명령으로 다시 만드는 저장소입니다.
코드는 팀 저장소들을 보고서 때 커밋으로 고정한 git submodule(`ws/src/`)이고, 이 저장소에는 재현 스크립트와
CARLA 평가의 에피소드별 라벨만 있습니다.

```bash
git clone --recursive https://github.com/SNU-Tak/snu_tak_reproduce.git && cd snu_tak_reproduce
./reproduce.sh            # 시뮬레이터 표 + GIF (GPU 1장, 약 40분), CARLA 표 (에피소드 라벨에서 집계)  -> results/
./reproduce.sh --carla    # + CARLA 평가를 컨테이너에서 대표 장면 하나로 확인 (정류장 출발, 3개 planner, 영상 포함, 약 8분)  -> results/carla_rerun/
./reproduce.sh --carla-full   # 최종 세트 211개 전체 (planner당 약 5시간)  -> results/carla_rerun_full/
```

필요한 것: NVIDIA GPU와 드라이버가 있는 Ubuntu 22.04 / 24.04 PC. **sudo, ROS, Docker는 필요 없습니다.**
Miniconda와 git-lfs는 clone한 뒤 처음 한 번 `scripts/install_prereqs.sh`로 설치합니다. 나머지는 스크립트가 conda 환경으로 설치합니다.
- `snu_tak`: 정책 환경 (torch, PolicyFlow)
- `snu_tak_ros` (`--carla`만): ROS 2 Humble (RoboStack, `env/ros_humble.yml`). CARLA 서버는 호스트 GPU에서 바로 돕니다.

```bash
scripts/install_prereqs.sh      # 처음 한 번 (이미 있는 것은 건너뜀)
```
Docker로 돌리려면 `scripts/install_prereqs.sh --docker`(sudo 필요)로 Docker와 NVIDIA Container Toolkit을 깔고 `DOCKER=1 scripts/carla_eval.sh`.

학습된 가중치는 git LFS로 함께 받습니다. 모델을 다시 학습할 필요는 없습니다(원하면 `ws/src/SNU_Tak/REPRODUCE.md` 3절).

## 무엇이 나오나

| 결과 | 만드는 곳 | 파일 |
|---|---|---|
| 시뮬레이터 단계별 표: 중간 발표 → BC + DAgger → RL → 최종, sampling planner (held-out 캠퍼스 창 3,520개, strict / goal / at-fault) | `ws/src/SNU_Tak/tools/repro/reproduce.sh` (seed 고정, batch 512) | `results/simulator/tables.md`, `*.json` |
| 최종 정책의 장면 종류별 분해 | 같은 스크립트 | `results/simulator/final_by_category.json` |
| GIF: 같은 장면에서 중간 발표 정책 vs 최종 정책 | 같은 스크립트 | `results/simulator/gif/*.gif` |
| CARLA 최종 세트(211개, 공식 207) 세트별 strict success(95 % CI), McNemar, 실패 원인, 승차감, 후방 필터, 표 III의 CARLA 열(체크포인트별 10개 장면) / 그림 2 (세트별 성공률) | `snu_taxi_eval` `harness/final_tally.py` ← `reference/final_20261207*`, `reference/checkpoint_fail_scenes.csv` | `results/tables_carla.txt`, `results/success_per_set.png` |
| 그림 1: 최종 세트의 모든 장면 구간을 표시한 캠퍼스 지도 | `snu_taxi_eval` `harness/draw_overview_all.py` (+ `assets/snu_eng_upper.xodr.gz`) | `results/overview_all.png` |
| (`--carla`) CARLA 평가 재실행: 에피소드 영상, 판정 이벤트, trace, 세트별 표·승차감·기준 결과 대조 | `scripts/carla_eval.sh` → `snu_taxi_eval` `harness/run_eval.sh` | `results/carla_rerun/<report\|rear_filter>/share/result.md`, 결정 주기 시간 `results/carla_rerun/timing.txt` |

보고서의 값: 시뮬레이터 strict 최종 0.712, planner 0.707 / CARLA 공식 성공 sampling 206 / 207 (99.5 %),
PlanT RL 192 / 205 (93.7 %), 후방 필터 196 / 205 (95.6 %). 합격선은 strict success 90.6 %입니다.

## CARLA 결과의 재현 범위

- 보고서 CARLA 실행의 에피소드별 라벨은 `ws/src/snu_taxi_eval/reference/final_20261207.csv`(+ `_manual_labels.csv`, `_metrics.csv`)에 있습니다.
  `label`은 영상 검토를 거친 최종 라벨, `judge_label`은 자동 판정입니다. 충돌 센서가 놓친 박스 접촉, ego 옆으로 걸어 들어온
  보행자(`EXCLUDED`)를 영상으로 정했습니다.
- `--carla`는 같은 평가를 처음부터 다시 돌립니다. 지도 패키지(CARLA 0.9.16 빌드, `snu_eng_upper`, 4.9 GB)는 공개 Google Drive에서 받아
  sha256을 확인합니다. 시뮬레이터가 물리 엔진이라 실행마다 일부 에피소드가 달라질 수 있고, 영상 검토 라벨은 사람이
  `manual_labels.csv`로 다시 정해야 합니다(`scripts/carla_eval.sh` 머리말).
- GPU 컨테이너는 NVIDIA CDI(`nvidia-ctk cdi generate`)를 씁니다. `--gpus all`만으로는 컨테이너에 Vulkan ICD가 없어 CARLA 서버가 뜨지 않았습니다.

## 구성

```
reproduce.sh               한 명령 재현
scripts/install_prereqs.sh 호스트 준비 (sudo 없이): Miniconda, git-lfs. --docker: Docker + NVIDIA Container Toolkit
env/ros_humble.yml         ROS 2 Humble conda 환경 (RoboStack; empy 3.3.4, gcc 12, libtiff 4.4 고정)
scripts/carla_eval.sh      CARLA 평가 재실행 (지도, 이미지, colcon, 평가, 검토, 표)
docker/Dockerfile          (DOCKER=1) 같은 평가 환경의 컨테이너판
assets/                    캠퍼스 지도 OpenDRIVE (CARLA 패키지와 같은 파일, 그림 1용)
ws/src/                    팀 저장소 (submodule, 보고서 커밋에 고정)
```

| submodule (`ws/src/`) | 저장소 | 내용 |
|---|---|---|
| `SNU_Tak` | [SNU_Tak_RL](https://github.com/SNU-Tak/SNU_Tak_RL) | 학습 정책: minisim, BC → DAgger → RL, 체크포인트(LFS), 시뮬레이터 재현 |
| `snu_taxi_eval` | [snu_taxi_eval](https://github.com/SNU-Tak/snu_taxi_eval) | CARLA 평가 하네스, 시나리오, 판정 |
| `snu_taxi_sampling_planner` | [snu_taxi_sampling_planner](https://github.com/SNU-Tak/snu_taxi_sampling_planner) | 규칙 기반 baseline planner (A0) |
| `snu_taxi_rl_planner` | [snu_taxi_rl_planner](https://github.com/SNU-Tak/snu_taxi_rl_planner) | 학습 정책 ROS 노드 |
| `snu_taxi_actuation` | [snu_taxi_actuation](https://github.com/SNU-Tak/snu_taxi_actuation) | 공통 구동 층 (a, κ) → 조향·속도 |
| `carla_snu_taxi_project` | [carla_snu_taxi_project](https://github.com/SNU-Tak/carla_snu_taxi_project) | CARLA 스택 bringup, 하위 제어기 |
| `snu_taxi_offline_route`, `snu_taxi_perception`, `snu_taxi_interfaces` | 같은 이름 | 오프라인 지도·전역 경로, GT 객체 중계, 메시지 |
| `carla-ros-bridge`, `ros-carla-msgs` | 같은 이름 | CARLA ROS bridge |

프로젝트 개요와 문서는 [snu_taxi](https://github.com/SNU-Tak/snu_taxi)에 있습니다.
