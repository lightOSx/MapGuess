# GuessProbe test build checklist (picture-guessing addon idea)

A throwaway test addon. Because it's a new addon folder, **fully restart WoW** the first time.

1. At character select, under AddOns, tick **GuessProbe (test build)**. In game you should see "GuessProbe: loaded".
2. **`/gprobe images`** opens a window with 10 tiles, each showing your 12/16 screenshot in a different file type and size. Note which numbers show a picture and which are plain red. Take a screenshot of the window (`/run Screenshot()`).
3. **`/gprobe where`** prints your zone, subzone, map coordinates, the map chain (zone < continent < world), world position, facing and camera zoom. Then turn your character and run it again: does the facing number change?
4. **`/gprobe shot`**, out of combat, somewhere scenic. The camera should zoom to first person, the interface should vanish, a screenshot should be taken, and the interface should come back by itself within about 5 seconds. **If the interface stays hidden, press Alt+Z.** Afterwards, check:
   - Did the camera zoom in?
   - Did the interface disappear completely (no names over heads, no chat)?
   - Did the camera zoom back out?
   - Is there a new picture in `_forever_\Screenshots`?
5. **`/gprobe map`**, then open the world map (M) and left-click on your own zone, first near where you're standing, then far away. Each click should print coordinates and a distance in yards, and a small red square should appear where you clicked. Try clicking a different zone too. `/gprobe map off` stops it.
6. **`/reload`**, then tell Claude. The full log is in `WTF\Account\<ACCOUNT>\SavedVariables\GuessProbe.lua`.

## v2 (2026-12-18), after the first run

First run results: position, zone chain, facing and world distance all work. Hiding the interface works. Problems: the camera was still third person at the shot (the zoom is animated and the shot came too soon), names over heads still showed (they are drawn in the world, not UIParent), and every map click counted as a guess, including clicks that zoom the map in. v2 fixes all three; a `/reload` is enough.

- [ ] Which image tiles (1–10) showed a picture, and which stayed plain red? (Still needed from the first run.)
- [ ] `/gprobe shot` near other players: chat says "zoom reached 0.00 ..."; the screenshot is first person, with no names, guild tags or nameplates; afterwards names and your camera distance come back.
- [ ] `/gprobe map`: on the continent map, clicking a zone zooms in and chat says "navigated ... (not a guess)"; no pin appears.
- [ ] On a zone map, a click places a red pin; another click moves it. Switching to another zone hides it; coming back shows it.
- [ ] **Lock in guess** (bottom of the map) prints LOCKED IN with right zone true/false and the distance in yards.
- [ ] `/reload` so the log saves.
