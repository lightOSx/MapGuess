namespace AzerothGeoGuesserCollector;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        // One copy at a time: two would race over the same library.
        using var single = new Mutex(true, @"Local\AzerothGeoGuesserCollector", out var first);
        if (!first) return;

        ApplicationConfiguration.Initialize();
        Application.Run(new TrayApp());
    }
}
