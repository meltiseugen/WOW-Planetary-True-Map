local name, NS = ...
local addon = CreateFrame("Frame")
NS.MapAddon = addon
addon.name = name
addon.assetRoot = "Interface\\AddOns\\" .. name .. "\\"

function addon:GetCharacters()
    return self.db and self.db.characters or {}
end

local function public(value)
    return not (issecretvalue and issecretvalue(value))
end

local function clone(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, entry in pairs(value) do copy[key] = clone(entry) end
    return copy
end

function addon:ImportGGTLocations()
    local old = _G.WoWGeneralGoldTrackerDB
    local records = type(old) == "table" and old.altCharacters
    if type(records) ~= "table" then
        print("Test Map Addon: load GGT once to import its recorded locations.")
        return
    end
    local count = 0
    for guid, record in pairs(records) do
        if type(record) == "table" and type(record.name) == "string" and not self.db.characters[guid] then
            self.db.characters[guid] = { guid = guid, name = record.name, realm = record.realm,
                classFile = record.classFile, level = record.level, professions = clone(record.professions),
                location = clone(record.location), mapArtSnapshots = clone(record.mapArtSnapshots) }
            count = count + 1
        end
    end
    print("Test Map Addon: imported " .. count .. " characters; GGT records were preserved.")
    if self.window and self.window:IsShown() then self:RefreshMapWindow() end
end

function addon:CaptureCharacter()
    if not self.db or self.leavingWorld then return end
    local guid = UnitGUID("player")
    local name, realm = UnitFullName("player")
    if not public(guid) or not public(name) or not guid or not name then return end
    local record = self.db.characters[guid] or {}
    record.guid, record.name = guid, name
    record.realm = public(realm) and realm ~= "" and realm or GetRealmName()
    record.classFile = select(2, UnitClass("player"))
    local level = UnitLevel("player")
    if public(level) and type(level) == "number" and level > 0 then record.level = level end
    local source = self.MapDataSource
    local mapID = source.Call(C_Map.GetBestMapForUnit, "player")
    if source.Number(mapID) then
        local point = source.Call(C_Map.GetPlayerMapPosition, mapID, "player")
        local x, y
        if point then x, y = point:GetXY() end
        if source.Number(x) and source.Number(y) and x >= 0 and x <= 1 and y >= 0 and y <= 1 and (x ~= 0 or y ~= 0) then
            record.location = { mapID = mapID, x = x, y = y, savedAt = time() }
            record.mapArtSnapshots = record.mapArtSnapshots or {}
            local seen, id = {}, mapID
            while id and not seen[id] do
                seen[id] = true
                local art = source.ReadArt(id)
                if art then art.world = source.ReadWorld(id); record.mapArtSnapshots[id] = art end
                local info = source.Call(C_Map.GetMapInfo, id)
                id = info and info.parentMapID
            end
        end
    end
    if type(GetProfessions) == "function" and type(GetProfessionInfo) == "function" then
        local first, second = GetProfessions()
        local professions = {}
        for _, slot in pairs({ first, second }) do
            local professionName, icon, _, _, _, _, skillLineID = GetProfessionInfo(slot)
            if professionName and icon then professions[#professions + 1] = { name = professionName, icon = icon, skillLineID = skillLineID } end
        end
        if #professions > 0 then record.professions = professions end
    end
    self.db.characters[guid], self.currentGUID = record, guid
    self.revision = (self.revision or 0) + 1
end

addon:RegisterEvent("ADDON_LOADED")
addon:RegisterEvent("PLAYER_ENTERING_WORLD")
addon:RegisterEvent("ZONE_CHANGED_NEW_AREA")
addon:RegisterEvent("ZONE_CHANGED")
addon:RegisterEvent("ZONE_CHANGED_INDOORS")
addon:RegisterEvent("PLAYER_LEAVING_WORLD")
addon:RegisterEvent("PLAYER_LOGOUT")
addon:RegisterEvent("SKILL_LINES_CHANGED")
addon:SetScript("OnEvent", function(self, event, loaded)
    if event == "ADDON_LOADED" then
        if loaded ~= name then return end
        if type(TestMapAddonDB) ~= "table" then TestMapAddonDB = {} end
        self.db = TestMapAddonDB
        if type(self.db.characters) ~= "table" then self.db.characters = {} end
        if type(self.db.viewports) ~= "table" then self.db.viewports = {} end
        self.db.enableExperimentalMaps = true
        self.db.planetary = self.db.planetary ~= false
        SLASH_TESTMAPADDON1 = "/testmap"
        SLASH_TESTMAPADDON2 = "/tmap"
        SlashCmdList.TESTMAPADDON = function(message)
            local command = strtrim(message or ""):lower()
            if command == "import" then self:ImportGGTLocations()
            elseif command == "reset" then self:OpenMapWindow(); self.window.map:Reset()
            elseif tonumber(command) then self:OpenMapID(tonumber(command))
            else self:OpenMapWindow() end
        end
    elseif not self.db then return
    elseif event == "PLAYER_LOGOUT" then
        self:SaveMapWindow()
    elseif event == "PLAYER_LEAVING_WORLD" then
        self:CaptureCharacter()
        self.leavingWorld = true
    else
        if event == "PLAYER_ENTERING_WORLD" then self.leavingWorld = false end
        self:CaptureCharacter()
        if self.window and self.window:IsShown() then self:RefreshMapWindow() end
    end
end)
