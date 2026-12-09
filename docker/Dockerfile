# snu_taxi_eval environment as the team runs it (README "준비"): ROS 2 Humble, Python 3.10, the server build's carla
# wheel, harness deps, ffmpeg, and a torch venv for the PlanT node (rl_python=/opt/venvs/plant2/bin/python).
FROM ros:humble-ros-base
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3-pip python3-venv python3-colcon-common-extensions python3-rosdep ffmpeg \
      libvulkan1 libomp5 xdg-user-dirs libsdl2-2.0-0 libjpeg8 libtiff5 fontconfig \
      ros-humble-derived-object-msgs ros-humble-cv-bridge ros-humble-rviz2 ros-humble-rviz-common \
      ros-humble-pluginlib ros-humble-tf2-ros ros-humble-tf2-geometry-msgs ros-humble-visualization-msgs \
      ros-humble-ackermann-msgs ros-humble-pcl-msgs ros-humble-tf-transformations libyaml-cpp-dev qtbase5-dev \
    && rm -rf /var/lib/apt/lists/*
COPY carla-0.9.16-cp310-cp310-linux_x86_64.whl /tmp/
RUN pip3 install --no-cache-dir /tmp/carla-0.9.16-cp310-cp310-linux_x86_64.whl networkx numpy pyyaml pillow transforms3d
COPY requirements-train.txt /tmp/
RUN python3 -m venv /opt/venvs/plant2 \
 && /opt/venvs/plant2/bin/pip install --no-cache-dir torch==2.7.1 torchvision==0.22.1 --index-url https://download.pytorch.org/whl/cu128 \
 && grep -v -E "^#|policyflow" /tmp/requirements-train.txt > /tmp/req.txt \
 && /opt/venvs/plant2/bin/pip install --no-cache-dir -r /tmp/req.txt timm pyyaml
