#!/usr/bin/env bash
# Host prerequisites on a fresh Ubuntu PC (22.04 / 24.04, x86_64) with an NVIDIA GPU. ROS is NOT installed on the host:
# the CARLA evaluation runs ROS 2 Humble inside the docker image (docker/Dockerfile).
#   scripts/install_prereqs.sh        (asks for sudo; every step is skipped when already done)
# Installs: git, git-lfs, curl; Docker Engine (+ your user in the docker group); the NVIDIA Container Toolkit and its
# CDI spec (the CARLA server needs the GPU's Vulkan driver inside the container, which CDI provides); Miniconda in
# ~/miniconda3 (the simulator part). The NVIDIA driver itself must already be installed (nvidia-smi works).
set -eo pipefail
command -v nvidia-smi >/dev/null && nvidia-smi -L || { echo "install the NVIDIA driver first (e.g. sudo ubuntu-drivers install), then reboot"; exit 1; }

sudo apt-get update
sudo apt-get install -y git git-lfs curl ca-certificates gnupg
git lfs install

if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sudo sh
fi
id -nG | grep -qw docker || { sudo usermod -aG docker "$USER"; echo "added $USER to the docker group: log out and in (or run: newgrp docker)"; }

if ! command -v nvidia-ctk >/dev/null; then
  curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
  curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
    | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
    | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null
  sudo apt-get update && sudo apt-get install -y nvidia-container-toolkit
fi
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml
nvidia-ctk cdi list | grep -q "nvidia.com/gpu=all" && echo "CDI: nvidia.com/gpu=all ready"

if ! command -v conda >/dev/null && [ ! -x "$HOME/miniconda3/bin/conda" ]; then
  curl -fsSL https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh -o /tmp/miniconda.sh
  bash /tmp/miniconda.sh -b -p "$HOME/miniconda3" && rm /tmp/miniconda.sh
  "$HOME/miniconda3/bin/conda" init bash
  # recent Miniconda asks to accept the default channels' terms once (non-interactive installs fail otherwise)
  "$HOME/miniconda3/bin/conda" tos accept --override-channels --channel https://repo.anaconda.com/pkgs/main 2>/dev/null || true
  "$HOME/miniconda3/bin/conda" tos accept --override-channels --channel https://repo.anaconda.com/pkgs/r 2>/dev/null || true
  echo "Miniconda installed: open a new shell (or: source ~/.bashrc)"
fi
echo "prerequisites done. Next: ./reproduce.sh   (or ./reproduce.sh --carla)"
