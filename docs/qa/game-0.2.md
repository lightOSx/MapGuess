# AzerothGeoGuesser 0.2.0: the guessing game (QA)

Setup: **full game restart** (new files: Game.lua, Theme.lua, the Pictures folder). Before each test session after changes: `cd tools/luacheck && node check.js ../../addon/*/*.lua ../../addon/AzerothGeoGuesser/Pictures/*.lua`.

## Start
- [ ] `/agg` opens the window: parchment, gold title, "How to play", the picture count, **Start a round**.
- [ ] `/agg` again (or Esc) closes it. `/agg help` still shows the picture-taking help; `/agg snap` still takes a picture.
- [ ] The window can be dragged and fits on the screen.

## A picture
- [ ] **Start a round** shows a picture, "Picture 1 of 5", "Round score: 0".
- [ ] Clicking the picture shows it big; a click or Esc closes it.
- [ ] **Skip this one** (under Make your guess) moves to the next picture with 0 points; on the last picture it goes to the round total, which lists "Skipped · it was <zone> (x, y)".

## Guessing on the map
- [ ] **Make your guess**: the window hides, the world map opens on the whole world (not your zone), with the picture small in the bottom left and a disabled **Lock in guess**.
- [ ] Clicking the continent and zone just zooms (no pin). A click on a continent map says to zoom into a zone.
- [ ] On a zone map a click places a red pin; another click moves it; **Lock in guess** turns on.
- [ ] Changing to another map hides the pin; coming back shows it.
- [ ] The small picture sits beside the map, not on it (left or right, wherever there's room); clicking it shows it big.
- [ ] With the map maximized (no room beside it): no small picture, a **See the picture** button next to Lock in instead.
- [ ] Closing the map before locking in brings the window back on the same picture (no points).

## Reveal and result
- [ ] Pins sit on top of everything on the map: mountains, explored areas, town icons never cover them.
- [ ] **Lock in guess**, right zone: the zone map with your red pin, the green true spot and a gold line between them.
- [ ] Right continent, wrong zone: the continent map with both pins and the line.
- [ ] Wrong continent: the world map with both pins and the line.
- [ ] **Zoom to the answer** shows the true zone close up (green pin, plus your red one if it's on that map); **Show both** goes back.
- [ ] Browsing other maps after locking in: each pin shows on any map that contains it.
- [ ] The hint says how many yards away you were. The button says **See result**.
- [ ] **See result** (or closing the map): the window shows the picture with "+N points", "It was <zone>, <continent> (<subzone>)" and how far your pin was.
- [ ] Right zone within about 40 yards says "spot on" and scores 1,000.
- [ ] Wrong zone says what you guessed; wrong continent scores 0.
- [ ] The result shows both coordinates: your pin and the picture (e.g. "Your pin 51.2, 29.1 · The picture 51.5, 29.2 (Tanaris)"), also under the map after locking in.

## Round end
- [ ] After picture 5, **See your total**: five lines, the total out of 5,000, your best, "New personal best!" the first time.
- [ ] **Play again** starts a new round with pictures you haven't seen yet (until you've seen them all).
- [ ] After `/reload`, `/agg` shows rounds played and best.

## Odd moments
- [ ] Combat while the window is open: it hides with a chat note; `/agg` after combat continues the round.
- [ ] Normal world map use (M) outside the game: no pins, no buttons, no picture.
- [ ] The picture collector still files new `/agg snap` pictures after a round has been played (the game's data sits in the same saved file).
