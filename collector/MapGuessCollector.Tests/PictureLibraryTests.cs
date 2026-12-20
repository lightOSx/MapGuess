using System.Drawing;
using System.Text.Json.Nodes;
using MapGuessCollector;

namespace MapGuessCollector.Tests;

[TestClass]
public sealed class PictureLibraryTests
{
    // In the shape MapGuess.lua writes (MapGuessDB.shots), with values from the GuessProbe run on 2026-12-18.
    private static string GeoFile(params string[] shots) => $$"""

MapGuessDB = {
["schema"] = 1,
["seq"] = {{shots.Length}},
["shots"] = {
{{string.Join("\n", shots)}}
},
}
""";

    private static string Shot(int seq, string stamp, bool removed = false) => $$"""
{
["zone"] = "Riverglades",
["subzone"] = "Powderfuse Port",
["mapID"] = 2548,
["x"] = 0.77391,
["y"] = 0.52551,
["facing"] = 4.0712,
["continentID"] = 1415,
["continent"] = "Eastern Kingdoms",
["worldX"] = -8165.7,
["worldY"] = -5645.3,
["mapChain"] = {
{
["id"] = 2548,
["name"] = "Riverglades",
["type"] = 3,
},
{
["id"] = 1415,
["name"] = "Eastern Kingdoms",
["type"] = 2,
},
},
["char"] = "Aldric Stormheart",
["t"] = 1797642368,
["stamp"] = "{{stamp}}",
["seq"] = {{seq}},
["id"] = "AldricStormheart-1797642368-{{seq}}",
{{(removed ? "[\"removed\"] = true," : "")}}
},
""";

    private string _dir = "";
    private string Screens => Path.Combine(_dir, "Screenshots");
    private PictureLibrary Library => new(Path.Combine(_dir, "Library"));

