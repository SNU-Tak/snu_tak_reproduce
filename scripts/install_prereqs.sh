#!/usr/bin/env bash
# Host prerequisites on an Ubuntu PC (22.04 / 24.04, x86_64) with an NVIDIA GPU and its driver. No sudo:
#   scripts/install_prereqs.sh            Miniconda in ~/miniconda3 and git-lfs (from conda-forge into its base env)
# Everything else is installed by the scripts themselves, as conda envs: the policy env (snu_tak, torch + PolicyFlow)
# and, for --carla, ROS 2 Humble (snu_tak_ros, RoboStack); the CARLA server runs on the host GPU. No ROS, no docker.
#   scripts/install_prereqs.sh --docker   also Docker Engine and the NVIDIA Container Toolkit with its CDI spec, for
#                                         DOCKER=1 scripts/carla_eval.sh (needs sudo)
# Every step is skipped when already done.
set -eo pipefail
command -v nvidia-smi >/dev/null && nvidia-smi -L || { echo "install the NVIDIA driver first (e.g. sudo ubuntu-drivers install), then reboot"; exit 1; }

CONDA=$HOME/miniconda3/bin/conda
command -v conda >/dev/null && CONDA=$(command -v conda)
if [ ! -x "$CONDA" ]; then
  curl -fsSL https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh -o /tmp/miniconda.sh
  bash /tmp/miniconda.sh -b -p "$HOME/miniconda3" && rm /tmp/miniconda.sh
  CONDA=$HOME/miniconda3/bin/conda
  "$CONDA" init bash
  echo "Miniconda installed in ~/miniconda3 (new shells pick it up)"
fi
# recent Miniconda asks to accept the default channels' terms once (non-interactive installs fail otherwise)
"$CONDA" tos accept --override-channels --channel https://repo.anaconda.com/pkgs/main >/dev/null 2>&1 || true
"$CONDA" tos accept --override-channels --channel https://repo.anaconda.com/pkgs/r >/dev/null 2>&1 || true
if ! command -v git-lfs >/dev/null && [ ! -x "$(dirname "$CONDA")/git-lfs" ]; then
  "$CONDA" install -y -q -n base -c conda-forge --override-channels git-lfs
fi
PATH=$(dirname "$CONDA"):$PATH git lfs install >/dev/null

if [ "$1" = --docker ]; then
  sudo apt-get update && sudo apt-get install -y curl ca-certificates gnupg
  command -v docker >/dev/null || curl -fsSL https://get.docker.com | sudo sh
  id -nG | grep -qw docker || { sudo usermod -aG docker "$USER"; echo "added $USER to the docker group: log out and in"; }
  if ! command -v nvidia-ctk >/dev/null; then
    curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
    curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
      | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
      | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null
    sudo apt-get update && sudo apt-get install -y nvidia-container-toolkit
  fi
  sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker
  sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml      # the CARLA server needs the Vulkan ICD in the container
fi
echo "prerequisites done. Next: ./reproduce.sh   (or ./reproduce.sh --carla)"
