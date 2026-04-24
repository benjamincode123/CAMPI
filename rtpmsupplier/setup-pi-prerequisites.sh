#!/usr/bin/env bash
# One-shot install for rtpmsupplier on Raspberry Pi OS (Lite). Run from this folder:
#   chmod +x setup-pi-prerequisites.sh push-camera-to-rtmp.sh
#   ./setup-pi-prerequisites.sh
#   ./push-camera-to-rtmp.sh
set -euo pipefail

echo "==> apt update"
sudo apt-get update

echo "==> ffmpeg + mbuffer + camera apps"
sudo apt-get install -y ffmpeg mbuffer
if ! sudo apt-get install -y rpicam-apps; then
  echo "rpicam-apps missing; trying libcamera-apps…"
  sudo apt-get install -y libcamera-apps
fi

echo ""
echo "Done. Next:"
echo "  1. On the Windows PC: dotnet run (this project) and open TCP 1935 if needed."
echo "  2. Edit rtmp-supplier.env if your PC IP is not 192.168.1.183"
echo "  3. ./push-camera-to-rtmp.sh"
echo ""
echo "If libcamera still reports 'frontend timed out' with minimal preset:"
echo "  • Check CSI ribbon / power supply; try:  sudo reboot"
echo "  • FRAMERATE<10 is auto-raised (IMX219); ALLOW_UNSTABLE_FRAMERATE=1 to force lower"
echo "  • Wi-Fi:  sudo iw dev wlan0 set power_save off   (or USB Ethernet)"
echo "  • Prefer HW encode: use Raspberry Pi OS apt ffmpeg;  FORCE_LIBX264=0 (default)"
echo ""
echo "Quick camera test (no RTMP):  rpicam-hello --timeout 3000"
