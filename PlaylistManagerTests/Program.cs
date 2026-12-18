using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using StreamOneTV.PlaylistManager;

static void Check(bool condition, string message)
{
    if (!condition) throw new Exception(message);
}
var now = DateTimeOffset.UtcNow;
var root = Path.GetFullPath(Environment.GetEnvironmentVariable("STREAMONETV_TEST_TEMP") ?? Path.GetTempPath())
    .TrimEnd(Path.DirectorySeparatorChar);
Directory.CreateDirectory(root);
var directory = Path.Combine(root, "streamone-unit-" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(directory);
try
{
    var protector = new EphemeralDataProtectionProvider().CreateProtector("tests");
    var store = new Store(directory, protector);
    var account = Guid.NewGuid().ToString();
    var other = Guid.NewGuid().ToString();
    var token = new string('a', 64);
    var device = store.AddDevice(account, "Fixture", token, now);
    Check(store.Authenticate(token, now)?.ID == device.ID, "Session authentication");
    Check(store.Authenticate(token, now.AddDays(31)) is null, "Session expiration");
    Check(store.Authenticate(new string('b', 64), now) is null, "Invalid session");
    var pairing = new Pairing();
    var pending = JsonSerializer.SerializeToElement(pairing.Start(account, "Fixture", now), Wire.Json);
    var id = pending.GetProperty("pairingID").GetString()!;
    Check(pairing.Status(id, now.AddMinutes(4)) is null, "Pairing expiration");
    Check(!pairing.Approve(id, now.AddMinutes(4), store), "Expired pairing rejected");
    Check(pairing.Allow("test", now, 1, TimeSpan.FromMinutes(1)), "First rate-limit request");
    Check(!pairing.Allow("test", now, 1, TimeSpan.FromMinutes(1)), "Rate limit");
    Check(pairing.Allow("test", now.AddMinutes(2), 1, TimeSpan.FromMinutes(1)), "Rate limit recovery");
    var rules = new PlaylistRules { FullLibrary = false, NewCategoryPolicy = "review" };
    rules.Categories["live:1"] = new(false, "Local", 0);
    rules.Items["live:10"] = new(false, "Local item", 1);
    Check(RulesValidation.Check(rules) is null, "Valid backup");
    Check(!RulesValidation.Visible(rules, "live", "1"), "Hidden category");
    Check(!RulesValidation.Visible(rules, "live", "new"), "Review new category");
    Check(store.Update(account, 0, rules) == (true, 1), "Save version");
    Check(store.Update(account, 0, rules).ok == false, "Conflict");
    var offered = JsonSerializer.SerializeToElement(store.Sync(device, new SyncRequest(account, 0), now), Wire.Json);
    Check(offered.GetProperty("rules").GetProperty("version").GetInt32() == 1, "Saved version is offered to the paired account");
    var waiting = JsonSerializer.SerializeToElement(store.Status(account), Wire.Json).GetProperty("devices")[0];
    Check(waiting.GetProperty("offeredVersion").GetInt32() == 1 &&
        waiting.GetProperty("appliedVersion").GetInt32() == 0, "An offer is not an acknowledgement");
    var confirmed = JsonSerializer.SerializeToElement(store.Sync(device, new SyncRequest(account, 1), now), Wire.Json);
    Check(!confirmed.TryGetProperty("rules", out var confirmedRules) || confirmedRules.ValueKind == JsonValueKind.Null,
        "Acknowledged rules need not be sent again");
    rules.Items["live:10"] = new(LogoPNG: "invalid");
    Check(RulesValidation.Check(rules) is not null, "Invalid logo rejected");
    rules.Items.Clear();
    rules.Groups.Add(new("duplicate", "One", 0));
    rules.Groups.Add(new("duplicate", "Two", 1));
    Check(RulesValidation.Check(rules) is not null, "Invalid groups rejected");
    var restored = new Store(directory, protector);
    Check(restored.Authenticate(token, now) is not null, "Restart preserves session");
    var isolated = restored.Read(other);
    var json = JsonSerializer.SerializeToElement(isolated, Wire.Json);
    Check(json.GetProperty("rules").GetProperty("version").GetInt32() == 0, "Account isolation");
    restored.Revoke(device.ID);
    Check(restored.Authenticate(token, now) is null, "Revocation");
    Check(NetworkSafety.Private(System.Net.IPAddress.Parse("192.168.1.2")), "Private network");
    Check(!NetworkSafety.Private(System.Net.IPAddress.Parse("8.8.8.8")), "Public network rejected");
    Console.WriteLine("Companion unit checks passed.");
}
finally
{
    var full = Path.GetFullPath(directory);
    if (Path.GetDirectoryName(full) == root &&
        Path.GetFileName(full).StartsWith("streamone-unit-", StringComparison.Ordinal))
        Directory.Delete(full, true);
}
