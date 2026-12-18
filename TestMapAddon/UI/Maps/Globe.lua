local _, NS = ...
local addon = NS.MapAddon
local G = addon.MapGeometry
local Globe = {}
addon.MapGlobe = Globe
local PI, TAU = math.pi, 2 * math.pi
local FLAT_ZOOM = 1.35
local MAX_TRIANGLES = 4096
local AZEROTH = 947
local BACKDROP = "Interface\\AddOns\\TestMapAddon\\UI\\Maps\\Media\\DetailBackdrop\\"
Globe.FLAT_ZOOM = FLAT_ZOOM

function Globe.Configure(view, rootID)
    -- Reserve 36 degrees between the two edges of the Azeroth painting.
    view.azeroth = rootID == AZEROTH
    view.mapSpan = TAU * (view.azeroth and 0.90 or 0.65)
    view.longitudePeriod = TAU / view.mapSpan
    -- Match the scale of both axes before the inverse Mercator transform.
    view.mercatorSpan = view.mapSpan * view.artHeight / view.artWidth
end

function Globe.Blend(view)
    return view.planetary and G.Smooth(1, FLAT_ZOOM, view.zoom) or 1
end

function Globe.Radius(view)
    return math.min(view.width, view.height) * 0.48 * view.zoom
end

local function latitude(view, v)
    return 2 * math.atan(math.exp((0.5 - v) * view.mercatorSpan)) - PI * 0.5
end

local function mapY(view, angle)
    angle = G.Clamp(angle, -PI * 0.5 + 0.000001, PI * 0.5 - 0.000001)
    return 0.5 - math.log(math.tan(PI * 0.25 + angle * 0.5)) / view.mercatorSpan
end

local function wrapLongitude(view, u)
    local period = view.longitudePeriod
    return 0.5 + (u - 0.5 + period * 0.5) % period - period * 0.5
end

-- The captions and hatching are part of the painting. Spread the change
-- in scale across broad arcs so it cannot kink a single letter or coast.
local function islandX(u, v)
    local belt = 1 - G.Smooth(0.11, 0.34, math.abs(v - 0.5))
    local offset = u - 0.635
    local falloff = 1 / (1 + (offset / 0.16) ^ 4)
    local edge = G.Smooth(0, 0.18, math.min(u, 1 - u))
    return u - 0.25 * offset * belt * falloff * edge
end

-- Match the horizontal reduction near the equator. The displacement levels
-- off across Northrend and Pandaria, moving them to larger latitude circles
-- without squeezing them vertically. Taper around the flanking landmasses.
local function continentY(x, v)
    local weight = G.Smooth(0.08, 0.42, x) * (1 - G.Smooth(0.62, 0.88, x))
    return v - 0.08 * math.sin(3.55 * (v - 0.5)) * weight
end

local function onSphere(view, u, v)
    if not view.azeroth then return u, v end
    local x = islandX(u, v)
    return x, continentY(x, v)
end

-- Each step is monotone in its own axis. Undo them in reverse order for
-- dragging and cursor zoom, leaving coordinates in the extra ocean alone.
local function onAtlas(view, x, y)
    if not view.azeroth or x <= 0 or x >= 1 then return x, y end
    local lo, hi = 0, 1
    if y < continentY(x, lo) or y > continentY(x, hi) then return x, y < 0.5 and 0 or 1 end
    for _ = 1, 18 do
        local v = (lo + hi) * 0.5
        if continentY(x, v) < y then lo = v else hi = v end
    end
    local v = (lo + hi) * 0.5
    lo, hi = 0, 1
    for _ = 1, 18 do
        local u = (lo + hi) * 0.5
        if islandX(u, v) < x then lo = u else hi = u end
    end
    return (lo + hi) * 0.5, v
end

function Globe.Constrain(view)
    view.x, view.y = wrapLongitude(view, view.x), G.Clamp(view.y, 0.03, 0.97)
end

