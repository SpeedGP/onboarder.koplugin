--[[
Shared sizes, fonts and colors. Everything is black, white or gray so it
reads cleanly on e-ink. Sizes are computed once from the screen.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Screen = Device.screen

local UI = {
    WHITE = Blitbuffer.COLOR_WHITE,
    BLACK = Blitbuffer.COLOR_BLACK,
    LABEL = Blitbuffer.COLOR_DARK_GRAY,
    RULE = Blitbuffer.COLOR_LIGHT_GRAY,
    SHADE = Blitbuffer.COLOR_GRAY_E,
    plugin_dir = nil, -- set by main.lua
}

function UI.init()
    if UI.ready then return end
    UI.ready = true
    UI.margin = Screen:scaleBySize(12)
    UI.gap = Screen:scaleBySize(8)
    UI.border = math.max(2, Screen:scaleBySize(1.5))
    UI.border_thick = math.max(3, Screen:scaleBySize(2.5))
    UI.radius = Screen:scaleBySize(6)
    UI.chip_h = Screen:scaleBySize(40)
    UI.field_h = Screen:scaleBySize(62)
    UI.line_h = Screen:scaleBySize(34) -- ruled line spacing in notes areas
    UI.grid_step = Screen:scaleBySize(20) -- dot spacing on the diagram page
    UI.icon = Screen:scaleBySize(16)
    UI.pen = math.max(2, Screen:scaleBySize(1.6)) -- pen thickness
    UI.eraser_r = Screen:scaleBySize(12)
    UI.face_title = Font:getFace("cfont", 22)
    UI.face_chip = Font:getFace("cfont", 17)
    UI.face_label = Font:getFace("cfont", 13)
    UI.face_small = Font:getFace("cfont", 14)
    UI.face_help = Font:getFace("cfont", 15)
end

function UI.screenSize()
    return Screen:getWidth(), Screen:getHeight()
end

return UI
