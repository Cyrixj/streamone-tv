using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using StreamOneTV.PlaylistManager;

static int Port(string variable, int fallback) =>
    int.TryParse(Environment.GetEnvironmentVariable(variable), out var port) && port is >= 1024 and <= 65535 ? port : fallback;
var adminPort = Port("STREAMONETV_ADMIN_PORT", 18765);
var lanPort = Port("STREAMONETV_LAN_PORT", 18766);
var dataDir = Environment.GetEnvironmentVariable("STREAMONETV_DATA")
    ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "StreamOneTV", "PlaylistManager");
Directory.CreateDirectory(dataDir);
var keys = DataProtectionProvider.Create(new DirectoryInfo(Path.Combine(dataDir, "keys")), config =>
{
    config.SetApplicationName("StreamOneTV.PlaylistManager.v1");
    if (OperatingSystem.IsWindows()) config.ProtectKeysWithDpapi();
});
var protector = keys.CreateProtector("state-and-tls-v1");
var addresses = NetworkInterface.GetAllNetworkInterfaces()
    .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
    .SelectMany(n => n.GetIPProperties().UnicastAddresses).Select(a => a.Address)
    .Where(a => a.AddressFamily == AddressFamily.InterNetwork && NetworkSafety.Private(a)).Distinct().ToArray();
using var cert = CertificateStore.Load(dataDir, protector, addresses);
var fingerprint = CertificateStore.Fingerprint(cert);
var store = new Store(dataDir, protector);
var pairing = new Pairing();
var csrf = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
var browserKey = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
var browserSession = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
var builder = WebApplication.CreateBuilder(args);
builder.Logging.ClearProviders();
builder.WebHost.ConfigureKestrel(options =>
{
    options.Limits.MaxRequestBodySize = 32 * 1024 * 1024;
    options.Listen(IPAddress.Loopback, adminPort, o => o.Protocols = HttpProtocols.Http1);
    options.Listen(IPAddress.Any, lanPort, o => { o.UseHttps(cert); o.Protocols = HttpProtocols.Http1; });
});
var app = builder.Build();
app.Use(async (ctx, next) =>
{
    var port = ctx.Connection.LocalPort;
    var path = ctx.Request.Path.Value ?? "";
    ctx.Response.Headers.CacheControl = "no-store";
    ctx.Response.Headers["X-Content-Type-Options"] = "nosniff";
    ctx.Response.Headers["X-Frame-Options"] = "DENY";
    ctx.Response.Headers["Referrer-Policy"] = "no-referrer";
    ctx.Response.Headers["Content-Security-Policy"] = "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'";
    if (port == adminPort)
    {
        var host = ctx.Request.Host.Value;
        if (!IPAddress.IsLoopback(ctx.Connection.RemoteIpAddress!) || (host != "127.0.0.1:" + adminPort && host != "localhost:" + adminPort))
        { ctx.Response.StatusCode = 403; return; }
        if (ctx.Request.Headers.TryGetValue("Origin", out var origin) && origin != "http://" + host)
        { ctx.Response.StatusCode = 403; return; }
        var publicFile = path is "/" or "/app.js" or "/style.css";
        var login = path == "/api/login" && ctx.Request.Method == "POST";
        if (!publicFile && !login &&
            !Store.Equal(ctx.Request.Cookies["StreamOneLocal"] ?? "", browserSession))
        { ctx.Response.StatusCode = 403; return; }
        if (!login && ctx.Request.Method != "GET" && ctx.Request.Method != "HEAD" &&
            !Store.Equal(ctx.Request.Headers["X-StreamOne-CSRF"].ToString(), csrf))
        { ctx.Response.StatusCode = 403; return; }
        if (path.StartsWith("/v1/", StringComparison.Ordinal)) { ctx.Response.StatusCode = 404; return; }
    }
    else if (port == lanPort)
    {
        if (!NetworkSafety.Private(ctx.Connection.RemoteIpAddress) || !NetworkSafety.Private(ctx.Connection.LocalIpAddress) ||
            !path.StartsWith("/v1/", StringComparison.Ordinal))
        { ctx.Response.StatusCode = 403; return; }
        if (ctx.Request.Headers.ContainsKey("Origin")) { ctx.Response.StatusCode = 403; return; }
        var key = ctx.Connection.RemoteIpAddress?.ToString() ?? "unknown";
        if (!pairing.Allow("all:" + key, DateTimeOffset.UtcNow, 180, TimeSpan.FromMinutes(1)))
        { ctx.Response.StatusCode = 429; return; }
    }
    else { ctx.Response.StatusCode = 403; return; }
    try { await next(); }
    catch (JsonException) { if (!ctx.Response.HasStarted) ctx.Response.StatusCode = 400; }
    catch (InvalidDataException) { if (!ctx.Response.HasStarted) ctx.Response.StatusCode = 400; }
    catch (UnauthorizedAccessException) { if (!ctx.Response.HasStarted) ctx.Response.StatusCode = 401; }
    catch (Microsoft.AspNetCore.Http.BadHttpRequestException) { if (!ctx.Response.HasStarted) ctx.Response.StatusCode = 400; }
    catch (InvalidOperationException) { if (!ctx.Response.HasStarted) ctx.Response.StatusCode = 409; }
});
static IResult Reply(object value) => Results.Json(value, Wire.Json);
static async Task<T> Read<T>(HttpContext ctx) where T : class =>
    await JsonSerializer.DeserializeAsync<T>(ctx.Request.Body, Wire.Json, ctx.RequestAborted) ?? throw new JsonException();
