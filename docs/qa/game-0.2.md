# AzerothGeoGuesser 0.2.0: the guessing game (QA)

Setup: **full game restart** (new files: Game.lua, Theme.lua, the Pictures folder). Before each test session after changes: `cd tools/luacheck && node check.js ../../addon/*/*.lua ../../addon/AzerothGeoGuesser/Pictures/*.lua`.

## Menu
- [ ] `/agg` opens the window on "How to play" with two buttons: **Hourly challenge** and **Free play**, the picture count, and how many minutes are left this hour.
- [ ] `/agg` again (or Esc) closes it. `/agg help` still shows the picture-taking help; `/agg snap` still takes a picture.
- [ ] The window can be dragged and fits on the screen. **Menu** (top right) goes back to the menu from anywhere but the map.

## Hourly challenge
- [ ] **Hourly challenge**: "Picture 1 of 10", the score this hour, minutes left.
- [ ] A second player (or a second character on the same PC) in the same hour gets the **same 10 pictures in the same order**.
- [ ] Close the window or `/reload` mid-set: the menu says **Continue this hour** and it resumes at the next picture with the same score.
- [ ] Skip in the hourly set: 0 points, next picture; the hour's results list "Skipped · it was <zone> (x, y)".
- [ ] After picture 10: **See this hour** shows all 10, the total out of 10,000 and your best hour ("New best hour!" the first time).
- [ ] Once done, the menu says **This hour's results** (no second scored try) and when the next set starts. After the hour changes, a new set.
- [ ] Starting at about :58 and finishing after the hour: it still counts for the hour you started ("Finish your set: it counts for the HH:00 hour").

## Free play
- [ ] **Free play**: one picture after another, points for each, **Next picture** after each result; no total.
- [ ] **Skip this one** just brings another picture (no points, not counted).
- [ ] The bar shows pictures played, average points and right zones; they survive `/reload`.

## A picture (both modes)
- [ ] Clicking the picture shows it big; a click or Esc closes it.

## Guessing on the map
- [ ] **Make your guess**: the window hides, the world map opens on the whole world (not your zone), with the picture small beside it and a disabled **Lock in guess**.
- [ ] Clicking the continent and zone just zooms (no pin). A click on a continent map says to zoom into a zone.
- [ ] On a zone map a click places a red pin; another click moves it; **Lock in guess** turns on.
- [ ] Changing to another map hides the pin; coming back shows it.
- [ ] The small picture sits beside the map, not on it (left or right, wherever there's room); clicking it shows it big.
- [ ] With the map maximized (no room beside it): no small picture, a **See the picture** button next to Lock in instead.
- [ ] Closing the map before locking in brings the window back on the same picture (no points).

## Reveal and result
- [ ] Pins and the gold line sit on top of everything on the map, quest markers included.
- [ ] Very close guesses: the line still shows over the pins, with a label "spot on · N yards" (or "N yards" further away).
- [ ] Nothing of ours sits on the map: the small picture, the hint and the buttons are in a column beside it (hint wraps to the picture width).
- [ ] The box beside the map reads in short lines: a green and a red square key "Where it was taken" / "Your guess", each with zone and coordinates, then the distance.
- [ ] Maximized map (no room beside): hint and buttons under the map, with "See the picture"; if no room under either, a small strip at the map bottom.
- [ ] The hint box above the buttons is readable (dark box, gold edge): what to do while guessing; after locking in, the distance and both coordinates.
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

## Odd moments
- [ ] Combat while the window is open: it hides with a chat note; `/agg` after combat continues where you were.
- [ ] Normal world map use (M) outside the game: no pins, no buttons, no picture.
- [ ] The picture collector still files new `/agg snap` pictures after you have played (the game's data sits in the same saved file).
