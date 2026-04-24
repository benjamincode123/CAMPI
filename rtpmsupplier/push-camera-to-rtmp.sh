#!/usr/bin/env bash
#
# Raspberry Pi → RTMP for WebPage-for-camera.
#
# Easiest path:
#   ./setup-pi-prerequisites.sh          # ffmpeg, rpicam-apps, mbuffer
#   ./push-camera-to-rtmp.sh
#
# Default PERF_PRESET=minimal: 256×144, ≥10 fps (IMX219/libcamera is unreliable below ~10 Hz unless ALLOW_UNSTABLE_FRAMERATE=1).
# YUV→ffmpeg prefers h264_v4l2m2m (runtime probe if -encoders omits it); else libx264 with low-latency params.
# Aliases: zerow2 = minimal.  LIBCAMERA_TO_RTMP=h264 = HW H.264 pipe + copy.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "${SCRIPT_DIR}/rtmp-supplier.env" ]]; then
  # shellcheck source=/dev/null
  source "${SCRIPT_DIR}/rtmp-supplier.env"
fi

RTMP_HOST="${RTMP_HOST:-192.168.1.183}"
RTMP_PORT="${RTMP_PORT:-1935}"
RTMP_APP="${RTMP_APP:-live}"
STREAM_KEY="${STREAM_KEY:-cam1}"

VIDEO_DEVICE="${VIDEO_DEVICE:-/dev/video0}"

PERF_PRESET="${PERF_PRESET:-minimal}"

PI_MINIMAL=0
case "${PERF_PRESET}" in minimal|zerow2) PI_MINIMAL=1 ;; esac

if [[ ! -v WIDTH ]]; then
  case "${PERF_PRESET}" in
    high)
      WIDTH=1280
      HEIGHT=720
      FRAMERATE="${FRAMERATE:-25}"
      ;;
    medium)
      WIDTH=1280
      HEIGHT=720
      FRAMERATE="${FRAMERATE:-15}"
      ;;
    minimal|zerow2)
      # 10 fps: stable for IMX219; 1 fps often causes long dequeue timeouts (not a “bandwidth” issue).
      WIDTH=256
      HEIGHT=144
      FRAMERATE="${FRAMERATE:-10}"
      ;;
    low|*)
      WIDTH=640
      HEIGHT=480
      FRAMERATE="${FRAMERATE:-15}"
      ;;
  esac
fi
WIDTH="${WIDTH:-256}"
HEIGHT="${HEIGHT:-144}"
if [[ "${PI_MINIMAL}" -eq 1 ]]; then
  FRAMERATE="${FRAMERATE:-10}"
else
  FRAMERATE="${FRAMERATE:-15}"
fi

# Libcamera + IMX219: very low output fps breaks internal scheduling (long dequeue timeouts). Not a bandwidth issue.
ALLOW_UNSTABLE_FRAMERATE="${ALLOW_UNSTABLE_FRAMERATE:-0}"
MIN_STABLE_FPS="${MIN_STABLE_FPS:-10}"
if [[ "${PI_MINIMAL}" -eq 1 ]] && [[ "${ALLOW_UNSTABLE_FRAMERATE}" != "1" ]] && [[ "${FRAMERATE}" =~ ^[0-9]+$ ]] && [[ "${FRAMERATE}" -lt "${MIN_STABLE_FPS}" ]]; then
  echo "NOTE:          Raising FRAMERATE ${FRAMERATE} → ${MIN_STABLE_FPS} (IMX219/libcamera). Override: ALLOW_UNSTABLE_FRAMERATE=1 or MIN_STABLE_FPS=…" >&2
  FRAMERATE="${MIN_STABLE_FPS}"
fi

if [[ "${FRAMERATE}" =~ ^[0-9]+$ ]]; then
  if [[ "${FRAMERATE}" -lt 2 ]]; then
    GOP=1
  else
    GOP=$((FRAMERATE * 2))
  fi
else
  GOP=30
fi
VBITRATE="${VBITRATE:-2500k}"