function Globe.Pan(view, dx, dy)
    if dx == 0 and dy == 0 then return end
    local radius = Globe.Radius(view)
    local x, y = onSphere(view, view.x, view.y)
    x = wrapLongitude(view, x - dx / (radius * view.mapSpan))
    y = mapY(view, latitude(view, y) + dy / radius)
    view.x, view.y = onAtlas(view, x, y)
    G.Constrain(view)
end

local function camera(view)
    local x, y = onSphere(view, view.x, view.y)
    local tilt = latitude(view, y)
    return { x = x, cosine = math.cos(tilt), sine = math.sin(tilt) }
end

local function projectSurface(view, u, v, blend, eye, oceanAngle)
    -- The planar endpoint must use the same constrained camera as the atlas.
    local width, height = G.Size(view)
    local centerX = width <= view.width and 0.5 or G.Clamp(view.x, view.width / (2 * width), 1 - view.width / (2 * width))
    local centerY = height <= view.height and 0.5 or G.Clamp(view.y, view.height / (2 * height), 1 - view.height / (2 * height))
    local flatU, flatV = u, v
    if oceanAngle then
        flatV = G.Clamp(v, 0, 1)
        -- Both ends of the ocean mesh share one meridian. Keep them together
        -- as the atlas unfolds, spanning the opening behind the map artwork.
        local gap = view.longitudePeriod - 1
        if u < 0 then flatU = -u / gap
        elseif u > 1 then flatU = 1 - (u - 1) / gap end
    end
    local flatX, flatY = view.width * 0.5 + (flatU - centerX) * width, view.height * 0.5 + (flatV - centerY) * height
    local sx, sy = u, v
    if not oceanAngle then sx, sy = onSphere(view, u, v) end
    local angle = oceanAngle or latitude(view, sy)
    local longitude = (sx - eye.x) * view.mapSpan
    local cosine, sine = math.cos(angle), math.sin(angle)
    local x = cosine * math.sin(longitude)
    local y = sine * eye.cosine - cosine * math.cos(longitude) * eye.sine
    local z = sine * eye.sine + cosine * math.cos(longitude) * eye.cosine
    local radius = Globe.Radius(view)
    return (view.width * 0.5 + radius * x) * (1 - blend) + flatX * blend,
        (view.height * 0.5 - radius * y) * (1 - blend) + flatY * blend, z
end

-- The globe mesh and pins share the same placement and flat endpoint.
function Globe.Project(view, u, v)
    local blend = Globe.Blend(view)
    if blend >= 1 then
        local x, y = G.ToScreen(view, u, v)
        return x, y, 1
    end
    return projectSurface(view, u, v, blend, camera(view))
end

function Globe.Visible(view, depth)
    return depth >= -G.Smooth(0.15, 0.95, Globe.Blend(view)) * 1.01
end

function Globe.Unproject(view, screenX, screenY)
    if Globe.Blend(view) >= 1 then return G.ToMap(view, screenX, screenY) end
    local radius = Globe.Radius(view)
    local dx, dy = (screenX - view.width * 0.5) / radius, -(screenY - view.height * 0.5) / radius
    local squared = dx * dx + dy * dy
    if squared > 1 and Globe.Blend(view) < 0.1 then return end
    local depth = math.sqrt(math.max(0, 1 - squared))
    local eye = camera(view)
    local x = wrapLongitude(view, eye.x + math.atan2(dx, depth * eye.cosine - dy * eye.sine) / view.mapSpan)
    local y = mapY(view, math.asin(G.Clamp(dy * eye.cosine + depth * eye.sine, -1, 1)))
    local u, v = onAtlas(view, x, y)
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
    if u < 0 or u > 1 or v < 0 or v > 1 then return end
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

