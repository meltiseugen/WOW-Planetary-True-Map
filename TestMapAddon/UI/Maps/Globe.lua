local _, NS = ...
local addon = NS.MapAddon
local G = addon.MapGeometry
local Globe = {}
addon.MapGlobe = Globe
local PI, TAU = math.pi, 2 * math.pi
local FLAT_ZOOM = 1.35
local MAX_TRIANGLES = 4096
Globe.FLAT_ZOOM = FLAT_ZOOM

function Globe.Blend(view)
    return view.planetary and G.Smooth(1, FLAT_ZOOM, view.zoom) or 1
end

-- This is an illustrated atlas wrapped on a sphere, not canonical latitude/longitude.
function Globe.Project(view, u, v)
    local blend = Globe.Blend(view)
    local flatX, flatY = G.ToScreen(view, u, v)
    if blend >= 1 then return flatX, flatY, 1 end
    -- The planar endpoint must use the same constrained camera as the atlas.
    local width, height = G.Size(view)
    local centerX = width <= view.width and 0.5 or G.Clamp(view.x, view.width / (2 * width), 1 - view.width / (2 * width))
    local centerY = height <= view.height and 0.5 or G.Clamp(view.y, view.height / (2 * height), 1 - view.height / (2 * height))
    flatX, flatY = view.width * 0.5 + (u - centerX) * width, view.height * 0.5 + (v - centerY) * height
    local longitude, latitude, tilt = (u - view.x) * TAU, (0.5 - v) * PI, (0.5 - view.y) * PI
    local cosine, sine = math.cos(latitude), math.sin(latitude)
    local x = cosine * math.sin(longitude)
    local y = sine * math.cos(tilt) - cosine * math.cos(longitude) * math.sin(tilt)
    local z = sine * math.sin(tilt) + cosine * math.cos(longitude) * math.cos(tilt)
    local radius = math.min(view.width, view.height) * 0.45 * view.zoom
    return (view.width * 0.5 + radius * x) * (1 - blend) + flatX * blend,
        (view.height * 0.5 - radius * y) * (1 - blend) + flatY * blend, z
end

function Globe.Visible(view, depth)
    return depth >= -G.Smooth(0.15, 0.95, Globe.Blend(view)) * 1.01
end

function Globe.Unproject(view, screenX, screenY)
    if Globe.Blend(view) >= 1 then return G.ToMap(view, screenX, screenY) end
    local radius = math.min(view.width, view.height) * 0.45 * view.zoom
    local dx, dy = (screenX - view.width * 0.5) / radius, -(screenY - view.height * 0.5) / radius
    local squared = dx * dx + dy * dy
    if squared > 1 and Globe.Blend(view) < 0.1 then return end
    local depth = math.sqrt(math.max(0, 1 - squared))
    local tilt = (0.5 - view.y) * PI
    local u = view.x + math.atan2(dx, depth * math.cos(tilt) - dy * math.sin(tilt)) / TAU
    local v = 0.5 - math.asin(G.Clamp(dy * math.cos(tilt) + depth * math.sin(tilt), -1, 1)) / PI
    local epsilon = 0.0001
    for _ = 1, 7 do
        local x, y = Globe.Project(view, u, v)
        local ux, uy = Globe.Project(view, u + epsilon, v)
        local vx, vy = Globe.Project(view, u, v + epsilon)
        local a, b, c, d = (ux - x) / epsilon, (vx - x) / epsilon, (uy - y) / epsilon, (vy - y) / epsilon
        local determinant = a * d - b * c
        if math.abs(determinant) < 0.001 then break end
        local ex, ey = screenX - x, screenY - y
        u = u + G.Clamp((d * ex - b * ey) / determinant, -0.1, 0.1)
        v = G.Clamp(v + G.Clamp((a * ey - c * ex) / determinant, -0.1, 0.1), 0.001, 0.999)
        if math.abs(ex) + math.abs(ey) < 0.05 then break end
    end
    local x, y, z = Globe.Project(view, u, v)
    if not Globe.Visible(view, z) or math.abs(x - screenX) + math.abs(y - screenY) > 5 then return end
    if u < 0 or u > 1 then u = u % 1 end
    return u, v