    [TestInitialize]
    public void Setup()
    {
        _dir = Path.Combine(Path.GetTempPath(), "mapguess-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(Screens);
    }

    [TestCleanup]
    public void Cleanup()
    {
        try { Directory.Delete(_dir, recursive: true); } catch { }
    }

    private string MakeScreenshot(string stamp, int width = 1920, int height = 1080)
    {
        var path = Path.Combine(Screens, $"WoWScrnShot_{stamp}.jpg");
        using var bmp = new Bitmap(width, height);
        using (var g = Graphics.FromImage(bmp)) g.Clear(Color.SaddleBrown);
        bmp.Save(path, System.Drawing.Imaging.ImageFormat.Jpeg);
        return path;
    }

    private List<GeoShot> Shots(params string[] shots) => MapGuessFiles.ReadShots(GeoFile(shots));

    [TestMethod]
    public void IgnoresTheGamesOwnSavedData()
    {
        // Since 0.2.0 the same file also holds the game's rounds and seen pictures.
        var file = GeoFile(Shot(1, "121826_200608")).Replace("[\"schema\"] = 1,", """
            ["schema"] = 1,
            ["game"] = {
            ["seen"] = { ["1797699551"] = 1797800000, ["1797699583"] = 1797800100, },
            ["rounds"] = { { ["t"] = 1797800200, ["total"] = 3120, ["pictures"] = 5, }, },
            ["best"] = 3120, ["played"] = 1,
            },
            """);
        var shots = MapGuessFiles.ReadShots(file);
        Assert.HasCount(1, shots);
        Assert.AreEqual("AldricStormheart-1797642368-1", shots[0].Id);
    }

    [TestMethod]
    public void ReadsShotsWithTheirLocation()
    {
        var shots = Shots(Shot(1, "121826_200608"), Shot(2, "121826_200700", removed: true));
        Assert.HasCount(2, shots);
        Assert.AreEqual("AldricStormheart-1797642368-1", shots[0].Id);
        Assert.AreEqual("121826_200608", shots[0].Stamp);
        Assert.IsFalse(shots[0].Removed);
        Assert.IsTrue(shots[1].Removed);
        Assert.AreEqual("Powderfuse Port", shots[0].Data["subzone"]);
        Assert.AreEqual(2548L, shots[0].Data["mapID"]);
        Assert.AreEqual(1797642368L, shots[0].T);
        Assert.IsInstanceOfType<List<object?>>(shots[0].Data["mapChain"]);
    }

    [TestMethod]
    public void MatchesTheNearestScreenshotWithinTheWindow()
    {
        // The game's file was a second later than the addon's clock in the real test.
        var files = new[] { "WoWScrnShot_121826_200609.jpg", "WoWScrnShot_121826_200615.jpg", "WoWScrnShot_121826_195856.jpg" };
        var shot = Shots(Shot(1, "121826_200608"))[0];
        var used = new HashSet<string>();
        Assert.AreEqual("WoWScrnShot_121826_200609.jpg", PictureLibrary.FindScreenshot(shot, files, used));

        used.Add("WoWScrnShot_121826_200609.jpg");
        Assert.AreEqual("WoWScrnShot_121826_200615.jpg", PictureLibrary.FindScreenshot(shot, files, used));

        used.Add("WoWScrnShot_121826_200615.jpg");
        Assert.IsNull(PictureLibrary.FindScreenshot(shot, files, used), "a screenshot 7 minutes away is not this picture");
    }

    [TestMethod]
    public void WithoutAStampTheShotTimeIsUsed()
    {
        var local = DateTimeOffset.FromUnixTimeSeconds(1797642368).LocalDateTime.AddSeconds(2);
        var file = $"WoWScrnShot_{local:MMddyy_HHmmss}.jpg";
        var shot = Shots(Shot(1, "121826_200608").Replace("[\"stamp\"] = \"121826_200608\",", ""))[0];
        Assert.IsNull(shot.Stamp);
        Assert.AreEqual(file, PictureLibrary.FindScreenshot(shot, new[] { file }, new HashSet<string>()));
    }

    [TestMethod]
    public void CollectsAPictureAtGameSizeAndKeepsTheOriginal()
    {
        MakeScreenshot("121826_200609");
        var result = Library.Collect(Shots(Shot(1, "121826_200608")), Screens);
        Assert.AreEqual(1, result.Added);
        Assert.AreEqual(1, result.Total);

        var picture = Path.Combine(Library.PicturesFolder, "AldricStormheart-1797642368-1.jpg");
        using (var img = Image.FromFile(picture))
        {
            Assert.AreEqual(1024, img.Width);
            Assert.AreEqual(576, img.Height);
        }
        Assert.IsTrue(File.Exists(Path.Combine(Library.OriginalsFolder, "WoWScrnShot_121826_200609.jpg")));

        var entry = (JsonObject)Library.LoadCatalog()[0]!;
        Assert.AreEqual("Powderfuse Port", entry["subzone"]!.GetValue<string>());
        Assert.AreEqual(2548, entry["mapID"]!.GetValue<double>());
        Assert.AreEqual("pictures/AldricStormheart-1797642368-1.jpg", entry["file"]!.GetValue<string>());
        Assert.AreEqual("originals/WoWScrnShot_121826_200609.jpg", entry["original"]!.GetValue<string>());
    }

    [TestMethod]
    public void EachPictureKeepsItsOwnDataFile()
    {
        MakeScreenshot("121826_200608", 2560, 1440);
        Library.Collect(Shots(Shot(1, "121826_200608")), Screens);

        var meta = Path.Combine(_dir, "Library", "pictures", "AldricStormheart-1797642368-1.json");
        Assert.IsTrue(File.Exists(meta));
        var data = JsonNode.Parse(File.ReadAllText(meta))!;
        Assert.AreEqual(2548, data["mapID"]!.GetValue<int>());
        Assert.AreEqual(-8165.7, data["worldX"]!.GetValue<double>(), 0.001);
        Assert.AreEqual(4.0712, data["facing"]!.GetValue<double>(), 0.0001);
        Assert.AreEqual("Riverglades", data["mapChain"]![0]!["name"]!.GetValue<string>());
        Assert.AreEqual(2560, data["originalWidth"]!.GetValue<int>());
        Assert.AreEqual(1440, data["originalHeight"]!.GetValue<int>());
        Assert.AreEqual("pictures/AldricStormheart-1797642368-1.json", data["meta"]!.GetValue<string>());

        // Undo moves the data file with the picture.
        Library.Collect(Shots(Shot(1, "121826_200608", removed: true)), Screens);
        Assert.IsFalse(File.Exists(meta));
        Assert.IsTrue(File.Exists(Path.Combine(_dir, "Library", "removed", "AldricStormheart-1797642368-1.json")));
    }

    [TestMethod]
    public void RunningAgainAddsNothingTwice()
    {
        MakeScreenshot("121826_200608");
        var shots = Shots(Shot(1, "121826_200608"));
        Library.Collect(shots, Screens);
        var again = Library.Collect(shots, Screens);
        Assert.AreEqual(0, again.Added);
        Assert.AreEqual(1, again.Total);
        Assert.HasCount(1, Library.LoadCatalog());
    }

    [TestMethod]
    public void TwoQuickShotsGetTheirOwnScreenshots()
    {
        MakeScreenshot("121826_200608");
        MakeScreenshot("121826_200611");
        var result = Library.Collect(Shots(Shot(1, "121826_200608"), Shot(2, "121826_200611")), Screens);
        Assert.AreEqual(2, result.Added);
        var originals = Library.LoadCatalog().Select(n => n!["original"]!.GetValue<string>()).ToHashSet();
        Assert.HasCount(2, originals);
    }

    [TestMethod]
    public void WaitsForAMissingScreenshotThenAddsIt()
    {
        var shots = Shots(Shot(1, "121826_200608"));
        var first = Library.Collect(shots, Screens);
        Assert.AreEqual(0, first.Added);
        Assert.AreEqual(1, first.Waiting);

        MakeScreenshot("121826_200608");
        Assert.AreEqual(1, Library.Collect(shots, Screens).Added);
    }

    [TestMethod]
    public void UndoTakesAPictureOutButKeepsIt()
    {
        MakeScreenshot("121826_200608");
        Library.Collect(Shots(Shot(1, "121826_200608")), Screens);

        var result = Library.Collect(Shots(Shot(1, "121826_200608", removed: true)), Screens);
        Assert.AreEqual(1, result.Removed);
        Assert.AreEqual(0, result.Total);
        Assert.IsFalse(File.Exists(Path.Combine(Library.PicturesFolder, "AldricStormheart-1797642368-1.jpg")));
        Assert.IsTrue(File.Exists(Path.Combine(Library.RemovedFolder, "AldricStormheart-1797642368-1.jpg")));
        Assert.IsTrue(Library.LoadCatalog()[0]!["removed"]!.GetValue<bool>());

        Assert.AreEqual(0, Library.Collect(Shots(Shot(1, "121826_200608", removed: true)), Screens).Removed);
    }

    [TestMethod]
    public void ReadsTheSavedFileFromBeforeTheRename()
    {
        var text = GeoFile(Shot(1, "121826_200608")).Replace("MapGuessDB", "AzerothGeoGuesserDB");
        Assert.HasCount(1, MapGuessFiles.ReadShots(text));
    }

    [TestMethod]
    public void TheCurrentFileWinsOverTheOldOne()
    {
        var old = MapGuessFiles.ReadShots(GeoFile(Shot(1, "121826_200608")));
        var current = MapGuessFiles.ReadShots(GeoFile(Shot(1, "121826_200608", removed: true)));
        var shots = MapGuessFiles.Latest(old.Concat(current));
        Assert.HasCount(1, shots);
        Assert.IsTrue(shots[0].Removed);
    }

    [TestMethod]
    public void KeepBringsARemovedPictureBack()
    {
        MakeScreenshot("121826_200608");
        Library.Collect(Shots(Shot(1, "121826_200608")), Screens);
        Library.Collect(Shots(Shot(1, "121826_200608", removed: true)), Screens);

        var result = Library.Collect(Shots(Shot(1, "121826_200608")), Screens);
        Assert.AreEqual(1, result.Total);
        Assert.AreEqual(0, result.Added);
        Assert.IsTrue(File.Exists(Path.Combine(Library.PicturesFolder, "AldricStormheart-1797642368-1.jpg")));
        Assert.IsFalse(File.Exists(Path.Combine(Library.RemovedFolder, "AldricStormheart-1797642368-1.jpg")));
        Assert.IsNull(Library.LoadCatalog()[0]!["removed"]);
    }

    [TestMethod]
    public void AShotRemovedBeforeCollectingIsNeverAdded()
    {
        MakeScreenshot("121826_200608");
        var result = Library.Collect(Shots(Shot(1, "121826_200608", removed: true)), Screens);
        Assert.AreEqual(0, result.Added);
        Assert.AreEqual(0, result.Waiting);
    }

    [TestMethod]
    public void OtherScreenSizesAreCroppedFromTheMiddle()
    {
        Assert.AreEqual(new Rectangle(0, 0, 1920, 1080), PictureLibrary.CenterCrop(1920, 1080));
        Assert.AreEqual(new Rectangle(0, 60, 1920, 1080), PictureLibrary.CenterCrop(1920, 1200)); // 16:10
        Assert.AreEqual(new Rectangle(440, 0, 2560, 1440), PictureLibrary.CenterCrop(3440, 1440)); // ultrawide

        MakeScreenshot("121826_200608", 3440, 1440);
        Assert.AreEqual(1, Library.Collect(Shots(Shot(1, "121826_200608")), Screens).Added);
    }

    [TestMethod]
    public void AnUnreadableScreenshotWaitsInsteadOfFailing()
    {
        File.WriteAllText(Path.Combine(Screens, "WoWScrnShot_121826_200608.jpg"), "not a picture");
        var result = Library.Collect(Shots(Shot(1, "121826_200608")), Screens);
        Assert.AreEqual(0, result.Added);
        Assert.AreEqual(1, result.Waiting);
    }
}