-- Distances on the 1280 x 853 Azeroth painting. The metal corners, torn
-- parchment and dark rim have different extents. Keep the land near the
-- north edge, the eastern islands and the two southern captions intact.
local function frameCoverage(u, v)
    local x, y = u * 1280, v * 853
    local right, bottom = 1280 - x, 853 - y
    local north = G.Smooth(80, 190, math.abs(x - 640))
    local east = G.Smooth(42, 94, math.abs(y - 327))
    local south = G.Smooth(250, 375, math.abs(x - 501))
    local west = G.Smooth(55, 140, math.abs(y - 345))
    local openEast = east * G.Smooth(18, 60, math.abs(y - 570))
    local openSouth = G.Smooth(100, 160, math.abs(x - 345)) * G.Smooth(85, 165, math.abs(x - 630))
    -- Break up the rectangular edge in open water, clear of the islands and labels.
    local shore = 9 * math.sin(y * 0.041) + 6 * math.sin(y * 0.076 + 1.8)
    local swell = 11 * math.sin(x * 0.029) + 5 * math.sin(x * 0.065)
    return math.min(
        (y - 19 - (35 + swell) * north) / (13 + 53 * north),
        (bottom - 46 - 13 * south - math.max(0, swell) * openSouth) / (10 + 52 * openSouth),
        (x - 31 - (22 + shore) * west) / (33 + 57 * west),
        (right - 6 - 24 * east - (12 - shore) * openEast) / (6 + 8 * east + 54 * openEast),
        (x + y - 294) / 65, (right + bottom - 291) / 22,
        (right + y - 167) / 53, (x + bottom - 174) / 58)
end

local function interpolate(a, b, t)
    local result = {}
    for _, key in ipairs({ "x", "y", "z", "s", "t", "coverage", "alpha" }) do result[key] = a[key] + (b[key] - a[key]) * t end
    return result
end

