#!/usr/bin/env bash
# Run this on the Raspberry Pi after copying the 'publish' folder to it.
# Usage:
#   scp -r ./publish/ campi@<pi-ip>:/tmp/campi-stream
#   ssh campi@<pi-ip>
#   sudo bash /tmp/campi-stream/install-on-pi.sh
set -euo pipefail

APP_DIR=/opt/campi-stream
SERVICE=campi-stream

echo "[*] Installing camera tools (rpicam-apps) if missing..."
if ! command -v rpicam-vid >/dev/null 2>&1 && ! command -v libcamera-vid >/dev/null 2>&1; then
  apt-get update
  apt-get install -y rpicam-apps || apt-get install -y libcamera-apps
fi

echo "[*] Creating ${APP_DIR} ..."
mkdir -p "${APP_DIR}"
cp -r "$(dirname "$0")/"* "${APP_DIR}/"
chmod +x "${APP_DIR}/campi-stream" || true

echo "[*] Adding 'campi' user to 'video' group for camera access..."
usermod -aG video campi || true

echo "[*] Installing systemd service..."
cp "${APP_DIR}/campi-stream.service" "/etc/systemd/system/${SERVICE}.service"
systemctl daemon-reload
systemctl enable "${SERVICE}"
systemctl restart "${SERVICE}"

echo "[*] Opening port 8080 in ufw (if active)..."
if command -v ufw >/dev/null 2>&1; then
  ufw allow 8080/tcp || true
fi

echo "[*] Done. Status:"
systemctl --no-pager --full status "${SERVICE}" || true

IP=$(hostname -I | awk '{print $1}')
echo
echo "Open in a browser on the LAN:  http://${IP}:8080/"
