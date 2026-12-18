using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;

namespace StreamOneTV.PlaylistManager;

public sealed class Profile
{
    public PlaylistRules Rules { get; set; } = new();
    public List<Category> Categories { get; set; } = new();
    public Dictionary<string, CatalogItem[]> Catalogs { get; set; } = new();
    public HashSet<string> Requested { get; set; } = new();
    public string[] Favorites { get; set; } = [];
}
public sealed class Device
{
    public string ID { get; set; } = "";
    public string AccountID { get; set; } = "";
    public string Name { get; set; } = "";
    public string TokenHash { get; set; } = "";
    public DateTimeOffset Expires { get; set; }
    public DateTimeOffset? LastSeen { get; set; }
    public int AppliedVersion { get; set; } = -1;
    public int? OfferedVersion { get; set; }
}
public sealed class State
{
    public Dictionary<string, Profile> Profiles { get; set; } = new();
    public List<Device> Devices { get; set; } = new();
}

// A single process owns the file. All mutations and atomic replacements are serialized.
public sealed class Store
{
    private readonly string path;
    private readonly IDataProtector protector;
    private readonly object gate = new();
    private readonly Dictionary<string, object> statsCache = new();
    private State state;
    public Store(string directory, IDataProtector protector)
    {
        Directory.CreateDirectory(directory);
        path = Path.Combine(directory, "state.bin");
        this.protector = protector;
        state = File.Exists(path) ? JsonSerializer.Deserialize<State>(protector.Unprotect(File.ReadAllText(path)), Wire.Json)
            ?? throw new InvalidDataException("Invalid saved state.") : new State();
    }
    private void Save()
    {
        try
        {
            var data = protector.Protect(JsonSerializer.Serialize(state, Wire.Json));
            var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            File.WriteAllText(temp, data);
            File.Move(temp, path, true);
        }
        catch
        {
            state = File.Exists(path) ? JsonSerializer.Deserialize<State>(protector.Unprotect(File.ReadAllText(path)), Wire.Json)
                ?? throw new InvalidDataException("Invalid saved state.") : new State();
            throw;
        }
    }
    private Profile ProfileFor(string id)
    {
        if (!state.Profiles.TryGetValue(id, out var p)) state.Profiles[id] = p = new Profile();
        return p;
    }
    public static string Hash(string token) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(token)));
    public static bool Equal(string a, string b) => CryptographicOperations.FixedTimeEquals(
        SHA256.HashData(Encoding.UTF8.GetBytes(a)), SHA256.HashData(Encoding.UTF8.GetBytes(b)));
    public Device AddDevice(string account, string name, string token, DateTimeOffset now)
    {
        lock (gate)
        {
            var d = new Device { ID = Guid.NewGuid().ToString(), AccountID = account, Name = name,
                TokenHash = Hash(token), Expires = now.AddDays(30) };
            ProfileFor(account);
            state.Devices.Add(d); Save(); return d;
        }
    }
    public Device? Authenticate(string token, DateTimeOffset now)
    {
        lock (gate)
        {
            var hash = Hash(token);
            return state.Devices.FirstOrDefault(d => d.Expires > now && Equal(d.TokenHash, hash));
        }
    }
    public void Revoke(string id)
    {
        lock (gate) { state.Devices.RemoveAll(d => d.ID == id); Save(); }
    }
    public void ResetSessions()
    {
        lock (gate) { state.Devices.Clear(); Save(); }
    }
    public object Overview()
    {
        lock (gate) return new {
            profiles = state.Profiles.Keys.ToArray(),
            libraries = state.Profiles.Select(p => new { id = p.Key, version = p.Value.Rules.Version }).ToArray(),
            devices = state.Devices.Select(d => new { d.ID, d.AccountID, d.Name, d.Expires, d.LastSeen, d.AppliedVersion }).ToArray()
        };
    }
    public object Read(string id)
    {
        lock (gate)
        {
            var p = ProfileFor(id);
            var counts = p.Catalogs.Select(x => new { key = x.Key, count = x.Value.Length }).ToArray();
            return new { p.Rules, p.Categories, p.Favorites, catalogCounts = counts, requested = p.Requested.ToArray(),
                devices = state.Devices.Where(d => d.AccountID == id).Select(d => new { d.ID, d.Name, d.LastSeen, d.Expires, d.AppliedVersion }).ToArray() };
        }
    }
    public object Status(string id)
    {
        lock (gate)
        {
            var p = ProfileFor(id);
            return new { p.Categories, p.Favorites, savedVersion = p.Rules.Version, fullLibrary = p.Rules.FullLibrary,
                catalogCounts = p.Catalogs.Select(x => new { key = x.Key, count = x.Value.Length }).ToArray(),
                requested = p.Requested.ToArray(),
                devices = state.Devices.Where(d => d.AccountID == id).Select(d => new { d.ID, d.Name, d.LastSeen, d.Expires, d.AppliedVersion, d.OfferedVersion }).ToArray() };
        }
    }
    public object Duplicates(string id, string kind, string category)
    {
        lock (gate)
        {
            var rows = ProfileFor(id).Catalogs.GetValueOrDefault(kind + ":" + category) ?? [];
            return rows.GroupBy(i => string.Join(" ", i.Name.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries)))
                .Where(g => g.Count() > 1).Take(500)
                .Select(g => new { name = g.First().Name, ids = g.Select(i => i.Id).Take(100).ToArray() }).ToArray();
        }
    }
    public (bool ok, int version) Update(string id, int expected, PlaylistRules rules)
    {
        lock (gate)
        {
            var p = ProfileFor(id);
            if (p.Rules.Version != expected) return (false, p.Rules.Version);
            rules.Version = checked(expected + 1);
            p.Rules = rules; statsCache.Clear(); Save(); return (true, rules.Version);
        }
    }
    public object[] Page(string id, string kind, string category, string query, int offset, int limit, out int total)
    {
        lock (gate)
        {
            var p = ProfileFor(id);
            var key = kind + ":" + category;
            var all = p.Catalogs.GetValueOrDefault(key) ?? [];
            var filtered = string.IsNullOrEmpty(query) ? all : all.Where(i => i.Name.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();
            if (p.Rules.Items.Keys.Any(k => k.StartsWith(kind + ":", StringComparison.Ordinal) && p.Rules.Items[k].Order.HasValue))
                filtered = filtered.OrderBy(i => p.Rules.Items.GetValueOrDefault(kind + ":" + i.Id)?.Order ?? int.MaxValue).ToArray();
            total = filtered.Length;
            return filtered.Skip(offset).Take(limit).Select(i => (object)i).ToArray();
        }
    }
    public object Search(string id, string kind, string query, int offset, int limit)
    {
        lock (gate)
        {
            var prefix = kind + ":";
            var rows = ProfileFor(id).Catalogs.Where(c => c.Key.StartsWith(prefix, StringComparison.Ordinal))
                .SelectMany(c => c.Value).Where(i => i.Name.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();
            return new { total = rows.Length, items = rows.Skip(offset).Take(limit).ToArray() };
        }
    }
    public object Stats(string id, string kind)
    {
        lock (gate)
        {
            var cacheKey = id + ":" + kind;
            if (statsCache.TryGetValue(cacheKey, out var cached)) return cached;
            var p = ProfileFor(id);
            var categories = p.Categories.Where(c => c.Kind == kind).ToArray();
            var coverage = 0;
            long items = 0, active = 0;
            foreach (var c in categories)
            {
                if (!p.Catalogs.TryGetValue(kind + ":" + c.Id, out var rows)) continue;
                coverage++; items += rows.Length;
                if (!RulesValidation.Visible(p.Rules, kind, c.Id)) continue;
                active += p.Rules.FullLibrary ? rows.Length :
                    rows.LongCount(i => p.Rules.Items.GetValueOrDefault(kind + ":" + i.Id)?.Visible != false);
            }
            var result = new { items, active, coverage, categories = categories.Length };
            statsCache[cacheKey] = result;
            return result;
        }
    }
    public void RequestAll(string id, string kind)
    {
        lock (gate)
        {
            var p = ProfileFor(id);
            var changed = false;
            foreach (var c in p.Categories.Where(c => c.Kind == kind))
                changed |= p.Requested.Add(kind + ":" + c.Id);
            if (changed) Save();
        }
    }
    public void Request(string id, string key)
    {
        lock (gate) { if (ProfileFor(id).Requested.Add(key)) Save(); }
    }
    public object Sync(Device device, SyncRequest request, DateTimeOffset now)
    {
        lock (gate)
        {
            // Recheck revocation while holding the write lock.
            var d = state.Devices.FirstOrDefault(x => x.ID == device.ID && x.Expires > now)
                ?? throw new UnauthorizedAccessException();
            var p = ProfileFor(d.AccountID);
            var changed = false;
            if (p.Rules.Version == 0 && request.InitialRules is { Version: > 0 } initial)
            {
                initial.Version = 1;
                p.Rules = initial;
                changed = true;
            }
            if (request.Favorites is not null && !p.Favorites.SequenceEqual(request.Favorites))
            {
                // Accept TV favourite changes only after it has applied the current
                // PC version. Concurrent PC edits retain their version priority.
                if (request.AppliedVersion == p.Rules.Version && d.LastSeen is not null)
                {
                    var before = p.Favorites.ToHashSet();
                    var after = request.Favorites.ToHashSet();
                    var updated = false;
                    foreach (var key in before.Union(after))
                    {
                        if (before.Contains(key) == after.Contains(key) ||
                            !p.Rules.Items.TryGetValue(key, out var rule) || rule.Favorite is null) continue;
                        p.Rules.Items[key] = rule with { Favorite = after.Contains(key) };
                        updated = true;
                    }
                    if (updated) { p.Rules.Version = checked(p.Rules.Version + 1); statsCache.Clear(); }
                }
                p.Favorites = request.Favorites;
                changed = true;
            }
            if (request.Categories is not null && !p.Categories.SequenceEqual(request.Categories))
            {
                p.Categories = request.Categories.ToList();
                var keys = p.Categories.Select(c => c.Kind + ":" + c.Id).ToHashSet();
                foreach (var key in p.Catalogs.Keys.Where(k => !keys.Contains(k)).ToArray()) p.Catalogs.Remove(key);
                p.Requested.RemoveWhere(k => !keys.Contains(k));
                changed = true;
            }
            if (request.Catalog is { } catalog)
            {
                var key = catalog.Kind + ":" + catalog.CategoryID;
                if (!p.Categories.Any(c => c.Kind == catalog.Kind && c.Id == catalog.CategoryID))
                    throw new InvalidDataException("Unknown category.");
                p.Catalogs[key] = catalog.Items;
                p.Requested.Remove(key);
                changed = true;
            }
            if (request.Categories is not null || request.Catalog is not null || request.InitialRules is not null)
                statsCache.Clear();
            d.LastSeen = now; d.AppliedVersion = request.AppliedVersion;
            if (d.AppliedVersion != p.Rules.Version) d.OfferedVersion = p.Rules.Version;
            if (changed) Save();
            return new { rules = d.AppliedVersion == p.Rules.Version ? null : p.Rules, requested = p.Requested.Take(1).ToArray(),
                devices = state.Devices.Where(x => x.AccountID == d.AccountID && x.Expires > now)
                    .Select(x => new { x.ID, x.Name, x.LastSeen }).ToArray() };
        }
    }
}
