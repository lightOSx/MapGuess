using System.Diagnostics;
using System.Drawing.Drawing2D;
using Microsoft.Win32;

namespace AzerothGeoGuesserCollector;

/// <summary>
/// Lives in the notification area. When the game saves AzerothGeoGuesser.lua (after /reload or
/// logout), it files every new picture in the library. Owner's tool; standalone from Herald.
/// </summary>
public sealed class TrayApp : ApplicationContext
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunValue = "AzerothGeoGuesserCollector";
    private static readonly TimeSpan Debounce = TimeSpan.FromSeconds(3);
    private static readonly TimeSpan RetryEvery = TimeSpan.FromMinutes(10);

    private readonly NotifyIcon _icon;
    private readonly ToolStripMenuItem _status;
    private readonly ToolStripMenuItem _startWithWindows;
    private readonly List<FileSystemWatcher> _watchers = new();
    private readonly System.Windows.Forms.Timer _retry;
    private readonly SynchronizationContext _ui;
    private System.Threading.Timer? _debounce;
    private Settings _settings = Settings.Load();
    private int _watchedFolders;
    private bool _collecting;

    public TrayApp()
    {
        _ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();

        _status = new ToolStripMenuItem("Starting...") { Enabled = false };
        _startWithWindows = new ToolStripMenuItem("Start with Windows", null, (_, _) => ToggleStartWithWindows())
        {
            Checked = IsStartWithWindows(),
        };

        var menu = new ContextMenuStrip();
        menu.Items.Add(new ToolStripMenuItem("AzerothGeoGuesser collector") { Enabled = false, Font = new Font(menu.Font, FontStyle.Bold) });
        menu.Items.Add(_status);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Collect now", null, (_, _) => _ = CollectAsync());
        menu.Items.Add("Open picture library", null, (_, _) => OpenLibrary());
        menu.Items.Add("Choose WoW folder...", null, (_, _) => ChooseWowFolder());
        menu.Items.Add("Choose library folder...", null, (_, _) => ChooseLibraryFolder());
        menu.Items.Add(_startWithWindows);
        menu.Items.Add("Open log", null, (_, _) => OpenLog());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit", null, (_, _) => Quit());

        _icon = new NotifyIcon
        {
            Icon = MakeIcon(),
            Text = "AzerothGeoGuesser collector",
            ContextMenuStrip = menu,
            Visible = true,
        };
        _icon.DoubleClick += (_, _) => OpenLibrary();

        _retry = new System.Windows.Forms.Timer { Interval = (int)RetryEvery.TotalMilliseconds };
        _retry.Tick += (_, _) => _ = CollectAsync();
        _retry.Start();

        Log.Write("Started");
        if (string.IsNullOrWhiteSpace(WowFiles.NormalizeWowFolder(_settings.WowFolder)))
        {
            var found = WowFiles.DetectWowFolder();
            if (found != null)
            {
                _settings.WowFolder = found;
                _settings.Save();
            }
        }
        if (string.IsNullOrWhiteSpace(_settings.WowFolder))
        {
            SetStatus("Choose your WoW folder (right-click)");
        }
        else
        {
            StartWatching();
            _ = CollectAsync();
        }
    }

    private void StartWatching()
    {
        foreach (var w in _watchers) w.Dispose();
        _watchers.Clear();
        _watchedFolders = 0;
        if (string.IsNullOrWhiteSpace(_settings.WowFolder)) return;

        foreach (var folder in WowFiles.SavedVariablesFolders(_settings.WowFolder))
        {
            _watchedFolders++;
            var watcher = new FileSystemWatcher(folder, GeoGuesserFiles.FileName)
            {
                NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.Size,
                EnableRaisingEvents = true,
            };
            watcher.Changed += (_, _) => Soon();
            watcher.Created += (_, _) => Soon();
            watcher.Renamed += (_, _) => Soon();
            _watchers.Add(watcher);
        }
        Log.Write($"Watching {_watchedFolders} account folder(s) in {_settings.WowFolder}");
    }

    // The game writes the file in several steps; wait until it settles.
    private void Soon()
    {
        _debounce?.Dispose();
        _debounce = new System.Threading.Timer(_ => _ui.Post(_ => _ = CollectAsync(), null), null, Debounce, Timeout.InfiniteTimeSpan);
    }

    private async Task CollectAsync()
    {
        if (_collecting || string.IsNullOrWhiteSpace(_settings.WowFolder)) return;

        // A new account folder appears the first time someone plays on it.
        if (WowFiles.SavedVariablesFolders(_settings.WowFolder).Count() != _watchedFolders) StartWatching();

        var files = GeoGuesserFiles.FindFiles(_settings.WowFolder).ToList();
        if (files.Count == 0)
        {
            SetStatus("Waiting for the first picture (/agg snap, then /reload)");
            return;
        }

        _collecting = true;
        try
        {
            var wow = _settings.WowFolder;
            var root = _settings.LibraryRoot;
            var result = await Task.Run(() =>
            {
                var shots = files.SelectMany(f => GeoGuesserFiles.ReadShots(WowFiles.ReadShared(f))).ToList();
                return new PictureLibrary(root).Collect(shots, Path.Combine(wow, "Screenshots"));
            });
            if (result.Added > 0 || result.Removed > 0 || result.Waiting > 0) Log.Write(result.Message);
            SetStatus(result.Message);
            if (result.Added > 0)
            {
                _icon.ShowBalloonTip(5000, "AzerothGeoGuesser",
                    result.Added == 1 ? "1 new picture added to your library." : $"{result.Added} new pictures added to your library.",
                    ToolTipIcon.Info);
            }
        }
        catch (Exception ex)
        {
            Log.Write("Collect failed: " + ex.Message);
            SetStatus("Error, see the log");
        }
        finally
        {
            _collecting = false;
        }
    }

    private void SetStatus(string text)
    {
        _status.Text = text;
        var tip = "AzerothGeoGuesser: " + text;
        _icon.Text = tip.Length > 127 ? tip[..127] : tip;
    }

    private void ChooseWowFolder()
    {
        using var dialog = new FolderBrowserDialog
        {
            Description = "Choose your World of Warcraft folder (the one that holds _forever_).",
            UseDescriptionForTitle = true,
        };
        if (dialog.ShowDialog() != DialogResult.OK) return;
        var folder = WowFiles.NormalizeWowFolder(dialog.SelectedPath);
        if (folder == null)
        {
            MessageBox.Show("That doesn't look like a World of Warcraft folder: no _forever_\\WTF inside.",
                "AzerothGeoGuesser collector", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }
        _settings.WowFolder = folder;
        _settings.Save();
        StartWatching();
        _ = CollectAsync();
    }

    private void ChooseLibraryFolder()
    {
        using var dialog = new FolderBrowserDialog
        {
            Description = "Choose where your picture library lives.",
            UseDescriptionForTitle = true,
            InitialDirectory = _settings.LibraryRoot,
        };
        if (dialog.ShowDialog() != DialogResult.OK) return;
        _settings.LibraryFolder = dialog.SelectedPath;
        _settings.Save();
        Log.Write("Library folder: " + dialog.SelectedPath);
        _ = CollectAsync();
    }

    private void OpenLibrary()
    {
        var root = _settings.LibraryRoot;
        Directory.CreateDirectory(root);
        Process.Start(new ProcessStartInfo(root) { UseShellExecute = true });
    }

    private static bool IsStartWithWindows()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        return key?.GetValue(RunValue) is string;
    }

    private void ToggleStartWithWindows()
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey);
        if (IsStartWithWindows()) key.DeleteValue(RunValue, false);
        else key.SetValue(RunValue, $"\"{Environment.ProcessPath}\"");
        _startWithWindows.Checked = IsStartWithWindows();
    }

    private static void OpenLog()
    {
        if (!File.Exists(AppFolders.LogFile)) Log.Write("Log opened");
        Process.Start(new ProcessStartInfo(AppFolders.LogFile) { UseShellExecute = true });
    }

    private void Quit()
    {
        Log.Write("Quit");
        _icon.Visible = false;
        foreach (var w in _watchers) w.Dispose();
        _retry.Dispose();
        _debounce?.Dispose();
        ExitThread();
    }

    // A small compass-like disc: teal rim, parchment face, gold needle. Drawn here, no image files.
    private static Icon MakeIcon()
    {
        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);
            using var rim = new SolidBrush(Color.FromArgb(255, 30, 90, 100));
            using var face = new SolidBrush(Color.FromArgb(255, 240, 225, 190));
            using var needle = new SolidBrush(Color.FromArgb(255, 210, 150, 30));
            g.FillEllipse(rim, 1, 1, 30, 30);
            g.FillEllipse(face, 4, 4, 24, 24);
            g.FillPolygon(needle, new[] { new Point(16, 5), new Point(20, 16), new Point(16, 27), new Point(12, 16) });
        }
        return Icon.FromHandle(bmp.GetHicon());
    }
}