INPUT_BACKEND="${INPUT_BACKEND:-auto}"
V4L2_INPUT_FORMAT="${V4L2_INPUT_FORMAT:-}"
SKIP_RTMP_CHECK="${SKIP_RTMP_CHECK:-0}"
RPICAM_EXTRA_ARGS="${RPICAM_EXTRA_ARGS:-}"

RPICAM_MODE="${RPICAM_MODE-}"
RPICAM_BITRATE="${RPICAM_BITRATE-}"

# Kill other rpicam/libcamera tools before opening the sensor (avoids "Device or resource busy").
AUTO_KILL_STALE_RPICAM="${AUTO_KILL_STALE_RPICAM:-1}"

USE_PIPE_BUFFER="${USE_PIPE_BUFFER:-1}"
MBUFFER_SIZE="${MBUFFER_SIZE-}"
if [[ -z "${MBUFFER_SIZE}" ]]; then
  if [[ "${PI_MINIMAL}" -eq 1 ]]; then
    MBUFFER_SIZE=16M
  else
    MBUFFER_SIZE=8M
  fi
fi

# minimal/zerow2 default yuv (stable FLV). Else: HW H.264 pipe + ffmpeg copy.
LIBCAMERA_TO_RTMP="${LIBCAMERA_TO_RTMP-}"
if [[ -z "${LIBCAMERA_TO_RTMP}" ]]; then
  if [[ "${PI_MINIMAL}" -eq 1 ]]; then
    LIBCAMERA_TO_RTMP=yuv
  else
    LIBCAMERA_TO_RTMP=h264
  fi
fi

if [[ "${PI_MINIMAL}" -eq 1 ]]; then
  if [[ -z "${RPICAM_MODE}" ]]; then
    RPICAM_MODE="640:480:10:P"
  fi
  if [[ -z "${RPICAM_BITRATE}" ]]; then
    RPICAM_BITRATE="80000"
  fi
fi

if [[ -z "${FFMPEG_INGEST_QUEUE-}" ]]; then
  if [[ "${PI_MINIMAL}" -eq 1 ]]; then
    FFMPEG_INGEST_QUEUE=1024
  else
    FFMPEG_INGEST_QUEUE=2048
  fi
fi

LIBCAMERA_LOG_LEVELS="${LIBCAMERA_LOG_LEVELS:-*:WARN}"

RTMP_URL="rtmp://${RTMP_HOST}:${RTMP_PORT}/${RTMP_APP}/${STREAM_KEY}"

check_rtmp_tcp() {
  if [[ "${SKIP_RTMP_CHECK}" == "1" ]]; then
    echo "RTMP check:    skipped (SKIP_RTMP_CHECK=1)"
    return 0
  fi
  if timeout 4 bash -c "echo >/dev/tcp/${RTMP_HOST}/${RTMP_PORT}" 2>/dev/null; then
    echo "RTMP check:    ${RTMP_HOST}:${RTMP_PORT} accepts TCP (ingest likely reachable)"
    return 0
  fi
  if command -v nc >/dev/null 2>&1 && nc -z -w4 "${RTMP_HOST}" "${RTMP_PORT}" 2>/dev/null; then
    echo "RTMP check:    ${RTMP_HOST}:${RTMP_PORT} accepts TCP (nc)"
    return 0
  fi
  echo "" >&2
  echo "ERROR: Cannot open TCP to ${RTMP_HOST}:${RTMP_PORT} (RTMP)." >&2
  echo "Without this, ffmpeg blocks, the pipe backs up, and the camera stack times out." >&2
  echo "On the Windows PC: dotnet run for WebPageForCamera, then allow inbound TCP 1935:" >&2
  echo "  scripts/Allow-LAN-Firewall.ps1 (PowerShell as Administrator)" >&2
  echo "On the Pi, retest:  nc -zv ${RTMP_HOST} ${RTMP_PORT}" >&2
  echo "To skip this check:  SKIP_RTMP_CHECK=1 ./push-camera-to-rtmp.sh" >&2
  exit 1
}

