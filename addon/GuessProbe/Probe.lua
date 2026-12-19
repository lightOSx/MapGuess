-- GuessProbe: a throwaway test build for the picture-guessing addon idea.
-- Checks what Forever allows before anything is designed:
--   /gprobe images   which image files an addon can show (format and size)
--   /gprobe where    position, zone names, map chain, world position, facing
--   /gprobe shot     zoom to first person, hide the interface, take a screenshot
--   /gprobe map      capture a click on the world map and measure the distance to you
-- Everything is also written to GuessProbeDB.log (SavedVariables) after /reload or logout.
local ADDON = ...
local IMG = "Interface\\AddOns\\" .. ADDON .. "\\img\\"

local function P(...)
    print("|cff66ccffGuessProbe|r:", ...)
end

local function Log(...)
    if not GuessProbeDB then
        return
    end
    local parts = {}
    for i = 1, select("#", ...) do
        parts[i] = tostring((select(i, ...)))
    end
    table.insert(GuessProbeDB.log, date("%H:%M:%S") .. " " .. table.concat(parts, " "))
end

local function Say(...)
    P(...)
    Log(...)
end

-- Calls fn safely; returns ok plus results, and reports a blocked or missing function.
local function Try(label, fn, ...)
    if type(fn) ~= "function" then
        Say(label .. ": |cffff6666not available|r")
        return false
    end
    local result = { pcall(fn, ...) }
    if not result[1] then
        Say(label .. ": |cffff6666error|r " .. tostring(result[2]))
        return false
    end
    return unpack(result)
end

---------------------------------------------------------------------------
-- 1. Images
---------------------------------------------------------------------------

local IMAGES = {
    { "p512.tga", "TGA 512x256" },
    { "p512.blp", "BLP 512x256" },
    { "p512.png", "PNG 512x256" },
    { "p512.jpg", "JPG 512x256" },
    { "p512", "no extension" },
    { "n640.tga", "TGA 640x360" },
    { "n640.png", "PNG 640x360" },
    { "n640.jpg", "JPG 640x360" },
    { "p1024.tga", "TGA 1024x512" },
    { "p1024.jpg", "JPG 1024x512" },
}

local imageFrame
local function ShowImages()
    if imageFrame then
        imageFrame:Show()
        return
    end
    local TILE_W, TILE_H, COLS = 210, 105, 5
    local f = CreateFrame("Frame", "GuessProbeImages", UIParent, "BackdropTemplate")
    f:SetSize(COLS * (TILE_W + 10) + 20, 2 * (TILE_H + 34) + 60)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    tinsert(UISpecialFrames, "GuessProbeImages")

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -18)
    title:SetText("Image test: a picture means it works. Plain red means it failed.")

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -4, -4)

    for i, img in ipairs(IMAGES) do
        local col = (i - 1) % COLS
        local row = math.floor((i - 1) / COLS)
        local x = 20 + col * (TILE_W + 10)
        local y = -44 - row * (TILE_H + 34)

        local red = f:CreateTexture(nil, "BACKGROUND", nil, 1)
        red:SetColorTexture(0.6, 0, 0, 1)
        red:SetSize(TILE_W, TILE_H)
        red:SetPoint("TOPLEFT", x, y)

        local tex = f:CreateTexture(nil, "ARTWORK")
        tex:SetSize(TILE_W, TILE_H)
        tex:SetPoint("TOPLEFT", x, y)
        local ok, result = pcall(tex.SetTexture, tex, IMG .. img[1])
        local got = tex:GetTexture()

        local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("TOP", red, "BOTTOM", 0, -4)
        label:SetText(i .. ". " .. img[2])

        Log("image", img[1], "pcall=" .. tostring(ok), "returned=" .. tostring(result), "GetTexture=" .. tostring(got))
    end
    imageFrame = f
    Say("Image window open. Note the numbers that show a picture. Esc closes it.")
end

---------------------------------------------------------------------------
-- 2. Where am I
---------------------------------------------------------------------------

local function PlayerMapPosition()
    if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then
        return nil
    end
    local mapID = C_Map.GetBestMapForUnit("player")
    local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
    return mapID, pos
end

