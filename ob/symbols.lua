--[[
Network diagram symbols, drawn as polylines on a 40 x 40 grid.
Each symbol: id, label, paths = { {x1,y1,x2,y2,...}, ... }, optional dots = { {x, y, r} }.
The ids are written into the export so a sketch can be redrawn in Visio/draw.io.
]]
local cos, sin, pi = math.cos, math.sin, math.pi

local function rect(x, y, w, h)
    return { x, y, x + w, y, x + w, y + h, x, y + h, x, y }
end

local function arc(cx, cy, r, a0, a1, n)
    n = n or 16
    local p = {}
    for i = 0, n do
        local a = a0 + (a1 - a0) * i / n
        p[#p + 1] = cx + r * cos(a)
        p[#p + 1] = cy + r * sin(a)
    end
    return p
end

local function circle(cx, cy, r)
    return arc(cx, cy, r, 0, 2 * pi, 20)
end

local list = {
    { id = "internet", label = "Internet", paths = {
        -- cloud: three bumps on a flat base
        { 10, 30, 31, 30 },
        arc(11, 23, 7, pi / 2, 3 * pi / 2, 10),
        arc(20, 17, 9, pi, 2 * pi, 12),
        arc(30, 23, 7, -pi / 2, pi / 2, 10),
    } },
    { id = "modem", label = "Modem", paths = { rect(5, 14, 30, 13) },
        dots = { { 13, 20.5, 2 }, { 20, 20.5, 2 }, { 27, 20.5, 2 } } },
    { id = "firewall", label = "Firewall", paths = {
        rect(6, 8, 28, 24), { 6, 16, 34, 16 }, { 6, 24, 34, 24 },
        { 20, 8, 20, 16 }, { 13, 16, 13, 24 }, { 27, 16, 27, 24 }, { 20, 24, 20, 32 },
    } },
    { id = "switch", label = "Switch", paths = {
        rect(4, 12, 32, 16),
        { 10, 17, 26, 17 }, { 23, 14, 26, 17, 23, 20 },
        { 30, 23, 14, 23 }, { 17, 20, 14, 23, 17, 26 },
    } },
    { id = "ap", label = "Wi-Fi AP", paths = {
        arc(20, 29, 8, -pi * 0.8, -pi * 0.2, 10),
        arc(20, 29, 15, -pi * 0.8, -pi * 0.2, 14),
    }, dots = { { 20, 29, 3 } } },
    { id = "server", label = "Server", paths = {
        rect(11, 5, 18, 30), { 14, 13, 26, 13 }, { 14, 20, 26, 20 }, { 14, 27, 26, 27 },
    } },
    { id = "nas", label = "NAS", paths = {
        rect(6, 9, 28, 22), circle(14.5, 20, 4), circle(25.5, 20, 4),
    } },
    { id = "backup", label = "Backup appl.", paths = {
        rect(6, 9, 28, 22),
        arc(20, 20, 6, -pi * 0.3, pi * 1.6, 16),
        { 21, 13, 25, 15.5, 22, 18.5 },
    } },
    { id = "ups", label = "UPS", paths = {
        rect(9, 7, 22, 26), { 22, 11, 16, 20, 23, 20, 19, 29 },
    } },
    { id = "pc", label = "PC", paths = {
        rect(5, 7, 30, 19), { 20, 26, 20, 32 }, { 14, 33, 26, 33 },
    } },
    { id = "printer", label = "Printer", paths = {
        { 12, 16, 12, 7, 28, 7, 28, 16 }, rect(5, 16, 30, 12), rect(12, 24, 16, 9),
    } },
    { id = "phone", label = "Phone", paths = {
        rect(8, 19, 24, 14),
        { 6, 18, 6, 15, 12, 11, 28, 11, 34, 15, 34, 18, 28, 18, 28, 15, 12, 15, 12, 18, 6, 18 },
    } },
}

-- Phase icons (not part of the diagram key). A phase's "icon" in its JSON names one.
local phase_icons = {
    { id = "walkthrough", label = "Walkthrough", paths = {          -- clipboard
        rect(9, 7, 22, 28), rect(15, 4, 10, 6),
        { 14, 16, 26, 16 }, { 14, 22, 26, 22 }, { 14, 28, 22, 28 },
    } },
    { id = "onboarding", label = "Onboarding", paths = {            -- download into a tray
        { 20, 5, 20, 24 }, { 13, 17, 20, 24, 27, 17 },
        { 7, 24, 7, 33, 33, 33, 33, 24 },
    } },
    { id = "hardening", label = "Hardening", paths = {              -- shield with a check
        { 20, 4, 33, 9, 33, 19, 30, 27, 20, 35, 10, 27, 7, 19, 7, 9, 20, 4 },
        { 14, 19, 19, 24, 27, 14 },
    } },
}

local byId = {}
for _, s in ipairs(list) do byId[s.id] = s end
for _, s in ipairs(phase_icons) do byId["phase:" .. s.id] = s end

return {
    list = list,
    byId = byId,
    legend = "Tap a symbol, then the page.   Solid = Ethernet · Dashed = wireless · Thick = WAN · Dashed box = VLAN (write #)",
}
