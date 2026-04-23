using System.Net;
using CampiStream;

var builder = WebApplication.CreateBuilder(args);

builder.Services.Configure<CameraOptions>(builder.Configuration.GetSection("Camera"));
builder.Services.Configure<ServerOptions>(builder.Configuration.GetSection("Server"));
builder.Services.AddSingleton<FrameBroadcaster>();
builder.Services.AddHostedService<CameraCaptureService>();

var serverSection = builder.Configuration.GetSection("Server").Get<ServerOptions>() ?? new ServerOptions();

builder.WebHost.ConfigureKestrel(options =>
{
    var ip = IPAddress.Parse(serverSection.BindAddress);
    options.Listen(ip, serverSection.Port);
    options.Limits.KeepAliveTimeout = TimeSpan.FromMinutes(10);
});

var app = builder.Build();

app.MapGet("/", () => Results.Content(IndexPage.Html(serverSection.Port), "text/html; charset=utf-8"));

app.MapGet("/healthz", () => Results.Ok(new { ok = true, time = DateTimeOffset.UtcNow }));

app.MapGet("/snapshot.jpg", (FrameBroadcaster broadcaster) =>
{
    var frame = broadcaster.LatestFrame;
    if (frame is null || frame.Length == 0)
    {
        return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
    }
    return Results.File(frame, "image/jpeg");
});

app.MapGet("/stream.mjpg", async (HttpContext ctx, FrameBroadcaster broadcaster, CancellationToken ct) =>
{
    const string boundary = "campiframe";
    ctx.Response.Headers.CacheControl = "no-cache, private";
    ctx.Response.Headers.Pragma = "no-cache";
    ctx.Response.Headers.Connection = "close";
    ctx.Response.ContentType = $"multipart/x-mixed-replace; boundary=--{boundary}";

    var body = ctx.Response.Body;
    var header = System.Text.Encoding.ASCII;

    await foreach (var frame in broadcaster.SubscribeAsync(ct))
    {
        var head = header.GetBytes(
            $"--{boundary}\r\nContent-Type: image/jpeg\r\nContent-Length: {frame.Length}\r\n\r\n");
        await body.WriteAsync(head, ct);
        await body.WriteAsync(frame, ct);
        await body.WriteAsync(header.GetBytes("\r\n"), ct);
        await body.FlushAsync(ct);
    }
});

var lifetime = app.Services.GetRequiredService<IHostApplicationLifetime>();
lifetime.ApplicationStarted.Register(() =>
{
    var addresses = NetworkInfo.GetLanAddresses();
    Console.WriteLine();
    Console.WriteLine("=========================================================");
    Console.WriteLine($" CampiStream listening on port {serverSection.Port}");
    foreach (var a in addresses)
    {
        Console.WriteLine($"   http://{a}:{serverSection.Port}/");
    }
    Console.WriteLine("=========================================================");
    Console.WriteLine();
});

app.Run();
