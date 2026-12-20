-- AzerothGeoGuesser: a picture guessing game (Game.lua), plus the tool that takes the pictures:
-- clean shots of Azeroth with exactly where each was taken (this file).
--
--   /agg        open the game
--   /agg help   picture-taking status and help
--   /agg snap   take a picture (also a keybind: Key Bindings > AddOns > AzerothGeoGuesser)
--   /agg undo   drop the last picture from the library
--   /agg remove N  drop picture #N (numbers from /agg list)
--   /agg keep N    bring back picture #N after undo or remove
--   /agg list   the last few pictures
--
-- A shot: turn off names over heads, zoom to first person, hide the interface, take a JPG
-- screenshot, then put everything back. The location goes into AzerothGeoGuesserDB.shots; the companion
-- app matches each record to its screenshot file after /reload or logout and files both in
-- the picture library. (All of these steps were tested on Forever with GuessProbe, 2026-12-18.)
local ADDON = ...

local ZOOM_TIMEOUT = 4     -- seconds to wait for the camera to reach first person
local SAFETY_RESTORE = 5   -- seconds after the screenshot call before everything is put back regardless
local FIRST_PERSON = 0.1   -- GetCameraZoom() at or below this is first person

-- Names over heads are drawn in the world, not in UIParent, so hiding the interface leaves them.
local NAME_CVARS = {
    "UnitNameOwn", "UnitNameNPC", "UnitNameNonCombatCreatureName",
    "UnitNameFriendlyPlayerName", "UnitNameEnemyPlayerName",
    "UnitNameFriendlyPetName", "UnitNameEnemyPetName",
    "UnitNameFriendlyGuardianName", "UnitNameEnemyGuardianName",
    "UnitNameFriendlyTotemName", "UnitNameEnemyTotemName",
    "UnitNamePlayerGuild", "UnitNamePlayerPVPTitle", "UnitNameGuildTitle",
    "nameplateShowAll", "nameplateShowEnemies", "nameplateShowFriends",
    -- Guards, quest givers and vendors have their own switches (a guard's green name showed, 2026-12-19).
    "UnitNameFriendlySpecialNPCName", "UnitNameHostleNPC", "UnitNameInteractiveNPC",
    "nameplateShowFriendlyNPCs", "ShowQuestUnitCircles",
}
-- Best quality JPG for the shot; the player's own setting comes back afterwards.
local SHOT_CVARS = { screenshotFormat = "jpeg", screenshotQuality = "10" }

local function Say(msg)
    print("|cffe6b422AzerothGeoGuesser|r: " .. msg)
end

---------------------------------------------------------------------------
-- Settings (CVars), saved before a shot and always put back
---------------------------------------------------------------------------

local function GetCV(name)
    if C_CVar and C_CVar.GetCVar then
        return C_CVar.GetCVar(name)
    end
    return GetCVar and GetCVar(name)
end

local function SetCV(name, value)
    local fn = (C_CVar and C_CVar.SetCVar) or SetCVar
    if fn then
        pcall(fn, name, value)
    end
end

-- Saved in AzerothGeoGuesserDB too, so a shot interrupted by a disconnect is undone at the next login.
local function SaveAndSet(changes)
    local saved = {}
    for name, value in pairs(changes) do
        local old = GetCV(name)
        if old ~= nil then
            saved[name] = old
            SetCV(name, value)
        end
    end
    AzerothGeoGuesserDB.restore = saved
end

local function RestoreSettings()
    local saved = AzerothGeoGuesserDB and AzerothGeoGuesserDB.restore
    if not saved then
        return
    end
    for name, old in pairs(saved) do
        SetCV(name, old)
    end
    AzerothGeoGuesserDB.restore = nil
end

---------------------------------------------------------------------------
-- Where am I
---------------------------------------------------------------------------

local function RealmSuffix()
    return "-" .. (GetRealmName and GetRealmName() or ""):gsub("%s", "")
end

-- Same rule as Herald: on Forever a two-word name comes back from UnitName as two values.
local function FullUnitName(unit)
    local name, second = UnitName(unit)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    if type(second) == "string" and second ~= "" then
        local realm = (GetRealmName and GetRealmName() or ""):gsub("%s", "")
        if second:gsub("%s", "") ~= realm then
            name = name .. " " .. second
        end
    end
    local suffix = RealmSuffix()
    if suffix ~= "-" and name:sub(-#suffix) == suffix then
        name = name:sub(1, -#suffix - 1)
    end
    return name
end

local HEADINGS = { "north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest" }

local function AddonVersion()
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if not get then
        return nil
    end
    local ok, v = pcall(get, "AzerothGeoGuesser", "Version")
    return ok and v or nil
end

local function Round(v, places)
    if type(v) ~= "number" then
        return nil
    end
    local m = 10 ^ (places or 0)
    return math.floor(v * m + 0.5) / m
end

-- Everything the game will need to place and score this picture.
local function Location()
    local loc = {
        zone = GetRealZoneText and GetRealZoneText() or nil,
        subzone = GetSubZoneText and GetSubZoneText() or nil,
        minimapZone = GetMinimapZoneText and GetMinimapZoneText() or nil,
        facing = GetPlayerFacing and Round(GetPlayerFacing(), 4) or nil,
        onTaxi = UnitOnTaxi and UnitOnTaxi("player") or false,
        swimming = IsSwimming and IsSwimming() or false,
        indoors = IsIndoors and IsIndoors() or false,
    }
    if loc.subzone == "" then
        loc.subzone = nil
    end

    -- Facing is radians counterclockwise from north; heading is compass degrees (90 = east).
    if loc.facing then
        local deg = (360 - math.deg(loc.facing)) % 360
        loc.heading = Round(deg, 1)
        loc.headingName = HEADINGS[math.floor((deg + 22.5) / 45) % 8 + 1]
    end

    -- Raw world position with height. Returns y, x, z, instance; z can be 0 where the client hides it.
    if UnitPosition then
        local ok, py, px, pz = pcall(UnitPosition, "player")
        if ok and py then
            loc.posX, loc.posY, loc.posZ = Round(px, 1), Round(py, 1), Round(pz, 1)
        end
    end

    -- Time of day on the server, for the lighting in the picture.
    if GetGameTime then
        local h, m = GetGameTime()
        if h then
            loc.gameTime = string.format("%02d:%02d", h, m or 0)
        end
    end

    -- Where the picture came from.
    if GetBuildInfo then
        local version, build = GetBuildInfo()
        loc.gameVersion, loc.gameBuild = version, build
    end
    loc.addonVersion = AddonVersion()
    loc.recordVersion = 2

    if GetInstanceInfo then
        local name, instanceType = GetInstanceInfo()
        loc.instanceType = instanceType
        if instanceType and instanceType ~= "none" then
            loc.instance = name
        end
    end

    local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if mapID then
        loc.mapID = mapID
        local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
        if pos then
            local x, y = pos:GetXY()
            loc.x, loc.y = Round(x, 5), Round(y, 5)
            if C_Map.GetWorldPosFromMapPos then
                local ok, instanceID, world = pcall(C_Map.GetWorldPosFromMapPos, mapID, pos)
                if ok and world then
                    local wx, wy = world:GetXY()
                    loc.worldInstance, loc.worldX, loc.worldY = instanceID, Round(wx, 1), Round(wy, 1)
                end
            end
        end
        -- The chain up to the continent: zone (type 3) < continent (type 2) < world (type 1).
        local chain, id = {}, mapID
        while id and id > 0 and #chain < 8 do
            local info = C_Map.GetMapInfo and C_Map.GetMapInfo(id)
            if not info then
                break
            end
            chain[#chain + 1] = { id = id, name = info.name, type = info.mapType }
            if info.mapType == 2 and not loc.continentID then
                loc.continentID, loc.continent = id, info.name
            end
            id = info.parentMapID
        end
        loc.mapChain = chain
    end
    return loc
end

---------------------------------------------------------------------------
-- Taking a picture
---------------------------------------------------------------------------

local shot -- the shot in progress, or nil

-- A backstop for names that ignore the settings above (a level 60 player's nameplate still got
-- into a picture, 2026-12-20; likely a nameplate addon or a party member's plate): every
-- nameplate on screen is hidden for the shot and shown again after.
local hiddenPlates = {}
local function HidePlates()
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then
        return
    end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then
        return
    end
    for _, plate in ipairs(plates) do
        if plate:IsShown() and pcall(plate.Hide, plate) then
            hiddenPlates[#hiddenPlates + 1] = plate
        end
    end
end

local function ShowPlates()
    for i, plate in ipairs(hiddenPlates) do
        pcall(plate.Show, plate)
        hiddenPlates[i] = nil
    end
end

local function Finish(succeeded)
    if not shot then
        return
    end
    local s = shot
    shot = nil
    if not UIParent:IsShown() then
        UIParent:Show()
    end
    ShowPlates()
    RestoreSettings()
    if s.zoomBefore and s.zoomBefore > FIRST_PERSON and CameraZoomOut then
        pcall(CameraZoomOut, s.zoomBefore)
    end

    if succeeded then
        local record = s.record
        record.t = time()
        record.stamp = date("%m%d%y_%H%M%S") -- WoW names the file WoWScrnShot_<stamp>.jpg
        AzerothGeoGuesserDB.seq = (AzerothGeoGuesserDB.seq or 0) + 1
        record.seq = AzerothGeoGuesserDB.seq
        record.id = string.format("%s-%d-%d", (record.char or "x"):gsub("%s", ""), record.t, record.seq)
        table.insert(AzerothGeoGuesserDB.shots, record)
        if PlaySound and SOUNDKIT and SOUNDKIT.IG_QUEST_LOG_OPEN then
            pcall(PlaySound, SOUNDKIT.IG_QUEST_LOG_OPEN)
        end
        local where = record.subzone and (record.subzone .. ", " .. tostring(record.zone)) or tostring(record.zone)
        Say(string.format("Picture #%d saved: %s. It reaches your library after /reload or logout.", record.seq, where))
    elseif s.reason then
        Say("|cffff6666No picture taken|r: " .. s.reason)
    end
end

local function Abort(reason)
    if shot then
        shot.reason = reason
        Finish(false)
    end
end

local function Snap()
    if not shot then
        return
    end
    if InCombatLockdown and InCombatLockdown() then
        return Abort("combat started.")
    end
    UIParent:Hide()
    HidePlates()
    -- A short pause so the hidden interface is really gone from the frame.
    C_Timer.After(0.4, function()
        if not shot then
            return
        end
        shot.called = true
        local ok = pcall(Screenshot)
        if not ok then
            return Abort("the game refused the screenshot.")
        end
        -- If neither screenshot event arrives, never leave the interface or names hidden.
        local mine = shot
        C_Timer.After(SAFETY_RESTORE, function()
            if shot == mine then
                Abort("the screenshot didn't confirm. Check your Screenshots folder.")
            end
        end)
    end)
end

function AzerothGeoGuesser_Snap()
    if shot then
        return
    end
    if InCombatLockdown and InCombatLockdown() then
        Say("Not in combat.")
        return
    end
    if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then
        Say("Not while dead.")
        return
    end
    -- A target or the unit under the cursor keeps its name and selection circle even with names off.
    if UnitExists and UnitExists("target") then
        Say("Clear your target first (Esc): its name and circle would show in the picture.")
        return
    end
    if UnitExists and UnitExists("mouseover") then
        Say("Move your cursor off " .. (UnitName("mouseover") or "that creature") .. ": its name would show in the picture.")
        return
    end

    local loc = Location()
    if not loc.mapID then
        Say("|cffff6666Can't read your position here|r, so this spot can't be used.")
        return
    end
    loc.char = FullUnitName("player")
    loc.level = UnitLevel and UnitLevel("player") or nil

    shot = { record = loc, zoomBefore = GetCameraZoom and GetCameraZoom() or nil }
    local changes = {}
    for _, name in ipairs(NAME_CVARS) do
        changes[name] = "0"
    end
    for name, value in pairs(SHOT_CVARS) do
        changes[name] = value
    end
    SaveAndSet(changes)

    if CameraZoomIn then
        pcall(CameraZoomIn, 50)
    end
    -- The zoom is animated: wait for first person, or give up waiting and shoot anyway.
    local waited, step = 0, 0.1
    local mine = shot
    local function WaitForZoom()
        if shot ~= mine then
            return
        end
        local z = GetCameraZoom and GetCameraZoom() or 0
        if z <= FIRST_PERSON or waited >= ZOOM_TIMEOUT then
            shot.record.zoomAtShot = Round(z, 2)
            C_Timer.After(0.3, Snap)
            return
        end
        waited = waited + step
        C_Timer.After(step, WaitForZoom)
    end
    C_Timer.After(step, WaitForZoom)
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------

local function Kept()
    local n = 0
    for _, r in ipairs(AzerothGeoGuesserDB.shots) do
        if not r.removed then
            n = n + 1
        end
    end
    return n
end

local function Undo()
    for i = #AzerothGeoGuesserDB.shots, 1, -1 do
        local r = AzerothGeoGuesserDB.shots[i]
        if not r.removed then
            r.removed = true
            Say(string.format("Picture #%d (%s) will be left out of the library.", r.seq, tostring(r.subzone or r.zone)))
            return
        end
    end
    Say("Nothing to undo.")
end

local function Remove(seq)
    for _, r in ipairs(AzerothGeoGuesserDB.shots) do
        if r.seq == seq then
            if r.removed then
                Say(string.format("Picture #%d is already left out.", seq))
            else
                r.removed = true
                Say(string.format("Picture #%d (%s) will be left out of the library.", r.seq, tostring(r.subzone or r.zone)))
            end
            return
        end
    end
    Say(string.format("No picture #%d. /agg list shows the numbers.", seq))
end

-- Brings back a picture taken out with undo or remove (by mistake: the wrong number).
local function Keep(seq)
    for _, r in ipairs(AzerothGeoGuesserDB.shots) do
        if r.seq == seq then
            if r.removed then
                r.removed = nil
                Say(string.format("Picture #%d (%s) is back in. It returns to your library after /reload or logout.", r.seq, tostring(r.subzone or r.zone)))
            else
                Say(string.format("Picture #%d is already in.", seq))
            end
            return
        end
    end
    Say(string.format("No picture #%d.", seq))
end

local function List()
    local shown = 0
    for i = #AzerothGeoGuesserDB.shots, 1, -1 do
        local r = AzerothGeoGuesserDB.shots[i]
        if not r.removed then
            Say(string.format("#%d  %s, %s  (%s)", r.seq, tostring(r.subzone or "-"), tostring(r.zone), date("%b %d %H:%M", r.t)))
            shown = shown + 1
            if shown >= 5 then
                break
            end
        end
    end
    if shown == 0 then
        Say("No pictures yet. Find a view and type /agg snap.")
    end
end

SLASH_AZEROTHGEOGUESSER1 = "/agg"
SlashCmdList.AZEROTHGEOGUESSER = function(msg)
    msg = strtrim(msg or ""):lower()
    if msg == "" or msg == "play" then
        AzerothGeoGuesser_Toggle()
    elseif msg == "snap" or msg == "shot" then
        AzerothGeoGuesser_Snap()
    elseif msg == "undo" then
        Undo()
    elseif msg == "list" then
        List()
    elseif msg:match("^remove %d+$") then
        Remove(tonumber(msg:match("%d+")))
    elseif msg:match("^keep %d+$") then
        Keep(tonumber(msg:match("%d+")))
    elseif #AzerothGeoGuesserDB.shots == 0 then
        -- Players who've never taken a picture only hear about the game; the picture-taking
        -- tools are for building the packs and stay out of their way.
        Say("/agg opens the game: guess where each picture was taken. Hourly challenge or Free play.")
    else
        Say(string.format("/agg opens the game. Taking pictures: %d taken. /agg snap takes one (or set a key: Key Bindings > AddOns > AzerothGeoGuesser). "
            .. "/agg undo drops the last one, /agg remove <number> any one, /agg keep <number> brings one back. /agg list shows recent ones.", Kept()))
    end
end

BINDING_HEADER_AZEROTHGEOGUESSER = "AzerothGeoGuesser"
BINDING_NAME_AGG_SNAP = "Take a picture"

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("SCREENSHOT_SUCCEEDED")
events:RegisterEvent("SCREENSHOT_FAILED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_LOGOUT")
events:SetScript("OnEvent", function(_, event, arg)
    if event == "ADDON_LOADED" and arg == ADDON then
        AzerothGeoGuesserDB = AzerothGeoGuesserDB or {}
        AzerothGeoGuesserDB.schema = 1
        AzerothGeoGuesserDB.shots = AzerothGeoGuesserDB.shots or {}
        -- A shot cut off by a disconnect or crash: put the player's settings back.
        RestoreSettings()
    elseif event == "SCREENSHOT_SUCCEEDED" then
        if shot and shot.called then
            Finish(true)
        end
    elseif event == "SCREENSHOT_FAILED" then
        if shot and shot.called then
            Abort("the screenshot failed.")
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        Abort("combat started.")
    elseif event == "PLAYER_LOGOUT" then
        Abort("you logged out.")
    end
end)
