using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace MapGuessCollector;

/// <summary>One picture record written by the Map Guess addon (MapGuessDB.shots).</summary>
public sealed record GeoShot(string Id, string? Stamp, long T, bool Removed, Dictionary<string, object?> Data);

/// <summary>Reads the Map Guess addon's saved data.</summary>
public static class MapGuessFiles
{
    public const string FileName = "MapGuess.lua";
    /// <summary>The saved file from before the rename (AzerothGeoGuesser), still read for its pictures.</summary>
    public const string OldFileName = "AzerothGeoGuesser.lua";

    /// <summary>Per account folder: the old file first, then the current one, so a picture in both
    /// is read last from the current file (see <see cref="Latest"/>).</summary>
    public static IEnumerable<string> FindFiles(string wowFolder) =>
        WowFiles.SavedVariablesFolders(wowFolder)
            .SelectMany(folder => new[] { Path.Combine(folder, OldFileName), Path.Combine(folder, FileName) })
            .Where(File.Exists);

    /// <summary>One record per picture: where a picture appears more than once, the last one read.</summary>
    public static List<GeoShot> Latest(IEnumerable<GeoShot> shots) =>
        shots.GroupBy(s => s.Id).Select(g => g.Last()).ToList();

    public static List<GeoShot> ReadShots(string text)
    {
        var vars = LuaReader.ReadAssignments(text);
        if (!(vars.TryGetValue("MapGuessDB", out var db) || vars.TryGetValue("AzerothGeoGuesserDB", out db)) || db is not LuaTable root) return new();
        if (!root.Fields.TryGetValue("shots", out var list) || list is not LuaTable shots) return new();

        var result = new List<GeoShot>();
        foreach (var item in shots.Items)
        {
            if (item is not LuaTable t || WowFiles.ToPlain(t) is not Dictionary<string, object?> data) continue;
            if (data.GetValueOrDefault("id") is not string id || string.IsNullOrWhiteSpace(id)) continue;
            var stamp = data.GetValueOrDefault("stamp") as string;
            var time = data.GetValueOrDefault("t") switch { long l => l, double d => (long)d, _ => 0L };
            var removed = data.GetValueOrDefault("removed") is true;
            result.Add(new GeoShot(id, stamp, time, removed, data));
        }
        return result;
    }
}

public sealed record CollectResult(int Added, int Waiting, int Removed, int Total)
{
    public string Message =>
        Added == 0 && Removed == 0 && Waiting == 0
            ? $"Picture library: {Total} pictures"
            : $"Picture library: {Added} added, {Removed} removed, {Waiting} waiting for a screenshot ({Total} in all)";
}

/// <summary>
/// The owner's growing picture library: pictures\ (game size), originals\ (untouched screenshots),
/// removed\ (taken out with /mg undo), and catalog.json (one record per picture, with its location).
/// </summary>
public sealed class PictureLibrary
{
    public const int Width = 1024;
    public const int Height = 576;
    public const long JpegQuality = 90;

    /// <summary>A screenshot's time may differ from the addon's by a second or two.</summary>
    public static readonly TimeSpan MatchWindow = TimeSpan.FromSeconds(10);

    private static readonly JsonSerializerOptions Json = new() { WriteIndented = true };

    public string Root { get; }
    public string PicturesFolder => Path.Combine(Root, "pictures");
    public string OriginalsFolder => Path.Combine(Root, "originals");
    public string RemovedFolder => Path.Combine(Root, "removed");
    public string CatalogFile => Path.Combine(Root, "catalog.json");

    public PictureLibrary(string root) => Root = root;