end

function Globe.ZoomAt(view, zoom, x, y)
    if Globe.Blend(view) >= 1 and zoom >= FLAT_ZOOM then G.ZoomAt(view, zoom, x, y); return end
    local u, v = Globe.Unproject(view, x, y)
    view.zoom = G.Clamp(zoom, 1, view.maxZoom)
    G.Constrain(view)
    if not u then return end
    local epsilon = 0.0001
    for _ = 1, 5 do
        local px, py = Globe.Project(view, u, v)
        local oldX, oldY = view.x, view.y
        view.x = oldX + epsilon
        local ux, uy = Globe.Project(view, u, v)
        view.x, view.y = oldX, oldY + epsilon
        local vx, vy = Globe.Project(view, u, v)
        view.y = oldY
        local a, b, c, d = (ux - px) / epsilon, (vx - px) / epsilon, (uy - py) / epsilon, (vy - py) / epsilon
        local determinant = a * d - b * c
        if math.abs(determinant) < 0.001 then break end
        view.x = oldX + G.Clamp((d * (x - px) - b * (y - py)) / determinant, -0.08, 0.08)
        view.y = oldY + G.Clamp((a * (y - py) - c * (x - px)) / determinant, -0.08, 0.08)
        G.Constrain(view)
    end
end

function Globe.New(viewport)
    local frame = CreateFrame("Frame", nil, viewport)
    frame:SetAllPoints(viewport)
    frame:SetFrameLevel(viewport:GetFrameLevel() + 450)
    frame:EnableMouse(false)
    return setmetatable({ frame = frame, viewport = viewport, pool = {}, used = 0 }, { __index = Globe })
end

function Globe:Release()
    for _, texture in ipairs(self.pool) do texture:Hide(); texture:SetTexture(nil) end
    self.used = 0
    self.frame:Hide()
end

local function interpolate(a, b, t)
    local result = {}
    for _, key in ipairs({ "x", "y", "z", "s", "t" }) do result[key] = a[key] + (b[key] - a[key]) * t end
    return result
end

