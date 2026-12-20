-- AzerothGeoGuesser: the guessing game. /agg opens it.
--
-- A round is 5 pictures, ones you haven't seen first. For each: look, click Make your guess, zoom
-- the world map into a zone, click where you think it was taken, Lock in. The map then shows the
-- true spot, and the window shows your points. Built on what GuessProbe proved on Forever
-- (2026-12-18): pictures from the addon folder, pins on zone maps, world distance in yards.
--
-- Scoring (owner decisions, 2026-12-19): points for the right continent, more for the right zone,
-- then closeness points within the zone, full inside a grace bubble around the true spot.
local _, ns = ...
local Theme = ns.Theme

local HOURLY_SIZE = 10         -- pictures in each hour's set
local HOURS_KEPT = 72          -- hours of hourly results kept in the saved file
local POINTS_CONTINENT = 200
local POINTS_ZONE = 300
local POINTS_CLOSE = 500       -- in full within the grace bubble
local GRACE_YARDS = 40
local ZERO_AT_YARDS = 1000     -- closeness points fall to 0 this far from the true spot
local MAX_POINTS = POINTS_CONTINENT + POINTS_ZONE + POINTS_CLOSE

local WORLD_MAP = 947          -- Azeroth: where every guess starts, so your own zone gives nothing away
local ZONE_TYPE = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3
local CONTINENT_TYPE = (Enum and Enum.UIMapType and Enum.UIMapType.Continent) or 2

local PIC_W, PIC_H = 704, 396  -- pictures are 16:9
local PAD = 24
local BAND_H = 64
local BAR_H = 132
local FRAME_W = PIC_W + PAD * 2
local FRAME_H = BAND_H + 14 + PIC_H + 12 + BAR_H + 18

local function Say(msg)
    print("|cff66ccffAzerothGeoGuesser|r: " .. msg)
end

local function Commas(n)
    local s = tostring(math.floor(n + 0.5))
    while true do
        local done
        s, done = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
        if done == 0 then
            return s
        end
    end
end

---------------------------------------------------------------------------
-- Picture packs
---------------------------------------------------------------------------

-- Every installed pack calls this from its data file (see tools\build-pack.ps1).
ns.pictures = {}
local byId = {}
function AzerothGeoGuesser_AddPack(pack)
    if type(pack) ~= "table" or type(pack.pictures) ~= "table" or type(pack.path) ~= "string" then
        return
    end
    for _, p in ipairs(pack.pictures) do
        if type(p) == "table" and p.id and p.file and p.map and p.x and p.y and not byId[p.id] then
            p.texture = pack.path .. p.file
            p.pack = pack.name
            byId[p.id] = p
            ns.pictures[#ns.pictures + 1] = p
        end
    end
end

local pruned = false
local function Data()
    AzerothGeoGuesserDB = AzerothGeoGuesserDB or {}
    local g = AzerothGeoGuesserDB.game
    if type(g) ~= "table" then
        g = {}
        AzerothGeoGuesserDB.game = g
    end
    g.seen = g.seen or {}
    g.hourly = g.hourly or {}
    g.bestHour = g.bestHour or 0
    g.hoursPlayed = g.hoursPlayed or 0
    g.free = g.free or {}
    g.free.played = g.free.played or 0
    g.free.points = g.free.points or 0
    g.free.rightZones = g.free.rightZones or 0
    -- 0.2.0 test builds kept 5-picture rounds here; not used any more.
    g.rounds, g.best, g.played = nil, nil, nil
    if not pruned then
        -- Only the last few days of hourly results are kept.
        local oldest = math.floor(((GetServerTime and GetServerTime()) or time()) / 3600) - HOURS_KEPT
        for key in pairs(g.hourly) do
            if (tonumber(key) or 0) < oldest then
                g.hourly[key] = nil
            end
        end
        pruned = true
    end
    return g
end

---------------------------------------------------------------------------
-- Maps and scoring
---------------------------------------------------------------------------

local function MapInfo(id)
    return id and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(id)
end

-- The first map of the given type going up from mapID (the map itself counts).
local function Ancestor(mapID, mapType)
    local id, steps = mapID, 0
    while id and id > 0 and steps < 10 do
        local info = MapInfo(id)
        if not info then
            return nil
        end
        if info.mapType == mapType then
            return id, info.name
        end
        id, steps = info.parentMapID, steps + 1
    end
end

local function WorldPos(mapID, x, y)
    if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then
        return nil
    end
    local ok, instance, vec = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x, y))
    if not ok or not vec then
        return nil
    end
    local wx, wy = vec:GetXY()
    return instance, wx, wy
end

-- Yards between two map points, or nil when they're on different continents.
local function Yards(a, b)
    local i1, x1, y1 = WorldPos(a.map, a.x, a.y)
    local i2, x2, y2 = WorldPos(b.map, b.x, b.y)
    if i1 and i2 and i1 == i2 then
        return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
    end
end

function ns.Score(pic, guess)
    local r = { points = 0, closeness = 0 }
    r.continent = Ancestor(guess.map, CONTINENT_TYPE)
    r.rightContinent = r.continent ~= nil and r.continent == pic.continent
    r.rightZone = guess.map == pic.map
    r.yards = Yards(pic, guess)
    if r.rightContinent then
        r.points = POINTS_CONTINENT
    end
    if r.rightZone then
        r.points = r.points + POINTS_ZONE
        if r.yards then
            if r.yards <= GRACE_YARDS then
                r.closeness = 1
            else
                local left = math.max(0, 1 - (r.yards - GRACE_YARDS) / (ZERO_AT_YARDS - GRACE_YARDS))
                r.closeness = left * left
            end
        end
        r.points = r.points + math.floor(POINTS_CLOSE * r.closeness + 0.5)
    end
    return r
end

local Refresh, OpenGuessMap, ShowBig, Skip

