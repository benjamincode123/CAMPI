#!/usr/bin/env bash
# Pushes local MJPEG to RTMP ingest (browsers cannot play RTMP; see rtmp-relay.env).
# -an = video-only H.264; viewer should use HasAudio false. Output must be rtmp://.../live/cam1, not http://....flv.
set -euo pipefail
: "${RTMP_URL:=rtmp://192.168.1.183:1935/live/cam1}"
# Input options (-reconnect*, -re) must appear before -i. Output codec/format after -i.
exec ffmpeg -hide_banner -loglevel warning \
  -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 \
  -i http://127.0.0.1:8080/stream.mjpg \
  -an \
  -c:v libx264 -preset veryfast -tune zerolatency \
  -pix_fmt yuv420p \
  -f flv \
  "$RTMP_URL"
