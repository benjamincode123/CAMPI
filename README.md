# CampiStream

A tiny C# / .NET 8 program that turns a **Raspberry Pi Zero 2 W / WH** running
**Raspberry Pi OS Lite (32-bit)** into a live MJPEG video server on your LAN.
Open `http://<pi-ip>:8080/` in any browser on the network and you see the feed.

It works by spawning `rpicam-vid` (or `libcamera-vid` on older Bullseye), reading
MJPEG frames from its stdout, and fanning them out to every HTTP client over
`multipart/x-mixed-replace`. Slow clients automatically drop frames instead of
queuing memory, which matters on the 512 MB Pi Zero 2 W.

## Features

- Pure .NET 8, no external C# dependencies.
- Uses the official `rpicam-apps` / `libcamera-apps` under the hood (works with
  CSI camera modules: v1, v2, v3, HQ, NoIR, and most third-party modules).
- Endpoints:
  - `GET /` — mobile-friendly viewer page
  - `GET /stream.mjpg` — raw MJPEG multipart stream (use in OBS, VLC, `<img>` tags)
  - `GET /snapshot.jpg` — latest frame as a single JPEG
  - `GET /healthz` — JSON health check
- Configurable resolution, framerate, JPEG quality, rotation, h/v flip.
- systemd service + install script included.
- Auto-restart of the camera process on failure.

## One-time setup on the Raspberry Pi

1. Flash **Raspberry Pi OS Lite (32-bit)** (Bookworm recommended) and boot it.
2. Connect the camera ribbon cable. On Bookworm the camera is auto-detected — you
   usually don't need to edit `config.txt`. Verify with:
   ```bash
   rpicam-hello -t 2000 --nopreview
   ```
   If the command is missing, install the camera stack:
   ```bash
   sudo apt update
   sudo apt install -y rpicam-apps      # Bookworm
   # or, on older Bullseye:
   sudo apt install -y libcamera-apps
   ```
3. Make sure your user can access the camera (the installer does this, but for
   manual runs):
   ```bash
   sudo usermod -aG video $USER
   ```

You do **not** need to install the .NET runtime on the Pi — the build is published
self-contained.

## Build & deploy from a Windows dev machine

Requires the **.NET 8 SDK** locally (`winget install Microsoft.DotNet.SDK.8`).

```powershell
# 32-bit Raspberry Pi OS (Pi Zero 2 W running "lite 32-bit")
.\publish-and-deploy.ps1 -PiHost campi@raspberrypi.local

# or, if you're on 64-bit Raspberry Pi OS
.\publish-and-deploy.ps1 -PiHost campi@raspberrypi.local -Runtime linux-arm64
```

The script does three things:

1. `dotnet publish -c Release -r linux-arm --self-contained -p:PublishSingleFile=true`
2. `scp` the output folder to `/tmp/campi-stream` on the Pi
3. `ssh` in and run `install-on-pi.sh`, which copies the files to
   `/opt/campi-stream`, installs a systemd service, and starts it.

After it finishes, open in any browser on the LAN:

```
http://<pi-ip>:8080/
```

## Build & deploy manually (without the script)

```bash
# On your dev machine
dotnet publish CampiStream.csproj -c Release -r linux-arm --self-contained \
  -p:PublishSingleFile=true -o ./publish
cp deploy/campi-stream.service deploy/install-on-pi.sh appsettings.json ./publish/

# Copy to the Pi
scp -r ./publish campi@<pi-ip>:/tmp/campi-stream

# On the Pi
ssh campi@<pi-ip>
sudo bash /tmp/campi-stream/install-on-pi.sh
```

## Running it without installing as a service

```bash
cd /opt/campi-stream        # or wherever you extracted it
./campi-stream
```

Press `Ctrl+C` to stop. When started it prints the URLs on every LAN interface.

## Configuration

Edit `/opt/campi-stream/appsettings.json` and restart the service
(`sudo systemctl restart campi-stream`):

```json
{
  "Camera": {
    "Width": 640,
    "Height": 480,
    "Framerate": 15,
    "QualityPercent": 60,
    "RotationDegrees": 0,
    "HorizontalFlip": false,
    "VerticalFlip": false,
    "ExtraArgs": ""
  },
  "Server": {
    "Port": 8080,
    "BindAddress": "0.0.0.0"
  }
}
```

Recommended starting points for the **Pi Zero 2 W** (single-core-ish ARMv7):

| Use case               | Resolution | FPS | Quality |
|------------------------|-----------:|----:|--------:|
| Low-latency monitoring |    640×480 |  15 |      50 |
| Balanced               |    800×600 |  15 |      60 |
| Higher detail          |   1280×720 |  10 |      70 |

Pushing 1080p at 30 fps is doable for one viewer but will saturate Wi-Fi on the
Pi Zero 2 W. MJPEG is intentionally simple and has no inter-frame compression.

`ExtraArgs` is forwarded verbatim to `rpicam-vid`. Examples:
- `"--awb auto --shutter 33000"` for manual shutter
- `"--denoise off"` to reduce CPU a bit
- `"--roi 0.25,0.25,0.5,0.5"` for a center crop

## Viewing the stream

- **Any browser on the LAN**: `http://<pi-ip>:8080/`
- **VLC**: Media → Open Network Stream → `http://<pi-ip>:8080/stream.mjpg`
- **OBS**: Sources → Browser → URL `http://<pi-ip>:8080/stream.mjpg`
- **Home Assistant** (generic camera integration): still image URL
  `http://<pi-ip>:8080/snapshot.jpg`, stream URL `http://<pi-ip>:8080/stream.mjpg`
- **ffmpeg / curl** (record 10 s):
  ```bash
  curl http://<pi-ip>:8080/stream.mjpg -o feed.mjpg
  ```

## Service management

```bash
sudo systemctl status  campi-stream
sudo systemctl restart campi-stream
sudo systemctl stop    campi-stream
sudo journalctl -u campi-stream -f       # live logs
```

## Project layout

```
CampiStream.csproj          # .NET 8 web project (self-contained publish)
Program.cs                  # Kestrel setup + HTTP endpoints
CameraOptions.cs            # Strongly-typed config
CameraCaptureService.cs     # Spawns rpicam-vid, parses JPEG frames from stdout
FrameBroadcaster.cs         # Lock-free latest-frame fan-out to HTTP clients
IndexPage.cs                # Viewer HTML
NetworkInfo.cs              # Prints LAN URLs at startup
appsettings.json            # Runtime configuration
deploy/campi-stream.service # systemd unit
deploy/install-on-pi.sh     # Pi-side installer
publish-and-deploy.ps1      # Windows one-shot build + scp + ssh install
```

## Troubleshooting

- **`rpicam-vid: command not found`** — run `sudo apt install rpicam-apps`
  (Bookworm) or `libcamera-apps` (Bullseye). The service config also falls back
  automatically if one is present and the other isn't.
- **Black frames / "no cameras available"** — check the ribbon cable is seated
  correctly and the camera is detected with `rpicam-hello --list-cameras`.
- **Port 8080 already used** — change `Server.Port` in `appsettings.json`.
- **High CPU on Pi Zero 2 W** — lower resolution, framerate, or quality. Pi Zero
  2 W is a 4×Cortex-A53 at 1 GHz; 640×480@15 sits at roughly 25–35% CPU.
- **Firewall blocks it** — the installer tries `ufw allow 8080/tcp`. If you use a
  different firewall, open TCP 8080 yourself.
- **.NET arch mismatch** — if `file campi-stream` says `ELF 32-bit ARM` and your
  OS is 64-bit, republish with `-Runtime linux-arm64`.