ensure_camera_released() {
  [[ "${AUTO_KILL_STALE_RPICAM}" != "1" ]] && return 0
  local found="" name=""
  for name in rpicam-vid libcamera-vid rpicam-hello libcamera-hello; do
    if pgrep -x "${name}" >/dev/null 2>&1; then
      found="${name}"
      break
    fi
  done
  [[ -z "${found}" ]] && return 0
  echo "Camera:        stopping stale ${found} (AUTO_KILL_STALE_RPICAM=1)…"
  killall rpicam-vid libcamera-vid rpicam-hello libcamera-hello 2>/dev/null || true
  sleep 2
}

echo "Publishing to: ${RTMP_URL}"
echo "Preset/size:   PERF_PRESET=${PERF_PRESET}  ${WIDTH}x${HEIGHT} @ ${FRAMERATE} fps"
if [[ -n "${RPICAM_MODE}" ]]; then
  echo "Sensor mode:   --mode ${RPICAM_MODE}"
fi
if [[ "${LIBCAMERA_TO_RTMP}" == "h264" && -n "${RPICAM_BITRATE}" ]]; then
  echo "rpicam H.264:  ${RPICAM_BITRATE} bps"
fi
if [[ "${LIBCAMERA_TO_RTMP}" == "yuv" ]]; then
  _bv="${FFMPEG_VIDEO_BITRATE-}"
  if [[ -z "${_bv}" && -n "${RPICAM_BITRATE}" ]] && [[ "${RPICAM_BITRATE}" =~ ^[0-9]+$ ]]; then
    _bv="$((RPICAM_BITRATE / 1000))k"
  fi
  echo "FLV encode:    ${_bv:-80k} (YUV → ffmpeg; set FFMPEG_VIDEO_BITRATE or RPICAM_BITRATE)"
fi
unset _bv
echo "Audio:         disabled (-an) — matches default HasAudio false in appsettings."
check_rtmp_tcp

resolve_libcamera_bin() {
  if command -v rpicam-vid >/dev/null 2>&1; then
    echo "rpicam-vid"
  elif command -v libcamera-vid >/dev/null 2>&1; then
    echo "libcamera-vid"
  else
    echo ""
  fi
}

# Prefer Pi V4L2 mem2mem H.264; some ffmpeg builds omit h264_v4l2m2m from -encoders but still encode.
ffmpeg_can_encode_h264_v4l2m2m() {
  [[ "${FORCE_LIBX264:-0}" == "1" ]] && return 1
  if ffmpeg -hide_banner -encoders 2>/dev/null | grep -q 'h264_v4l2m2m'; then
    return 0
  fi
  if timeout 5 ffmpeg -nostdin -hide_banner -loglevel error \
    -f lavfi -i "color=c=black:s=128x96:r=10:d=0.25" -frames:v 2 \
    -c:v h264_v4l2m2m -b:v 256k -pix_fmt yuv420p -f null - 2>/dev/null; then
    return 0
  fi
  return 1
}

# Set YUV_FFMPEG_EXTRA[@] before calling (not local — pipeline subshell must see it).
run_ffmpeg_yuv_to_flv() {
  ffmpeg -hide_banner -loglevel warning \
    -thread_queue_size "${FFMPEG_INGEST_QUEUE}" \
    -f rawvideo -pix_fmt yuv420p -video_size "${WIDTH}x${HEIGHT}" -framerate "${FRAMERATE}" -i - \
    "${YUV_FFMPEG_EXTRA[@]}" \
    -muxdelay 0 -muxpreload 0 \
    -max_muxing_queue_size 2048 \
    -flush_packets 1 \
    -flvflags no_duration_filesize \
    -an \
    -f flv "${RTMP_URL}"
}

