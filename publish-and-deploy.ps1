# Publishes CampiStream for Raspberry Pi OS Lite 32-bit (ARMv7) and copies it to the Pi.
# Run from Windows:  .\publish-and-deploy.ps1 -PiHost campi@raspberrypi.local
param(
    [Parameter(Mandatory = $true)][string]$PiHost,
    [string]$Runtime = "linux-arm",       # use 'linux-arm64' for 64-bit Raspberry Pi OS
    [string]$Configuration = "Release",
    [switch]$SkipSsh
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$publishDir = Join-Path $root "publish"

Write-Host "[*] Publishing self-contained for $Runtime ..." -ForegroundColor Cyan
dotnet publish "$root\CampiStream.csproj" `
    -c $Configuration `
    -r $Runtime `
    --self-contained true `
    -p:PublishSingleFile=true `
    -o $publishDir

Copy-Item -Force (Join-Path $root "deploy\campi-stream.service") $publishDir
Copy-Item -Force (Join-Path $root "deploy\campi-rtmp-relay.service") $publishDir
Copy-Item -Force (Join-Path $root "deploy\install-on-pi.sh") $publishDir
Copy-Item -Force (Join-Path $root "deploy\rtmp-relay.sh") $publishDir
Copy-Item -Force (Join-Path $root "deploy\rtmp-relay.env") $publishDir
Copy-Item -Force (Join-Path $root "appsettings.json") $publishDir

# Force LF line endings on files the Pi will execute (Windows editors love CRLF,
# which bash interprets as a literal \r and then crashes with "invalid option name").
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
foreach ($name in @('install-on-pi.sh','campi-stream.service','campi-rtmp-relay.service','rtmp-relay.sh')) {
    $path = Join-Path $publishDir $name
    if (Test-Path $path) {
        $text = [System.IO.File]::ReadAllText($path) -replace "`r`n","`n" -replace "`r","`n"
        [System.IO.File]::WriteAllText($path, $text, $utf8NoBom)
    }
}

Write-Host "[*] Published to $publishDir" -ForegroundColor Green

if ($SkipSsh) { return }

Write-Host "[*] Cleaning /tmp/campi-stream on Pi (avoids scp -r nesting stale files on repeat runs)..." -ForegroundColor Cyan
& ssh $PiHost "rm -rf /tmp/campi-stream"

Write-Host "[*] Copying to $PiHost ..." -ForegroundColor Cyan
# With the target gone, scp -r creates /tmp/campi-stream as a flat copy of $publishDir
# (no nested 'publish' subfolder).
& scp -r $publishDir "${PiHost}:/tmp/campi-stream"

Write-Host "[*] Running installer on Pi (sudo will prompt for your password)..." -ForegroundColor Cyan
# -t forces a TTY so sudo can prompt for the password interactively.
& ssh -t $PiHost "sudo bash /tmp/campi-stream/install-on-pi.sh"
