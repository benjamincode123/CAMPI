using System.Diagnostics;
using Microsoft.Extensions.Options;

namespace CampiStream;

/// <summary>
/// Spawns rpicam-vid / libcamera-vid as a child process with MJPEG output on stdout,
/// parses individual JPEG frames out of the byte stream, and pushes them to the broadcaster.
/// Auto-restarts on failure.
/// </summary>
public sealed class CameraCaptureService : BackgroundService
{
    private readonly FrameBroadcaster _broadcaster;
    private readonly ILogger<CameraCaptureService> _logger;
    private readonly CameraOptions _options;

    public CameraCaptureService(
        FrameBroadcaster broadcaster,
        IOptions<CameraOptions> options,
        ILogger<CameraCaptureService> logger)
    {
        _broadcaster = broadcaster;
        _options = options.Value;
        _logger = logger;
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var commands = new[] { _options.Command, _options.FallbackCommand }
            .Where(c => !string.IsNullOrWhiteSpace(c))
            .Distinct()
            .ToArray();

        while (!stoppingToken.IsCancellationRequested)
        {
            foreach (var cmd in commands)
            {
                if (stoppingToken.IsCancellationRequested) break;

                try
                {
                    await RunCaptureAsync(cmd, stoppingToken);
                }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                {
                    return;
                }
                catch (Exception ex)
                {
                    _logger.LogError(ex, "Camera capture using '{Command}' failed.", cmd);
                }

                if (stoppingToken.IsCancellationRequested) return;

                _logger.LogWarning("Capture ended. Retrying with next command/attempt in 2s.");
                try { await Task.Delay(TimeSpan.FromSeconds(2), stoppingToken); }
                catch (OperationCanceledException) { return; }
            }
        }
    }

    private async Task RunCaptureAsync(string command, CancellationToken ct)
    {
        var args = BuildArgs(_options);
        _logger.LogInformation("Starting camera process: {Cmd} {Args}", command, args);

        var psi = new ProcessStartInfo
        {
            FileName = command,
            Arguments = args,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true,
        };

        using var proc = new Process { StartInfo = psi, EnableRaisingEvents = true };

        try
        {
            if (!proc.Start())
            {
                throw new InvalidOperationException($"Failed to start '{command}'.");
            }
        }
        catch (System.ComponentModel.Win32Exception ex)
        {
            throw new InvalidOperationException(
                $"Camera command '{command}' not found. Install rpicam-apps (Bookworm) or libcamera-apps (Bullseye). Original error: {ex.Message}",
                ex);
        }

        var stderrTask = Task.Run(async () =>
        {
            try
            {
                string? line;
                while ((line = await proc.StandardError.ReadLineAsync(ct)) is not null)
                {
                    if (!string.IsNullOrWhiteSpace(line))
                        _logger.LogDebug("[camera] {Line}", line);
                }
            }
            catch { /* process exit or cancellation */ }
        }, ct);

        try
        {
            await ReadMjpegAsync(proc.StandardOutput.BaseStream, ct);
        }
        finally
        {
            try
            {
                if (!proc.HasExited)
                {
                    proc.Kill(entireProcessTree: true);
                }
            }
            catch { /* ignore */ }

            try { await proc.WaitForExitAsync(CancellationToken.None); } catch { }
            try { await stderrTask; } catch { }

            _logger.LogInformation("Camera process exited with code {Code}.", proc.HasExited ? proc.ExitCode : -1);
        }
    }

    /// <summary>
    /// Reads a concatenated MJPEG byte stream from stdin, cuts it at JPEG SOI (0xFFD8) / EOI (0xFFD9)
    /// markers, and publishes each complete frame.
    /// </summary>
    private async Task ReadMjpegAsync(Stream input, CancellationToken ct)
    {
        // Pre-grow to something that comfortably fits a frame at typical low resolutions.
        var buffer = new List<byte>(capacity: 128 * 1024);
        var chunk = new byte[16 * 1024];
        var inFrame = false;

        while (!ct.IsCancellationRequested)
        {
            int read = await input.ReadAsync(chunk.AsMemory(0, chunk.Length), ct);
            if (read <= 0) break;

            for (int i = 0; i < read; i++)
            {
                byte b = chunk[i];

                if (!inFrame)
                {
                    // Hunt for SOI: 0xFF 0xD8
                    if (b != 0xFF) continue;

                    // Peek next byte (may need to read ahead into chunk or next chunk).
                    byte next;
                    if (i + 1 < read)
                    {
                        next = chunk[i + 1];
                    }
                    else
                    {
                        int n = input.ReadByte();
                        if (n < 0) return;
                        next = (byte)n;
                        // Treat as if we consumed 'next' after this chunk iteration.
                        if (next == 0xD8)
                        {
                            buffer.Clear();
                            buffer.Add(0xFF);
                            buffer.Add(0xD8);
                            inFrame = true;
                        }
                        continue;
                    }

                    if (next == 0xD8)
                    {
                        buffer.Clear();
                        buffer.Add(0xFF);
                        buffer.Add(0xD8);
                        inFrame = true;
                        i++; // skip the 0xD8 we just consumed
                    }
                }
                else
                {
                    buffer.Add(b);

                    // Check for EOI: 0xFF 0xD9 (we just appended a byte; look at last two).
                    int count = buffer.Count;
                    if (count >= 2 && buffer[count - 2] == 0xFF && buffer[count - 1] == 0xD9)
                    {
                        var frame = buffer.ToArray();
                        _broadcaster.Publish(frame);
                        buffer.Clear();
                        inFrame = false;
                    }
                }
            }
        }
    }

    private static string BuildArgs(CameraOptions o)
    {
        var parts = new List<string>
        {
            "--codec", "mjpeg",
            "-t", "0",
            "--nopreview",
            "--width", o.Width.ToString(),
            "--height", o.Height.ToString(),
            "--framerate", o.Framerate.ToString(),
            "--quality", Math.Clamp(o.QualityPercent, 1, 100).ToString(),
            "--flush",
            "-o", "-",
        };

        if (o.RotationDegrees is 90 or 180 or 270)
        {
            parts.Add("--rotation");
            parts.Add(o.RotationDegrees.ToString());
        }
        if (o.HorizontalFlip) parts.Add("--hflip");
        if (o.VerticalFlip) parts.Add("--vflip");

        if (!string.IsNullOrWhiteSpace(o.ExtraArgs))
        {
            parts.Add(o.ExtraArgs.Trim());
        }

        return string.Join(' ', parts);
    }
}