run_libcamera() {
  local vid="$1"
  ensure_camera_released

  local -a extra=()
  if [[ -n "${RPICAM_EXTRA_ARGS}" ]]; then
    # shellcheck disable=SC2206
    extra=( ${RPICAM_EXTRA_ARGS} )
  fi

  export LIBCAMERA_LOG_LEVELS
  echo "libcamera log: LIBCAMERA_LOG_LEVELS=${LIBCAMERA_LOG_LEVELS}"
  echo "Pipeline:      LIBCAMERA_TO_RTMP=${LIBCAMERA_TO_RTMP}"

  if [[ "${USE_PIPE_BUFFER}" == "1" ]] && [[ "${PI_MINIMAL}" -eq 1 ]] && ! command -v mbuffer >/dev/null 2>&1; then
    echo "WARNING: mbuffer not installed; short network stalls can camera-timeout.  sudo apt install -y mbuffer" >&2
  fi

  if [[ "${LIBCAMERA_TO_RTMP}" == "yuv" ]]; then
    local -a cap=(
      "${vid}" -t 0 --nopreview --codec yuv420
    )
    if [[ -n "${RPICAM_MODE}" ]]; then
      cap+=( --mode "${RPICAM_MODE}" )
    fi
    cap+=( --width "${WIDTH}" --height "${HEIGHT}" --framerate "${FRAMERATE}" )
    cap+=( "${extra[@]}" -o - )

    local enc_br="${FFMPEG_VIDEO_BITRATE-}"
    if [[ -z "${enc_br}" && -n "${RPICAM_BITRATE}" ]] && [[ "${RPICAM_BITRATE}" =~ ^[0-9]+$ ]]; then
      enc_br="$((RPICAM_BITRATE / 1000))k"
    fi
    enc_br="${enc_br:-80k}"

    if ffmpeg_can_encode_h264_v4l2m2m; then
      echo "Camera:        ${vid} (YUV420 → ffmpeg h264_v4l2m2m → FLV)"
      YUV_FFMPEG_EXTRA=( -c:v h264_v4l2m2m -b:v "${enc_br}" -g "${GOP}" -pix_fmt yuv420p )
    else
      echo "Camera:        ${vid} (YUV420 → ffmpeg libx264 ultrafast → FLV)"
      echo "NOTE:          h264_v4l2m2m not usable — software libx264 (heavier on Pi). Fixes: use distro ffmpeg (apt), check /dev/video*; or set LIBCAMERA_TO_RTMP=h264 (ISP encodes, ffmpeg copy). FORCE_LIBX264=1 skips HW probe." >&2
      YUV_FFMPEG_EXTRA=(
        -c:v libx264 -preset ultrafast -tune zerolatency
        -b:v "${enc_br}" -g "${GOP}" -pix_fmt yuv420p -sc_threshold 0
        -threads 2
        -x264-params "sync-lookahead=0:rc-lookahead=0:scenecut=0"
      )
    fi

    if [[ "${USE_PIPE_BUFFER}" == "1" ]] && command -v mbuffer >/dev/null 2>&1; then
      echo "Pipe buffer:   mbuffer -m ${MBUFFER_SIZE}"
      "${cap[@]}" | mbuffer -q -m "${MBUFFER_SIZE}" | run_ffmpeg_yuv_to_flv
    else
      "${cap[@]}" | run_ffmpeg_yuv_to_flv
    fi
    return
  fi

  local -a cap=(
    "${vid}" -t 0 --nopreview --codec h264 --inline
  )
  if [[ -n "${RPICAM_MODE}" ]]; then
    cap+=( --mode "${RPICAM_MODE}" )
  fi
  cap+=( --width "${WIDTH}" --height "${HEIGHT}" --framerate "${FRAMERATE}" )
  if [[ -n "${RPICAM_BITRATE}" ]]; then
    cap+=( --bitrate "${RPICAM_BITRATE}" )
  fi
  cap+=( "${extra[@]}" -o - )

  echo "Camera:        ${vid} (libcamera H.264 → ffmpeg copy → FLV)"

  if [[ "${USE_PIPE_BUFFER}" == "1" ]] && command -v mbuffer >/dev/null 2>&1; then
    echo "Pipe buffer:   mbuffer -m ${MBUFFER_SIZE}"
    "${cap[@]}" | mbuffer -q -m "${MBUFFER_SIZE}" |
      ffmpeg -hide_banner -loglevel warning \
        -thread_queue_size "${FFMPEG_INGEST_QUEUE}" \
        -probesize 262144 -analyzeduration 2500000 \
        -fflags +genpts+igndts+discardcorrupt \
        -f h264 -i - \
        -c:v copy \
        -muxdelay 0 -muxpreload 0 \
        -max_muxing_queue_size 2048 \
        -flush_packets 1 \
        -flvflags no_duration_filesize \
        -an \
        -f flv "${RTMP_URL}"
  else
    "${cap[@]}" |
      ffmpeg -hide_banner -loglevel warning \
        -thread_queue_size "${FFMPEG_INGEST_QUEUE}" \
        -probesize 262144 -analyzeduration 2500000 \
        -fflags +genpts+igndts+discardcorrupt \
        -f h264 -i - \
        -c:v copy \
        -muxdelay 0 -muxpreload 0 \
        -max_muxing_queue_size 2048 \
        -flush_packets 1 \
        -flvflags no_duration_filesize \
        -an \
        -f flv "${RTMP_URL}"
  fi
}