local function clip(polygon, field, limit)
    local result = {}
    local previous = polygon[#polygon]
    for _, current in ipairs(polygon) do
        local inside, wasInside = current[field] >= limit, previous[field] >= limit
        if inside ~= wasInside then
            local point = interpolate(previous, current, (limit - previous[field]) / (current[field] - previous[field]))
            point[field] = limit
            result[#result + 1] = point
        end
        if inside then result[#result + 1] = current end
        previous = current
    end
    return result
end

function Globe:Triangle(view, fileID, a, b, c, blend, layer)
    if self.used >= MAX_TRIANGLES then self.budgetReached = true; return end
    local left, right = math.min(a.x, b.x, c.x), math.max(a.x, b.x, c.x)
    local top, bottom = math.min(a.y, b.y, c.y), math.max(a.y, b.y, c.y)
    if right - left < 0.01 or bottom - top < 0.01 then return end
    self.used = self.used + 1
    local texture = self.pool[self.used]
    if not texture then
        texture = self.frame:CreateTexture(nil, "ARTWORK")
        self.pool[self.used] = texture
    end
    if not texture.SetVertexOffset then self.unavailable = true; return end
    -- Lua queue order does not order textures within a native draw layer.
    -- Reset pooled textures as they move between ocean, atlas and overlays.
    local wrap = layer == -2 and "REPEAT" or "CLAMP"
    texture:SetDrawLayer(layer < 0 and "BACKGROUND" or "ARTWORK", layer)
    texture:SetTexture(fileID, wrap, wrap, "TRILINEAR")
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
    if a.alpha == c.alpha then
        texture:SetVertexColor(shade, shade, shade, a.alpha)
    else
        -- The two left vertices are a,b. Both right vertices collapse to c.
        texture:SetGradient("HORIZONTAL", CreateColor(shade, shade, shade, a.alpha),
            CreateColor(shade, shade, shade, c.alpha))
    end
    texture:Show()
end

function Globe:QueueTriangle(fileID, a, b, c)
    if math.max(a.x, b.x, c.x) < 0 or math.max(a.y, b.y, c.y) < 0
        or math.min(a.x, b.x, c.x) > self.width or math.min(a.y, b.y, c.y) > self.height then return end
    -- A native gradient has two endpoint colours. Split a three-opacity
    -- triangle along the line through its middle opacity to match both sides.
    if a.alpha ~= b.alpha then
        if a.alpha == c.alpha then a, b, c = c, a, b
        elseif b.alpha == c.alpha then a, b, c = b, c, a
        else
            if a.alpha > b.alpha then a, b = b, a end
            if b.alpha > c.alpha then b, c = c, b end
            if a.alpha > b.alpha then a, b = b, a end
            local mid = interpolate(a, c, (b.alpha - a.alpha) / (c.alpha - a.alpha))
            mid.alpha = b.alpha
            self:QueueTriangle(fileID, b, mid, a)
            self:QueueTriangle(fileID, mid, b, c)
            return
        end
    end
    if a.alpha == 0 and c.alpha == 0 then return end
    if #self.triangles >= MAX_TRIANGLES then self.budgetReached = true; return end
    self.triangles[#self.triangles + 1] = { fileID = fileID, a = a, b = b, c = c, depth = (a.z + b.z + c.z) / 3,
        layer = self.paintLayer or 0 }
end

-- Adjacent cells share vertices. Keep raw frame coverage separate from the
-- final alpha so clipping a cell never changes the next cell's boundary.
function Globe:Grid(fileID, columns, rows, point, blend, trim)
    local horizon = -G.Smooth(0.15, 0.95, blend) * 1.01
    local previous
    for row = 0, rows do
        local current = {}
        for column = 0, columns do
            current[column] = point(column / columns, row / rows)
            if previous and column > 0 then
                local a, b, c, d = previous[column-1], previous[column], current[column], current[column-1]
                if math.max(a.z, b.z, c.z, d.z) >= horizon then
                    local polygon = { a, b, c, d }
                    if math.min(a.z, b.z, c.z, d.z) < horizon then polygon = clip(polygon, "z", horizon) end
                    if trim and math.min(a.coverage, b.coverage, c.coverage, d.coverage) < 1 then
                        polygon = clip(polygon, "coverage", 0)
                        for _, vertex in ipairs(polygon) do vertex.alpha = G.Smooth(0, 1, vertex.coverage) end
                    end
                    for i = 2, #polygon - 1 do self:QueueTriangle(fileID, polygon[1], polygon[i], polygon[i + 1]) end
                end
            end
        end
        previous = current
    end
end

function Globe:Patch(view, fileID, rect, uv, blend)
    -- Retain the angular mesh density as the artwork occupies less of the sphere.
    local columns = math.max(1, math.floor((rect.r - rect.l) * view.mapSpan * 24 / PI + 0.5))
    local rowSpan = (latitude(view, rect.t) - latitude(view, rect.b)) * 24 / PI
    -- The equatorward shift increases the angular height of the polar tiles.
    -- Use a common subdivision count across each row to keep shared edges aligned.
    local rows = math.max(1, self.trimFrame and math.floor(rowSpan + 0.5) or math.ceil(rowSpan))
    if self.trimFrame and (rect.b - rect.t) >= 0.09 then rows = math.max(2, rows) end
    local trim = self.trimFrame and (rect.l < 0.29 or rect.r > 0.71 or rect.t < 0.14 or rect.b > 0.86)
    if trim then
        if rect.l < 0.05 or rect.r > 0.95 then columns = math.max(columns, math.ceil((rect.r - rect.l) * 96)) end
        if rect.t < 0.08 or rect.b > 0.92 then rows = math.max(rows, math.ceil((rect.b - rect.t) * 64)) end
    end
    local function point(x, y)
        local u, v = rect.l + (rect.r - rect.l) * x, rect.t + (rect.b - rect.t) * y
        local px, py, depth = projectSurface(view, u, v, blend, self.eye)
        return { x = px, y = py, z = depth, s = uv[1] + (uv[2] - uv[1]) * x, t = uv[3] + (uv[4] - uv[3]) * y,
            coverage = trim and frameCoverage(u, v) or 1, alpha = 1 }
    end
    self:Grid(fileID, columns, rows, point, blend, trim)
end

-- Clear hatched water west of Northrend on the 1280 x 853 world painting.
-- Resolve the native texture and UVs from the actual art layer and tile size.
local function oceanSample(art)
    if art.artID ~= 970 then return end
    local w, h = art.width / 1280, art.height / 853
    local tw, th = art.tileWidth, art.tileHeight
    local col, row = math.floor(384 * w / tw), math.floor(214 * h / th)
    local l, t = col * tw, row * th
    local x1, x2 = math.max(3, 346 * w - l), math.min(tw - 3, 423 * w - l)
    local y1, y2 = math.max(3, 176 * h - t), math.min(th - 3, 252 * h - t)
    if x2 - x1 < 54 * w or y2 - y1 < 54 * h then return end
    return art.textures[row * math.ceil(art.width / tw) + col + 1],
        x1 / tw, (x2 - x1) / tw, y1 / th, (y2 - y1) / th
end

function Globe:Ocean(view, blend, art)
    local backdrop = addon.MapOceanBackdrops[art.artID] and art.artID or 118
    local sample, left, width, top, height = oceanSample(art)
    local inkOpacity = 1 - G.Smooth(0.65, 0.95, blend)
    local seamFade = G.Smooth(0, 0.25, blend)
    local ink = false
    local function point(column, row)
        local u = 0.5 + (column - 0.5) * view.longitudePeriod
        local angle = (0.5 - row) * PI
        local v = mapY(view, angle)
        local x, y, z = projectSurface(view, u, v, blend, self.eye, angle)
        local s, t, alpha = 5 * column, 2.5 * row, 1
        if view.azeroth and not ink then
            -- Map the exposed polar paper as two discs. All longitudes now
            -- sample the same point at each pole instead of forming spokes.
            local radius = 2.5 * math.min(row, 1 - row)
            s = 1.25 + radius * math.cos(column * TAU)
            t = 1.25 + radius * math.sin(column * TAU)
        elseif ink then
            -- Reflect at shared edges, vary the sampling across the sphere and
            -- close on the same phase at +/-180 degrees. Fade before the poles.
            local lon = column * TAU
            local sx = math.abs((column * 16) % 2 - 1)
            local sy = math.abs((row * 8) % 2 - 1)
            s = left + width * (0.11 + 0.78 * sx + 0.10 * math.sin(5 * lon + 7 * angle))
            t = top + height * (0.08 + 0.84 * sy + 0.06 * math.sin(3 * lon - 5 * angle))
            alpha = inkOpacity * (0.68 + 0.13 * math.sin(7 * angle + 0.6)) * (1 - G.Smooth(0.90, 1.42, math.abs(angle)))
            -- Only the paper should stretch across the widening seam.
            if u < 0 or u > 1 then alpha = alpha * (1 - seamFade) end
        end
        -- Skip the underlay well inside the opaque portion of the painting.
        if self.trimFrame and u > 0.16 and u < 0.84 and v > 0.27 and v < 0.73 then alpha = 0 end
        return { x = x, y = y, z = z, s = s, t = t, coverage = 1, alpha = alpha }
    end
    self.paintLayer = -2
    self:Grid(BACKDROP .. backdrop .. ".blp", 32, 16, point, blend, false)
    if sample and inkOpacity > 0 then
        ink, self.paintLayer = true, -1
        self:Grid(sample, 32, 16, point, blend, false)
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
    self.eye = camera(view)
    self.width, self.height = view.width, view.height
    self.trimFrame = source.root.mapID == AZEROTH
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
    -- Reserve the triangle budget for map art first. The native draw layers
    -- still keep both ocean passes behind it.
    self:Ocean(view, blend, art)
    -- Keep the far surface behind the near surface while the atlas unfolds.
    table.sort(self.triangles, function(a, b)
        if a.layer ~= b.layer then return a.layer < b.layer end
        return a.depth < b.depth
    end)
    for _, triangle in ipairs(self.triangles) do
        self:Triangle(view, triangle.fileID, triangle.a, triangle.b, triangle.c, blend, triangle.layer)
    end
    self.triangles = nil
    for index = self.used + 1, #self.pool do self.pool[index]:Hide(); self.pool[index]:SetTexture(nil) end
    return flatAlpha
end
