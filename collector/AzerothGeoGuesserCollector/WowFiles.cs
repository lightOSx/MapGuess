namespace AzerothGeoGuesserCollector;

/// <summary>Finds World of Warcraft: Forever and reads the files the game writes for addons.</summary>
public static class WowFiles
{
    /// <summary>Places World of Warcraft: Forever is usually installed.</summary>
    public static string? DetectWowFolder()
    {
        var roots = new List<string>
        {
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
        };
        foreach (var drive in DriveInfo.GetDrives())
        {
            if (drive.DriveType == DriveType.Fixed && drive.IsReady)
            {
                roots.Add(drive.RootDirectory.FullName);
                roots.Add(Path.Combine(drive.RootDirectory.FullName, "Games"));
            }
        }
        foreach (var root in roots.Where(r => !string.IsNullOrEmpty(r)).Distinct())
        {
            var candidate = NormalizeWowFolder(Path.Combine(root, "World of Warcraft"));
            if (candidate != null) return candidate;
        }
        return null;
    }

    /// <summary>
    /// Accepts the World of Warcraft folder or its _forever_ folder, and returns the folder
    /// that holds WTF, or null if neither looks right.
    /// </summary>
    public static string? NormalizeWowFolder(string? path)
    {
        if (string.IsNullOrWhiteSpace(path) || !Directory.Exists(path)) return null;
        var forever = Path.Combine(path, "_forever_");
        if (Directory.Exists(Path.Combine(forever, "WTF"))) return forever;
        if (Directory.Exists(Path.Combine(path, "WTF"))) return path;
        return null;
    }

    /// <summary>Every account's SavedVariables folder.</summary>
    public static IEnumerable<string> SavedVariablesFolders(string wowFolder)
    {
        var accounts = Path.Combine(wowFolder, "WTF", "Account");
        if (!Directory.Exists(accounts)) yield break;
        foreach (var account in Directory.EnumerateDirectories(accounts))
        {
            var sv = Path.Combine(account, "SavedVariables");
            if (Directory.Exists(sv)) yield return sv;
        }
    }

    /// <summary>Reads the text even while the game is writing it, retrying briefly.</summary>
    public static string ReadShared(string file)
    {
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                using var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                using var reader = new StreamReader(stream, System.Text.Encoding.UTF8);
                return reader.ReadToEnd();
            }
            catch (IOException) when (attempt < 5)
            {
                Thread.Sleep(400);
            }
        }
    }

    /// <summary>Turns a Lua table into a list (if it only has items) or a dictionary.</summary>
    public static object? ToPlain(object? value)
    {
        if (value is not LuaTable t) return value is double d && (double.IsNaN(d) || double.IsInfinity(d)) ? null : value;
        if (t.Fields.Count == 0) return t.Items.Select(ToPlain).ToList();
        var dict = new Dictionary<string, object?>();
        for (var i = 0; i < t.Items.Count; i++) dict[(i + 1).ToString()] = ToPlain(t.Items[i]);
        foreach (var (k, v) in t.Fields) dict[k] = ToPlain(v);
        return dict;
    }
}