run_v4l2() {
  local fmt_args=()
  if [[ -n "${V4L2_INPUT_FORMAT}" ]]; then
    fmt_args=( -input_format "${V4L2_INPUT_FORMAT}" )
  fi
  echo "Camera:        V4L2 ${VIDEO_DEVICE} ${WIDTH}x${HEIGHT} @ ${FRAMERATE} fps"
  if ffmpeg -hide_banner -encoders 2>/dev/null | grep -q 'h264_v4l2m2m'; then
    echo "Encoder:       h264_v4l2m2m (hardware)"
    exec ffmpeg -hide_banner -loglevel info \
      -f v4l2 "${fmt_args[@]}" -framerate "${FRAMERATE}" -video_size "${WIDTH}x${HEIGHT}" -i "${VIDEO_DEVICE}" \
      -c:v h264_v4l2m2m -b:v "${VBITRATE}" -g "${GOP}" -pix_fmt yuv420p \
      -an \
      -f flv "${RTMP_URL}"
  else
    echo "Encoder:       libx264 (software)"
    exec ffmpeg -hide_banner -loglevel info \
      -f v4l2 "${fmt_args[@]}" -framerate "${FRAMERATE}" -video_size "${WIDTH}x${HEIGHT}" -i "${VIDEO_DEVICE}" \
      -c:v libx264 -preset veryfast -tune zerolatency -pix_fmt yuv420p -g "${GOP}" \
      -an \
      -f flv "${RTMP_URL}"
  fi
}

case "${INPUT_BACKEND}" in
  libcamera)
    vid="$(resolve_libcamera_bin)"
    if [[ -z "${vid}" ]]; then
      echo "INPUT_BACKEND=libcamera but neither rpicam-vid nor libcamera-vid is installed." >&2
      echo "Install: sudo apt install -y rpicam-apps   or   sudo apt install -y libcamera-apps" >&2
      exit 1
    fi
    run_libcamera "${vid}"
    ;;
  v4l2)
    run_v4l2
    ;;
  auto)
    vid="$(resolve_libcamera_bin)"
    if [[ -n "${vid}" ]]; then
      run_libcamera "${vid}"
    else
      echo "No rpicam-vid/libcamera-vid; falling back to V4L2 ${VIDEO_DEVICE}." >&2
      echo "If that fails, install: sudo apt install -y rpicam-apps" >&2
      run_v4l2
    fi
    ;;
  *)
    echo "Unknown INPUT_BACKEND=${INPUT_BACKEND} (use auto, libcamera, or v4l2)." >&2
    exit 1
    ;;
esac

#
# --- If timeouts continue on Pi Zero 2 W, give the GPU more CMA for ISP/camera, then reboot ---
# Bookworm: /boot/firmware/config.txt — typical KMS stack line, adjust to match your image:
#   dtoverlay=vc4-kms-v3d,cma-256
# See Raspberry Pi config.txt docs for your OS version.
#
