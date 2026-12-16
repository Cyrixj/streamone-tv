using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using System.Buffers.Binary;

namespace StreamOneTV.PlaylistManager;

public sealed record Category(string Kind, string Id, string Name, int? Count = null);
public sealed record CatalogItem(string Id, string Name, string? CategoryID);
public sealed record CategoryRule(bool Visible, string? Name = null, int? Order = null);
public sealed record ItemRule(bool? Visible = null, string? Name = null, int? Order = null,
    string? GroupID = null, bool? Favorite = null, string? LogoPNG = null);
public sealed record CustomGroup(string ID, string Name, int Order);
public sealed class PlaylistRules
{
    public int Format { get; set; } = 1;
    public int Version { get; set; }
    public bool FullLibrary { get; set; } = true;
    public string NewCategoryPolicy { get; set; } = "review";
    public Dictionary<string, CategoryRule> Categories { get; set; } = new();
    public Dictionary<string, ItemRule> Items { get; set; } = new();
    public List<CustomGroup> Groups { get; set; } = new();
}

public static class RulesValidation
{
    public static readonly string[] Kinds = ["live", "movies", "series"];
    private static readonly Regex IdPattern = new(@"^[a-zA-Z0-9_.-]{1,128}$", RegexOptions.CultureInvariant);
    public static bool Id(string? id) => id is not null && IdPattern.IsMatch(id);
    public static bool Key(string? key)
    {
        if (key is null) return false;
        var parts = key.Split(':', 2);
        return parts.Length == 2 && Kinds.Contains(parts[0]) && Id(parts[1]);
    }
    public static bool Name(string? value) => value is { Length: > 0 and <= 256 } && !value.Any(char.IsControl);
    private static bool Logo(string? value)
    {
        if (value is null) return true;
        if (value.Length > 270000) return false;
        try
        {
            var bytes = Convert.FromBase64String(value);
            return bytes.Length is >= 24 and <= 200000 &&
                bytes.AsSpan(0, 8).SequenceEqual(new byte[] { 137, 80, 78, 71, 13, 10, 26, 10 }) &&
                bytes.AsSpan(12, 4).SequenceEqual("IHDR"u8) &&
                BinaryPrimitives.ReadUInt32BigEndian(bytes.AsSpan(16, 4)) is > 0 and <= 256 &&
                BinaryPrimitives.ReadUInt32BigEndian(bytes.AsSpan(20, 4)) is > 0 and <= 256;
        }
        catch (FormatException) { return false; }
    }
    public static string? Check(PlaylistRules? r)
    {
        if (r is null || r.Format != 1 || r.Version < 0 || !new[] { "enable", "hide", "review" }.Contains(r.NewCategoryPolicy))
            return "Unsupported format or visibility policy.";
        if (r.Categories is null || r.Items is null || r.Groups is null ||
            r.Categories.Count > 10000 || r.Items.Count > 300000 || r.Groups.Count > 1000)
            return "Configuration exceeds the supported limits.";
        if (r.Groups.Any(g => g is null || !Id(g.ID) || !Name(g.Name) || g.Order < 0) ||
            r.Groups.Select(g => g.ID).Distinct().Count() != r.Groups.Count) return "Invalid custom groups.";
        var groups = r.Groups.Select(g => g.ID).ToHashSet();
        if (r.Categories.Any(p => !Key(p.Key) || p.Value is null ||
            (p.Value.Name is not null && !Name(p.Value.Name)) || p.Value.Order < 0))
            return "Invalid category rules.";
        if (r.Items.Values.Count(i => i?.LogoPNG is not null) > 100 ||
            r.Items.Any(p => !Key(p.Key) || p.Value is null || !Logo(p.Value.LogoPNG) ||
            (p.Value.Name is not null && !Name(p.Value.Name)) || p.Value.Order < 0 ||
            (p.Value.LogoPNG is not null && !p.Key.StartsWith("live:", StringComparison.Ordinal)) ||
            (p.Value.GroupID is not null && (!p.Key.StartsWith("live:", StringComparison.Ordinal) || !groups.Contains(p.Value.GroupID)))))
            return "Invalid item rules.";
        return null;
    }
    public static bool Categories(IEnumerable<Category>? categories) =>
        categories is not null && categories.Count() <= 10000 && categories.All(c => c is not null &&
            Kinds.Contains(c.Kind) && Id(c.Id) && Name(c.Name) && (c.Count is null or >= 0));
    public static bool Items(string? kind, string? category, CatalogItem[]? items) =>
        Kinds.Contains(kind) && Id(category) && items is { Length: <= 150000 } &&
        items.All(i => i is not null && Id(i.Id) && Name(i.Name) && (i.CategoryID is null || Id(i.CategoryID))) &&
        items.Select(i => i.Id).Distinct().Count() == items.Length;
    public static bool Visible(PlaylistRules r, string kind, string category) =>
        r.FullLibrary || (r.Categories.TryGetValue(kind + ":" + category, out var c) ? c.Visible : r.NewCategoryPolicy == "enable");
}
public static class Wire
{
    public static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        MaxDepth = 24,
        PropertyNameCaseInsensitive = true
    };
}
public sealed record PairStart(string AccountID, string DeviceName);
public sealed record PairStatus(string PairingID);
public sealed record CatalogUpload(string Kind, string CategoryID, CatalogItem[] Items);
public sealed record SyncRequest(string AccountID, int AppliedVersion, Category[]? Categories = null,
    CatalogUpload? Catalog = null, string[]? Favorites = null, PlaylistRules? InitialRules = null);
public sealed record SaveRequest(int ExpectedVersion, PlaylistRules Rules);
public sealed record CatalogRequest(string Kind, string CategoryID);
public sealed record PairApproval(string PairingID);
public sealed record RevokeRequest(string DeviceID);
public sealed record BrowserLogin(string? Key);
