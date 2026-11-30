--[[
Small building blocks: Chip (tappable pill/button, black when selected),
StatusIcon (empty / half / checked square) and SymbolIcon (diagram symbol).
]]
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")

local Draw = require("ob/draw")
local UI = require("ob/ui")

local W = {}

---------------------------------------------------------------------------
-- StatusIcon: "none" = empty square, "partial" = half filled, "done" = filled with a check
---------------------------------------------------------------------------
local StatusIcon = Widget:extend{
    size = nil,
    state = "none",
    inverted = false,
}

function StatusIcon:getSize()
    return Geom:new{ w = self.size, h = self.size }
end

function StatusIcon:paintTo(bb, x, y)
    local s = self.size
    local fg = self.inverted and UI.WHITE or UI.BLACK
    local bg = self.inverted and UI.BLACK or UI.WHITE
    local bw = math.max(2, math.floor(s / 9))
    bb:paintRect(x, y, s, s, bg)
    if self.state == "done" then
        bb:paintRect(x, y, s, s, fg)
        Draw.line(bb, x + s * 0.22, y + s * 0.52, x + s * 0.42, y + s * 0.72, bw + 1, bg)
        Draw.line(bb, x + s * 0.42, y + s * 0.72, x + s * 0.80, y + s * 0.28, bw + 1, bg)
    else
        bb:paintBorder(x, y, s, s, bw, fg)
        if self.state == "partial" then
            bb:paintRect(x, y + math.floor(s / 2), s, s - math.floor(s / 2), fg)
        end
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
-- Chip: a tappable pill. selected = black background, white text.
---------------------------------------------------------------------------
local Chip = InputContainer:extend{
    text = nil,
    icon = nil,          -- optional widget shown before the text (gets .inverted set)
    selected = false,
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