Device? Auth(HttpContext ctx)
{
    var header = ctx.Request.Headers.Authorization.ToString();
    return header.StartsWith("Bearer ", StringComparison.Ordinal) && header.Length == 71
        ? store.Authenticate(header[7..], DateTimeOffset.UtcNow) : null;
}
bool ProfileID(string? id) => Guid.TryParseExact(id, "D", out _);
string Resource(string name)
{
    using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("StreamOneTV.PlaylistManager.Web." + name)
        ?? throw new FileNotFoundException(name);
    using var reader = new StreamReader(stream);
    return reader.ReadToEnd();
}
app.MapGet("/", () => Results.Text(Resource("index.html"), "text/html"));
app.MapGet("/app.js", () => Results.Text(Resource("app.js"), "text/javascript"));
app.MapGet("/style.css", () => Results.Text(Resource("style.css"), "text/css"));
app.MapPost("/api/login", async (HttpContext ctx) =>
{
    if (!pairing.Allow("browser-login", DateTimeOffset.UtcNow, 20, TimeSpan.FromMinutes(1)))
        return Results.StatusCode(429);
    var request = await Read<BrowserLogin>(ctx);
    if (!Store.Equal(request.Key ?? "", browserKey)) return Results.Unauthorized();
    ctx.Response.Cookies.Append("StreamOneLocal", browserSession, new CookieOptions
    {
        HttpOnly = true, SameSite = SameSiteMode.Strict, Path = "/", IsEssential = true
    });
    return Results.Ok();
});
app.MapGet("/api/session", () => Reply(new { csrf, fingerprint, addresses = addresses.Select(a => "https://" + a + ":" + lanPort), port = lanPort }));
app.MapGet("/api/overview", () => Reply(new { state = store.Overview(), pairing = pairing.List(DateTimeOffset.UtcNow) }));
app.MapGet("/api/profile/{id}", (string id) => ProfileID(id) ? Reply(store.Read(id)) : Results.BadRequest());
app.MapGet("/api/status/{id}", (string id) => ProfileID(id) ? Reply(store.Status(id)) : Results.BadRequest());
app.MapGet("/api/stats/{id}/{kind}", (string id, string kind) =>
    ProfileID(id) && RulesValidation.Kinds.Contains(kind) ? Reply(store.Stats(id, kind)) : Results.BadRequest());
app.MapPost("/api/validate", async (HttpContext ctx) =>
{
    var rules = await Read<PlaylistRules>(ctx);
    var error = RulesValidation.Check(rules);
    return error is null ? Reply(rules) : Results.BadRequest(new { error });
});
app.MapGet("/api/duplicates/{id}/{kind}/{category}", (string id, string kind, string category) =>
    ProfileID(id) && RulesValidation.Kinds.Contains(kind) && RulesValidation.Id(category)
        ? Reply(store.Duplicates(id, kind, category)) : Results.BadRequest());
app.MapGet("/api/search/{id}/{kind}", (string id, string kind, string? q, int? offset) =>
    ProfileID(id) && RulesValidation.Kinds.Contains(kind) && q is { Length: > 0 and <= 128 }
        ? Reply(store.Search(id, kind, q, Math.Clamp(offset ?? 0, 0, 1500000), 80)) : Results.BadRequest());
