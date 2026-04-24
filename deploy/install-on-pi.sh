#!/usr/bin/env bash
# Run this on the Raspberry Pi after copying the 'publish' folder to it.
# Usage:
#   scp -r ./publish/ campi@<pi-ip>:/tmp/campi-stream
#   ssh campi@<pi-ip>
#   sudo bash /tmp/campi-stream/install-on-pi.sh
set -euo pipefail

APP_DIR=/opt/campi-stream
SERVICE=campi-stream
RTMP_SERVICE=campi-rtmp-relay

echo "[*] Installing camera tools (rpicam-apps) if missing..."
if ! command -v rpicam-vid >/dev/null 2>&1 && ! command -v libcamera-vid >/dev/null 2>&1; then
  apt-get update
  apt-get install -y rpicam-apps || apt-get install -y libcamera-apps
fi

echo "[*] Installing ffmpeg (RTMP relay) if missing..."
if ! command -v ffmpeg >/dev/null 2>&1; then
  apt-get update
  apt-get install -y ffmpeg
fi

echo "[*] Stopping services (release binary for upgrade/reinstall)..."
systemctl stop "${RTMP_SERVICE}" 2>/dev/null || true
systemctl stop "${SERVICE}" 2>/dev/null || true

echo "[*] Creating ${APP_DIR} ..."
mkdir -p "${APP_DIR}"
cp -r "$(dirname "$0")/"* "${APP_DIR}/"
chmod +x "${APP_DIR}/campi-stream" || true
chmod +x "${APP_DIR}/rtmp-relay.sh" || true

echo "[*] Adding 'campi' user to 'video' group for camera access..."
usermod -aG video campi || true

echo "[*] Installing systemd services..."
cp "${APP_DIR}/campi-stream.service" "/etc/systemd/system/${SERVICE}.service"
cp "${APP_DIR}/campi-rtmp-relay.service" "/etc/systemd/system/${RTMP_SERVICE}.service"
systemctl daemon-reload
systemctl enable "${SERVICE}"
systemctl restart "${SERVICE}"
systemctl enable "${RTMP_SERVICE}"
systemctl restart "${RTMP_SERVICE}"

echo "[*] Opening port 8080 in ufw (if active)..."
if command -v ufw >/dev/null 2>&1; then
  ufw allow 8080/tcp || true
fi

echo "[*] Done. Status:"
systemctl --no-pager --full status "${SERVICE}" || true
echo
systemctl --no-pager --full status "${RTMP_SERVICE}" || true

IP=$(hostname -I | awk '{print $1}')
echo
echo "Pi MJPEG (browser):  http://${IP}:8080/"
echo
echo "RTMP publish (FFmpeg/campi only — not HTTP-FLV):  edit ${APP_DIR}/rtmp-relay.env"
echo "  Example:  RTMP_URL=rtmp://192.168.1.183:1935/live/cam1"
echo "  If publish fails: on Pi run  nc -zv 192.168.1.183 1935  — allow TCP 1935 inbound on the ingest PC firewall."
echo
echo "Browser playback (on PC app, not Pi):  http://<PC_LAN>:5000/...  path /live/cam1.flv"
echo "  Use WebSocket-FLV first; HTTP-FLV fallback. Open http://<PC_LAN>:5000/ not localhost from other PCs."
echo "  Video-only: viewer HasAudio false (Pi stream has no audio)."
