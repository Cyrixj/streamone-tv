using System.Net;
using System.Security.Cryptography;

namespace StreamOneTV.PlaylistManager;

public sealed class Pairing
{
    private sealed class Pending
    {
        public required string ID { get; init; }
        public required string Code { get; init; }
        public required string Account { get; init; }
        public required string Name { get; init; }
        public required DateTimeOffset Expires { get; init; }
        public string? Token { get; set; }
    }
    private readonly object gate = new();
    private readonly Dictionary<string, Pending> pending = new();
    private readonly Dictionary<string, (DateTimeOffset Until, int Count)> limits = new();
    private static string Token() => Convert.ToHexString(RandomNumberGenerator.GetBytes(32)).ToLowerInvariant();
    public bool Allow(string key, DateTimeOffset now, int maximum, TimeSpan period)
    {
        lock (gate)
        {
            if (limits.Count > 4096) limits.Clear();
            if (!limits.TryGetValue(key, out var l) || l.Until <= now) l = (now + period, 0);
            limits[key] = (l.Until, l.Count + 1);
            return l.Count < maximum;
        }
    }
    public object Start(string account, string name, DateTimeOffset now)
    {
        lock (gate)
        {
            foreach (var key in pending.Where(p => p.Value.Expires <= now).Select(p => p.Key).ToArray()) pending.Remove(key);
            if (pending.Count >= 32) throw new InvalidOperationException("Too many pending requests.");
            var p = new Pending { ID = Token(), Code = RandomNumberGenerator.GetInt32(100000, 1000000).ToString(),
                Account = account, Name = name, Expires = now.AddMinutes(3) };
            pending.Add(p.ID, p);
            return new { pairingID = p.ID, code = p.Code, expires = p.Expires };
        }
    }
    public object List(DateTimeOffset now)
    {
        lock (gate) return pending.Values.Where(p => p.Expires > now && p.Token is null)
            .Select(p => new { pairingID = p.ID, code = p.Code, name = p.Name, expires = p.Expires }).ToArray();
    }
    public bool Approve(string id, DateTimeOffset now, Store store)
    {
        lock (gate)
        {
            if (!pending.TryGetValue(id, out var p) || p.Expires <= now || p.Token is not null) return false;
            var token = Token();
            store.AddDevice(p.Account, p.Name, token, now);
            p.Token = token;
            return true;
        }
    }
    public object? Status(string id, DateTimeOffset now)
    {
        lock (gate)
        {
            if (!pending.TryGetValue(id, out var p) || p.Expires <= now) return null;
            if (p.Token is null) return new { status = "pending", token = (string?)null };
            pending.Remove(id);
            return new { status = "paired", token = p.Token };
        }
    }
    public void Reset() { lock (gate) pending.Clear(); }
}
public static class NetworkSafety
{
    public static bool Private(IPAddress? ip)
    {
        if (ip is null) return false;
        if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
        if (IPAddress.IsLoopback(ip)) return true;
        var b = ip.GetAddressBytes();
        if (b.Length == 4) return b[0] == 10 || (b[0] == 172 && b[1] is >= 16 and <= 31) ||
            (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254);
        return (b[0] & 0xfe) == 0xfc || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80);
    }
}