app.MapPost("/api/request-all/{id}/{kind}", (string id, string kind) =>
{
    if (!ProfileID(id) || !RulesValidation.Kinds.Contains(kind)) return Results.BadRequest();
    store.RequestAll(id, kind);
    return Results.Ok();
});
app.MapGet("/api/items/{id}/{kind}/{category}", (string id, string kind, string category, string? q, int? offset, int? limit) =>
{
    if (!ProfileID(id) || !RulesValidation.Kinds.Contains(kind) || !RulesValidation.Id(category) || (q?.Length ?? 0) > 128)
        return Results.BadRequest();
    var items = store.Page(id, kind, category, q ?? "", Math.Clamp(offset ?? 0, 0, 150000), Math.Clamp(limit ?? 100, 1, 200), out var total);
    return Reply(new { items, total });
});
app.MapPost("/api/save/{id}", async (HttpContext ctx, string id) =>
{
    if (!ProfileID(id)) return Results.BadRequest();
    var request = await Read<SaveRequest>(ctx);
    var error = RulesValidation.Check(request.Rules);
    if (error is not null) return Results.BadRequest(new { error });
    var result = store.Update(id, request.ExpectedVersion, request.Rules);
    return result.ok ? Reply(new { version = result.version }) : Results.Conflict(new { version = result.version });
});
app.MapPost("/api/request/{id}", async (HttpContext ctx, string id) =>
{
    var request = await Read<CatalogRequest>(ctx);
    if (!ProfileID(id) || !RulesValidation.Kinds.Contains(request.Kind) || !RulesValidation.Id(request.CategoryID)) return Results.BadRequest();
    store.Request(id, request.Kind + ":" + request.CategoryID);
    return Results.Ok();
});
app.MapPost("/api/approve", async (HttpContext ctx) =>
{
    var request = await Read<PairApproval>(ctx);
    return pairing.Approve(request.PairingID, DateTimeOffset.UtcNow, store) ? Results.Ok() : Results.NotFound();
});
app.MapPost("/api/revoke", async (HttpContext ctx) =>
{
    var request = await Read<RevokeRequest>(ctx);
    store.Revoke(request.DeviceID);
    return Results.Ok();
});
app.MapPost("/api/reset-pairing", () => { pairing.Reset(); store.ResetSessions(); return Results.Ok(); });
app.MapGet("/v1/hello", () => Reply(new { protocol = 1, fingerprint }));
app.MapPost("/v1/pair/start", async (HttpContext ctx) =>
{
    var ip = ctx.Connection.RemoteIpAddress?.ToString() ?? "";
    if (!pairing.Allow("pair:" + ip, DateTimeOffset.UtcNow, 5, TimeSpan.FromMinutes(3))) return Results.StatusCode(429);
    var request = await Read<PairStart>(ctx);
    if (!ProfileID(request.AccountID) || !RulesValidation.Name(request.DeviceName)) return Results.BadRequest();
    return Reply(pairing.Start(request.AccountID, request.DeviceName, DateTimeOffset.UtcNow));
});
app.MapPost("/v1/pair/status", async (HttpContext ctx) =>
{
    var request = await Read<PairStatus>(ctx);
    if (request.PairingID?.Length != 64) return Results.BadRequest();
    var status = pairing.Status(request.PairingID, DateTimeOffset.UtcNow);
    return status is null ? Results.NotFound() : Reply(status);
});
app.MapPost("/v1/sync", async (HttpContext ctx) =>
{
    var requestID = Guid.NewGuid().ToString("N");
    ctx.Response.Headers["X-StreamNit-Request-ID"] = requestID;
    IResult Reject(string code, string reason, string? accountID = null) =>
        Results.Json(new { code, reason, requestID, endpoint = "/v1/sync", accountID }, Wire.Json, statusCode: 400);
    var device = Auth(ctx);
    if (device is null) return Results.Unauthorized();
    try
    {
        var request = await Read<SyncRequest>(ctx);
        // The token proves which library this device paired with. Returning it lets a TV that lost
        // its library identity continue with the saved playlist.
        if (request.AccountID != device.AccountID)
            return Reject("account_mismatch", "The selected library differs from this pairing.", device.AccountID);
        if (request.AppliedVersion < -1) return Reject("invalid_version", "The applied configuration version is invalid.");
        if (request.Categories is not null && !RulesValidation.Categories(request.Categories))
            return Reject("invalid_categories", "Category metadata contains an invalid field or exceeds the limit.");
        if (request.Favorites is not null &&
            (request.Favorites.Length > 300000 || request.Favorites.Any(k => !RulesValidation.Key(k))))
            return Reject("invalid_favorites", "Favorites metadata contains an invalid identifier or exceeds the limit.");
        if (request.InitialRules is not null && RulesValidation.Check(request.InitialRules) is { } rulesError)
            return Reject("invalid_rules", rulesError);
        if (request.Catalog is { } c && !RulesValidation.Items(c.Kind, c.CategoryID, c.Items))
            return Reject("invalid_catalog", "Catalog items contain invalid identifiers, names or duplicates.");
        return Reply(store.Sync(device, request, DateTimeOffset.UtcNow));
    }
    catch (JsonException) { return Reject("invalid_json", "The synchronization request could not be decoded."); }
    catch (InvalidDataException) { return Reject("unknown_category", "The catalog category is unavailable."); }
});
app.MapPost("/v1/unpair", (HttpContext ctx) =>
{
    var device = Auth(ctx);
    if (device is null) return Results.Unauthorized();
    store.Revoke(device.ID);
    return Results.Ok();
});
app.Lifetime.ApplicationStarted.Register(() =>
{
    Console.WriteLine("StreamNit Playlist Manager");
    if (Environment.GetEnvironmentVariable("STREAMONETV_NO_BROWSER") != "1")
        CompanionAdvertisement.Start(lanPort, fingerprint);
    var browserUrl = "http://127.0.0.1:" + adminPort + "/#" + browserKey;
    Console.WriteLine("Open " + browserUrl);
    Console.WriteLine("Keep this window open while synchronizing. Press Ctrl+C to stop.");
    Console.WriteLine("LAN TLS fingerprint: " + fingerprint);
    if (OperatingSystem.IsWindows() && Environment.GetEnvironmentVariable("STREAMONETV_NO_BROWSER") != "1")
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(browserUrl) { UseShellExecute = true }); }
        catch (Exception) { }
    }
});
app.Run();
