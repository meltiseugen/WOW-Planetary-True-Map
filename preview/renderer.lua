-- Adapt WoW texture calls to a stream of WebGL vertices. The production
-- modules own projection, clipping, mesh density, UVs, shading and input.
local geometry, ocean, globe = ...
local ns = { MapAddon = {} }
local size, cols, width, height = 256, 15, 3840, 2560
local art = { artID = 970, width = width, height = height, tileWidth = size, tileHeight = size, textures = {} }
for i = 1, cols * (height / size) do art.textures[i] = i end
local source = { root = { mapID = 947 }, Art = function() return art end, Exploration = function() return {} end }
local function noop() end
local vertices = {}
local function vertex(x, y, s, t, shade, alpha, paper)
    vertices[#vertices + 1] = string.pack("<fffffff", x, y, s, t, shade, alpha, paper)
end

local frame = { SetAllPoints = noop, SetFrameLevel = noop, EnableMouse = noop, Show = noop, Hide = noop,
    GetFrameLevel = function() return 0 end, SetAlpha = function(self, a) self.alpha = a end }
local texture = { ClearAllPoints = noop, Hide = noop, SetDrawLayer = noop }
function frame:CreateTexture()
    return setmetatable({ uv = {}, pos = {} }, { __index = texture })
end
function texture:SetTexture(id) self.id = id end
function texture:SetTexCoord(...)
    for i = 1, 6 do self.uv[i] = select(i, ...) end
end
function texture:SetPoint(_, _, _, x, y) self.left, self.top = x, -y end
function texture:SetSize(w, h) self.w, self.h = w, h end
function texture:SetVertexOffset(i, dx, dy)
    self.pos[i*2-1] = self.left + (i > 2 and self.w or 0) + dx
    self.pos[i*2] = self.top + (i % 2 == 0 and self.h or 0) - dy
end
function texture:SetVertexColor(shade, _, _, alpha)
    self.shade, self.a, self.b = shade, alpha or 1, alpha or 1
end
function texture:SetGradient(_, left, right)
    self.shade, self.a, self.b = left[1], left[4], right[4]
end
function texture:Show()
    local paper = type(self.id) == "string"
    local tile = paper and 0 or self.id - 1
    for i = 1, 5, 2 do
        local s, t = self.uv[i], self.uv[i+1]
        if not paper then
            s = (tile % cols + s) * size / width
            t = (math.floor(tile / cols) + t) * size / height
        end
        vertex(self.pos[i], self.pos[i+1], s, t, self.shade,
            frame.alpha * (i == 5 and self.b or self.a), paper and 1 or 0)
    end
end

local env = {
    ipairs = ipairs, pairs = pairs, select = select, type = type, tonumber = tonumber, tostring = tostring,
    table = table, string = string, setmetatable = setmetatable, unpack = table.unpack,
    math = setmetatable({ atan2 = math.atan }, { __index = math }),
    CreateColor = function(...) return {...} end, CreateFrame = function() return frame end,
}
local function loadModule(text, name)
    assert(load(text, "@" .. name, "t", env))("TestMapAddon", ns)
end
loadModule(geometry, "Geometry.lua")
loadModule(ocean, "OceanIndex.lua")
loadModule(globe, "Globe.lua")
local G, Globe = ns.MapAddon.MapGeometry, ns.MapAddon.MapGlobe
local mesh = Globe.New(frame)

return function(w, h, x, y, zoom, dx, dy, target, cx, cy, flatMode)
    local view = { width = w, height = h, x = x, y = y, zoom = zoom, maxZoom = 6,
        planetary = flatMode == 0, artWidth = width, artHeight = height }
    Globe.Configure(view, source.root.mapID)
    G.Constrain(view)
    if dx ~= 0 or dy ~= 0 then
        if Globe.Blend(view) < 1 then Globe.Pan(view, dx, dy) else G.Pan(view, dx, dy) end
    end
    if target ~= zoom then
        if view.planetary then Globe.ZoomAt(view, target, cx, cy) else G.ZoomAt(view, target, cx, cy) end
    end
    vertices = {}
    local opacity = mesh:Render(view, source)
    local surface = table.concat(vertices)
    vertices = {}
    if opacity > 0.005 then
        local flat = {}
        for k, value in pairs(view) do flat[k] = value end
        flat.planetary = false
        G.Constrain(flat)
        local l, t = G.ToScreen(flat, 0, 0)
        local r, b = G.ToScreen(flat, 1, 1)
        vertex(l,t,0,0,1,opacity,0)
        vertex(r,t,1,0,1,opacity,0)
        vertex(r,b,1,1,1,opacity,0)
        vertex(l,t,0,0,1,opacity,0)
        vertex(r,b,1,1,1,opacity,0)
        vertex(l,b,0,1,1,opacity,0)
    end
    return table.concat(vertices) .. surface, view.x, view.y, view.zoom, mesh.budgetReached
end
