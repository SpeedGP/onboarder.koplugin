--[[
The main screen for one client: header, phase switch
(Walkthrough / Onboarding / Hardening), tabs with progress icons, the
current tab's content, and a footer.

Refresh types used (see also inkbox.lua):
  "flashui" - tab, phase, item or page switch: full redraw with a flash to clear ghosting
  "ui"      - taps on options/checks and pen lifts: clean redraw without a flash
  "fast"    - live ink while the pen moves (inkbox.lua)
  "full"    - Refresh button and closing the screen
]]
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local Checklist = require("ob/checklist")
local Export = require("ob/export")
local InkBox = require("ob/inkbox")
local Pen = require("ob/pen")
local Status = require("ob/status")
local Symbols = require("ob/symbols")
local Sync = require("ob/sync")
local UI = require("ob/ui")
local W = require("ob/widgets")

local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local ClientView = InputContainer:extend{
    client = nil,
    on_close = nil,
    covers_fullscreen = true,
    stop_events_propagation = true, -- unhandled touches never reach what's underneath
}

function ClientView:init()
    UI.init()
    self.sw, self.sh = UI.screenSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
    self.tool = "pen"
    self.inst = {}
    self.page = {}
    self.history = {}
    self.boxes = {}
    self.stamp_size = Screen:scaleBySize(56)
    self.pen = Pen.new(self)
    self.pen:take() -- (again in onShow; taking twice is harmless)
    self:updateFingerInk()
    local full = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
    self.ges_events = {
        ViewRelease = { GestureRange:new{ ges = "pan_release", range = full } },
        ViewHoldRelease = { GestureRange:new{ ges = "hold_release", range = full } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    self:build()
end

---------------------------------------------------------------------------
-- State helpers
---------------------------------------------------------------------------
function ClientView:phase()
    return Checklist.byPhase[self.client.data.phase] or Checklist.phases[1]
end

function ClientView:section()
    local phase = self:phase()
    local id = self.client.data.tabs[phase.id]
    return phase.byId[id] or phase.sections[1]
end

function ClientView:currentInstance(phase, sec)
    local base = Status.baseKey(phase, sec)
    local n = self.client:instances(base)
    local i = min(self.inst[base] or 1, n)
    self.inst[base] = i
    return i, n
end

function ClientView:currentPage(phase, sec)
    local base = Status.baseKey(phase, sec)
    local n = self.client:pages(base)
    local p = min(self.page[base] or 1, n)
    self.page[base] = p
    return p, n
end

---------------------------------------------------------------------------
-- Refreshing
---------------------------------------------------------------------------
function ClientView:refreshFlash()
    UIManager:setDirty(self, "flashui")
end

function ClientView:refreshUI()
    UIManager:setDirty(self, "ui")
end

function ClientView:rebuildFlash()
    self:commitActive()
    self:build()
    self:refreshFlash()
end

function ClientView:rebuildUI()
    self:commitActive()
    self:build()
    self:refreshUI()
end

-- A full-screen widget must ask for its own refresh when it first shows,
-- otherwise only the parts that later change appear (found on a real Kindle).
function ClientView:onShow()
    self.pen:take()
    UIManager:setDirty(self, "full")
end

-- With direct pen input on a reader where the pen has been used, only the pen
-- writes in boxes; fingers and palms just tap buttons.
function ClientView:updateFingerInk()
    self.finger_ink_off = Pen.available() and Pen.seen()
end

-- The writing box under a screen point, if any.
function ClientView:boxAt(x, y)
    self:updateFingerInk()
    for _, box in pairs(self.boxes) do
        if box:contains(x, y) then return box end
    end
    return nil
end

-- Palm rejection for taps: while the pen is in use (and always in "Pen only"
-- mode) finger and palm gestures are dropped; the pen still taps buttons.
-- Anything not handled is swallowed so it never reaches the screens below.
function ClientView:handleEvent(event)
    if event.handler == "onGesture" and self.pen and self.pen:rejectFinger(self.pen_only) then
        return true
    end
    return InputContainer.handleEvent(self, event)
end

function ClientView:paintTo(bb, x, y)
    bb:paintRect(0, 0, self.sw, self.sh, UI.WHITE)
    InputContainer.paintTo(self, bb, x, y)
end

---------------------------------------------------------------------------
-- Build
---------------------------------------------------------------------------
function ClientView:freeBoxes()
    for _, box in pairs(self.boxes) do box:free() end
    self.boxes = {}
end

local HIDE_TABS_KEY, PEN_ONLY_KEY = "onboarder_hide_tabs", "onboarder_pen_only"

local function setting(key)
    return G_reader_settings ~= nil and G_reader_settings:isTrue(key)
end

local function toggleSetting(key)
    if G_reader_settings then G_reader_settings:saveSetting(key, not setting(key)) end
end

function ClientView:build()
    self:freeBoxes()
    self.active_box = nil
    self.hide_tabs = setting(HIDE_TABS_KEY)
    self.pen_only = setting(PEN_ONLY_KEY)
    local M = UI.margin
    local cw = self.sw - 2 * M
    local gap = UI.gap

    local parts = {}
    local function add(w)
        if #parts > 0 then table.insert(parts, VerticalSpan:new{ width = gap }) end
        table.insert(parts, w)
    end
    add(self:buildHeader(cw))
    add(LineWidget:new{ dimen = Geom:new{ w = cw, h = UI.border_thick }, background = UI.BLACK })
    if not self.hide_tabs then
        add(self:buildPhases(cw))
        add(self:buildTabs(cw))
        add(LineWidget:new{ dimen = Geom:new{ w = cw, h = UI.border_thick }, background = UI.BLACK })
    end
    local footer = self:buildFooter(cw)
    local used = 0
    for _, w in ipairs(parts) do used = used + w:getSize().h end
    local avail = self.sh - 2 * M - used - footer:getSize().h - 2 * gap

    local sec = self:section()
    self.cur_status = Status.section(self.client, self:phase(), sec)
    if sec.kind == "diagram" then
        add(self:buildDiagram(cw, avail))
    elseif sec.kind == "notes" then
        add(self:buildNotesPage(cw, avail))
    else
        add(self:buildForm(cw, avail))
    end
    add(footer)
    local vg = VerticalGroup:new{ align = "left" }
    for _, w in ipairs(parts) do table.insert(vg, w) end
    self[1] = FrameContainer:new{ bordersize = 0, padding = M, margin = 0, background = UI.WHITE, vg }
end

function ClientView:buildHeader(cw)
    local gap = UI.gap
    local back = W.Chip:new{ text = "‹ Clients", callback = function() self:onClose() end }
    local tools = HorizontalGroup:new{ align = "center" }
    local function tool(chip)
        if #tools > 0 then table.insert(tools, HorizontalSpan:new{ width = gap }) end
        table.insert(tools, chip)
    end
    tool(W.Chip:new{ text = "Pen", selected = self.tool == "pen", callback = function() self:setTool("pen") end })
    tool(W.Chip:new{ text = "Eraser", selected = self.tool == "eraser", callback = function() self:setTool("eraser") end })
    tool(W.Chip:new{ text = "Undo", callback = function() self:undo() end })
    tool(W.Chip:new{ text = "Refresh", callback = function() UIManager:setDirty(self, "full") end })
    tool(W.Chip:new{ text = self.hide_tabs and "Show tabs" or "Hide tabs", selected = self.hide_tabs,
        callback = function() toggleSetting(HIDE_TABS_KEY); self:rebuildFlash() end })
    if Pen.available() then
        tool(W.Chip:new{ text = "Pen only", selected = self.pen_only,
            callback = function() toggleSetting(PEN_ONLY_KEY); self:rebuildUI() end })
    end
    local phase, sec = self:phase(), self:section()
    local subtitle = phase.title .. "  ·  " .. (self.client.data.code or "")
    if self.hide_tabs then subtitle = phase.title .. "  ·  " .. sec.title end
    local function titleBlock(w)
        return VerticalGroup:new{
            align = "center",
            TextWidget:new{ text = self.client.data.name or "", face = UI.face_title, bold = true, max_width = w },
            TextWidget:new{ text = subtitle, face = UI.face_small, fgcolor = UI.LABEL, max_width = w },
        }
    end
    local center_w = cw - back:getSize().w - tools:getSize().w - 2 * gap
    if center_w < floor(cw / 4) then
        -- narrow screen: tools on their own row
        local tw = cw - back:getSize().w - gap
        local title = titleBlock(tw)
        return VerticalGroup:new{
            align = "right",
            HorizontalGroup:new{ align = "center", back, HorizontalSpan:new{ width = gap },
                CenterContainer:new{ dimen = Geom:new{ w = tw, h = max(UI.chip_h, title:getSize().h) }, title } },
            VerticalSpan:new{ width = gap },
            tools,
        }
    end
    local title = titleBlock(center_w)
    return HorizontalGroup:new{
        align = "center",
        back,
        HorizontalSpan:new{ width = gap },
        CenterContainer:new{ dimen = Geom:new{ w = center_w, h = max(UI.chip_h, title:getSize().h) }, title },
        HorizontalSpan:new{ width = gap },
        tools,
    }
end

function ClientView:buildPhases(cw)
    local gap = UI.gap
    local n = #Checklist.phases
    local w = floor((cw - (n - 1) * gap) / n)
    local row = HorizontalGroup:new{ align = "center" }
    local cur = self:phase()
    for i, p in ipairs(Checklist.phases) do
        if i > 1 then table.insert(row, HorizontalSpan:new{ width = gap }) end
        local icons = { W.StatusIcon:new{ size = UI.icon, state = Status.phase(self.client, p) } }
        if p.icon and Symbols.byId["phase:" .. p.icon] then
            table.insert(icons, 1, W.SymbolIcon:new{ size = floor(UI.chip_h * 0.8), sym = "phase:" .. p.icon })
        end
        table.insert(row, W.Chip:new{
            text = p.title,
            icon = W.IconRow:new{ icons = icons, gap = floor(gap * 0.75) },
            width = w,
            height = floor(UI.chip_h * 1.2),
            selected = p.id == cur.id,
            bordersize = UI.border_thick,
            callback = function() self:setPhase(p.id) end,
        })
    end
    return row
end

function ClientView:buildTabs(cw)
    local phase = self:phase()
    local cur = self:section()
    local chips = {}
    for _, sec in ipairs(phase.sections) do
        chips[#chips + 1] = W.Chip:new{
            text = sec.title,
            icon = W.StatusIcon:new{ size = UI.icon, state = Status.section(self.client, phase, sec) },
            selected = sec.id == cur.id,
            callback = function() self:setTab(sec.id) end,
        }
    end
    return W.wrapRows(chips, cw, floor(UI.gap * 0.75))
end

function ClientView:buildFooter(cw)
    local gap = UI.gap
    local phase, sec = self:phase(), self:section()
    local base = Status.baseKey(phase, sec)
    local done = self.client:isDone(base)
    local done_chip = W.Chip:new{
        text = done and "Section marked done" or "Mark section done",
        icon = W.StatusIcon:new{ size = UI.icon, shape = "square", state = done and "done" or "none" },
        callback = function()
            self.client:setDone(base, not done)
            self:rebuildUI()
        end,
    }
    local export_chip = W.Chip:new{ text = "Export", callback = function() self:export() end }
    local sync_chip = Sync.available and W.Chip:new{ text = "Sync", callback = function()
        self:commitActive()
        Sync.push(self.client)
    end } or nil
    local saved_w = cw - done_chip:getSize().w - export_chip:getSize().w - 2 * gap
    if sync_chip then saved_w = saved_w - sync_chip:getSize().w - gap end
    self.saved_frame = FrameContainer:new{
        bordersize = 0, padding = 0, margin = 0,
        CenterContainer:new{
            dimen = Geom:new{ w = saved_w, h = UI.chip_h },
            TextWidget:new{ text = self.client:savedLabel(), face = UI.face_small, fgcolor = UI.LABEL },
        },
    }
    return HorizontalGroup:new{
        align = "center",
        done_chip,
        HorizontalSpan:new{ width = gap },
        self.saved_frame,
        HorizontalSpan:new{ width = gap },
        export_chip,
        sync_chip and HorizontalSpan:new{ width = gap } or nil,
        sync_chip,
    }
end

-- Prev / label / next (/ add) row used for repeating items and pages.
function ClientView:navRow(cw, label, i, n, go, add_text, add, right_text)
    local gap = UI.gap
    local row = HorizontalGroup:new{ align = "center" }
    table.insert(row, W.Chip:new{ text = "‹", width = UI.chip_h + gap, callback = function()
        if i > 1 then go(i - 1) end
    end })
    table.insert(row, HorizontalSpan:new{ width = gap })
    table.insert(row, TextWidget:new{ text = label, face = UI.face_chip, bold = true })
    table.insert(row, HorizontalSpan:new{ width = gap })
    table.insert(row, W.Chip:new{ text = "›", width = UI.chip_h + gap, callback = function()
        if i < n then go(i + 1) end
    end })
    if add_text then
        table.insert(row, HorizontalSpan:new{ width = gap * 2 })
        table.insert(row, W.Chip:new{ text = add_text, callback = add })
    end
    if right_text then
        local used = row:getSize().w
        table.insert(row, HorizontalSpan:new{ width = gap })
        local rw = max(0, cw - used - gap)
        table.insert(row, CenterContainer:new{ dimen = Geom:new{ w = rw, h = UI.chip_h },
            TextWidget:new{ text = right_text, face = UI.face_small, bold = true, max_width = rw } })
    end
    return W.relayout(row) -- measured above, before the right-hand text was added
end

---------------------------------------------------------------------------
-- Form sections
---------------------------------------------------------------------------
local MARK_STATE = { done = "done", na = "na", problem = "problem" }

-- measure_only: build it to learn its height, without registering a writing box.
function ClientView:fieldWidget(f, sk, fw, measure_only)
    local key = f.id and Status.fieldKey(sk, f)
    if f.type == "ink" then
        if measure_only then return nil, UI.field_h end
        local box = InkBox:new{ key = key, width = fw, height = UI.field_h, label = f.label,
            client = self.client, view = self }
        self.boxes[key] = box
        return box
    elseif f.type == "choice" then
        local value = self.client:get(key)
        local chips = {}
        for _, opt in ipairs(f.options) do
            chips[#chips + 1] = W.Chip:new{
                text = opt,
                selected = value == opt,
                callback = function()
                    self.client:set(key, value ~= opt and opt or nil)
                    self:rebuildUI()
                end,
            }
        end
        local label = TextWidget:new{ text = f.label, face = UI.face_label, fgcolor = UI.LABEL, max_width = fw }
        return VerticalGroup:new{ align = "left", label, VerticalSpan:new{ width = floor(UI.gap / 2) },
            W.wrapRows(chips, fw, floor(UI.gap * 0.75)) }
    elseif f.type == "check" then
        local on = self.client:get(key) == true
        return W.Chip:new{
            text = f.label,
            detail = f.detail,
            multiline = true,
            icon = W.StatusIcon:new{ size = floor(UI.icon * 1.25), shape = "square", state = on and "done" or "none" },
            width = fw,
            height = floor(UI.chip_h * 1.1),
            callback = function()
                self.client:set(key, (not on) or nil)
                self:rebuildUI()
            end,
        }
    elseif f.type == "mark" then
        local cur = self.client:get(key)
        return W.Chip:new{
            text = f.label,
            detail = f.detail,
            multiline = true,
            icon = W.StatusIcon:new{ size = floor(UI.icon * 1.25), shape = "square", state = MARK_STATE[cur] or "none" },
            width = fw,
            height = floor(UI.chip_h * 1.1),
            callback = function()
                self.client:set(key, Status.nextMark(cur))
                self:rebuildUI()
            end,
        }
    elseif f.type == "header" then
        return VerticalGroup:new{ align = "left", VerticalSpan:new{ width = floor(UI.gap / 2) },
            TextWidget:new{ text = f.label, face = UI.face_chip, bold = true, max_width = fw } }
    elseif f.type == "help" then
        return FrameContainer:new{
            bordersize = UI.border, color = UI.BLACK, background = UI.SHADE, radius = UI.radius,
            padding = UI.gap, margin = 0,
            TextBoxWidget:new{ text = f.label, face = UI.face_help, width = fw - 2 * UI.gap - 2 * UI.border },
        }
    end
end

-- Fields grouped into rows by their width share.
local function formRows(fields)
    local rows, row, share = {}, nil, 0
    for _, f in ipairs(fields) do
        local w = f.w or 1
        if row and share + w > 1.001 then rows[#rows + 1] = row; row, share = nil, 0 end
        row = row or {}
        row[#row + 1] = f
        share = share + w
    end
    if row then rows[#rows + 1] = row end
    return rows
end

local function fieldWidth(f, cw, gap)
    return floor((f.w or 1) * (cw + gap)) - gap
end

function ClientView:buildForm(cw, avail)
    local gap = UI.gap
    local phase, sec = self:phase(), self:section()
    local base = Status.baseKey(phase, sec)
    local vg = VerticalGroup:new{ align = "left" }

    local inst, n = 1, 1
    if sec.repeat_label then
        inst, n = self:currentInstance(phase, sec)
    end
    local sk = Status.sectionKey(phase, sec, inst)
    local tag = Status.photoTag(self.client, sec, inst)

    if sec.repeat_label then
        table.insert(vg, self:navRow(cw, string.format("%s %d of %d", sec.repeat_label, inst, n), inst, n,
            function(i) self.inst[base] = i; self:rebuildFlash() end,
            "+ Add " .. sec.repeat_label:lower(),
            function()
                self.inst[base] = self.client:addInstance(base)
                self:rebuildFlash()
            end,
            tag and ("Photo tag: " .. tag)))
        table.insert(vg, VerticalSpan:new{ width = gap })
    elseif tag then
        table.insert(vg, TextWidget:new{ text = "Photo tag: " .. tag, face = UI.face_small, bold = true })
        table.insert(vg, VerticalSpan:new{ width = gap })
    end

    -- Measure every row, then split into pages that fit above a notes area.
    local rows = formRows(sec.fields)
    local heights = {}
    for i, row in ipairs(rows) do
        local h = 0
        for _, f in ipairs(row) do
            local wdg, fixed = self:fieldWidget(f, sk, fieldWidth(f, cw, gap), true)
            h = max(h, fixed or (wdg and wdg:getSize().h) or 0)
        end
        heights[i] = h
    end
    local notes_min = UI.line_h * 3
    local function paginate(limit)
        local pages, cur, used = {}, {}, 0
        for i, h in ipairs(heights) do
            if #cur > 0 and used + h > limit then
                pages[#pages + 1] = cur
                cur, used = {}, 0
            end
            cur[#cur + 1] = i
            used = used + h + gap
        end
        if #cur > 0 then pages[#pages + 1] = cur end
        return pages
    end
    local limit = avail - vg:getSize().h - notes_min - gap
    local pages = paginate(limit)
    if #pages > 1 then pages = paginate(limit - UI.chip_h - gap) end

    local fkey = sk
    self.fpage = self.fpage or {}
    local fp = max(1, min(self.fpage[fkey] or 1, #pages))
    self.fpage[fkey] = fp
    if #pages > 1 then
        table.insert(vg, self:navRow(cw, string.format("Page %d of %d", fp, #pages), fp, #pages,
            function(i) self.fpage[fkey] = i; self:rebuildFlash() end))
        table.insert(vg, VerticalSpan:new{ width = gap })
    end

    for _, ri in ipairs(pages[fp] or {}) do
        local row = HorizontalGroup:new{ align = "top" }
        for j, f in ipairs(rows[ri]) do
            if j > 1 then table.insert(row, HorizontalSpan:new{ width = gap }) end
            table.insert(row, self:fieldWidget(f, sk, fieldWidth(f, cw, gap)))
        end
        table.insert(vg, row)
        table.insert(vg, VerticalSpan:new{ width = gap })
    end

    local remaining = avail - W.relayout(vg):getSize().h -- (measured above, before the rows went in)
    local notes_key = Status.notesKey(sk, fp)
    local notes = InkBox:new{ key = notes_key, width = cw, height = max(notes_min, remaining),
        label = "Notes", lines = true, client = self.client, view = self }
    self.boxes[notes_key] = notes
    table.insert(vg, notes)
    return W.relayout(vg) -- measured above, before the rows and notes area were added
end

---------------------------------------------------------------------------
-- Diagram and notes pages
---------------------------------------------------------------------------
function ClientView:pageNav(cw, phase, sec)
    local base = Status.baseKey(phase, sec)
    local p, n = self:currentPage(phase, sec)
    return self:navRow(cw, string.format("Page %d / %d", p, n), p, n,
        function(i) self.page[base] = i; self:rebuildFlash() end,
        "+ Page",
        function()
            self.page[base] = self.client:addPage(base)
            self:rebuildFlash()
        end), p
end

function ClientView:buildDiagram(cw, avail)
    local gap = UI.gap
    local phase, sec = self:phase(), self:section()
    local nav, p = self:pageNav(cw, phase, sec)

    -- the key: one compact row of symbols, icon over a small label
    local bs = UI.border
    local inner_w = cw - gap - 2 * bs
    local small_gap = floor(gap / 2)
    local count = #Symbols.list
    local chip_w = floor((inner_w - (count - 1) * small_gap) / count)
    local icon = max(UI.icon, min(floor(UI.chip_h * 0.9), floor(chip_w * 0.55)))
    local chips = {}
    for _, s in ipairs(Symbols.list) do
        local id = "stamp:" .. s.id
        chips[#chips + 1] = W.Chip:new{
            text = s.label,
            icon = W.SymbolIcon:new{ size = icon, sym = s.id },
            vertical = true,
            width = chip_w,
            selected = self.tool == id,
            callback = function() self:setTool(self.tool == id and "pen" or id) end,
        }
    end
    local key_box = FrameContainer:new{
        bordersize = bs, color = UI.BLACK, radius = UI.radius, padding = floor(gap / 2), margin = 0,
        VerticalGroup:new{
            align = "left",
            W.wrapRows(chips, inner_w, small_gap),
            VerticalSpan:new{ width = floor(gap / 2) },
            TextWidget:new{ text = Symbols.legend, face = UI.face_label, fgcolor = UI.LABEL, max_width = inner_w },
        },
    }
    local canvas_h = avail - nav:getSize().h - key_box:getSize().h - 2 * gap
    local key = Status.pageKey(phase, sec, p)
    local canvas = InkBox:new{ key = key, width = cw, height = max(UI.field_h * 2, canvas_h),
        grid = true, client = self.client, view = self, bordersize = UI.border_thick }
    self.boxes[key] = canvas
    return VerticalGroup:new{
        align = "left",
        nav, VerticalSpan:new{ width = gap },
        canvas, VerticalSpan:new{ width = gap },
        key_box,
    }
end

function ClientView:buildNotesPage(cw, avail)
    local gap = UI.gap
    local phase, sec = self:phase(), self:section()
    local nav, p = self:pageNav(cw, phase, sec)
    local key = Status.pageKey(phase, sec, p)
    local page = InkBox:new{ key = key, width = cw, height = max(UI.field_h * 2, avail - nav:getSize().h - gap),
        lines = true, client = self.client, view = self, bordersize = UI.border_thick }
    self.boxes[key] = page
    return VerticalGroup:new{ align = "left", nav, VerticalSpan:new{ width = gap }, page }
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------
function ClientView:setPhase(id)
    if self.client.data.phase == id then return end
    self.client.data.phase = id
    self.client:save()
    self.tool = "pen"
    self:rebuildFlash()
end

function ClientView:setTab(id)
    local phase = self:phase()
    if self.client.data.tabs[phase.id] == id then return end
    self.client.data.tabs[phase.id] = id
    self.client:save()
    if self.tool:match("^stamp:") then self.tool = "pen" end
    self:rebuildFlash()
end

function ClientView:setTool(tool)
    self.tool = tool
    self:rebuildUI()
end

function ClientView:commitActive(except)
    local box = self.active_box
    if box and box ~= except then
        self.active_box = nil
        box:commit()
    end
end

-- Called by an InkBox after it saves.
function ClientView:onInkChanged(box, kind)
    if kind == "stroke" or kind == "stamp" then
        table.insert(self.history, { key = box.key, kind = kind })
        if #self.history > 200 then table.remove(self.history, 1) end
    end
    local status = Status.section(self.client, self:phase(), self:section())
    if status ~= self.cur_status then
        -- progress icon changed: rebuild so the tab and phase icons update
        UIManager:nextTick(function() self:rebuildUI() end)
        return
    end
    -- just update the "Saved" label and give the box a clean refresh
    local frame = self.saved_frame
    if frame and frame[1] then
        frame[1] = CenterContainer:new{
            dimen = frame[1].dimen,
            TextWidget:new{ text = self.client:savedLabel(), face = UI.face_small, fgcolor = UI.LABEL },
        }
    end
    local region = box.dimen:copy()
    if frame and frame.dimen then region = region:combine(frame.dimen) end
    UIManager:setDirty(self, function() return "ui", region end)
end

function ClientView:undo()
    self:commitActive()
    local last = table.remove(self.history)
    if not last then
        UIManager:show(InfoMessage:new{ text = "Nothing to undo.", timeout = 2 })
        return
    end
    local box = self.boxes[last.key]
    if box then
        box:undo(last.kind)
    else
        local data = self.client:loadInk(last.key)
        local list = last.kind == "stamp" and data.stamps or data.strokes
        if #list > 0 then
            table.remove(list)
            self.client:saveInk(last.key, data)
        end
    end
    local status = Status.section(self.client, self:phase(), self:section())
    if status ~= self.cur_status or not box then self:rebuildUI() end
end

function ClientView:export()
    self:commitActive()
    local ok, result = pcall(Export.run, self.client)
    if ok then
        UIManager:show(InfoMessage:new{ text = "Exported to:\n" .. result })
    else
        UIManager:show(InfoMessage:new{ text = "Export failed:\n" .. tostring(result) })
    end
end

function ClientView:onViewRelease()
    self:commitActive()
    return true
end
ClientView.onViewHoldRelease = ClientView.onViewRelease

function ClientView:onClose()
    self.pen:release()
    self:commitActive()
    self:freeBoxes()
    UIManager:close(self, "full")
    if self.on_close then self.on_close() end
    return true
end

function ClientView:onCloseWidget()
    self.pen:release()
    self:freeBoxes()
end

return ClientView