local function clip(polygon, horizon)
    local result = {}
    local previous = polygon[#polygon]
    for _, current in ipairs(polygon) do
        local inside, wasInside = current.z >= horizon, previous.z >= horizon
        if inside ~= wasInside then
            result[#result + 1] = interpolate(previous, current, (horizon - previous.z) / (current.z - previous.z))
        end
        if inside then result[#result + 1] = current end
        previous = current
    end
    return result
end

function Globe:Triangle(view, fileID, a, b, c, blend)
    if self.used >= MAX_TRIANGLES then self.budgetReached = true; return end
    local left, right = math.min(a.x, b.x, c.x), math.max(a.x, b.x, c.x)
    local top, bottom = math.min(a.y, b.y, c.y), math.max(a.y, b.y, c.y)
    if right < 0 or bottom < 0 or left > view.width or top > view.height or right - left < 0.01 or bottom - top < 0.01 then return end
    self.used = self.used + 1
    local texture = self.pool[self.used]
    if not texture then
        texture = self.frame:CreateTexture(nil, "ARTWORK")
        self.pool[self.used] = texture
    end
    if not texture.SetVertexOffset then self.unavailable = true; return end
    texture:SetTexture(fileID, "CLAMP", "CLAMP", "TRILINEAR")
    texture:SetTexCoord(a.s, a.t, b.s, b.t, c.s, c.t, c.s, c.t)
    texture:ClearAllPoints()
    texture:SetPoint("TOPLEFT", self.frame, "TOPLEFT", left, -top)
    texture:SetSize(right - left, bottom - top)
    texture:SetVertexOffset(1, a.x - left, top - a.y)
    texture:SetVertexOffset(2, b.x - left, bottom - b.y)
    texture:SetVertexOffset(3, c.x - right, top - c.y)
    texture:SetVertexOffset(4, c.x - right, bottom - c.y)
    if texture.SetSnapToPixelGrid then texture:SetSnapToPixelGrid(false) end
    if texture.SetTexelSnappingBias then texture:SetTexelSnappingBias(0) end
    local shade = 1 - (1 - blend) * 0.24 * (1 - G.Clamp((a.z + b.z + c.z) / 3, 0, 1))
    texture:SetVertexColor(shade, shade, shade)
    texture:Show()
end

function Globe:QueueTriangle(fileID, a, b, c)
    if #self.triangles >= MAX_TRIANGLES then self.budgetReached = true; return end
    self.triangles[#self.triangles + 1] = { fileID = fileID, a = a, b = b, c = c, depth = (a.z + b.z + c.z) / 3,
        layer = self.paintLayer or 0 }
end

function Globe:Patch(view, fileID, rect, uv, blend)
    local columns = math.max(1, math.ceil((rect.r - rect.l) * 48))
    local rows = math.max(1, math.ceil((rect.b - rect.t) * 24))
    local horizon = -G.Smooth(0.15, 0.95, blend) * 1.01
    local function point(x, y)
        local u, v = rect.l + (rect.r - rect.l) * x, rect.t + (rect.b - rect.t) * y
        local px, py, depth = Globe.Project(view, u, v)
        return { x = px, y = py, z = depth, s = uv[1] + (uv[2] - uv[1]) * x, t = uv[3] + (uv[4] - uv[3]) * y }
    end
    for row = 0, rows - 1 do
        for column = 0, columns - 1 do
            local polygon = clip({ point(column / columns, row / rows), point((column + 1) / columns, row / rows),
                point((column + 1) / columns, (row + 1) / rows), point(column / columns, (row + 1) / rows) }, horizon)
            for i = 2, #polygon - 1 do self:QueueTriangle(fileID, polygon[1], polygon[i], polygon[i + 1]) end
        end
    end
end

function Globe:Render(view, source)
    local blend = Globe.Blend(view)
    self.used, self.budgetReached, self.unavailable = 0, false, false
    self.triangles, self.paintLayer = {}, 0
    if blend >= 1 or not source.root then self:Release(); return 1 end
    local art = source:Art(source.root)
    if not art then self:Release(); return 1 end
    local flatAlpha = G.Smooth(0.65, 1, blend)
    self.frame:SetAlpha(1 - flatAlpha)
    self.frame:Show()
    local columns = math.ceil(art.width / art.tileWidth)
    for row = 0, math.ceil(art.height / art.tileHeight) - 1 do
        for column = 0, columns - 1 do
            local fileID = art.textures[row * columns + column + 1]
            if fileID then
                local w, h = math.min(art.tileWidth, art.width - column * art.tileWidth), math.min(art.tileHeight, art.height - row * art.tileHeight)
                self:Patch(view, fileID, { l = column * art.tileWidth / art.width, t = row * art.tileHeight / art.height,
                    r = (column * art.tileWidth + w) / art.width, b = (row * art.tileHeight + h) / art.height },
                    { 0, w / art.tileWidth, 0, h / art.tileHeight }, blend)
            end
        end
    end
    self.paintLayer = 1
    for _, piece in ipairs(source:Exploration(source.root)) do self:Patch(view, piece.fileID, piece.rect, piece.uv, blend) end
    -- Keep the far surface behind the near surface while the atlas unfolds.
    table.sort(self.triangles, function(a, b)
        if a.layer ~= b.layer then return a.layer < b.layer end
        return a.depth < b.depth
    end)
    for _, triangle in ipairs(self.triangles) do
        self:Triangle(view, triangle.fileID, triangle.a, triangle.b, triangle.c, blend)
    end
    self.triangles = nil
    for index = self.used + 1, #self.pool do self.pool[index]:Hide(); self.pool[index]:SetTexture(nil) end
    return flatAlpha
end
