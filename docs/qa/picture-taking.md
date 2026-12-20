# Map Guess 0.1.0 and the picture library: QA checklist

The owner's picture collecting tool for the guessing game. Map Guess takes the picture and records the spot; the Map Guess collector (its own tray app) files each picture in the library (Documents\Map Guess Library) after /reload or logout.

Setup: full game restart the first time (new addon folder). Start `collector\publish\MapGuessCollector.exe` (a compass icon appears in the tray). It finds the WoW folder itself.

## Taking pictures
- [ ] `/mg` prints the count and help.
- [ ] Key Bindings > AddOns shows **Map Guess: Take a picture**; bind a key and use it.
- [ ] `/mg snap`: camera goes to first person, names and nameplates vanish, interface hides, screenshot, then everything comes back (camera distance too). Chat: "Picture #1 saved: <subzone>, <zone>".
- [ ] The screenshot in `_forever_\Screenshots` is first person, no names, no interface.
- [ ] Your own screenshot settings come back (format and quality), and names over heads are back.
- [ ] In combat: "Not in combat." Start combat during the zoom: "No picture taken: combat started", and everything comes back.
- [ ] While dead: "Not while dead."
- [ ] With a target: "Clear your target first (Esc)...". With the cursor over a creature: "Move your cursor off <name>...". The picture never shows a name label or selection circle.
- [ ] `/mg list` shows the last 5; `/mg undo` drops the last one. `/mg remove 2` drops picture #2; `/mg remove 99`: "No picture #99".
- [ ] `/mg keep 2` brings #2 back; after /reload the collector moves its files back from removed\ into pictures\.
- [ ] Near a guard or quest giver: no green NPC names, no quest circles at their feet.

## Collecting
- [ ] `/reload`. Within a few seconds the tray says "1 new picture added".
- [ ] Right-click the tray icon: "Picture library: ..." line and **Open picture library**.
- [ ] The library has `pictures\<id>.jpg` (1024x576), `originals\WoWScrnShot_....jpg`, and `catalog.json` with the location (zone, subzone, mapID, x, y, facing, continent, world position).
- [ ] Each picture also has `pictures\<id>.json`, its own permanent record (same data as its catalog entry, plus originalWidth/originalHeight). Pictures filed before this existed get one on the next collect.
- [ ] New pictures (recordVersion 2) also have heading (compass degrees, 90 = east), headingName ("northwest"...), posX/posY/posZ (posZ is height; may be 0 if Forever hides it), gameTime (server time, for lighting), gameVersion, gameBuild, addonVersion.
- [ ] Take 3 quick pictures, `/reload`: 3 added, each with its own screenshot.
- [ ] `/mg undo`, `/reload`: the picture moves to `removed\` and the count drops.
- [ ] A normal Print Screen screenshot is never added.
- [ ] Herald's companion is unaffected and still sends as before.