---------------------------------------------------------------------------
-- Modes (owner decision, 2026-12-19)
--   Hourly challenge: the same 10 pictures for everyone in the same clock hour, one scored try
--     each hour; a skip scores 0. Progress is saved as you go, so closing or /reload resumes it.
--     (A leaderboard for each hour comes later.)
--   Free play: picture after picture, points for each, no total; a skip just brings another.
---------------------------------------------------------------------------

local state = { phase = "start" }   -- phases: start, picture, guessing, reveal, result, summary

local function Now()
    return (GetServerTime and GetServerTime()) or time()   -- the server's clock, the same for everyone
end

local function HourNow()
    return math.floor(Now() / 3600)
end

local function HourLabel(hour)
    return date("%H:00", hour * 3600)
end

local function MinutesLeft()
    return math.ceil((3600 - Now() % 3600) / 60)
end

-- This hour's set: a shuffle of all pictures (in id order) seeded by the hour number, so every
-- player's addon picks the same 10 with no internet. Park-Miller random numbers: exact in Lua's doubles.
local function HourlySet(hour)
    local pool = {}
    for _, p in ipairs(ns.pictures) do
        pool[#pool + 1] = p
    end
    table.sort(pool, function(a, b) return a.id < b.id end)
    local seed = (hour * 2654435761 + #pool) % 2147483647
    if seed <= 0 then
        seed = 1
    end
    local function Roll(n)
        seed = (seed * 48271) % 2147483647
        return seed % n + 1
    end
    for i = #pool, 2, -1 do
        local j = Roll(i)
        pool[i], pool[j] = pool[j], pool[i]
    end
    local set = {}
    for i = 1, math.min(HOURLY_SIZE, #pool) do
        set[i] = pool[i]
    end
    return set
end

local function HourRecord(hour)
    local g = Data()
    local key = tostring(hour)
    g.hourly[key] = g.hourly[key] or { results = {}, total = 0 }
    return g.hourly[key]
end

-- Free play: a picture you haven't seen, else one of those seen longest ago; never the same twice running.
local function PickFree(exclude)
    local g = Data()
    local fresh, old = {}, {}
    for _, p in ipairs(ns.pictures) do
        if p ~= exclude then
            if g.seen[p.id] then
                old[#old + 1] = p
            else
                fresh[#fresh + 1] = p
            end
        end
    end
    if #fresh > 0 then
        return fresh[math.random(#fresh)]
    end
    if #old == 0 then
        return exclude
    end
    table.sort(old, function(a, b) return g.seen[a.id] < g.seen[b.id] end)
    return old[math.random(math.max(1, math.floor(#old / 3)))]
end

local function Current()
    return state.round and state.round[state.index]
end

local function MarkSeen()
    local pic = Current()
    if pic then
        Data().seen[pic.id] = time()
    end
end

-- Keeps a scored (or skipped) picture: in the hour's saved record, or in free play's totals.
local function Record(r)
    state.results[state.index] = r
    state.total = state.total + r.points
    local g = Data()
    if state.mode == "hourly" then
        local rec = HourRecord(state.hour)
        rec.results[state.index] = {
            id = r.pic.id, points = r.points, skipped = r.skipped or nil,
            rightZone = r.rightZone or nil, yards = r.yards and math.floor(r.yards + 0.5),
        }
        rec.total = state.total
        if state.index >= #state.round then
            rec.done = true
            g.hoursPlayed = g.hoursPlayed + 1
            state.newBest = state.total > g.bestHour
            if state.newBest then
                g.bestHour = state.total
            end
        end
    elseif not r.skipped then
        g.free.played = g.free.played + 1
        g.free.points = g.free.points + r.points
        if r.rightZone then
            g.free.rightZones = g.free.rightZones + 1
        end
    end
end

local function StartHourly()
    local hour = HourNow()
    local rec = HourRecord(hour)
    local set
    if rec.ids then
        -- Already started this hour: the same pictures, even if a pack changed since.
        set = {}
        for _, id in ipairs(rec.ids) do
            if byId[id] then
                set[#set + 1] = byId[id]
            end
        end
    else
        set = HourlySet(hour)
        rec.ids = {}
        for i, p in ipairs(set) do
            rec.ids[i] = p.id
        end
    end
    if #set == 0 then
        return
    end
    state = { mode = "hourly", hour = hour, round = set, results = {}, total = rec.total or 0 }
    for i, s in ipairs(rec.results) do
        state.results[i] = { pic = byId[s.id], points = s.points, skipped = s.skipped, rightZone = s.rightZone, yards = s.yards }
    end
    state.index = #rec.results + 1
    if rec.done or state.index > #set then
        state.index = #set
        state.phase = "summary"
    else
        state.phase = "picture"
        MarkSeen()
    end
    Refresh()
end

local function StartFree()
    local pic = PickFree(nil)
    if not pic then
        return
    end
    state = { mode = "free", phase = "picture", round = { pic }, index = 1, results = {}, total = 0 }
    MarkSeen()
    Refresh()
end

local function NextPicture()
    if state.mode == "free" then
        state.round = { PickFree(Current()) }
        state.results = {}
        state.index = 1
        state.phase = "picture"
        MarkSeen()
    elseif state.index < #state.round then
        state.index = state.index + 1
        state.phase = "picture"
        MarkSeen()
    else
        state.phase = "summary"
    end
    Refresh()
end

-- Hourly: 0 points and on to the next (where it was shows in the hour's results).
-- Free play: simply another picture.
function Skip()
    local pic = Current()
    if state.phase ~= "picture" or not pic then
        return
    end
    if state.mode == "hourly" then
        Record({ pic = pic, points = 0, skipped = true })
    end
    NextPicture()
end

local function ToMenu()
    if state.phase == "guessing" or state.phase == "reveal" then
        return
    end
    state = { phase = "start" }
    Refresh()
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local win, ui = nil, {}

local function Button(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 30)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local function Build()
    win = CreateFrame("Frame", "AzerothGeoGuesserFrame", UIParent, "BackdropTemplate")
    win:SetSize(FRAME_W, FRAME_H)
    win:SetPoint("CENTER")
    win:SetFrameStrata("HIGH")
    win:SetClampedToScreen(true)
    win:EnableMouse(true)
    win:SetMovable(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    Theme.ApplyPanel(win)
    Theme.HeaderBand(win, BAND_H)
    tinsert(UISpecialFrames, "AzerothGeoGuesserFrame")
    -- Small screens: shrink the whole window to fit.
    local fit = (UIParent:GetHeight() - 40) / FRAME_H
    if fit < 1 then
        win:SetScale(fit)
    end

    local title = Theme.Text(win, "title")
    title:SetPoint("TOPLEFT", 30, -20)
    title:SetText("AzerothGeoGuesser")
    local tagline = Theme.Text(win, "tagline")
    tagline:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 14, 6)
    tagline:SetText("Where in Azeroth was this taken?")
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -8, -8)
    ui.menu = Button(win, "Menu", 90, ToMenu)
    ui.menu:SetHeight(24)
    ui.menu:SetPoint("RIGHT", close, "LEFT", -6, 0)

    -- The picture, in a gold frame. Click it to see it bigger.
    local frame = Theme.Card(win, PIC_W + 4, PIC_H + 4)
    frame:SetPoint("TOP", 0, -(BAND_H + 14))
    ui.picture = frame:CreateTexture(nil, "ARTWORK")
    ui.picture:SetPoint("TOPLEFT", 2, -2)
    ui.picture:SetPoint("BOTTOMRIGHT", -2, 2)
    local hit = CreateFrame("Button", nil, frame)
    hit:SetAllPoints()
    hit:SetScript("OnClick", function()
        if ui.picture:IsShown() and Current() then
            ShowBig(Current())
        end
    end)
    ui.pictureHit = hit

    -- Over the picture when there isn't one to show: the menu and the hour's results.
    ui.cover = CreateFrame("Frame", nil, frame)
    ui.cover:SetAllPoints()
    ui.coverTitle = Theme.Text(ui.cover, "heading")
    ui.coverTitle:SetPoint("TOPLEFT", 28, -24)
    ui.coverText = Theme.Text(ui.cover, "body")
    ui.coverText:SetPoint("TOPLEFT", ui.coverTitle, "BOTTOMLEFT", 0, -12)
    ui.coverText:SetWidth(PIC_W - 56)
    ui.coverText:SetJustifyV("TOP")
    ui.coverText:SetSpacing(4)

    -- The bar under the picture.
    local bar = Theme.Card(win, PIC_W + 4, BAR_H)
    bar:SetPoint("TOP", frame, "BOTTOM", 0, -12)
    ui.line1 = Theme.Text(bar, "heading")
    ui.line1:SetPoint("TOPLEFT", 18, -14)
    ui.line1:SetWidth(PIC_W - 230)
    ui.line2 = Theme.Text(bar, "body")
    ui.line2:SetPoint("TOPLEFT", ui.line1, "BOTTOMLEFT", 0, -8)
    ui.line2:SetWidth(PIC_W - 230)
    ui.line3 = Theme.Text(bar, "help")
    ui.line3:SetPoint("TOPLEFT", ui.line2, "BOTTOMLEFT", 0, -6)
    ui.line3:SetWidth(PIC_W - 230)
    ui.line4 = Theme.Text(bar, "help")
    ui.line4:SetPoint("TOPLEFT", ui.line3, "BOTTOMLEFT", 0, -4)
    ui.line4:SetWidth(PIC_W - 230)
    ui.action = Button(bar, "", 190, function()
        if ui.onAction then
            ui.onAction()
        end
    end)
    -- Both buttons the same size and lettering, side by side in weight (one sits above the other).
    ui.action:SetPoint("TOPRIGHT", -16, -26)
    ui.action:SetHeight(34)
    ui.action:GetFontString():SetFont(Theme.fontFiles.text, 15, "")
    ui.second = Button(bar, "", 190, function()
        if ui.onSecond then
            ui.onSecond()
        end
    end)
    ui.second:SetPoint("TOP", ui.action, "BOTTOM", 0, -10)
    ui.second:SetHeight(34)
    ui.second:GetFontString():SetFont(Theme.fontFiles.text, 15, "")

    win:SetScript("OnShow", function() Refresh() end)
    win:Hide()
end

-- The two buttons on the right of the bar: a big one, and an optional smaller one under it.
local function SetButtons(text, fn, secondText, secondFn)
    ui.action:SetText(text)
    ui.onAction = fn
    ui.action:SetShown(text ~= nil)
    ui.action:SetEnabled(fn ~= nil)
    ui.second:SetText(secondText or "")
    ui.onSecond = secondFn
    ui.second:SetShown(secondText ~= nil)
end

local function Cover(titleText, bodyText)
    ui.picture:Hide()
    ui.pictureHit:Hide()
    ui.cover:Show()
    ui.coverTitle:SetText(titleText)
    ui.coverText:SetText(bodyText)
end

local function ShowPicture(pic)
    ui.cover:Hide()
    ui.picture:SetTexture(pic.texture)
    ui.picture:Show()
    ui.pictureHit:Show()
end

-- Map coordinates the way players and TomTom write them: x, y out of 100 on the zone map.
-- The round dot the pins are drawn with (white, coloured in the game), and the same dot in
-- the pin's colour for the key beside the map.
local DOT = "Interface\\AddOns\\AzerothGeoGuesser\\Media\\Dot"
local function Swatch(r, g, b)
    return string.format("|T%s:13:13:0:0:64:64:0:64:0:64:%d:%d:%d|t", DOT, r * 255, g * 255, b * 255)
end

-- The box beside the map after locking in: a key for both pins, each with its zone and
-- coordinates on its own line, then how far apart they are.
local function RevealKey(r)
    local g, p = r.guess, r.pic
    local info = MapInfo(g.map)
    local away
    if r.yards and r.rightZone and r.yards <= GRACE_YARDS then
        away = string.format("|cffffd100Spot on|r (%d yards)", r.yards)
    elseif r.yards then
        away = string.format("|cffffd100%s yards|r apart", Commas(r.yards))
    else
        away = "|cffffd100On another continent|r"
    end
    return table.concat({
        Swatch(0.3, 1, 0.3) .. "  |cff66ff66Where it was taken|r",
        string.format("%s  %.1f, %.1f", p.zone, p.x * 100, p.y * 100),
        "",
        Swatch(1, 0.2, 0.2) .. "  |cffff5555Your guess|r",
        string.format("%s  %.1f, %.1f", info and info.name or "Another zone", g.x * 100, g.y * 100),
        "",
        away,
    }, "\n")
end

local function CoordsLine(r)
    local g, p = r.guess, r.pic
    if g.map == p.map then
        return string.format("Your pin %.1f, %.1f  ·  The picture %.1f, %.1f (%s)", g.x * 100, g.y * 100, p.x * 100, p.y * 100, p.zone)
    end
    local info = MapInfo(g.map)
    return string.format("Your pin %.1f, %.1f in %s  ·  The picture %.1f, %.1f in %s",
        g.x * 100, g.y * 100, info and info.name or "another zone", p.x * 100, p.y * 100, p.zone)
end

local function ResultLines(r)
    local pic = r.pic
    local answer = string.format("%s, %s", pic.zone, pic.continentName)
    if pic.subzone and pic.subzone ~= "" and pic.subzone ~= pic.zone then
        answer = string.format("%s (%s)", answer, pic.subzone)
    end
    local verdict
    if r.rightZone then
        verdict = "Right zone!"
    elseif r.rightContinent then
        verdict = "Right continent, wrong zone."
    else
        verdict = "Wrong continent."
    end
    local where = r.yards and string.format("%s yards away", Commas(r.yards)) or "a whole continent away"
    if r.rightZone and r.yards and r.yards <= GRACE_YARDS then
        where = "spot on"
    end
    local guessed = ""
    if not r.rightZone then
        local info = MapInfo(r.guess.map)
        guessed = string.format("You guessed %s. ", info and info.name or "somewhere else")
    end
    return string.format("+%s points  ·  %s", Commas(r.points), verdict),
        string.format("It was %s.", answer),
        guessed .. "Your pin was " .. where .. "."
end

local function FreeStats()
    local f = Data().free
    if f.played == 0 then
        return "Free play: no pressure, just pictures."
    end
    return string.format("Free play: %d pictures  ·  average %s points  ·  %d right zones",
        f.played, Commas(f.points / f.played), f.rightZones)
end

local function HourlyStatus()
    local g = Data()
    local rec = g.hourly[tostring(HourNow())]
    local left = string.format("%d min left this hour", MinutesLeft())
    if rec and rec.done then
        return string.format("This hour: %s of %s  ·  next set in %d min", Commas(rec.total), Commas(MAX_POINTS * HOURLY_SIZE), MinutesLeft())
    elseif rec and #rec.results > 0 then
        return string.format("This hour: %d of %d done, %s so far  ·  %s", #rec.results, #(rec.ids or {}), Commas(rec.total), left)
    end
    return string.format("A new set of %d every hour  ·  %s", HOURLY_SIZE, left)
end

local function HourLines()
    local lines = {}
    for i, r in ipairs(state.results) do
        local zone = r.pic and string.format("%s, %s", r.pic.zone, r.pic.continentName) or "a picture no longer installed"
        if r.skipped then
            local at = r.pic and string.format(" (%.1f, %.1f)", r.pic.x * 100, r.pic.y * 100) or ""
            lines[#lines + 1] = string.format("%d.  Skipped  ·  it was %s%s", i, zone, at)
        else
            lines[#lines + 1] = string.format("%d.  %s  ·  %s points%s", i, zone, Commas(r.points),
                r.rightZone and r.yards and r.yards <= GRACE_YARDS and "  (spot on!)" or "")
        end
    end
    return table.concat(lines, "\n")
end

function Refresh()
    if not win then
        return
    end
    local g = Data()
    local count = #ns.pictures
    ui.menu:SetShown(state.phase ~= "start")
    for _, l in ipairs({ ui.line1, ui.line2, ui.line3, ui.line4 }) do
        l:SetText("")
    end
    if count == 0 then
        Cover("No pictures installed", "AzerothGeoGuesser found no picture packs. Reinstall the addon from CurseForge.")
        SetButtons(nil)
        return
    end

    if state.phase == "start" then
        Cover("How to play",
            string.format("|cffffd100Hourly challenge|r: everyone playing this hour gets the same %d pictures. "
                .. "One try each hour; a skip scores 0. Up to %s points.\n\n", HOURLY_SIZE, Commas(MAX_POINTS * HOURLY_SIZE))
            .. "|cffffd100Free play|r: picture after picture, points for each, skip any you like.\n\n"
            .. "For each picture, click Make your guess, zoom the world map into the zone you think it is, click the "
            .. string.format("spot and lock it in. Up to %s points a picture: %s for the right continent, %s more for "
                .. "the right zone, and up to %s for how close you are (within %d yards is spot on).\n\n",
                Commas(MAX_POINTS), POINTS_CONTINENT, POINTS_ZONE, POINTS_CLOSE, GRACE_YARDS)
            .. "Click a picture to see it bigger. Play anywhere: in a queue, on a flight, at the auction house.")
        ui.line1:SetText(string.format("%d pictures to discover", count))
        ui.line2:SetText(HourlyStatus())
        ui.line3:SetText(g.hoursPlayed > 0
            and string.format("Hours played: %d  ·  Best hour: %s", g.hoursPlayed, Commas(g.bestHour)) or "")
        ui.line4:SetText(g.free.played > 0 and FreeStats() or "")
        local rec = g.hourly[tostring(HourNow())]
        local hourly = rec and rec.done and "This hour's results" or (rec and #rec.results > 0 and "Continue this hour" or "Hourly challenge")
        SetButtons(hourly, StartHourly, "Free play", StartFree)
    elseif state.phase == "picture" then
        local pic = Current()
        ShowPicture(pic)
        if state.mode == "hourly" then
            ui.line1:SetText(string.format("Hourly challenge  ·  Picture %d of %d", state.index, #state.round))
            ui.line2:SetText(string.format("Score this hour: %s", Commas(state.total)))
            ui.line3:SetText(state.hour == HourNow() and string.format("%d min left this hour", MinutesLeft())
                or string.format("Finish your set: it counts for the %s hour.", HourLabel(state.hour)))
        else
            ui.line1:SetText("Free play")
            ui.line2:SetText(FreeStats())
            ui.line3:SetText("Where was this taken? Click the picture to see it bigger.")
        end
        SetButtons("Make your guess", OpenGuessMap, "Skip this one", Skip)
    elseif state.phase == "result" then
        local r = state.results[state.index]
        ShowPicture(r.pic)
        local a, b, c = ResultLines(r)
        ui.line1:SetText(a)
        ui.line2:SetText(b)
        ui.line3:SetText(c)
        ui.line4:SetText(CoordsLine(r))
        if state.mode == "hourly" and state.index >= #state.round then
            SetButtons("See this hour", NextPicture)
        else
            SetButtons("Next picture", NextPicture)
        end
    elseif state.phase == "summary" then
        local newBest = state.newBest and "  |cff66ff66New best hour!|r" or ""
        Cover(string.format("The %s hour: %s of %s", HourLabel(state.hour), Commas(state.total),
                Commas(MAX_POINTS * #state.round)),
            HourLines() .. "\n\n" .. string.format("Best hour: %s%s", Commas(g.bestHour), newBest))
        ui.line1:SetText("Hourly challenge complete")
        ui.line2:SetText(string.format("A new set in %d min. Hours played: %d", MinutesLeft(), g.hoursPlayed))
        ui.line3:SetText("The hourly leaderboard is coming in a later version.")
        SetButtons("Free play", StartFree, "Menu", ToMenu)
    end
end

---------------------------------------------------------------------------
-- The big picture view
---------------------------------------------------------------------------

local big
function ShowBig(pic)
    if not big then
        big = CreateFrame("Button", "AzerothGeoGuesserBig", UIParent)
        big:SetFrameStrata("TOOLTIP")   -- above everything, including the map's buttons and the small picture
        big:SetAllPoints(UIParent)
        local shade = big:CreateTexture(nil, "BACKGROUND")
        shade:SetAllPoints()
        shade:SetColorTexture(0, 0, 0, 0.85)
        big.tex = big:CreateTexture(nil, "ARTWORK")
        big.tex:SetPoint("CENTER")
        big.hint = Theme.Text(big, "help")
        big.hint:SetPoint("BOTTOM", 0, 24)
        big.hint:SetText("Click anywhere or press Esc to close")
        big:SetScript("OnClick", big.Hide)
        tinsert(UISpecialFrames, "AzerothGeoGuesserBig")
    end
    local w, h = UIParent:GetWidth() * 0.94, UIParent:GetHeight() * 0.88
    if w / h > 16 / 9 then
        w = h * 16 / 9
    else
        h = w * 9 / 16
    end
    big.tex:SetSize(w, h)
    big.tex:SetTexture(pic.texture)
    big:Show()
end

---------------------------------------------------------------------------
-- Guessing on the world map (the pin flow proven by GuessProbe)
---------------------------------------------------------------------------

local hooked, downMap, guess = false, nil, nil
local pins, line, layer, lockButton, zoomButton, thumb, hint = {}, nil, nil, nil, nil, nil, nil
local picButton

-- Everything of ours sits off the map, so nothing covers a place you might click (owner's
-- screenshot, 2026-12-20: the hint and button hid Stranglethorn). In order of preference:
--   beside: a column next to the map (whichever side has more room): the small picture, the hint,
--           then the buttons, all as wide as the picture (up to 320);
--   under:  no room beside (a maximized map), but room below: hint and a row of buttons under it,
--           with "See the picture" in place of the small picture;
--   inside: no room anywhere: along the bottom of the map, as small as it can be.
local THUMB_MAX, THUMB_MIN, THUMB_GAP, BTN_H = 320, 160, 12, 30
local function PlaceThumb()
    if not (thumb and WorldMapFrame:GetLeft()) then
        return
    end
    -- The map can have its own scale; measure everything in UIParent units.
    local s = WorldMapFrame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local mapLeft, mapRight = WorldMapFrame:GetLeft() * s, WorldMapFrame:GetRight() * s
    local mapTop, mapBottom = WorldMapFrame:GetTop() * s, WorldMapFrame:GetBottom() * s
    local roomLeft = mapLeft - THUMB_GAP * 2
    local roomRight = UIParent:GetWidth() - mapRight - THUMB_GAP * 2
    local room = math.max(roomLeft, roomRight)
    local revealing = state.phase == "reveal"
    for _, f in ipairs({ thumb, hint, lockButton, zoomButton, picButton }) do
        f:ClearAllPoints()
    end
    if room >= THUMB_MIN then
        local w = math.min(THUMB_MAX, room)
        thumb:SetSize(w, w * 9 / 16)
        if roomLeft >= roomRight then
            thumb:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", mapLeft - THUMB_GAP, mapTop)
        else
            thumb:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", mapRight + THUMB_GAP, mapTop)
        end
        hint.width = w
        hint:SetPoint("TOP", thumb, "BOTTOM", 0, -THUMB_GAP)
        lockButton:SetSize(w, BTN_H)
        lockButton:SetPoint("TOP", hint, "BOTTOM", 0, -THUMB_GAP)
        zoomButton:SetSize(w, BTN_H)
        zoomButton:SetPoint("TOP", lockButton, "BOTTOM", 0, -6)
        picButton:Hide()
        thumb:Show()
    else
        thumb:Hide()
        hint.width = nil
        for _, b in ipairs({ lockButton, zoomButton, picButton }) do
            b:SetSize(170, BTN_H)
        end
        if mapBottom >= 110 then
            hint:SetPoint("TOP", UIParent, "BOTTOMLEFT", (mapLeft + mapRight) / 2, mapBottom - 6)
            lockButton:SetPoint("TOP", hint, "BOTTOM", 0, -6)
        else
            lockButton:SetPoint("BOTTOM", WorldMapFrame.ScrollContainer, "BOTTOM", 0, 6)
            hint:SetPoint("BOTTOM", lockButton, "TOP", 0, 6)
        end
        picButton:SetPoint("RIGHT", lockButton, "LEFT", -8, 0)
        zoomButton:SetPoint("LEFT", lockButton, "RIGHT", 8, 0)
        picButton:SetShown(not revealing)
    end
    hint:SetText(hint.text:GetText() or "")
end
local revealMap   -- after locking in: the map that shows your pin and the true spot together

local function Child()
    return WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child
end

-- The pins get their own layer above everything the map draws. Terrain, explored areas and town
-- markers are frames above the map's own textures, and they covered the first version's pins.
-- The layer never takes the mouse, so clicks still reach the map.
-- A higher frame level alone wasn't enough: quest markers still covered the pins (owner's
-- screenshots, 2026-12-19). So the layer also sits one strata above the map (but below our buttons).
local STRATA = { "BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN", "FULLSCREEN_DIALOG", "TOOLTIP" }
local function StrataAbove(strata)
    for i, name in ipairs(STRATA) do
        if name == strata then
            return STRATA[math.min(i + 1, 6)]
        end
    end
    return "DIALOG"
end

local function Layer()
    local child = Child()
    if not layer then
        layer = CreateFrame("Frame", nil, child)
        layer:SetAllPoints(child)
        layer:EnableMouse(false)
    end
    layer:SetFrameStrata(StrataAbove(WorldMapFrame:GetFrameStrata()))
    layer:SetFrameLevel(math.min(child:GetFrameLevel() + 1500, 9000))
    return layer
end

local function Pin(key, r, g, b)
    if not pins[key] then
        local edge = Layer():CreateTexture(nil, "ARTWORK", nil, 1)
        edge:SetTexture(DOT)
        edge:SetVertexColor(0, 0, 0, 1)
        local fill = Layer():CreateTexture(nil, "ARTWORK", nil, 2)
        fill:SetTexture(DOT)
        fill:SetVertexColor(r, g, b, 1)
        pins[key] = { edge = edge, fill = fill }
    end
    return pins[key]
end

-- The line from your pin to the true spot: gold on a dark outline, drawn over the pins so it
-- shows even when they nearly touch. A label in the middle gives the distance.
local lines, label
local function Lines()
    if lines == nil then
        lines = false
        if Layer().CreateLine then
            local ok1, shadow = pcall(Layer().CreateLine, Layer(), nil, "OVERLAY", nil, 1)
            local ok2, gold = pcall(Layer().CreateLine, Layer(), nil, "OVERLAY", nil, 2)
            if ok1 and ok2 then
                shadow:SetColorTexture(0, 0, 0, 0.9)
                gold:SetColorTexture(1, 0.85, 0.25, 1)
                lines = { shadow, gold }
            end
        end
        label = Layer():CreateFontString(nil, "OVERLAY")
        label:SetShadowColor(0, 0, 0, 1)
        label:SetShadowOffset(1, -1)
    end
    return lines, label
end

-- Where a point on one map falls on another map (0 to 1 across), or nil if that map doesn't show it.
-- First the map's own placement of one map on another, then by way of the world position.
local function PosOn(fromMap, x, y, target)
    if fromMap == target then
        return x, y
    end
    if C_Map and C_Map.GetMapRectOnMap then
        local ok, minX, maxX, minY, maxY = pcall(C_Map.GetMapRectOnMap, fromMap, target)
        if ok and minX and maxX and minY and maxY and maxX > minX and maxY > minY then
            return minX + x * (maxX - minX), minY + y * (maxY - minY)
        end
    end
    if C_Map and C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D then
        local ok, instance, world = pcall(C_Map.GetWorldPosFromMapPos, fromMap, CreateVector2D(x, y))
        if ok and instance and world then
            local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, instance, world, target)
            if ok2 and pos then
                local px, py = pos:GetXY()
                if px and py and px >= 0 and px <= 1 and py >= 0 and py <= 1 then
                    return px, py
                end
            end
        end
    end
end

-- The smallest map that shows both: the zone, else the continent, else the whole world.
-- If the game can't place the points on a bigger map, the true zone (the true spot only).
local function ChooseRevealMap(pic, g)
    if g.map == pic.map then
        return pic.map
    end
    local wider = Ancestor(g.map, CONTINENT_TYPE) == pic.continent and pic.continent or WORLD_MAP
    if PosOn(pic.map, pic.x, pic.y, wider) and PosOn(g.map, g.x, g.y, wider) then
        return wider
    end
    return pic.map
end

local function PlacePin(key, r, g, b, x, y)
    local child = Child()
    local p = Pin(key, r, g, b)
    local scale = child:GetEffectiveScale() / UIParent:GetEffectiveScale()
    -- The colour is pinned inside the black edge (not centred on its own), so the two can't be
    -- rounded to different pixels and drift apart.
    local size = (key == "truth" and 18 or 16) / scale
    local inset = 3 / scale
    p.edge:SetSize(size, size)
    p.edge:ClearAllPoints()
    p.edge:SetPoint("CENTER", child, "TOPLEFT", x * child:GetWidth(), -y * child:GetHeight())
    p.fill:ClearAllPoints()
    p.fill:SetPoint("TOPLEFT", p.edge, "TOPLEFT", inset, -inset)
    p.fill:SetPoint("BOTTOMRIGHT", p.edge, "BOTTOMRIGHT", -inset, inset)
    for _, t in ipairs({ p.edge, p.fill }) do
        if t.SetSnapToPixelGrid then
            t:SetSnapToPixelGrid(false)
            t:SetTexelSnappingBias(0)
        end
        t:Show()
    end
    return x * child:GetWidth(), -y * child:GetHeight()
end

local function HidePins()
    for _, p in pairs(pins) do
        p.edge:Hide()
        p.fill:Hide()
    end
    if lines then
        lines[1]:Hide()
        lines[2]:Hide()
    end
    if label then
        label:Hide()
    end
end

-- Draws whatever belongs on the map now showing: your pin, and once locked in, the true spot.
local function DrawPins()
    HidePins()
    if not (state.phase == "guessing" or state.phase == "reveal") or not Child() then
        return
    end
    Layer()   -- keep the pin layer above whatever the map added since
    local current = WorldMapFrame:GetMapID()
    local pic = Current()
    local gx, gy, tx, ty
    if guess then
        -- While guessing, your pin only shows on the zone you put it in; after locking in, on any
        -- map that contains it (the continent, the world), next to the true spot.
        local x, y
        if state.phase == "reveal" then
            x, y = PosOn(guess.map, guess.x, guess.y, current)
        elseif guess.map == current then
            x, y = guess.x, guess.y
        end
        if x then
            gx, gy = PlacePin("guess", 1, 0.2, 0.2, x, y)
        end
    end
    if state.phase == "reveal" and pic then
        local x, y = PosOn(pic.map, pic.x, pic.y, current)
        if x then
            tx, ty = PlacePin("truth", 0.3, 1, 0.3, x, y)
        end
    end
    if zoomButton and state.phase == "reveal" and pic then
        zoomButton:SetText(current == pic.map and "Show both" or "Zoom to the answer")
        zoomButton:SetShown(revealMap ~= pic.map or current ~= pic.map)
    end
    if gx and tx then
        local ls, lb = Lines()
        local scale = Child():GetEffectiveScale() / UIParent:GetEffectiveScale()
        if ls then
            for i, l in ipairs(ls) do
                l:SetThickness((i == 1 and 6 or 3) / scale)
                l:SetStartPoint("TOPLEFT", Child(), gx, gy)
                l:SetEndPoint("TOPLEFT", Child(), tx, ty)
                l:Show()
            end
        end
        local r = state.results[state.index]
        if r and r.yards then
            lb:SetFont(Theme.fontFiles.text, 14 / scale, "OUTLINE")
            lb:SetText(r.rightZone and r.yards <= GRACE_YARDS and string.format("spot on · %d yards", r.yards)
                or string.format("%s yards", Commas(r.yards)))
            lb:ClearAllPoints()
            lb:SetPoint("BOTTOM", Child(), "TOPLEFT", (gx + tx) / 2, math.max(gy, ty) + 12 / scale)
            lb:Show()
        end
    end
    if lockButton and state.phase == "guessing" then
        lockButton:SetEnabled(guess ~= nil)
    end
end

local function EndMapMode()
    HidePins()
    if lockButton then
        lockButton:Hide()
        zoomButton:Hide()
        picButton:Hide()
        thumb:Hide()
        hint:Hide()
    end
    guess, revealMap = nil, nil
end

local function LockIn()
    local pic = Current()
    if state.phase == "reveal" then
        -- "See result": closing the map brings the window back with the result.
        HideUIPanel(WorldMapFrame)
        return
    end
    if not (guess and pic and state.phase == "guessing") then
        return
    end
    local r = ns.Score(pic, guess)
    r.pic, r.guess = pic, guess
    Record(r)
    state.phase = "reveal"
    lockButton:SetText("See result")
    lockButton:SetEnabled(true)
    hint:SetText(RevealKey(r))
    revealMap = ChooseRevealMap(pic, guess)
    pcall(WorldMapFrame.SetMapID, WorldMapFrame, revealMap)
    PlaceThumb()
    DrawPins()
end

-- After locking in: switch between the close-up of the true spot and the map with both pins.
local function ToggleZoom()
    local pic = Current()
    if state.phase ~= "reveal" or not pic then
        return
    end
    local target = WorldMapFrame:GetMapID() == pic.map and revealMap or pic.map
    pcall(WorldMapFrame.SetMapID, WorldMapFrame, target)
    DrawPins()
end

local function OnMapDown()
    downMap = WorldMapFrame:GetMapID()
end

local function OnMapUp(container, button)
    if state.phase ~= "guessing" or button ~= "LeftButton" then
        return
    end
    local upMap = WorldMapFrame:GetMapID()
    -- A click that changed the map (zooming in) is navigation, never a guess.
    if upMap ~= downMap then
        return
    end
    local info = MapInfo(upMap)
    if not info or info.mapType ~= ZONE_TYPE then
        hint:SetText("Zoom into a zone first.\n\nClick a continent, then a zone,\nthen the spot.")
        return
    end
    local ok, cx, cy = pcall(container.GetNormalizedCursorPosition, container)
    if not ok or not cx then
        return
    end
    guess = { map = upMap, x = cx, y = cy }
    hint:SetText(string.format("%s  |cffff5555Your guess|r\n%s  %.1f, %.1f\n\nClick again to move it,\nor lock it in.",
        Swatch(1, 0.2, 0.2), info.name, cx * 100, cy * 100))
    DrawPins()
end

local function HookMap()
    if hooked then
        return true
    end
    if not (WorldMapFrame and WorldMapFrame.ScrollContainer and Child()) then
        return false
    end
    WorldMapFrame.ScrollContainer:HookScript("OnMouseDown", OnMapDown)
    WorldMapFrame.ScrollContainer:HookScript("OnMouseUp", OnMapUp)
    if WorldMapFrame.OnMapChanged then
        hooksecurefunc(WorldMapFrame, "OnMapChanged", DrawPins)
    end
    -- Closing the map: back to the picture (no guess yet) or on to the result.
    WorldMapFrame:HookScript("OnHide", function()
        if state.phase == "guessing" then
            state.phase = "picture"
        elseif state.phase == "reveal" then
            state.phase = "result"
        else
            return
        end
        EndMapMode()
        if not InCombatLockdown() then
            win:Show()
        end
        Refresh()
    end)

    lockButton = CreateFrame("Button", nil, UIParent, "UIPanelButtonTemplate")
    lockButton:SetFrameStrata("FULLSCREEN_DIALOG")
    lockButton:SetScript("OnClick", LockIn)

    zoomButton = CreateFrame("Button", nil, UIParent, "UIPanelButtonTemplate")
    zoomButton:SetFrameStrata("FULLSCREEN_DIALOG")
    zoomButton:SetScript("OnClick", ToggleZoom)
    zoomButton:Hide()

    -- The picture you're guessing, small beside the map (never on it: it covered zones and clicks).
    -- Click it to see it big. With no room beside the map (e.g. a maximized map), a button instead.
    thumb = CreateFrame("Button", nil, UIParent)
    thumb:SetFrameStrata("FULLSCREEN_DIALOG")
    thumb:SetClampedToScreen(true)
    thumb:Hide()
    local edge = thumb:CreateTexture(nil, "BACKGROUND")
    edge:SetPoint("TOPLEFT", -2, 2)
    edge:SetPoint("BOTTOMRIGHT", 2, -2)
    local c = Theme.colors.gilt
    edge:SetColorTexture(c[1], c[2], c[3], 1)
    thumb.tex = thumb:CreateTexture(nil, "ARTWORK")
    thumb.tex:SetAllPoints()
    local function Enlarge()
        if Current() then
            ShowBig(Current())
        end
    end
    thumb:SetScript("OnClick", Enlarge)

    picButton = CreateFrame("Button", nil, UIParent, "UIPanelButtonTemplate")
    picButton:SetFrameStrata("FULLSCREEN_DIALOG")
    picButton:SetText("See the picture")
    picButton:SetScript("OnClick", Enlarge)
    picButton:Hide()

    -- The map can be resized or maximized while guessing: find room again.
    WorldMapFrame:HookScript("OnSizeChanged", function()
        if state.phase == "guessing" or state.phase == "reveal" then
            PlaceThumb()
        end
    end)

    -- The hint and coordinates, in a dark box (as plain text on the map it was drawn under the map
    -- and never seen). Beside the map it wraps to the picture's width.
    hint = CreateFrame("Frame", nil, UIParent)
    hint:SetFrameStrata("FULLSCREEN_DIALOG")
    local box = hint:CreateTexture(nil, "BACKGROUND")
    box:SetAllPoints()
    box:SetColorTexture(0.05, 0.03, 0.01, 0.88)
    local rim = hint:CreateTexture(nil, "BORDER")
    rim:SetPoint("TOPLEFT", -1, 1)
    rim:SetPoint("BOTTOMRIGHT", 1, -1)
    rim:SetColorTexture(c[1], c[2], c[3], 0.9)
    box:SetDrawLayer("BORDER", 1)
    hint.text = hint:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    hint.text:SetPoint("CENTER")
    hint.text:SetFont(Theme.fontFiles.text, 14, "")
    hint.text:SetShadowColor(0, 0, 0, 1)
    hint.text:SetShadowOffset(1, -1)
    hint.text:SetJustifyH("CENTER")
    hint.text:SetSpacing(2)
    hint.SetText = function(self, text)
        if self.width then
            self.text:SetWidth(self.width - 20)
            self.text:SetText(text)
            self:SetSize(self.width, self.text:GetStringHeight() + 16)
        else
            self.text:SetWidth(0)
            self.text:SetText(text)
            self:SetSize(self.text:GetStringWidth() + 28, self.text:GetStringHeight() + 14)
        end
    end
    hint:Hide()
    hooked = true
    return true
end

function OpenGuessMap()
    if InCombatLockdown() then
        Say("Finish your fight first.")
        return
    end
    if not HookMap() then
        Say("The world map isn't available.")
        return
    end
    state.phase = "guessing"
    guess = nil
    win:Hide()
    lockButton:SetText("Lock in guess")
    lockButton:SetEnabled(false)
    lockButton:Show()
    zoomButton:Hide()
    thumb.tex:SetTexture(Current().texture)
    hint:SetText("Zoom into the zone\nyou think it is,\nthen click the spot.")
    hint:Show()
    if not WorldMapFrame:IsShown() then
        ShowUIPanel(WorldMapFrame)
    end
    pcall(WorldMapFrame.SetMapID, WorldMapFrame, WORLD_MAP)
    PlaceThumb()
    C_Timer.After(0.1, function()   -- again once the map has settled into place
        if state.phase == "guessing" then
            PlaceThumb()
        end
    end)
    DrawPins()
end

---------------------------------------------------------------------------

function AzerothGeoGuesser_Toggle()
    if not win then
        Build()
    end
    if state.phase == "guessing" or state.phase == "reveal" then
        if not WorldMapFrame:IsShown() then
            ShowUIPanel(WorldMapFrame)
        end
        return
    end
    if win:IsShown() then
        win:Hide()
    elseif InCombatLockdown() then
        Say("Finish your fight first.")
    else
        win:Show()
    end
end

-- The window steps aside in combat; /agg brings it back afterwards, mid-round.
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:SetScript("OnEvent", function()
    if win and win:IsShown() then
        win:Hide()
        Say("Combat! Type /agg to pick up where you left off.")
    end
    if big then
        big:Hide()
    end
end)
