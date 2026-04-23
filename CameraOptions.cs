namespace CampiStream;

public sealed class CameraOptions
{
    public string Command { get; set; } = "rpicam-vid";
    public string FallbackCommand { get; set; } = "libcamera-vid";
    public int Width { get; set; } = 640;
    public int Height { get; set; } = 480;
    public int Framerate { get; set; } = 15;
    public int QualityPercent { get; set; } = 60;
    public int RotationDegrees { get; set; } = 0;
    public bool HorizontalFlip { get; set; } = false;
    public bool VerticalFlip { get; set; } = false;
    public string ExtraArgs { get; set; } = string.Empty;
}

public sealed class ServerOptions
{
    public int Port { get; set; } = 8080;
    public string BindAddress { get; set; } = "0.0.0.0";
}
