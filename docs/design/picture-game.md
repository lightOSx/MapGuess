# Picture guessing game: design (draft for owner review, 2026-12-18)

Working name only. Third addon, separate from Herald and ctaEnrichment. Owner's brief: busy-work fun while you're busy in game; hundreds of pictures shipped in the addon; players create pictures and send them privately to the owner; new pictures released about weekly, growing to 1,000â€“2,000. No travel.

## What GuessProbe proved on Forever (2026-12-18)

| Need | Result |
|---|---|
| Show pictures from the addon folder | Works for JPG, PNG, TGA, BLP; any size tried, including 640x360 (not a power of two). Only files present at game start. |
| Where a picture was taken | Zone and subzone names; map ID with x,y; the map chain (zone, continent, world); world position in yards; facing. |
| Take a clean picture | Zoom to first person (about 1.2 s), turn off names, guild tags and nameplates, hide the interface, screenshot, then put everything back. No setting refused. |
| Guess on the world map | Clicks that zoom the map are ignored; a click on a zone map places a pin; a button locks it in; distance in yards to the answer. |

## Pictures

- **Format: JPG, 1024x576** (16:9 like a screenshot), about 60â€“100 KB each. 100 pictures is about 8 MB; 2,000 is about 160 MB.
- **Packs.** The main addon ships the game and the first pack. Later pictures come in **pack addons** of about 200 pictures (about 15 MB each), for example "<Name> Pack 2". Players install the packs they want; the game finds every installed pack. This keeps each download small and the weekly update to the pack being filled.
- Each picture has a record in the pack's data file: id, file, map ID, x, y, zone and subzone names, facing, continent, creator's character name (optional), date added, difficulty (set by the owner).
- Answers are readable in the files (Blizzard requires visible code). Accepted: looking it up only spoils your own fun.

## Guess (the main screen)

- `/<cmd>` opens a parchment window in Herald's style with a large picture.
- **Round of 5 pictures**, never ones you've seen recently (seen IDs are saved).
- **Make your guess** opens the world map with the proven pin flow: zoom to a zone, click to place, click again to move, **Lock in guess**.
- **Reveal:** your pin, the true spot and a line between them on the map; the zone and subzone names; the distance; the points.
- **Scoring, per picture (owner decision, 2026-12-19):** points for the right continent, more points for the right zone, then a multiplier for how close the pin is to the true spot within the zone (from the zone x,y; the closer, the bigger). Wrong continent scores 0. No subzone (town) step: the game cannot tell which subzone a click landed in. Exact points and the multiplier curve are tuned when the game is built.
- **Grace bubble (owner decision, 2026-12-19):** a pin within a small radius of the true spot scores the full closeness multiplier, as if exact, because nobody can click a map to the yard. The radius is measured in world yards (the same distance the GuessProbe test confirmed), so it is equally fair in big and small zones: **start at 40 yards** (about a short run; a few pixels on the zone map) and tune it in play. Outside the bubble the multiplier falls off with distance as above.
- **Two modes (owner decision, 2026-12-19):** **Hourly challenge**: everyone in the same clock hour (server time) gets the same 10 pictures, picked by a shuffle seeded with the hour number, so no internet is needed; one scored try per hour, progress saved as you go, a skip scores 0, and a set started before the hour turns counts for the hour it started. **Free play**: endless pictures, points for each, skip brings another, no total. **Later, after the first CurseForge approval:** an hourly leaderboard. Scores would travel between players' addons over a hidden channel (proven only to the sender so far: the ctaEnrichment second-player test decides it); fallback: per guild over the guild channel (works), or a Discord paste. Known limits: few pictures means hourly sets repeat (fine once the library is large); players on different pack versions get different sets (tag each hour's set with the pack size); scores can't be cheat-proof because the answers are readable.
- **Play anywhere:** works while waiting in a queue, at the auction house, on a flight; nothing needs travel. The window closes itself if combat starts.
- Options: hide the minimap button; pick packs; pick continent (Eastern Kingdoms, Kalimdor, or both).

## Create (submitting a picture)

1. `/<cmd> create`, or the Create button. Stand where you want; face the view; out of combat.
2. The addon takes the clean picture (first person, no names, no interface), then shows a **submission code** in a copy box (Ctrl+C, same as Herald's).
3. The player sends the owner, privately (Discord DM), the screenshot file from `World of Warcraft\_forever_\Screenshots` and the code.
4. The code holds: version, map ID, x, y, facing, zone and subzone, the screenshot's file name, the date, and the character name if they agree to credit. Short, one line, no `|`.

## The owner's weekly routine

- Save the submitted screenshots and codes in one folder.
- Run a small **pack builder** script (in this repo, PowerShell, no installs): it checks each code, converts the screenshot to 1024x576 JPG, adds the picture records, and flags problems (duplicate spot, missing file, other players' names visible is for the owner to eyeball).
- Review the pictures, set a difficulty if wanted, then package the pack and upload to CurseForge like Herald.
- Reject pictures that show other players up close, chat, or anything rude.

## Later (not in the first version)

- Daily challenge: the same 5 pictures for everyone that day (picked from the date, so no internet needed); share your score with Herald-style copy and paste, maybe a `/<cmd>` Discord leaderboard through the Herald bot.
- Creator credits screen.
- Hints (show the continent) for new players.

## Open questions for the owner

1. ~~Name~~ Decided: **Map Guess**, `/mg` (renamed from AzerothGeoGuesser before the first release: too close to the GeoGuessr trademark).
2. ~~Scoring~~ Decided: continent points, zone points, closeness multiplier within the zone (see Guess).
3. Credit creators by character name by default, or only when they opt in?
4. Who makes the first few hundred pictures: the owner, a small group, or open submissions from the start?
