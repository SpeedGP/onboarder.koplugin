--[[
Small building blocks: Chip (tappable pill/button, black when selected),
StatusIcon (progress circles, checkbox and mark squares) and SymbolIcon
(diagram symbols and phase icons).
]]
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")

local Draw = require("ob/draw")
local UI = require("ob/ui")

local W = {}

---------------------------------------------------------------------------
-- StatusIcon
--   shape "circle" (progress): none = ring, partial = half filled, done = filled + check
--   shape "square" (checkboxes and marks): none = empty, done = filled + check,
--                  na = dash (not applicable), problem = "!"
---------------------------------------------------------------------------
local StatusIcon = Widget:extend{
    size = nil,
    state = "none",
    shape = "circle",
    inverted = false,
}

function StatusIcon:getSize()
    return Geom:new{ w = self.size, h = self.size }
end

-- A filled disk of radius r centred at (cx, cy), row by row.
local function disk(bb, cx, cy, r, color, lower_half_only)
    if r <= 0 then return end
    local top = lower_half_only and 0 or -r
    for dy = top, r - 1 do
        local yy = dy + 0.5
        local hw = math.sqrt(math.max(0, r * r - yy * yy))
        local x0 = math.floor(cx - hw + 0.5)
        local w = math.floor(cx + hw + 0.5) - x0
        if w > 0 then bb:paintRect(x0, math.floor(cy + dy), w, 1, color) end
    end
end

local function check(bb, x, y, s, bw, color)
    Draw.line(bb, x + s * 0.24, y + s * 0.52, x + s * 0.43, y + s * 0.71, bw, color)
    Draw.line(bb, x + s * 0.43, y + s * 0.71, x + s * 0.78, y + s * 0.30, bw, color)
end

function StatusIcon:paintTo(bb, x, y)
    local s = self.size
    local fg = self.inverted and UI.WHITE or UI.BLACK
    local bg = self.inverted and UI.BLACK or UI.WHITE
    local bw = math.max(2, math.floor(s / 9))
    bb:paintRect(x, y, s, s, bg)
    if self.shape == "circle" then
        local r = s / 2
        local cx, cy = x + r, y + r
        disk(bb, cx, cy, r, fg)
        if self.state == "done" then
            check(bb, x, y, s, bw + 1, bg)
        else
            disk(bb, cx, cy, r - bw, bg)
            if self.state == "partial" then disk(bb, cx, cy, r - bw, fg, true) end
        end
        return
    end
    if self.state == "done" then
        bb:paintRect(x, y, s, s, fg)
        check(bb, x, y, s, bw + 1, bg)
        return
    end
    bb:paintBorder(x, y, s, s, bw, fg)
    if self.state == "na" then
        bb:paintRect(math.floor(x + s * 0.25), math.floor(y + s / 2 - bw / 2), math.floor(s * 0.5), bw + 1, fg)
    elseif self.state == "problem" then
        local w = bw + 1
        local cx = math.floor(x + s / 2 - w / 2)
        bb:paintRect(cx, math.floor(y + s * 0.2), w, math.floor(s * 0.4), fg)
        bb:paintRect(cx, math.floor(y + s * 0.7), w, w, fg)
    end
end
W.StatusIcon = StatusIcon

---------------------------------------------------------------------------
-- SymbolIcon: one diagram symbol
---------------------------------------------------------------------------
local SymbolIcon = Widget:extend{ size = nil, sym = nil, inverted = false }

function SymbolIcon:getSize()
    return Geom:new{ w = self.size, h = self.size }
end

function SymbolIcon:paintTo(bb, x, y)
    Draw.symbol(bb, self.sym, x, y, self.size, math.max(2, math.floor(self.size / 18)),
        self.inverted and UI.WHITE or UI.BLACK)
end
W.SymbolIcon = SymbolIcon

---------------------------------------------------------------------------
-- IconRow: several icons side by side, used as one Chip icon.
---------------------------------------------------------------------------
local IconRow = Widget:extend{ icons = nil, gap = 0, inverted = false }

function IconRow:getSize()
    local w, h = 0, 0
    for i, ic in ipairs(self.icons) do
        local s = ic:getSize()
        w = w + s.w + (i > 1 and self.gap or 0)
        h = math.max(h, s.h)
    end
    return Geom:new{ w = w, h = h }
end

function IconRow:paintTo(bb, x, y)
    local h = self:getSize().h
    for _, ic in ipairs(self.icons) do
        ic.inverted = self.inverted
        local s = ic:getSize()
        ic:paintTo(bb, x, y + math.floor((h - s.h) / 2))
        x = x + s.w + self.gap
    end
end
W.IconRow = IconRow

---------------------------------------------------------------------------
-- Chip: a tappable pill. selected = black background, white text.
---------------------------------------------------------------------------
local Chip = InputContainer:extend{
    text = nil,
    icon = nil,          -- optional widget shown before the text (gets .inverted set)
    selected = false,
    detail = nil,        -- smaller second text under the label (needs width)
    multiline = false,   -- wrap the label instead of cutting it off (needs width)
    vertical = false,    -- icon above a small label (diagram key)
    width = nil,         -- fixed width; otherwise fits the content
    height = nil,
    align = "center",    -- or "left"
    bold = false,
    face = nil,
    bordersize = nil,
    radius = nil,
    callback = nil,
    hold_callback = nil,
}

