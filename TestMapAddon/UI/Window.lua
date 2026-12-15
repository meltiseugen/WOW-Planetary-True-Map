local _, NS = ...
local addon, Theme = NS.MapAddon, NS.JanisTheme
local Source = addon.MapDataSource
local worlds = {
    { id = 947, name = "Azeroth" }, { id = 101, name = "Outland" },
    { id = 572, name = "Draenor" }, { id = 1550, name = "Shadowlands" },
}
local worldByID = {}
for _, world in ipairs(worlds) do worldByID[world.id] = world end

local function rootOf(mapID)
    local original, seen, continent = mapID, {}, nil
    while mapID and not seen[mapID] do
        if worldByID[mapID] then return mapID end
        seen[mapID] = true
        local info = Source.Call(C_Map.GetMapInfo, mapID)
        if info and info.mapType == 2 then continent = mapID end
        mapID = info and info.parentMapID
    end
    return continent or original
end

local function project(rootID, location)
    if type(location) ~= "table" then return end
    local rect = Source.Rect(location.mapID, rootID)
    local x, y = location.x, location.y
    if not rect or not Source.Number(x) or not Source.Number(y) or x < 0 or y < 0 or x > 1 or y > 1 then return end
    return rect.l + (rect.r - rect.l) * x, rect.t + (rect.b - rect.t) * y
end

local function Text(parent, font)
    return parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
end

