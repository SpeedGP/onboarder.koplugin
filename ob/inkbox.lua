--[[
InkBox: a box you write in with the pen. Used for every field, the notes
areas, the notes pages and the diagram page.

Refresh strategy (this is what keeps the screen in sync):
  * while the pen moves, each new segment is drawn straight onto the screen
    buffer and refreshed with the "fast" e-ink mode, only in that small area
  * when the pen lifts, the box gets a clean "ui" refresh
  * switching tabs, phases, pages or items redraws the whole screen with a
    flashing refresh that clears ghosting (see clientview.lua)
  * the header has a Refresh button that forces a full flash at any time

Handwriting is stored as strokes (lists of points), never converted to text.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local Draw = require("ob/draw")
local UI = require("ob/ui")

local Screen = Device.screen
local floor, min, max = math.floor, math.min, math.max

local InkBox = InputContainer:extend{
    key = nil,        -- storage key
    width = nil,
    height = nil,
    label = nil,      -- small gray label in the top-left corner
    lines = false,    -- ruled lines (notes)
    grid = false,     -- dot grid (diagram)
    client = nil,
    view = nil,       -- the ClientView, for the current tool and callbacks
    bordersize = nil,
}

local GESTURES = {
    InkTouch = "touch", InkPan = "pan", InkHoldPan = "hold_pan",
    InkRelease = "pan_release", InkHoldRelease = "hold_release",
    InkTap = "tap", InkSwipe = "swipe", InkHold = "hold",
}

function InkBox:init()
    UI.init()
    local bs = self.bordersize or UI.border
    self.inset = bs
    self.iw = self.width - 2 * bs
    self.ih = self.height - 2 * bs
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.data = self.client:loadInk(self.key)
    if not self.data.w then
        self.data.w, self.data.h = self.iw, self.ih
    end
    if self.label then
        self.label_widget = TextWidget:new{ text = self.label, face = UI.face_label, fgcolor = UI.LABEL,
            max_width = self.iw - 2 * UI.gap }
    end
    self.bb = Blitbuffer.new(self.iw, self.ih, Blitbuffer.TYPE_BB8)
    self:render()
    self.ges_events = {}
    for event, ges in pairs(GESTURES) do
        self.ges_events[event] = { GestureRange:new{ ges = ges, range = function() return self.dimen end } }
    end
end

function InkBox:free()
    if self.bb then
        self.bb:free()
        self.bb = nil
    end
end

function InkBox:onCloseWidget()
    self:free()
end

-- Redraw the box's own buffer from the saved strokes.
function InkBox:render()
    local bb = self.bb
    if not bb then return end
    bb:fill(UI.WHITE)
    if self.lines then
        local top = self.label_widget and self.label_widget:getSize().h or 0
        local y = top + UI.line_h
        while y < self.ih - 2 do
            bb:paintRect(UI.gap, y, self.iw - 2 * UI.gap, 1, UI.RULE)
            y = y + UI.line_h
        end
    end
    if self.grid then
        local step = UI.grid_step
        local dot = max(2, floor(step / 10))
        for y = floor(step / 2), self.ih - 1, step do
            for x = floor(step / 2), self.iw - 1, step do
                bb:paintRect(x, y, dot, dot, Blitbuffer.COLOR_GRAY)
            end
        end
    end
    Draw.ink(bb, self.data, 0, 0, self.iw, self.ih, UI.pen, UI.BLACK)
end

function InkBox:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    if self.bb then
        bb:blitFrom(self.bb, x + self.inset, y + self.inset, 0, 0, self.iw, self.ih)
    end
    bb:paintBorder(x, y, self.width, self.height, self.inset, UI.BLACK)
    if self.label_widget then
        self.label_widget:paintTo(bb, x + self.inset + UI.gap, y + self.inset + floor(UI.gap / 3))
    end
end

---------------------------------------------------------------------------
-- Coordinates
---------------------------------------------------------------------------
function InkBox:toLocal(pos)
    local lx = pos.x - self.dimen.x - self.inset
    local ly = pos.y - self.dimen.y - self.inset
    return max(0, min(self.iw - 1, lx)), max(0, min(self.ih - 1, ly))
end

-- Saved strokes use the box size from when the first stroke was written,
-- so a box that changes size later still shows its ink in place.
function InkBox:toData(lx, ly)
    return lx * self.data.w / self.iw, ly * self.data.h / self.ih
end

function InkBox:clip()
    return { self.dimen.x + self.inset, self.dimen.y + self.inset, self.iw, self.ih }
end

-- Draw a segment live: into our buffer and straight onto the screen, then a
-- fast refresh of just that small rectangle.
function InkBox:liveSegment(lx0, ly0, lx1, ly1)
    if not self.bb then return end
    Draw.line(self.bb, lx0, ly0, lx1, ly1, UI.pen, UI.BLACK, { 0, 0, self.iw, self.ih })
    local ox, oy = self.dimen.x + self.inset, self.dimen.y + self.inset
    Draw.line(Screen.bb, ox + lx0, oy + ly0, ox + lx1, oy + ly1, UI.pen, UI.BLACK, self:clip())
    local pad = UI.pen + 2
    local rx, ry = ox + min(lx0, lx1) - pad, oy + min(ly0, ly1) - pad
    local region = Geom:new{ x = rx, y = ry,
        w = math.abs(lx1 - lx0) + 2 * pad, h = math.abs(ly1 - ly0) + 2 * pad }
    UIManager:setDirty(nil, function() return "fast", region end)
end

-- Repaint the whole box onto the screen and give it a clean refresh.
function InkBox:repaintNow()
    self:render()
    if self.bb then
        Screen.bb:blitFrom(self.bb, self.dimen.x + self.inset, self.dimen.y + self.inset, 0, 0, self.iw, self.ih)
    end
    UIManager:setDirty(self.view, function() return "ui", self.dimen end)
end

---------------------------------------------------------------------------
-- Pen
---------------------------------------------------------------------------
function InkBox:tool()
    return self.view and self.view.tool or "pen"
end

function InkBox:startStroke(pos)
    if self.view then self.view:commitActive(self) end
    local lx, ly = self:toLocal(pos)
    local dx, dy = self:toData(lx, ly)
    self.cur = { dx, dy }
    self.last = { lx, ly }
    if self.view then self.view.active_box = self end
end

function InkBox:extendStroke(pos)
    if not self.cur then
        self:startStroke(pos)
        return
    end
    local lx, ly = self:toLocal(pos)
    if math.abs(lx - self.last[1]) < 1 and math.abs(ly - self.last[2]) < 1 then return end
    self:liveSegment(self.last[1], self.last[2], lx, ly)
    local dx, dy = self:toData(lx, ly)
    self.cur[#self.cur + 1] = dx
    self.cur[#self.cur + 1] = dy
    self.last = { lx, ly }
end

function InkBox:commit()
    local cur = self.cur
    self.cur, self.last = nil, nil
    if self.view and self.view.active_box == self then self.view.active_box = nil end
    if not cur or #cur < 2 then return end
    if #cur == 2 then
        -- a dot: draw it so it shows up
        local lx, ly = cur[1] * self.iw / self.data.w, cur[2] * self.ih / self.data.h
        self:liveSegment(lx, ly, lx, ly)
    end
    table.insert(self.data.strokes, cur)
    self.client:saveInk(self.key, self.data)
    if self.view then self.view:onInkChanged(self, "stroke") end
end

function InkBox:eraseAt(pos)
    local lx, ly = self:toLocal(pos)
    local dx, dy = self:toData(lx, ly)
    local r = UI.eraser_r * self.data.w / self.iw
    local r2 = r * r
    local removed = false
    local strokes = self.data.strokes
    for i = #strokes, 1, -1 do
        local pts = strokes[i]
        for j = 1, #pts - 1, 2 do
            local ex, ey = pts[j] - dx, pts[j + 1] - dy
            if ex * ex + ey * ey <= r2 then
                table.remove(strokes, i)
                removed = true
                break
            end
        end
    end
    local stamps = self.data.stamps
    for i = #stamps, 1, -1 do
        local st = stamps[i]
        local half = st.s / 2
        if math.abs(st.x - dx) <= half and math.abs(st.y - dy) <= half then
            table.remove(stamps, i)
            removed = true
        end
    end
    if removed then
        self.client:saveInk(self.key, self.data)
        self:repaintNow()
        if self.view then self.view:onInkChanged(self, "erase") end
    end
end

function InkBox:stampAt(pos, sym)
    local lx, ly = self:toLocal(pos)
    local dx, dy = self:toData(lx, ly)
    local s = (self.view and self.view.stamp_size or UI.chip_h * 2) * self.data.w / self.iw
    table.insert(self.data.stamps, { sym = sym, x = dx, y = dy, s = s })
    self.client:saveInk(self.key, self.data)
    self:repaintNow()
    if self.view then
        self.view:onInkChanged(self, "stamp")
        self.view:setTool("pen")
    end
end

local function stampSymbol(tool)
    return tool and tool:match("^stamp:(.+)$")
end

---------------------------------------------------------------------------
-- Direct pen input (ob/pen.lua). The box the pen lands in owns the stroke.
---------------------------------------------------------------------------
function InkBox:contains(x, y)
    local d = self.dimen
    return d.x ~= nil and x >= d.x and y >= d.y and x < d.x + d.w and y < d.y + d.h
end

-- Returns true if this contact will ink (pen or eraser), false for a stamp.
function InkBox:penDown(x, y, erase)
    local tool = self:tool()
    local sym = stampSymbol(tool)
    if sym and not erase then
        self:stampAt({ x = x, y = y }, sym)
        return false
    end
    self.pen_erase = erase or tool == "eraser"
    if self.pen_erase then
        self:eraseAt({ x = x, y = y })
    else
        self:startStroke({ x = x, y = y })
    end
    return true
end

function InkBox:penMove(x, y)
    if not self.bb then return end
    if not self:contains(x, y) then
        -- left the box: end this piece; drawing resumes if the pen comes back
        if self.cur then self:commit() end
        return
    end
    if self.pen_erase then
        self:eraseAt({ x = x, y = y })
    elseif self.cur then
        self:extendStroke({ x = x, y = y })
    else
        self:startStroke({ x = x, y = y })
    end
end

function InkBox:penUp()
    if not self.pen_erase and self.cur then self:commit() end
    self.pen_erase = nil
end

-- Once the pen has been used, fingers and palms no longer write in boxes.
function InkBox:fingerInkOff()
    return self.view ~= nil and self.view.finger_ink_off == true
end

function InkBox:onInkTouch(_, ges)
    if self:fingerInkOff() then return true end
    local tool = self:tool()
    if tool == "pen" then
        self:startStroke(ges.pos)
    elseif tool == "eraser" then
        self:eraseAt(ges.pos)
    end
    return true
end

function InkBox:onInkPan(_, ges)
    if self:fingerInkOff() then return true end
    local tool = self:tool()
    if tool == "pen" then
        self:extendStroke(ges.pos)
    elseif tool == "eraser" then
        self:eraseAt(ges.pos)
    end
    return true
end
InkBox.onInkHoldPan = InkBox.onInkPan

function InkBox:onInkRelease(_, ges)
    if self:fingerInkOff() then return true end
    if self:tool() == "pen" then
        if ges and ges.pos then self:extendStroke(ges.pos) end
        self:commit()
    end
    return true
end
InkBox.onInkHoldRelease = InkBox.onInkRelease

function InkBox:onInkTap(_, ges)
    if self:fingerInkOff() then return true end
    local tool = self:tool()
    local sym = stampSymbol(tool)
    if sym then
        self:stampAt(ges.pos, sym)
    elseif tool == "pen" then
        if not self.cur then self:startStroke(ges.pos) end
        self:commit()
    elseif tool == "eraser" then
        self:eraseAt(ges.pos)
    end
    return true
end

-- A quick flick is reported as a swipe instead of pans: draw it as a line.
local DIRS = {
    north = { 0, -1 }, south = { 0, 1 }, east = { 1, 0 }, west = { -1, 0 },
    northeast = { 0.707, -0.707 }, northwest = { -0.707, -0.707 },
    southeast = { 0.707, 0.707 }, southwest = { -0.707, 0.707 },
}

function InkBox:onInkSwipe(_, ges)
    if self:fingerInkOff() then return true end
    if self:tool() ~= "pen" then return true end
    local d = DIRS[ges.direction] or { 0, 0 }
    local dist = ges.distance or 0
    if not self.cur then self:startStroke(ges.pos) end
    self:extendStroke({ x = ges.pos.x + d[1] * dist, y = ges.pos.y + d[2] * dist })
    self:commit()
    return true
end

function InkBox:onInkHold()
    -- Pen resting in place: keep the stroke going, don't open menus.
    return true
end

-- Undo the last stroke or stamp added to this box.
function InkBox:undo(kind)
    local list = kind == "stamp" and self.data.stamps or self.data.strokes
    if #list == 0 then return false end
    table.remove(list)
    self.client:saveInk(self.key, self.data)
    self:repaintNow()
    return true
end

return InkBox
