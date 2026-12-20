# AzerothGeoGuesser

A picture-guessing game for World of Warcraft: Forever (interface 16001): see a picture of somewhere in Azeroth, pin it on the world map, and score by how close you are. `/agg` opens it. The pictures ship inside the addon, built from the owner's picture library with `tools/build-pack.ps1`.

| Folder | What it is |
|---|---|
| `addon/AzerothGeoGuesser/` | The game (`/agg`), its picture pack (`Pictures/`), and `/agg snap` (or a key binding), which takes a clean picture (first person, no names, no interface) and records exactly where it was taken |
| `addon/GuessProbe/` | Test build (`/gprobe`) that checked images, screenshots and map clicks on Forever |
| `collector/` | Windows tray app that files each picture with its location data into a picture library |
| `docs/` | Design and QA checklists |
| `tools/` | Lua syntax check and the CurseForge packaging script |

## Developing

- Link `addon/AzerothGeoGuesser` into `World of Warcraft\_forever_\Interface\AddOns\` (a directory junction), then `/reload` in game after changes. New files need a full game restart.
- Lua syntax check: `cd tools/luacheck && npm install && node check.js ../../addon/*/*.lua`
- Build the picture pack from the library: `powershell -File tools/build-pack.ps1`, then package: `powershell -File tools/package-addon.ps1 AzerothGeoGuesser`.
- Collector tests: Windows Smart App Control can block `dotnet test`, so publish the runner as one program: `dotnet publish collector/TestRunner/TestRunner.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o <folder>` and run `TestRunner.exe`.

## Copyright

© 2026 lightOSx. All rights reserved.

The code is public so anyone can see exactly what the addon does, as Blizzard requires. That does not grant permission to copy, modify, redistribute or sell it. Download and play it freely from CurseForge.
