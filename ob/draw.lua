--[[
Low-level drawing onto a Blitbuffer: thick lines, strokes and stamped symbols.
Used for live ink (straight onto the screen buffer), for each box's own
buffer, and for PNG exports.
]]
local Symbols = require("ob/symbols")

local Draw = {}

local floor, abs, max, min = math.floor, math.abs, math.max, math.min

-- Thick line from (x0,y0) to (x1,y1). clip = {x, y, w, h} keeps ink inside a box.
function Draw.line(bb, x0, y0, x1, y1, size, color, clip)
    local dx, dy = x1 - x0, y1 - y0
    local n = max(abs(dx), abs(dy))
    if n < 1 then n = 1 end
    local half = floor(size / 2)
    local cx, cy, cw, ch
    if clip then cx, cy, cw, ch = clip[1], clip[2], clip[3], clip[4] end
    for i = 0, n do
        local x = floor(x0 + dx * i / n + 0.5) - half
        local y = floor(y0 + dy * i / n + 0.5) - half
        local w, h = size, size
        if clip then
            if x < cx then w = w - (cx - x); x = cx end
            if y < cy then h = h - (cy - y); y = cy end
            if x + w > cx + cw then w = cx + cw - x end
            if y + h > cy + ch then h = cy + ch - y end
        end
        if w > 0 and h > 0 then
            bb:paintRect(x, y, w, h, color)
        end
    end
end

-- A stroke is a flat list {x1, y1, x2, y2, ...} in the box's saved
-- coordinate space; sx/sy scale it to the current size; ox/oy offset it.
function Draw.stroke(bb, pts, ox, oy, sx, sy, size, color, clip)
    local n = #pts
    if n < 2 then return end
    if n == 2 then
        local x, y = ox + pts[1] * sx, oy + pts[2] * sy
        Draw.line(bb, x, y, x, y, size + 1, color, clip)
        return
    end
    for i = 1, n - 3, 2 do
        Draw.line(bb, ox + pts[i] * sx, oy + pts[i + 1] * sy,
            ox + pts[i + 2] * sx, oy + pts[i + 3] * sy, size, color, clip)
    end
end

-- Draw a symbol (see symbols.lua) with its top-left at (x, y), s pixels square.
function Draw.symbol(bb, sym, x, y, s, size, color, clip)
    local def = Symbols.byId[sym]
    if not def then return end
    local k = s / 40
    for _, path in ipairs(def.paths) do
        for i = 1, #path - 3, 2 do
            Draw.line(bb, x + path[i] * k, y + path[i + 1] * k,
                x + path[i + 2] * k, y + path[i + 3] * k, size, color, clip)
        end
    end
    for _, dot in ipairs(def.dots or {}) do
        local r = max(2, floor(dot[3] * k))
        bb:paintRect(floor(x + dot[1] * k - r), floor(y + dot[2] * k - r), 2 * r, 2 * r, color)
    end
end

-- Render a saved ink record {w, h, strokes, stamps} into bb at (ox, oy) sized w x h.
function Draw.ink(bb, data, ox, oy, w, h, size, color)
    if not data then return end
    local sx = data.w and data.w > 0 and (w / data.w) or 1
    local sy = data.h and data.h > 0 and (h / data.h) or 1
    local clip = { ox, oy, w, h }
    for _, pts in ipairs(data.strokes or {}) do
        Draw.stroke(bb, pts, ox, oy, sx, sy, size, color, clip)
    end
    for _, st in ipairs(data.stamps or {}) do
        local s = st.s * min(sx, sy)
        Draw.symbol(bb, st.sym, ox + st.x * sx - s / 2, oy + st.y * sy - s / 2, s, size, color, clip)
    end
end

return Draw
