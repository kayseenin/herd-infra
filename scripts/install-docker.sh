#!/usr/bin/env bash
# install-docker.sh — Beelink stage 2, step 1
# Installs Docker Engine + the Compose plugin from Docker's own apt repo
# (not Mint's older "docker.io" package), then adds you to the docker group.
#
# Run as your normal user (moose), NOT with sudo in front:
#   bash install-docker.sh
# It asks for your password once when it needs sudo.

set -euo pipefail   # stop at the first error instead of carrying on half-done

# --- 0. Don't install on top of an existing Docker --------------------------
if command -v docker >/dev/null 2>&1; then
  echo "Docker is already installed: $(docker --version)"
  echo "Stopping here. Paste this output into the chat before going further."
  exit 0
fi

# --- 1. Remove conflicting packages if any are there (normally none) --------
for pkg in docker.io docker-compose docker-compose-v2 docker-doc podman-docker containerd runc; do
  sudo apt-get remove -y "$pkg" >/dev/null 2>&1 || true
done

# --- 2. Add Docker's signing key and repo -----------------------------------
sudo apt-get update
sudo apt-get install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

# Mint reports its own codename; Docker needs the Ubuntu one underneath it
# (Mint 27 sits on Ubuntu 26.04). UBUNTU_CODENAME in /etc/os-release has it.
UBUNTU_CODENAME="$(. /etc/os-release && echo "${UBUNTU_CODENAME}")"
echo "Using Ubuntu codename: ${UBUNTU_CODENAME}"

sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${UBUNTU_CODENAME}
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF

# --- 3. Install Docker Engine + Compose -------------------------------------
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin

# Start Docker now and at every boot
sudo systemctl enable --now docker

# --- 4. Let moose run docker without sudo -----------------------------------
# Note: being in the docker group is effectively root access on this machine.
# Normal for a single-user homelab box; just don't add other people to it.
sudo usermod -aG docker "$USER"

# --- 5. Report -----------------------------------------------------------------
echo
echo "=== Installed ==="
sudo docker --version
sudo docker compose version
systemctl is-active docker
echo
echo "Done. Now log out and back in (exit, then ssh moose-eq again)"
echo "so the docker group takes effect, then run:  docker run --rm hello-world"