    public static string DefaultRoot =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "Map Guess Library");

    public JsonArray LoadCatalog()
    {
        if (!File.Exists(CatalogFile)) return new JsonArray();
        var node = JsonNode.Parse(File.ReadAllText(CatalogFile));
        return node?["pictures"] as JsonArray ?? new JsonArray();
    }

    /// <summary>
    /// The picture's own permanent record, pictures/<id>.json, next to the JPG: everything the addon saved
    /// (map spot, world position, heading...) so a picture keeps its answer even without the catalog.
    /// </summary>
    private bool TryWriteSidecar(JsonObject record)
    {
        try { WriteSidecar(record); return true; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            record.Remove("meta");
            Log.Write($"Picture {record["id"]}: could not write its data file: {ex.Message}");
            return false;
        }
    }

    private void WriteSidecar(JsonObject record)
    {
        var id = record["id"]?.GetValue<string>() ?? throw new IOException("picture has no id");
        var path = Path.Combine(PicturesFolder, SafeName(id) + ".json");
        record["meta"] = "pictures/" + Path.GetFileName(path);
        var temp = path + ".tmp";
        File.WriteAllText(temp, record.ToJsonString(Json));
        File.Move(temp, path, overwrite: true);
    }

    private void SaveCatalog(JsonArray pictures)
    {
        var doc = new JsonObject { ["schema"] = 1, ["pictures"] = pictures.DeepClone() };
        var temp = CatalogFile + ".tmp";
        File.WriteAllText(temp, doc.ToJsonString(Json));
        File.Move(temp, CatalogFile, overwrite: true); // never a half-written catalog
    }

    /// <summary>WoWScrnShot_121826_200608.jpg -> 2026-12-18 20:06:08 (the game's local time).</summary>
    public static DateTime? ParseStamp(string? stamp)
    {
        if (stamp == null) return null;
        return DateTime.TryParseExact(stamp, "MMddyy_HHmmss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var when)
            ? when
            : null;
    }

    public static DateTime? StampOfFile(string path)
    {
        var name = Path.GetFileNameWithoutExtension(path);
        const string prefix = "WoWScrnShot_";
        return name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ? ParseStamp(name[prefix.Length..]) : null;
    }

    /// <summary>The screenshot nearest the shot's time, within the window, that no other picture uses.</summary>
    public static string? FindScreenshot(GeoShot shot, IEnumerable<string> files, ISet<string> used)
    {
        var when = ParseStamp(shot.Stamp)
                   ?? (shot.T > 0 ? DateTimeOffset.FromUnixTimeSeconds(shot.T).LocalDateTime : null);
        if (when == null) return null;

        string? best = null;
        var bestGap = TimeSpan.MaxValue;
        foreach (var file in files)
        {
            if (used.Contains(Path.GetFileName(file))) continue;
            var stamp = StampOfFile(file);
            if (stamp == null) continue;
            var gap = (stamp.Value - when.Value).Duration();
            if (gap <= MatchWindow && gap < bestGap)
            {
                best = file;
                bestGap = gap;
            }
        }
        return best;
    }

    public static IEnumerable<string> Screenshots(string folder)
    {
        if (!Directory.Exists(folder)) return Array.Empty<string>();
        return Directory.EnumerateFiles(folder, "WoWScrnShot_*.*")
            .Where(f => f.EndsWith(".jpg", StringComparison.OrdinalIgnoreCase)
                        || f.EndsWith(".jpeg", StringComparison.OrdinalIgnoreCase)
                        || f.EndsWith(".png", StringComparison.OrdinalIgnoreCase));
    }

    /// <summary>Adds new shots, takes out removed ones. Safe to run any number of times.</summary>
    public CollectResult Collect(IEnumerable<GeoShot> shots, string screenshotsFolder)
    {
        Directory.CreateDirectory(PicturesFolder);
        Directory.CreateDirectory(OriginalsFolder);

        var catalog = LoadCatalog();
        var byId = new Dictionary<string, JsonObject>();
        var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var node in catalog.OfType<JsonObject>())
        {
            if (node["id"]?.GetValue<string>() is { } id) byId[id] = node;
            if (node["original"]?.GetValue<string>() is { } orig) used.Add(Path.GetFileName(orig));
        }

        var files = Screenshots(screenshotsFolder).ToList();
        int added = 0, waiting = 0, removed = 0;
        var changed = false;

        foreach (var shot in shots)
        {
            byId.TryGetValue(shot.Id, out var existing);

            if (shot.Removed)
            {
                if (existing != null && existing["removed"]?.GetValue<bool>() != true)
                {
                    MoveToRemoved(existing);
                    existing["removed"] = true;
                    existing["removedAt"] = DateTime.Now.ToString("s");
                    removed++;
                    changed = true;
                }
                continue;
            }
            if (existing != null)
            {
                // Taken out, then brought back in game with /mg keep: its files come back too.
                if (existing["removed"]?.GetValue<bool>() == true)
                {
                    MoveBackFromRemoved(existing);
                    existing.Remove("removed");
                    existing.Remove("removedAt");
                    existing["keptAt"] = DateTime.Now.ToString("s");
                    changed = true;
                }
                continue;
            }

            var screenshot = FindScreenshot(shot, files, used);
            if (screenshot == null)
            {
                waiting++;
                continue;
            }

            var originalName = Path.GetFileName(screenshot);
            var picture = Path.Combine(PicturesFolder, SafeName(shot.Id) + ".jpg");
            Size originalSize;
            try
            {
                File.Copy(screenshot, Path.Combine(OriginalsFolder, originalName), overwrite: true);
                originalSize = SaveGameSize(screenshot, picture);
            }
            catch (Exception ex) when (ex is IOException or ArgumentException or ExternalException or OutOfMemoryException or UnauthorizedAccessException)
            {
                Log.Write($"Picture {shot.Id}: could not convert {originalName}: {ex.Message}");
                waiting++;
                continue;
            }
            used.Add(originalName);

            var record = JsonSerializer.SerializeToNode(shot.Data) as JsonObject ?? new JsonObject();
            record["id"] = shot.Id;
            record["file"] = "pictures/" + Path.GetFileName(picture);
            record["original"] = "originals/" + originalName;
            record["addedAt"] = DateTime.Now.ToString("s");
            record["originalWidth"] = originalSize.Width;
            record["originalHeight"] = originalSize.Height;
            TryWriteSidecar(record);
            catalog.Add(record);
            byId[shot.Id] = record;
            added++;
            changed = true;
        }

        // Pictures filed before the sidecar existed get one now.
        foreach (var old in catalog.OfType<JsonObject>())
        {
            if (old["meta"] != null || old["removed"]?.GetValue<bool>() == true) continue;
            if (old["originalWidth"] == null && old["original"]?.GetValue<string>() is { } rel)
            {
                var file = Path.Combine(Root, rel.Replace('/', Path.DirectorySeparatorChar));
                try
                {
                    using var image = Image.FromFile(file);
                    old["originalWidth"] = image.Width;
                    old["originalHeight"] = image.Height;
                }
                catch (Exception ex) when (ex is IOException or ArgumentException or ExternalException or OutOfMemoryException) { }
            }
            if (TryWriteSidecar(old)) changed = true;
        }

        if (changed) SaveCatalog(catalog);
        var total = catalog.OfType<JsonObject>().Count(n => n["removed"]?.GetValue<bool>() != true);
        return new CollectResult(added, waiting, removed, total);
    }

    private void MoveToRemoved(JsonObject record)
    {
        Directory.CreateDirectory(RemovedFolder);
        foreach (var key in new[] { "file", "original", "meta" })
        {
            if (record[key]?.GetValue<string>() is not { } rel) continue;
            var from = Path.Combine(Root, rel.Replace('/', Path.DirectorySeparatorChar));
            if (File.Exists(from)) File.Move(from, Path.Combine(RemovedFolder, Path.GetFileName(from)), overwrite: true);
        }
    }

    private void MoveBackFromRemoved(JsonObject record)
    {
        foreach (var key in new[] { "file", "original", "meta" })
        {
            if (record[key]?.GetValue<string>() is not { } rel) continue;
            var to = Path.Combine(Root, rel.Replace('/', Path.DirectorySeparatorChar));
            var from = Path.Combine(RemovedFolder, Path.GetFileName(to));
            if (File.Exists(from) && !File.Exists(to))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(to)!);
                File.Move(from, to);
            }
        }
    }

    private static string SafeName(string id)
    {
        var bad = Path.GetInvalidFileNameChars();
        return new string(id.Select(c => bad.Contains(c) || c == ' ' ? '_' : c).ToArray());
    }

    /// <summary>The centre 16:9 of the screenshot, scaled to 1024x576, as a high-quality JPG.</summary>
    public static Size SaveGameSize(string source, string destination)
    {
        using var image = Image.FromFile(source);
        var originalSize = image.Size;
        var crop = CenterCrop(image.Width, image.Height);
        using var bmp = new Bitmap(Width, Height);
        using (var g = Graphics.FromImage(bmp))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.CompositingQuality = CompositingQuality.HighQuality;
            g.DrawImage(image, new Rectangle(0, 0, Width, Height), crop, GraphicsUnit.Pixel);
        }
        var jpeg = ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid);
        using var options = new EncoderParameters(1);
        options.Param[0] = new EncoderParameter(Encoder.Quality, JpegQuality);
        var temp = destination + ".tmp";
        bmp.Save(temp, jpeg, options);
        File.Move(temp, destination, overwrite: true);
        return originalSize;
    }

    /// <summary>The largest 16:9 rectangle in the middle of a picture of this size.</summary>
    public static Rectangle CenterCrop(int width, int height)
    {
        var target = (double)Width / Height;
        if ((double)width / height > target)
        {
            var w = (int)Math.Round(height * target);
            return new Rectangle((width - w) / 2, 0, w, height);
        }
        var h = (int)Math.Round(width / target);
        return new Rectangle(0, (height - h) / 2, width, h);
    }
}
