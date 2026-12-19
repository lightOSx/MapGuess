using System.Text.Json;

namespace AzerothGeoGuesserCollector;

/// <summary>Where the collector keeps its own files: %AppData%\AzerothGeoGuesserCollector.</summary>
public static class AppFolders
{
    public static string Root
    {
        get
        {
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "AzerothGeoGuesserCollector");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }

    public static string SettingsFile => Path.Combine(Root, "settings.json");
    public static string LogFile => Path.Combine(Root, "log.txt");
}

public static class Log
{
    private static readonly object Gate = new();

    public static void Write(string message)
    {
        lock (Gate)
        {
            try
            {
                var file = AppFolders.LogFile;
                if (File.Exists(file) && new FileInfo(file).Length > 1_000_000)
                {
                    File.Move(file, file + ".old", overwrite: true);
                }
                File.AppendAllText(file, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss}  {message}{Environment.NewLine}");
            }
            catch
            {
                // Logging must never take the app down.
            }
        }
    }
}

public sealed class Settings
{
    public string WowFolder { get; set; } = "";

    /// <summary>Empty means Documents\AzerothGeoGuesser Library.</summary>
    public string LibraryFolder { get; set; } = "";

    [System.Text.Json.Serialization.JsonIgnore]
    public string LibraryRoot => string.IsNullOrWhiteSpace(LibraryFolder) ? PictureLibrary.DefaultRoot : LibraryFolder;

    private static readonly JsonSerializerOptions Json = new() { WriteIndented = true };

    public static Settings Load()
    {
        try
        {
            if (File.Exists(AppFolders.SettingsFile))
            {
                return JsonSerializer.Deserialize<Settings>(File.ReadAllText(AppFolders.SettingsFile)) ?? new Settings();
            }
        }
        catch (Exception ex)
        {
            Log.Write("Could not read settings: " + ex.Message);
        }
        return new Settings();
    }

    public void Save() => File.WriteAllText(AppFolders.SettingsFile, JsonSerializer.Serialize(this, Json));
}