function Chip:init()
    UI.init()
    local fg = self.selected and UI.WHITE or UI.BLACK
    local bg = self.selected and UI.BLACK or UI.WHITE
    local bs = self.bordersize or UI.border
    local h = self.height or UI.chip_h
    local pad = UI.gap
    if (self.multiline or self.detail) and self.width then
        return self:initBlock(fg, bg, bs, pad)
    end
    if self.vertical then
        return self:initVertical(fg, bg, bs, pad)
    end
    local row = HorizontalGroup:new{ align = "center" }
    if self.icon then
        self.icon.inverted = self.selected
        table.insert(row, self.icon)
        if self.text then table.insert(row, HorizontalSpan:new{ width = math.floor(pad * 0.75) }) end
    end
    if self.text then
        local max_w
        if self.width then
            max_w = self.width - 2 * bs - 2 * pad
            if self.icon then max_w = max_w - self.icon:getSize().w - pad end
        end
        table.insert(row, TextWidget:new{
            text = self.text,
            face = self.face or UI.face_chip,
            bold = self.bold or self.selected,
            fgcolor = fg,
            max_width = max_w,
        })
    end
    local w = self.width or (row:getSize().w + 2 * pad + 2 * bs)
    local inner_dimen = Geom:new{ w = w - 2 * bs, h = h - 2 * bs }
    local inner
    if self.align == "left" then
        inner = LeftContainer:new{ dimen = inner_dimen,
            HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = pad }, row } }
    else
        inner = CenterContainer:new{ dimen = inner_dimen, row }
    end
    self:finish(inner, bg, bs, w, h)
end

function Chip:finish(inner, bg, bs, w, h)
    self[1] = FrameContainer:new{
        bordersize = bs,
        color = UI.BLACK,
        background = bg,
        radius = self.radius == nil and UI.radius or self.radius,
        padding = 0,
        margin = 0,
        inner,
    }
    self.dimen = Geom:new{ w = w, h = h }
    self.ges_events = {
        TapChip = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
        HoldChip = { GestureRange:new{ ges = "hold", range = function() return self.dimen end } },
    }
end

-- Icon on the left, then a label that wraps and an optional smaller detail.
function Chip:initBlock(fg, bg, bs, pad)
    local w = self.width
    local text_w = w - 2 * bs - 2 * pad
    local row = HorizontalGroup:new{ align = "top" }
    if self.icon then
        self.icon.inverted = self.selected
        text_w = text_w - self.icon:getSize().w - pad
        table.insert(row, VerticalGroup:new{ align = "left", VerticalSpan:new{ width = math.floor(pad / 2) }, self.icon })
        table.insert(row, HorizontalSpan:new{ width = pad })
    end
    local block = VerticalGroup:new{ align = "left" }
    table.insert(block, TextBoxWidget:new{ text = self.text or "", face = self.face or UI.face_chip,
        bold = self.bold or self.selected or self.detail ~= nil, fgcolor = fg, width = text_w })
    if self.detail then
        table.insert(block, VerticalSpan:new{ width = math.floor(pad / 3) })
        table.insert(block, TextBoxWidget:new{ text = self.detail, face = UI.face_label,
            fgcolor = self.selected and UI.WHITE or UI.LABEL, width = text_w })
    end
    table.insert(row, block)
    local h = math.max(self.height or UI.chip_h, row:getSize().h + 2 * pad + 2 * bs)
    local inner = LeftContainer:new{ dimen = Geom:new{ w = w - 2 * bs, h = h - 2 * bs },
        HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = pad }, row } }
    self:finish(inner, bg, bs, w, h)
end

-- Icon above a small label, for the diagram key.
function Chip:initVertical(fg, bg, bs, pad)
    if self.icon then self.icon.inverted = self.selected end
    local w = self.width or (self.icon and self.icon:getSize().w + 2 * pad) or UI.chip_h * 2
    local col = VerticalGroup:new{ align = "center" }
    if self.icon then table.insert(col, self.icon) end
    if self.text then
        table.insert(col, TextWidget:new{ text = self.text, face = UI.face_label, fgcolor = fg,
            bold = self.selected, max_width = w - 2 * bs - 4 })
    end
    local h = math.max(self.height or 0, col:getSize().h + pad + 2 * bs)
    self:finish(CenterContainer:new{ dimen = Geom:new{ w = w - 2 * bs, h = h - 2 * bs }, col }, bg, bs, w, h)
end

function Chip:onTapChip()
    if self.callback then self.callback() end
    return true
end

function Chip:onHoldChip()
    if self.hold_callback then
        self.hold_callback()
        return true
    end
end
W.Chip = Chip

---------------------------------------------------------------------------
-- KOReader's Horizontal/VerticalGroup cache child positions the first time
-- they're measured. Call this after adding children to a group that was
-- already measured, or painting crashes on the new children.
---------------------------------------------------------------------------
function W.relayout(group)
    if group.resetLayout then group:resetLayout() end
    group._size = nil
    group._offsets = nil
    return group
end

---------------------------------------------------------------------------
-- Lay a list of widgets into wrapping rows no wider than max_w.
---------------------------------------------------------------------------
function W.wrapRows(widgets, max_w, gap)
    local vg = VerticalGroup:new{ align = "left" }
    local row, row_w = HorizontalGroup:new{ align = "center" }, 0
    for _, wdg in ipairs(widgets) do
        local ww = wdg:getSize().w
        if row_w > 0 and row_w + gap + ww > max_w then
            table.insert(vg, row)
            table.insert(vg, VerticalSpan:new{ width = gap })
            row, row_w = HorizontalGroup:new{ align = "center" }, 0
        end
        if row_w > 0 then
            table.insert(row, HorizontalSpan:new{ width = gap })
            row_w = row_w + gap
        end
        table.insert(row, wdg)
        row_w = row_w + ww
    end
    if #row > 0 then table.insert(vg, row) end
    return vg
end

return W