-- World position in yards: { instance, x, y }, from a map point.
local function WorldPos(mapID, pos)
    if not (C_Map and C_Map.GetWorldPosFromMapPos and mapID and pos) then
        return nil
    end
    local ok, instance, vec = pcall(C_Map.GetWorldPosFromMapPos, mapID, pos)
    if not ok or not vec then
        return nil
    end
    local wx, wy = vec:GetXY()
    return { instance = instance, x = wx, y = wy }
end

local function Where()
    Say("zone:", GetRealZoneText and GetRealZoneText(), "| subzone:", GetSubZoneText and GetSubZoneText(),
        "| minimap:", GetMinimapZoneText and GetMinimapZoneText())

    local mapID, pos = PlayerMapPosition()
    if not mapID then
        Say("map position: |cffff6666not available|r")
    else
        local x, y
        if pos then
            x, y = pos:GetXY()
        end
        Say(string.format("map %s  x=%.2f y=%.2f", tostring(mapID), (x or -1) * 100, (y or -1) * 100))

        -- The map chain up to the continent and world, with each map's type.
        local chain, id = {}, mapID
        while id and id > 0 and #chain < 8 do
            local info = C_Map.GetMapInfo and C_Map.GetMapInfo(id)
            if not info then
                break
            end
            chain[#chain + 1] = string.format("%s (%d, type %s)", tostring(info.name), id, tostring(info.mapType))
            id = info.parentMapID
        end
        Say("map chain: " .. table.concat(chain, " < "))

        local w = WorldPos(mapID, pos)
        Say(w and string.format("world position: instance %s  x=%.1f y=%.1f", tostring(w.instance), w.x, w.y)
            or "world position: |cffff6666not available|r")
    end

    local ok, facing = Try("GetPlayerFacing", GetPlayerFacing)
    if ok then
        Say(facing and string.format("facing: %.2f radians (%.0f degrees, 0 = north, counterclockwise)", facing, math.deg(facing))
            or "facing: |cffff6666nil (hidden here)|r")
    end
    local okU, ux, uy, uz, uinst = Try("UnitPosition", UnitPosition, "player")
    if okU then
        Say("UnitPosition:", tostring(ux), tostring(uy), tostring(uz), tostring(uinst))
    end
    Say("camera zoom:", tostring(GetCameraZoom and GetCameraZoom()))
end

---------------------------------------------------------------------------
-- 3. Screenshot with the interface hidden
---------------------------------------------------------------------------

local shot = { pending = false }

-- Names over heads are drawn in the world, not in UIParent, so hiding the interface
-- leaves them. These settings turn them off; each is saved and put back after the shot.
local NAME_CVARS = {
    "UnitNameOwn", "UnitNameNPC", "UnitNameNonCombatCreatureName",
    "UnitNameFriendlyPlayerName", "UnitNameEnemyPlayerName",
    "UnitNameFriendlyPetName", "UnitNameEnemyPetName",
    "UnitNameFriendlyGuardianName", "UnitNameEnemyGuardianName",
    "UnitNameFriendlyTotemName", "UnitNameEnemyTotemName",
    "UnitNamePlayerGuild", "UnitNamePlayerPVPTitle", "UnitNameGuildTitle",
    "nameplateShowAll", "nameplateShowEnemies", "nameplateShowFriends",
}

local function GetCV(name)
    if C_CVar and C_CVar.GetCVar then
        return C_CVar.GetCVar(name)
    end
    return GetCVar and GetCVar(name)
end

local function SetCV(name, value)
    local fn = (C_CVar and C_CVar.SetCVar) or SetCVar
    return pcall(fn, name, value)
end

local function HideNames()
    shot.cvars = {}
    local hidden, missing, refused = {}, {}, {}
    for _, name in ipairs(NAME_CVARS) do
        local old = GetCV(name)
        if old == nil then
            missing[#missing + 1] = name
        else
            shot.cvars[name] = old
            local ok = SetCV(name, "0")
            if ok and GetCV(name) == "0" then
                hidden[#hidden + 1] = name
            else
                refused[#refused + 1] = name
            end
        end
    end
    Log("names hidden:", table.concat(hidden, ","))
    Log("names missing setting:", table.concat(missing, ","))
    Say("name settings refused:", #refused > 0 and table.concat(refused, ",") or "none")
end

local function RestoreNames()
    for name, old in pairs(shot.cvars or {}) do
        SetCV(name, old)
    end
    shot.cvars = nil
end

local function RestoreAfterShot()
    if not shot.pending then
        return
    end
    shot.pending = false
    if not UIParent:IsShown() then
        UIParent:Show()
    end
    RestoreNames()
    if shot.zoom and CameraZoomOut then
        pcall(CameraZoomOut, shot.zoom)
    end
end

local function Snap()
    Log("camera zoom at shot:", tostring(GetCameraZoom and GetCameraZoom()))
    local okHide = Try("UIParent:Hide", UIParent.Hide, UIParent)
    Log("UIParent hidden:", tostring(okHide), "shown now:", tostring(UIParent:IsShown()))
    C_Timer.After(0.4, function()
        shot.expected = date("WoWScrnShot_%m%d%y_%H%M%S")
        local okShot = Try("Screenshot", Screenshot)
        Log("Screenshot called:", tostring(okShot), "expected name around", shot.expected)
        -- Never leave the interface or names hidden, even if the screenshot event never comes.
        C_Timer.After(4, RestoreAfterShot)
    end)
end

local function TakeShot()
    if InCombatLockdown and InCombatLockdown() then
        Say("Not in combat, please.")
        return
    end
    if shot.pending then
        return
    end
    shot.pending = true
    shot.zoom = GetCameraZoom and GetCameraZoom()
    Say("Shot: hiding names, zooming to first person, hiding the interface. Hold still.")
    Where()
    HideNames()

    local okZoom = Try("CameraZoomIn", CameraZoomIn, 50)
    Say("camera zoom-in call:", okZoom and "accepted" or "blocked")

    -- The zoom is animated: wait until the camera is in first person (or 4 seconds pass).
    local waited, step = 0, 0.1
    local function WaitForZoom()
        local z = GetCameraZoom and GetCameraZoom() or 0
        if z <= 0.1 or waited >= 4 then
            Say(string.format("zoom reached %.2f after %.1f s", z, waited))
            C_Timer.After(0.3, Snap)
            return
        end
        waited = waited + step
        C_Timer.After(step, WaitForZoom)
    end
    C_Timer.After(step, WaitForZoom)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("SCREENSHOT_SUCCEEDED")
events:RegisterEvent("SCREENSHOT_FAILED")
events:SetScript("OnEvent", function(_, event, arg)
    if event == "ADDON_LOADED" and arg == ADDON then
        GuessProbeDB = GuessProbeDB or {}
        GuessProbeDB.log = GuessProbeDB.log or {}
        P("loaded. Type /gprobe for the tests.")
    elseif event == "SCREENSHOT_SUCCEEDED" or event == "SCREENSHOT_FAILED" then
        if shot.pending then
            RestoreAfterShot()
            Say(event == "SCREENSHOT_SUCCEEDED" and "|cff66ff66Screenshot saved|r, name around " .. tostring(shot.expected)
                or "|cffff6666Screenshot failed|r")
        end
    end
end)

---------------------------------------------------------------------------
-- 4. World map click
---------------------------------------------------------------------------

-- How it should feel in the real game: continent and world maps only navigate, as normal.
-- On a zone map, a left-click places (or moves) your pin. "Lock in guess" confirms it.
local mapArmed, mapHooked, pin, lockButton = false, false, nil, nil
local downMap          -- the map shown when the mouse button went down
local guess            -- { mapID, x, y } of the current pin

local ZONE_TYPE = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3

local function MapType(mapID)
    local info = mapID and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    return info and info.mapType, info and info.name
end

local function DistanceFromMe(mapID, x, y)
    local g = CreateVector2D and WorldPos(mapID, CreateVector2D(x, y))
    local me = WorldPos(PlayerMapPosition())
    if g and me and g.instance == me.instance then
        return math.sqrt((g.x - me.x) ^ 2 + (g.y - me.y) ^ 2)
    end
end

local function ShowPin()
    local child = WorldMapFrame.ScrollContainer.Child
    local current = WorldMapFrame:GetMapID()
    if not (child and guess and guess.mapID == current) then
        if pin then
            pin:Hide()
        end
        if lockButton then
            lockButton:SetEnabled(false)
        end
        return
    end
    if not pin then
        pin = child:CreateTexture(nil, "OVERLAY")
        pin:SetColorTexture(1, 0.1, 0.1, 1)
    end
    local scale = child:GetEffectiveScale() / UIParent:GetEffectiveScale()
    pin:SetSize(12 / scale, 12 / scale)
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", child, "TOPLEFT", guess.x * child:GetWidth(), -guess.y * child:GetHeight())
    pin:Show()
    if lockButton then
        lockButton:SetEnabled(true)
    end
end

local function OnMapDown(_, button)
    downMap = WorldMapFrame:GetMapID()
end

local function OnMapUp(container, button)
    if not mapArmed or button ~= "LeftButton" then
        return
    end
    local upMap = WorldMapFrame:GetMapID()
    local mapType, name = MapType(downMap)
    -- A click that changed the map (zooming in) is navigation, never a guess.
    if upMap ~= downMap then
        Say(string.format("navigated: %s -> %s (not a guess)", tostring(downMap), tostring(upMap)))
        return
    end
    if mapType ~= ZONE_TYPE then
        Say(string.format("map %s (%s, type %s): not a zone map, so no pin. Zoom into a zone.",
            tostring(upMap), tostring(name), tostring(mapType)))
        return
    end
    local okPos, cx, cy = pcall(container.GetNormalizedCursorPosition, container)
    if not okPos or not cx then
        Say("map click: could not read the cursor position")
        return
    end
    guess = { mapID = upMap, x = cx, y = cy, name = name }
    Say(string.format("pin placed: %s (map %s) x=%.2f y=%.2f. Click again to move it, or Lock in.",
        tostring(name), tostring(upMap), cx * 100, cy * 100))
    ShowPin()
end

local function LockIn()
    if not guess then
        return
    end
    local d = DistanceFromMe(guess.mapID, guess.x, guess.y)
    local myMap = PlayerMapPosition()
    Say(string.format("|cff66ff66LOCKED IN|r: %s x=%.2f y=%.2f | right zone: %s | distance: %s",
        tostring(guess.name), guess.x * 100, guess.y * 100,
        tostring(myMap == guess.mapID),
        d and string.format("%.0f yards", d) or "can't compare (other continent)"))
end

local function ArmMap()
    if not (WorldMapFrame and WorldMapFrame.ScrollContainer) then
        Say("world map: |cffff6666no WorldMapFrame.ScrollContainer here|r")
        return
    end
    if not mapHooked then
        WorldMapFrame.ScrollContainer:HookScript("OnMouseDown", OnMapDown)
        WorldMapFrame.ScrollContainer:HookScript("OnMouseUp", OnMapUp)
        -- Hide the pin on other maps, show it again when you come back to its zone.
        if WorldMapFrame.OnMapChanged then
            hooksecurefunc(WorldMapFrame, "OnMapChanged", ShowPin)
            Log("OnMapChanged hook: yes")
        else
            Say("OnMapChanged hook: |cffff6666not available|r")
        end

        lockButton = CreateFrame("Button", nil, WorldMapFrame, "UIPanelButtonTemplate")
        lockButton:SetSize(140, 26)
        lockButton:SetText("Lock in guess")
        lockButton:SetPoint("BOTTOM", WorldMapFrame.ScrollContainer, "BOTTOM", 0, 12)
        lockButton:SetFrameStrata("FULLSCREEN_DIALOG")
        lockButton:SetScript("OnClick", LockIn)
        mapHooked = true
    end
    mapArmed = true
    guess = nil
    lockButton:Show()
    ShowPin()
    Say("Map armed. Open the map (M), zoom into a zone, click to place your pin, then Lock in guess.")
end

---------------------------------------------------------------------------

SLASH_GUESSPROBE1 = "/gprobe"
SlashCmdList.GUESSPROBE = function(msg)
    msg = strtrim(msg or ""):lower()
    if msg == "images" then
        ShowImages()
    elseif msg == "where" then
        Where()
    elseif msg == "shot" then
        TakeShot()
    elseif msg == "map" then
        ArmMap()
    elseif msg == "map off" then
        mapArmed = false
        guess = nil
        if pin then
            pin:Hide()
        end
        if lockButton then
            lockButton:Hide()
        end
        Say("Map click test off.")
    else
        P("/gprobe images, /gprobe where, /gprobe shot, /gprobe map")
    end
end
