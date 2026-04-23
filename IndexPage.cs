namespace CampiStream;

internal static class IndexPage
{
    public static string Html(int port) => $@"<!doctype html>
<html lang=""en"">
<head>
  <meta charset=""utf-8"" />
  <meta name=""viewport"" content=""width=device-width, initial-scale=1"" />
  <title>CampiStream</title>
  <style>
    :root {{ color-scheme: dark; }}
    * {{ box-sizing: border-box; }}
    html, body {{ margin: 0; padding: 0; height: 100%; background: #0b0d10; color: #e7eaee;
      font-family: -apple-system, Segoe UI, Roboto, Helvetica, Arial, sans-serif; }}
    header {{ padding: 12px 16px; display: flex; align-items: center; justify-content: space-between;
      background: #12161b; border-bottom: 1px solid #1f262d; }}
    header h1 {{ margin: 0; font-size: 16px; font-weight: 600; letter-spacing: 0.3px; }}
    header .status {{ font-size: 12px; color: #8aa0b4; }}
    .dot {{ display: inline-block; width: 8px; height: 8px; border-radius: 50%;
      background: #2dd37f; margin-right: 6px; vertical-align: middle;
      box-shadow: 0 0 8px #2dd37f88; }}
    main {{ height: calc(100% - 49px); display: flex; align-items: center; justify-content: center;
      padding: 12px; }}
    .frame {{ max-width: 100%; max-height: 100%; border-radius: 8px; overflow: hidden;
      border: 1px solid #1f262d; background: #000; }}
    img {{ display: block; max-width: 100%; height: auto; }}
    footer {{ position: fixed; bottom: 8px; right: 12px; font-size: 11px; color: #5a6b7c; }}
    a {{ color: #7fb3ff; text-decoration: none; }}
  </style>
</head>
<body>
  <header>
    <h1>CampiStream &middot; live</h1>
    <div class=""status""><span class=""dot""></span>port {port}</div>
  </header>
  <main>
    <div class=""frame"">
      <img id=""feed"" src=""/stream.mjpg"" alt=""live feed"" />
    </div>
  </main>
  <footer>
    <a href=""/snapshot.jpg"">snapshot</a> &middot;
    <a href=""/stream.mjpg"">raw mjpeg</a> &middot;
    <a href=""/healthz"">health</a>
  </footer>
  <script>
    const img = document.getElementById('feed');
    img.addEventListener('error', () => {{
      setTimeout(() => {{ img.src = '/stream.mjpg?ts=' + Date.now(); }}, 1500);
    }});
  </script>
</body>
</html>";
}
