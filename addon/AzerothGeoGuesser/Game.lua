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

local ROUND_SIZE = 5
local POINTS_CONTINENT = 200
local POINTS_ZONE = 300
local POINTS_CLOSE = 500       -- in full within the grace bubble
local GRACE_YARDS = 40
local ZERO_AT_YARDS = 1000     -- closeness points fall to 0 this far from the true spot
local MAX_POINTS = POINTS_CONTINENT + POINTS_ZONE + POINTS_CLOSE
local HISTORY = 30             -- rounds kept in the saved history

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

local function Data()
    AzerothGeoGuesserDB = AzerothGeoGuesserDB or {}
    local g = AzerothGeoGuesserDB.game
    if type(g) ~= "table" then
        g = {}
        AzerothGeoGuesserDB.game = g
    end
    g.seen = g.seen or {}
    g.rounds = g.rounds or {}
    g.best = g.best or 0
    g.played = g.played or 0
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

---------------------------------------------------------------------------
-- Rounds
---------------------------------------------------------------------------

local state = { phase = "start" }   -- start, picture, guessing, reveal, result, summary

local function Shuffle(list)
    for i = #list, 2, -1 do
        local j = math.random(i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

-- Pictures you haven't seen come first; after that the ones seen longest ago.
local function PickRound()
    local g = Data()
    local fresh, old = {}, {}
    for _, p in ipairs(ns.pictures) do
        if g.seen[p.id] then
            old[#old + 1] = p
        else
            fresh[#fresh + 1] = p
        end
    end
    Shuffle(fresh)
    table.sort(old, function(a, b) return g.seen[a.id] < g.seen[b.id] end)
    local round = {}
    for _, list in ipairs({ fresh, old }) do
        for _, p in ipairs(list) do
            if #round >= ROUND_SIZE then
                break
            end
            round[#round + 1] = p
        end
    end
    return Shuffle(round)
end

local function Current()
    return state.round and state.round[state.index]
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local win, ui = nil, {}
local Refresh, StartRound, OpenGuessMap, ShowBig, Skip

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

    -- Over the picture when there isn't one to show: the start and round-total screens.
    ui.cover = CreateFrame("Frame", nil, frame)
    ui.cover:SetAllPoints()
    ui.coverTitle = Theme.Text(ui.cover, "heading")
    ui.coverTitle:SetPoint("TOPLEFT", 28, -26)
    ui.coverText = Theme.Text(ui.cover, "body")
    ui.coverText:SetPoint("TOPLEFT", ui.coverTitle, "BOTTOMLEFT", 0, -14)
    ui.coverText:SetWidth(PIC_W - 56)
    ui.coverText:SetJustifyV("TOP")
    ui.coverText:SetSpacing(5)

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
    ui.action:SetPoint("TOPRIGHT", -16, -24)
    ui.action:SetHeight(40)
    ui.action:GetFontString():SetFont(Theme.fontFiles.text, 15, "")
    -- Skip: 0 points, still one of the round's pictures, so best scores stay fair.
    ui.skip = Button(bar, "Skip this one", 190, function() Skip() end)
    ui.skip:SetPoint("TOP", ui.action, "BOTTOM", 0, -10)
    ui.skip:SetHeight(26)
    ui.skip:Hide()

    win:SetScript("OnShow", function() Refresh() end)
    win:Hide()
end

local function SetAction(text, fn)
    ui.action:SetText(text)
    ui.onAction = fn
    ui.action:Show()
    ui.skip:Hide()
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

function Refresh()
    if not win then
        return
    end
    local g = Data()
    local count = #ns.pictures
    ui.line3:SetText("")
    ui.line4:SetText("")
    if count == 0 then
        Cover("No pictures installed", "AzerothGeoGuesser found no picture packs. Reinstall the addon from CurseForge.")
        ui.line1:SetText("")
        ui.line2:SetText("")
        ui.action:Hide()
        return
    end

    if state.phase == "start" then
        Cover("How to play",
            "You'll see 5 pictures from around Azeroth. For each one, click |cffffd100Make your guess|r, zoom the world map "
            .. "into the zone you think it is, click the spot, and lock it in.\n\n"
            .. string.format("Up to %s points a picture: %s for the right continent, %s more for the right zone, "
                .. "and up to %s for how close you are. Within %d yards counts as spot on.\n\n",
                Commas(MAX_POINTS), POINTS_CONTINENT, POINTS_ZONE, POINTS_CLOSE, GRACE_YARDS)
            .. "Stumped? Skip it for 0 points; the round total shows where it was.\n\n"
            .. "Click a picture to see it bigger. Nothing needs travel: play in a queue, on a flight, at the auction house.")
        ui.line1:SetText(string.format("%d pictures to discover", count))
        ui.line2:SetText(g.played > 0
            and string.format("Rounds played: %d  ·  Best: %s of %s", g.played, Commas(g.best), Commas(MAX_POINTS * ROUND_SIZE))
            or "Your first round awaits.")
        SetAction("Start a round", StartRound)
    elseif state.phase == "picture" then
        local pic = Current()
        ShowPicture(pic)
        ui.line1:SetText(string.format("Picture %d of %d", state.index, #state.round))
        ui.line2:SetText(string.format("Round score: %s", Commas(state.total)))
        ui.line3:SetText("Where was this taken? Click the picture to see it bigger.")
        SetAction("Make your guess", OpenGuessMap)
        ui.skip:Show()
    elseif state.phase == "result" then
        local r = state.results[state.index]
        ShowPicture(r.pic)
        local a, b, c = ResultLines(r)
        ui.line1:SetText(a)
        ui.line2:SetText(b)
        ui.line3:SetText(c)
        ui.line4:SetText(CoordsLine(r))
        if state.index < #state.round then
            SetAction("Next picture", function()
                state.index = state.index + 1
                state.phase = "picture"
                Data().seen[Current().id] = time()
                Refresh()
            end)
        else
            SetAction("See your total", function()
                state.phase = "summary"
                Refresh()
            end)
        end
    elseif state.phase == "summary" then
        local lines = {}
        for i, r in ipairs(state.results) do
            if r.skipped then
                lines[#lines + 1] = string.format("%d.  Skipped  ·  it was %s, %s (%.1f, %.1f)", i, r.pic.zone,
                    r.pic.continentName, r.pic.x * 100, r.pic.y * 100)
            else
                lines[#lines + 1] = string.format("%d.  %s, %s  ·  %s points%s", i, r.pic.zone, r.pic.continentName,
                Commas(r.points), r.rightZone and r.yards and r.yards <= GRACE_YARDS and "  (spot on!)" or "")
            end
        end
        local newBest = state.newBest and "  |cff66ff66New personal best!|r" or ""
        Cover(string.format("Round total: %s of %s", Commas(state.total), Commas(MAX_POINTS * #state.round)),
            table.concat(lines, "\n") .. "\n\n" .. string.format("Best: %s%s", Commas(g.best), newBest))
        ui.line1:SetText("Round complete")
        ui.line2:SetText(string.format("Rounds played: %d", g.played))
        SetAction("Play again", StartRound)
    end
end

function StartRound()
    local round = PickRound()
    if #round == 0 then
        return
    end
    state = { phase = "picture", round = round, index = 1, results = {}, total = 0 }
    Data().seen[Current().id] = time()
    Refresh()
end

local function Finish()
    local g = Data()
    g.played = g.played + 1
    state.newBest = state.total > g.best
    if state.newBest then
        g.best = state.total
    end
    table.insert(g.rounds, { t = time(), total = state.total, pictures = #state.round })
    while #g.rounds > HISTORY do
        table.remove(g.rounds, 1)
    end
end

-- Skip the picture on screen: 0 points, on to the next (or the round total after the last).
-- Where it was is listed in the round total.
function Skip()
    local pic = Current()
    if state.phase ~= "picture" or not pic then
        return
    end
    state.results[state.index] = { pic = pic, points = 0, skipped = true }
    if state.index >= #state.round then
        Finish()
        state.phase = "summary"
    else
        state.index = state.index + 1
        Data().seen[Current().id] = time()
    end
    Refresh()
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

-- Puts the small picture beside the map, on whichever side has more room, as large as fits
-- (up to 320 wide). Without room on either side, the "See the picture" button shows instead.
local THUMB_MAX, THUMB_MIN, THUMB_GAP = 320, 160, 12
local function PlaceThumb()
    if not (thumb and WorldMapFrame:GetLeft()) then
        return
    end
    -- The map can have its own scale; measure everything in UIParent units.
    local s = WorldMapFrame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local mapLeft, mapRight, mapTop = WorldMapFrame:GetLeft() * s, WorldMapFrame:GetRight() * s, WorldMapFrame:GetTop() * s
    local roomLeft = mapLeft - THUMB_GAP * 2
    local roomRight = UIParent:GetWidth() - mapRight - THUMB_GAP * 2
    local room = math.max(roomLeft, roomRight)
    thumb:ClearAllPoints()
    if room < THUMB_MIN then
        thumb:Hide()
        picButton:Show()
        return
    end
    local w = math.min(THUMB_MAX, room)
    thumb:SetSize(w, w * 9 / 16)
    if roomLeft >= roomRight then
        thumb:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", mapLeft - THUMB_GAP, mapTop)
    else
        thumb:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", mapRight + THUMB_GAP, mapTop)
    end
    picButton:Hide()
    thumb:Show()
end
local revealMap   -- after locking in: the map that shows your pin and the true spot together

local function Child()
    return WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child
end

-- The pins get their own layer above everything the map draws. Terrain, explored areas and town
-- markers are frames above the map's own textures, and they covered the first version's pins.
-- The layer never takes the mouse, so clicks still reach the map.
local function Layer()
    local child = Child()
    if not layer then
        layer = CreateFrame("Frame", nil, child)
        layer:SetAllPoints(child)
        layer:EnableMouse(false)
    end
    layer:SetFrameLevel(math.min(child:GetFrameLevel() + 1500, 9000))
    return layer
end

local function Pin(key, r, g, b)
    if not pins[key] then
        local edge = Layer():CreateTexture(nil, "OVERLAY", nil, 6)
        edge:SetColorTexture(0, 0, 0, 1)
        local fill = Layer():CreateTexture(nil, "OVERLAY", nil, 7)
        fill:SetColorTexture(r, g, b, 1)
        pins[key] = { edge = edge, fill = fill }
    end
    return pins[key]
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
    for i, t in ipairs({ p.edge, p.fill }) do
        local size = (i == 1 and 16 or 11) / scale
        t:SetSize(size, size)
        t:ClearAllPoints()
        t:SetPoint("CENTER", child, "TOPLEFT", x * child:GetWidth(), -y * child:GetHeight())
        t:Show()
    end
    return x * child:GetWidth(), -y * child:GetHeight()
end

local function HidePins()
    for _, p in pairs(pins) do
        p.edge:Hide()
        p.fill:Hide()
    end
    if line then
        line:Hide()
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
        if not line and Layer().CreateLine then
            local ok, l = pcall(Layer().CreateLine, Layer(), nil, "OVERLAY", nil, 5)
            if ok then
                line = l
                line:SetColorTexture(1, 0.85, 0.3, 0.9)
            end
        end
        if line then
            local scale = Child():GetEffectiveScale() / UIParent:GetEffectiveScale()
            line:SetThickness(3 / scale)
            line:SetStartPoint("TOPLEFT", Child(), gx, gy)
            line:SetEndPoint("TOPLEFT", Child(), tx, ty)
            line:Show()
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
    state.results[state.index] = r
    state.total = state.total + r.points
    if state.index == #state.round then
        Finish()
    end
    state.phase = "reveal"
    lockButton:SetText("See result")
    lockButton:SetEnabled(true)
    local away = r.yards and string.format(", %s yards away", Commas(r.yards)) or ", on another continent"
    hint:SetText(string.format("|cff66ff66Green|r is where it was taken: %s. |cffff4444Red|r is your guess%s.\n%s",
        pic.zone, away, CoordsLine(r)))
    revealMap = ChooseRevealMap(pic, guess)
    pcall(WorldMapFrame.SetMapID, WorldMapFrame, revealMap)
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
        hint:SetText("Zoom into a zone first: click a continent, then a zone. Then click where you think it is.")
        return
    end
    local ok, cx, cy = pcall(container.GetNormalizedCursorPosition, container)
    if not ok or not cx then
        return
    end
    guess = { map = upMap, x = cx, y = cy }
    hint:SetText(string.format("Your pin is in %s. Click again to move it, or lock it in.", info.name))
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

    lockButton = CreateFrame("Button", nil, WorldMapFrame, "UIPanelButtonTemplate")
    lockButton:SetSize(170, 32)
    lockButton:SetPoint("BOTTOM", WorldMapFrame.ScrollContainer, "BOTTOM", 0, 14)
    lockButton:SetFrameStrata("FULLSCREEN_DIALOG")
    lockButton:SetScript("OnClick", LockIn)

    zoomButton = CreateFrame("Button", nil, WorldMapFrame, "UIPanelButtonTemplate")
    zoomButton:SetSize(170, 32)
    zoomButton:SetPoint("LEFT", lockButton, "RIGHT", 10, 0)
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

    picButton = CreateFrame("Button", nil, WorldMapFrame, "UIPanelButtonTemplate")
    picButton:SetSize(170, 32)
    picButton:SetPoint("RIGHT", lockButton, "LEFT", -10, 0)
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

    hint = WorldMapFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    hint:SetPoint("BOTTOM", lockButton, "TOP", 0, 10)
    hint:SetShadowColor(0, 0, 0, 1)
    hint:SetShadowOffset(1, -1)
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
    hint:SetText("Zoom into the zone you think it is, then click the spot.")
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