function addon:RenderLocationPins(card)
    local width, height = card.view.width, card.view.height
    local groups, byPosition, nameCounts = {}, {}, {}
    for _, data in ipairs(card.characterLocations) do
        if data.name then nameCounts[data.name] = (nameCounts[data.name] or 0) + 1 end
        local key = string.format("%.4f:%.4f", data.x, data.y)
        local group = byPosition[key]
        if not group then
            group = { x = data.x, y = data.y, characters = {} }
            groups[#groups + 1], byPosition[key] = group, group
        end
        group.characters[#group.characters + 1] = data
    end
    for index, group in ipairs(groups) do
        local marker = card.characterPins[index]
        if not marker then
            marker = CreateFrame("Frame", nil, card.canvas)
            marker:SetSize(28, 28)
            marker.icon = marker:CreateTexture(nil, "OVERLAY", nil, 7)
            marker.icon:SetAtlas("waypoint-mappin-minimap-tracked")
            marker.icon:SetAllPoints(marker)
            marker.caption = Theme:CreatePanel(marker, { 0.025, 0.03, 0.04, 0.7 }, { 1, 0.82, 0.18, 0.12 })
            marker.entries = {}
            card.characterPins[index] = marker
        end
        marker:ClearAllPoints()
        local px, py = group.x * width, group.y * height
        if card.ProjectPoint then px, py = card:ProjectPoint(group.x, group.y) end
        marker:SetPoint("CENTER", card.canvas, "TOPLEFT", px, -py)
        marker.caption:ClearAllPoints()
        if px > width * 0.65 then
            marker.caption:SetPoint("RIGHT", marker, "LEFT", -6, 0)
        else
            marker.caption:SetPoint("LEFT", marker, "RIGHT", 6, 0)
        end
        for _, entry in ipairs(marker.entries) do entry:Hide() end
        local captionWidth, offset = 0, 4
        for entryIndex, data in ipairs(group.characters) do
            local entry = marker.entries[entryIndex]
            if not entry then
                entry = CreateFrame("Button", nil, marker.caption)
                entry:SetScript("OnClick", function() if entry.guid then addon:FocusCharacter(entry.guid) end end)
                entry.label = Text(entry, "GameFontHighlight")
                entry.label:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 13, "OUTLINE")
                entry.label:SetPoint("TOPLEFT")
                entry.professionIcons = {}
                for professionIndex = 1, 2 do
                    local icon = entry:CreateTexture(nil, "ARTWORK")
                    icon:SetSize(16, 16)
                    icon:SetPoint("TOPLEFT", 19 * (professionIndex - 1), -17)
                    entry.professionIcons[professionIndex] = icon
                end
                marker.entries[entryIndex] = entry
            end
            entry.label:SetText(data.name and nameCounts[data.name] == 1 and data.name or data.label)
            entry.guid = data.guid
            local professionCount = 0
            for professionIndex, icon in ipairs(entry.professionIcons) do
                local profession = data.professions and data.professions[professionIndex]
                if profession and profession.icon then
                    icon:SetTexture(profession.icon)
                    icon:Show()
                    professionCount = professionCount + 1
                else
                    icon:Hide()
                end
            end
            local entryHeight = professionCount > 0 and 33 or 16
            captionWidth = math.max(captionWidth, entry.label:GetStringWidth(), professionCount * 19)
            entry:ClearAllPoints()
            entry:SetPoint("TOPLEFT", marker.caption, "TOPLEFT", 4, -offset)
            entry:SetPoint("TOPRIGHT", marker.caption, "TOPRIGHT", -4, -offset)
            entry:SetHeight(entryHeight)
            entry:Show()
            offset = offset + entryHeight + 4
        end
        marker.caption:SetSize(captionWidth + 8, offset)
        marker:SetShown(px >= 0 and px <= width and py >= 0 and py <= height)
    end
end

function addon:SaveMapWindow()
    local frame = self.window
    if not frame or not self.db or not frame.map.options then return end
    local view = frame.map.view
    self.db.viewports[frame.subjectKey] = { x = view.x, y = view.y, zoom = view.zoom }
    self.db.width, self.db.height = frame:GetWidth(), frame:GetHeight()
    self.db.worldID = frame.rootID
    local point, _, relativePoint, x, y = frame:GetPoint()
    self.db.position = { point = point, relativePoint = relativePoint, x = x, y = y }
end

function addon:RefreshMapWindow()
    local frame = self.window
    if not frame then return end
    local rootID = frame.rootID or 947
    local mapID = frame.mapID or rootID
    if not Source.Rect(mapID, rootID) then rootID, frame.rootID = mapID, mapID end
    local info = Source.Call(C_Map.GetMapInfo, mapID)
    local rootInfo = Source.Call(C_Map.GetMapInfo, rootID)
    local pins, missing, total = {}, 0, 0
    for guid, record in pairs(self:GetCharacters()) do
        if type(record) == "table" and type(record.name) == "string" and record.location
            and rootOf(record.location.mapID) == rootOf(rootID) then
            total = total + 1
            local x, y = project(rootID, record.location)
            if not x and record.location.parentMapID then
                x, y = project(rootID, { mapID = record.location.parentMapID, x = record.location.parentX, y = record.location.parentY })
            end
            if x then
                pins[#pins + 1] = { guid = guid, name = record.name, label = record.name .. (record.realm and (" - " .. record.realm) or ""),
                    x = x, y = y, professions = record.professions }
            else missing = missing + 1 end
        end
    end
    table.sort(pins, function(a, b) return a.label < b.label end)
    local character = self:GetCharacters()[frame.characterGUID or self.currentGUID]
    local location = character and character.location
    local key = tostring(rootID) .. ":" .. tostring(mapID) .. ":" .. (frame.characterGUID or "world")
    local changed = frame.subjectKey ~= key
    frame.subjectKey = key
    frame.map:SetSubject({ key = key, revision = self.revision, mapID = mapID, continentMapID = rootID,
        includeContinents = true, revealAll = true, planetary = self.db.planetary and worldByID[rootID] ~= nil,
        heading = info and info.name or "Map " .. mapID, pins = pins,
        x = location and location.mapID == mapID and location.x or nil,
        y = location and location.mapID == mapID and location.y or nil,
        coordinateText = string.format("%d / %d recorded locations%s", #pins, total, missing > 0 and " (some unavailable)" or ""),
        renderPins = function(card) self:RenderLocationPins(card) end,
        getArt = function(id)
            return character and character.mapArtSnapshots and character.mapArtSnapshots[id]
        end,
    })
    if changed then
        local saved = self.db.viewports[key]
        if saved and Source.Number(saved.x) and Source.Number(saved.y) and Source.Number(saved.zoom) then
            local view = frame.map.view
            view.x, view.y, view.zoom = saved.x, saved.y, saved.zoom
            frame.map.viewAdjusted = true
            self.MapGeometry.Constrain(view)
            frame.map:Render()
        end
    end
    frame.planetButton.label:SetText(self.db.planetary and "Planet: On" or "Planet: Off")
    UIDropDownMenu_SetText(frame.mapMenu, rootInfo and rootInfo.name or "Choose map")
    for _, button in ipairs(frame.worldTabs) do button:SetSelected(button.worldID == rootID) end
end

function addon:SelectMap(mapID, rootID, characterGUID)
    self:CreateMapWindow()
    self:SaveMapWindow()
    local frame = self.window
    frame.mapID, frame.rootID, frame.characterGUID = mapID, rootID or rootOf(mapID), characterGUID
    frame:Show()
    self:RefreshMapWindow()
end

function addon:FocusCharacter(guid)
    local record = self:GetCharacters()[guid]
    local location = record and record.location
    if not location then return end
    self:SelectMap(location.mapID, rootOf(location.mapID), guid)
    self.window.map:Reset()
end

function addon:OpenMapID(mapID)
    if not Source.Number(mapID) or mapID < 1 or mapID ~= math.floor(mapID) or not Source.Call(C_Map.GetMapInfo, mapID) then return end
    self:CaptureCharacter()
    self:SelectMap(mapID)
end

function addon:CreateMapWindow()
    if self.window then return end
    local frame = CreateFrame("Frame", "TestMapAddonWindow", UIParent)
    self.window = frame
    frame:SetSize(math.min(tonumber(self.db.width) or 1200, UIParent:GetWidth() * 0.95), math.min(tonumber(self.db.height) or 820, UIParent:GetHeight() * 0.95))
    local position = self.db.position
    frame:SetPoint(position and position.point or "CENTER", UIParent, position and position.relativePoint or "CENTER", position and position.x or 0, position and position.y or 0)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function() frame:StopMovingOrSizing(); self:SaveMapWindow() end)
    frame:Hide()
    local chrome = Theme:ApplyWindowChrome(frame, "Test Map Addon")
    Theme:RegisterSpecialFrame("TestMapAddonWindow")
    Theme:CreateResizeButton(frame, { minWidth = 760, minHeight = 520 })
    frame.worldTabs = {}
    for index, world in ipairs(worlds) do
        local button = Theme:CreateButton(frame, 180, 34, world.name, "neutral")
        button.worldID = world.id
        button:SetScript("OnClick", function() self:SelectMap(world.id, world.id) end)
        frame.worldTabs[index] = button
    end
    frame.mapMenu = CreateFrame("Frame", "TestMapAddonMapMenu", frame, "UIDropDownMenuTemplate")
    frame.mapMenu:SetPoint("TOPLEFT", chrome, "TOPLEFT", -4, -102)
    UIDropDownMenu_SetWidth(frame.mapMenu, 220)
    UIDropDownMenu_Initialize(frame.mapMenu, function(_, level)
        if level ~= 1 then return end
        local entries = { { mapID = frame.rootID or 947, name = "Whole world" } }
        for _, info in ipairs(Source.Call(C_Map.GetMapChildrenInfo, frame.rootID or 947, nil, true) or {}) do
            if info.mapType == 2 or info.mapType == 3 or info.mapType == 4 or Source.IsOutdoorOrphan(info) then entries[#entries + 1] = info end
        end
        table.sort(entries, function(a, b) return a.name < b.name end)
        for _, entry in ipairs(entries) do
            local info = UIDropDownMenu_CreateInfo()
            local id = entry.mapID
            info.text, info.checked = entry.name, id == frame.mapID
            info.func = function() self:SelectMap(id, frame.rootID) end
            UIDropDownMenu_AddButton(info, level)
        end
    end)
    frame.characterMenu = CreateFrame("Frame", "TestMapAddonCharacterMenu", frame, "UIDropDownMenuTemplate")
    frame.characterMenu:SetPoint("TOPLEFT", frame.mapMenu, "TOPRIGHT", 0, 0)
    UIDropDownMenu_SetWidth(frame.characterMenu, 180)
    UIDropDownMenu_SetText(frame.characterMenu, "Recorded characters")
    UIDropDownMenu_Initialize(frame.characterMenu, function(_, level)
        if level ~= 1 then return end
        local records = {}
        for guid, record in pairs(self:GetCharacters()) do
            if type(record) == "table" and record.name then records[#records + 1] = { guid = guid, name = record.name, realm = record.realm } end
        end
        table.sort(records, function(a, b) return a.name < b.name end)
        for _, record in ipairs(records) do
            local info = UIDropDownMenu_CreateInfo()
            local guid = record.guid
            info.text, info.notCheckable = record.name .. (record.realm and (" - " .. record.realm) or ""), true
            info.func = function() self:FocusCharacter(guid) end
            UIDropDownMenu_AddButton(info, level)
        end
    end)
    frame.planetButton = Theme:CreateButton(frame, 105, 26, "Planet: On", "neutral")
    frame.planetButton:SetPoint("TOPRIGHT", chrome, "TOPRIGHT", -12, -105)
    frame.planetButton:SetScript("OnClick", function()
        self:SaveMapWindow()
        self.db.planetary = not self.db.planetary
        self:RefreshMapWindow()
        frame.map:Reset()
    end)
    frame.worldButton = Theme:CreateButton(frame, 92, 26, "World", "neutral")
    frame.worldButton:SetPoint("RIGHT", frame.planetButton, "LEFT", -6, 0)
    frame.worldButton:SetScript("OnClick", function()
        self:SelectMap(frame.rootID, frame.rootID)
        frame.map:Reset()
    end)
    frame.map = self:CreateInteractiveMapCard(frame, "Azeroth")
    frame.map:SetPoint("TOPLEFT", chrome, "TOPLEFT", 12, -145)
    frame.map:SetPoint("BOTTOMRIGHT", chrome, "BOTTOMRIGHT", -12, 22)
    frame:SetScript("OnSizeChanged", function()
        local width = math.max(1, (chrome:GetWidth() - 54) / 4)
        for index, button in ipairs(frame.worldTabs) do
            button:ClearAllPoints()
            button:SetPoint("TOPLEFT", chrome, "TOPLEFT", 12 + (index - 1) * (width + 10), -58)
            button:SetWidth(width)
        end
        frame.map:Resize()
    end)
    frame:SetScript("OnHide", function() self:SaveMapWindow(); frame.map:Stop() end)
    frame:GetScript("OnSizeChanged")()
    frame.rootID, frame.mapID = self.db.worldID or 947, self.db.worldID or 947
end

function addon:OpenMapWindow()
    self:CaptureCharacter()
    self:CreateMapWindow()
    self.window:Show()
    self.window:Raise()
    self:RefreshMapWindow()
end
