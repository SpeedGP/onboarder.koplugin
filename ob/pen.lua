--[[
Direct pen input with palm rejection (KOReader 2026.07+ on pen devices such
as the Kindle Scribe).

KOReader's gesture detector waits to tell a tap from a swipe before it reports
movement, so short strokes (digits in small boxes) lose their start. Here the
pen's raw frames are taken through Input:registerStylusCallback, before
gesture detection, and drawn straight away:

  * pen down on a writing box  -> that box owns the stroke until the pen lifts
  * pen down anywhere else     -> passed on, so the pen can tap buttons and tabs
  * palm (or any non-pen tool) -> swallowed, never draws
  * fingers                    -> passed on for buttons; once a pen has been seen,
                                  fingers no longer write in boxes (see InkBox)
  * the pen's eraser end       -> erases for that stroke

Classification comes from ob/stylus.lua (from Ink Away).
On a reader without the hook nothing changes: ink comes from gestures as before.
]]
local Device = require("device")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local Stylus = require("ob/stylus")

local Screen = Device.screen

local Pen = {}
Pen.__index = Pen

local SEEN_KEY = "onboarder_pen_seen"
local PEN_NEAR_S = 1.0  -- fingers are ignored this long after any pen or palm frame
local UI_TAP_S = 0.6    -- a pen tap on a button is let through this long after it lifts

function Pen.available()
    local inp = Device.input
    return inp ~= nil and type(inp.registerStylusCallback) == "function"
end

-- Has a pen ever written in Onboarder on this reader? Then fingers stop inking.
function Pen.seen()
    return G_reader_settings ~= nil and G_reader_settings:isTrue(SEEN_KEY)
end

local function markSeen()
    if G_reader_settings and not G_reader_settings:isTrue(SEEN_KEY) then
        G_reader_settings:saveSetting(SEEN_KEY, true)
    end
end

function Pen.new(view)
    return setmetatable({ view = view, state = Stylus.new(), learned_slot = nil }, Pen)
end

function Pen:take()
    if self.cb or not Pen.available() then return end
    local inp = Device.input
    self.prev = inp.stylus_callback
    self.cb = function(i, slot) return self:onSlot(i or inp, slot) end
    inp:registerStylusCallback(self.cb)
end

function Pen:release()
    local cb = self.cb
    if not cb then return end
    self.cb = nil
    self:finish()
    local inp = Device.input
    if not inp or inp.stylus_callback ~= cb then return end -- someone else took it since
    if self.prev then
        pcall(function() inp:registerStylusCallback(self.prev) end)
    else
        pcall(function() inp:unregisterStylusCallback() end)
    end
    self.prev = nil
end

-- Only draw while our screen is the one on top (not under a dialog or PIN pad).
function Pen:viewOnTop()
    local stack = UIManager._window_stack
    if type(stack) ~= "table" or #stack == 0 then return true end
    local top = stack[#stack]
    return top and top.widget == self.view
end

local function forgetContact(input, key)
    local gd = input and input.gesture_detector
    local c = gd and gd.getContact and gd:getContact(key)
    if c and gd.dropContact then pcall(gd.dropContact, gd, c) end
end

-- End whatever stroke is open (pen lifted, left range, or screen closing).
function Pen:finish()
    local box = self.box
    self.box, self.mode, self.ui_contact = nil, nil, nil
    self.state.down = false
    if box and self.mode_was_ink then box:penUp() end
    self.mode_was_ink = nil
end

-- Should a finger/palm gesture be dropped right now? While the pen is near
-- (or always, with pen_only), yes, except the gestures of the pen's own taps
-- on buttons.
function Pen:rejectFinger(pen_only)
    if self.ui_contact then return false end
    local now = time.now()
    if self.ui_release and now - self.ui_release < time.s(UI_TAP_S) then return false end
    if pen_only and Pen.available() and Pen.seen() then return true end
    return self.last_pen ~= nil and now - self.last_pen < time.s(PEN_NEAR_S)
end

function Pen:onSlot(input, slot)
    if not slot then return false end
    local facts = Stylus.facts(input, self.learned_slot, Device.isAndroid and Device:isAndroid())
    local role = Stylus.classify(slot, facts)

    if role == Stylus.ROLE_TOUCH then return false end -- a finger: buttons as usual
    self.last_pen = time.now()                         -- pen (or palm) about: fingers wait
    if role == Stylus.ROLE_PALM then
        forgetContact(input, slot.slot or 0)
        return true                                     -- never draws, never taps
    end
    if role == Stylus.ROLE_PEN and slot.tool == Stylus.TOOL_PEN and slot.slot ~= nil then
        self.learned_slot = slot.slot
    end

    -- A pen contact that landed on a button belongs to the gesture detector until it lifts.
    if self.ui_contact then
        local step = Stylus.step(self.state, role == Stylus.ROLE_PEN_OUT and -1 or slot.id)
        if step == "up" then
            self.ui_contact = nil
            self.ui_release = time.now()
        end
        return false
    end

    local step = Stylus.step(self.state, role == Stylus.ROLE_PEN_OUT and -1 or slot.id)
    if step == nil then return true end                 -- hovering: nothing to do

    if step == "up" then
        local box = self.box
        local was_ink = self.mode_was_ink
        self.box, self.mode_was_ink = nil, nil
        if box and was_ink then box:penUp() end
        return true
    end

    if not (slot.x and slot.y) then
        -- (a frame without a position: wait for one before deciding)
        if step == "down" then self.state.down = false end
        return true
    end
    local x, y = Stylus.screenXY(slot, Screen)

    if step == "down" then
        markSeen()
        local box = self:viewOnTop() and self.view:boxAt(x, y)
        if not box then
            -- on a button, a tab or a dialog: let KOReader handle it as a tap
            self.ui_contact = true
            return false
        end
        self.view:commitActive()
        self.box = box
        local erase = Stylus.penAction(slot, facts) == Stylus.ACT_ERASER_END
        self.mode_was_ink = box:penDown(x, y, erase)
        return true
    end

    -- move
    if self.box and self.mode_was_ink then self.box:penMove(x, y) end
    return true
end

return Pen
