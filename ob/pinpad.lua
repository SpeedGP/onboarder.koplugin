--[[--
Full-screen 6-digit PIN pad. Submits by itself when the last digit is tapped.

    PinPad:new{
        title = "Onboarder",
        prompt = "Enter your PIN",
        on_submit = function(pin, pad) ... end,
        on_cancel = function() end,
    }

on_submit runs after the screen shows "Checking…" (unlocking takes about a
second). It calls pad:close() when it's done with the pad; otherwise the pad
clears the digits and shows whatever message on_submit returned.

@module ob.pinpad
--]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")
local Screen = Device.screen

local PinPad = InputContainer:extend{
    name = "onboarder_pinpad",
    covers_fullscreen = true,
    title = "Onboarder",
    prompt = nil,
    length = 6,
    on_submit = nil,
    on_cancel = nil,
}

function PinPad:init()
    self.pin = ""
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    local pad_w = math.floor(math.min(sw, sh) * 0.75)

    self.title_bar = TitleBar:new{
        width = sw,
        fullscreen = true,
        title = self.title,
        with_bottom_line = true,
        close_callback = function() self:cancel() end,
        show_parent = self,
    }

    self.prompt_widget = TextWidget:new{
        text = self.prompt or _("Enter your PIN"),
        face = Font:getFace("cfont", 26),
        bold = true,
        max_width = pad_w,
    }
    self.dots_widget = TextWidget:new{
        text = self:dotsText(),
        face = Font:getFace("cfont", 40),
    }
    self.dots_box = CenterContainer:new{
        dimen = Geom:new{ w = pad_w, h = self.dots_widget:getSize().h + Screen:scaleBySize(10) },
        self.dots_widget,
    }
    self.message_widget = TextBoxWidget:new{
        text = " ",
        face = Font:getFace("cfont", 20),
        width = pad_w,
        alignment = "center",
    }
    self.message_box = CenterContainer:new{
        dimen = Geom:new{ w = pad_w, h = self.message_widget:getLineHeight() * 2 },
        self.message_widget,
    }

    local key_h = Screen:scaleBySize(80)
    local function key(label, fn)
        return { text = label, font_size = 32, height = key_h, callback = fn }
    end
    local function digit(d) return key(d, function() self:addDigit(d) end) end
    self.keys = ButtonTable:new{
        width = pad_w,
        buttons = {
            { digit("1"), digit("2"), digit("3") },
            { digit("4"), digit("5"), digit("6") },
            { digit("7"), digit("8"), digit("9") },
            { key("⌫", function() self:backspace() end), digit("0"), key(_("Clear"), function() self:clear() end) },
        },
        show_parent = self,
    }

    local gap = Screen:scaleBySize(24)
    local body = VerticalGroup:new{
        align = "center",
        self.prompt_widget,
        VerticalSpan:new{ width = gap },
        self.dots_box,
        self.message_box,
        VerticalSpan:new{ width = gap },
        FrameContainer:new{ bordersize = Screen:scaleBySize(2), padding = 0, margin = 0, radius = Screen:scaleBySize(8), self.keys },
    }
    local title_h = self.title_bar:getHeight()
    self[1] = FrameContainer:new{
        width = sw,
        height = sh,
        padding = 0,
        margin = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            align = "center",
            self.title_bar,
            CenterContainer:new{
                dimen = Geom:new{ w = sw, h = sh - title_h },
                body,
            },
        },
    }
end

-- A full-screen widget has to ask for its own e-ink refresh, or only the
-- parts that later change (a pressed key) actually appear on screen.
function PinPad:onShow()
    UIManager:setDirty(self, "full")
    return true
end

function PinPad:dotsText()
    local t = {}
    for i = 1, self.length do t[i] = i <= #self.pin and "●" or "○" end
    return table.concat(t, " ")
end

function PinPad:refreshParts()
    self.dots_widget:setText(self:dotsText())
    UIManager:setDirty(self, function() return "ui", self.dots_box.dimen end)
end

function PinPad:setMessage(text)
    self.message_widget:setText(text and text ~= "" and text or " ")
    UIManager:setDirty(self, function() return "ui", self.message_box.dimen end)
end

function PinPad:setPrompt(text)
    self.prompt_widget:setText(text)
    UIManager:setDirty(self, "ui")
end

function PinPad:addDigit(d)
    if #self.pin >= self.length then return end
    self.pin = self.pin .. d
    self:refreshParts()
    if #self.pin == self.length then
        -- Let the last dot show before the (blocking) check.
        UIManager:nextTick(function() self:submit() end)
    end
end

function PinPad:backspace()
    self.pin = self.pin:sub(1, -2)
    self:refreshParts()
end

function PinPad:clear()
    self.pin = ""
    self:refreshParts()
end

function PinPad:submit()
    local pin = self.pin
    self:setMessage(_("Checking…"))
    UIManager:forceRePaint()
    local err = self.on_submit and self.on_submit(pin, self)
    -- The callback may have closed us or moved us on to another step.
    if self.closed then return end
    self.pin = ""
    self:refreshParts()
    self:setMessage(err)
end

function PinPad:cancel()
    self:close()
    if self.on_cancel then self.on_cancel() end
end

function PinPad:close()
    if self.closed then return end
    self.closed = true
    UIManager:close(self, "ui")
end

function PinPad:onClose()
    self:cancel()
    return true
end

-- Never let a PIN pad survive the device going to sleep.
function PinPad:onSuspend()
    self:close()
end

return PinPad
