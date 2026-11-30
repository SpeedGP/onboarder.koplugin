--[[
Start screen: Wavemark logo, the list of clients (most recent first),
"+ New client". Tap a client to open it; hold to delete it (moved to trash).
]]
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local Checklist = require("ob/checklist")
local ClientView = require("ob/clientview")
local Status = require("ob/status")
local Store = require("ob/store")
local Sync = require("ob/sync")
local UI = require("ob/ui")
local W = require("ob/widgets")

local floor, max = math.floor, math.max

local ClientList = InputContainer:extend{
    covers_fullscreen = true,
    stop_events_propagation = true, -- unhandled touches never reach what's underneath
}

function ClientList:init()
    UI.init()
    self.sw, self.sh = UI.screenSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
    self.page = 1
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    self:build()
end

-- A full-screen widget must ask for its own refresh when it first shows,
-- otherwise only the parts that later change appear (found on a real Kindle).
function ClientList:onShow()
    UIManager:setDirty(self, "full")
end

function ClientList:paintTo(bb, x, y)
    bb:paintRect(0, 0, self.sw, self.sh, UI.WHITE)
    InputContainer.paintTo(self, bb, x, y)
end

function ClientList:logo(cw)
    if not UI.plugin_dir then return nil end
    local path = UI.plugin_dir .. "/assets/wavemark.png"
    local w = floor(cw * 0.55)
    local ok, img = pcall(function()
        return ImageWidget:new{ file = path, width = w, height = floor(w * 111 / 678), scale_factor = 0 }
    end)
    return ok and img or nil
end

function ClientList:build()
    local M, gap = UI.margin, UI.gap
    local cw = self.sw - 2 * M
    local vg = VerticalGroup:new{ align = "left" }

    local top = VerticalGroup:new{ align = "center" }
    local logo = self:logo(cw)
    if logo then
        table.insert(top, VerticalSpan:new{ width = gap * 2 })
        table.insert(top, logo)
    end
    table.insert(top, VerticalSpan:new{ width = gap * 2 })
    table.insert(top, TextWidget:new{ text = "Onboarder", face = UI.face_title, bold = true })
    table.insert(top, TextWidget:new{ text = "Client walkthroughs and onboarding", face = UI.face_small, fgcolor = UI.LABEL })
    table.insert(vg, CenterContainer:new{ dimen = Geom:new{ w = cw, h = top:getSize().h }, top })
    table.insert(vg, VerticalSpan:new{ width = gap * 2 })
    table.insert(vg, LineWidget:new{ dimen = Geom:new{ w = cw, h = UI.border_thick }, background = UI.BLACK })
    table.insert(vg, VerticalSpan:new{ width = gap * 2 })

    local actions = HorizontalGroup:new{
        align = "center",
        W.Chip:new{ text = "+ New client", selected = true, callback = function() self:newClient() end },
        HorizontalSpan:new{ width = gap },
        W.Chip:new{ text = "Close", callback = function() self:onClose() end },
    }
    table.insert(vg, actions)
    table.insert(vg, VerticalSpan:new{ width = gap * 2 })
    -- problems with edited checklist files (the built-in copy is used instead)
    for _, warning in ipairs(Checklist.warnings) do
        table.insert(vg, TextBoxWidget:new{ text = "Checklist: " .. warning, face = UI.face_small, width = cw })
        table.insert(vg, VerticalSpan:new{ width = gap })
    end

    local clients = Store.listClients()
    local row_h = floor(UI.chip_h * 1.6)
    local avail = self.sh - 2 * M - vg:getSize().h - UI.chip_h - 2 * gap
    local per_page = max(1, floor(avail / (row_h + gap)))
    local pages = max(1, math.ceil(#clients / per_page))
    if self.page > pages then self.page = pages end

    if #clients == 0 then
        table.insert(vg, TextWidget:new{ text = "No clients yet. Tap \"+ New client\" to start a walkthrough.",
            face = UI.face_chip, fgcolor = UI.LABEL, max_width = cw })
    end
    local first = (self.page - 1) * per_page + 1
    for i = first, math.min(#clients, first + per_page - 1) do
        local c = clients[i]
        local client = Store.openClient(c.slug)
        local phase = Checklist.byPhase[client.data.phase] or Checklist.phases[1]
        local state = Status.phase(client, phase)
        table.insert(vg, W.Chip:new{
            text = string.format("%s   ·   %s   ·   %s", c.name, c.code, phase.title),
            icon = W.StatusIcon:new{ size = UI.icon, state = state },
            width = cw,
            height = row_h,
            align = "left",
            callback = function() self:openClient(c.slug) end,
            hold_callback = function() self:confirmDelete(c) end,
        })
        table.insert(vg, VerticalSpan:new{ width = gap })
    end

    if pages > 1 then
        table.insert(vg, HorizontalGroup:new{
            align = "center",
            W.Chip:new{ text = "‹", callback = function()
                if self.page > 1 then self.page = self.page - 1; self:rebuild() end
            end },
            HorizontalSpan:new{ width = gap },
            TextWidget:new{ text = string.format("%d / %d", self.page, pages), face = UI.face_chip },
            HorizontalSpan:new{ width = gap },
            W.Chip:new{ text = "›", callback = function()
                if self.page < pages then self.page = self.page + 1; self:rebuild() end
            end },
        })
    end
    table.insert(vg, VerticalSpan:new{ width = gap })
    table.insert(vg, TextWidget:new{ text = "Hold a client to delete it (it goes to onboarder/trash).",
        face = UI.face_label, fgcolor = UI.LABEL })

    W.relayout(vg) -- it was measured above, before the client rows were added
    self[1] = FrameContainer:new{ bordersize = 0, padding = M, margin = 0, background = UI.WHITE, vg }
end

function ClientList:rebuild()
    self:build()
    UIManager:setDirty(self, "flashui")
end

function ClientList:openClient(slug)
    local client = Store.openClient(slug)
    self.view = ClientView:new{
        client = client,
        on_close = function()
            self.view = nil
            if not self.locking then self:rebuild() end
        end,
    }
    UIManager:show(self.view)
end

function ClientList:newClient()
    local dialog
    dialog = MultiInputDialog:new{
        title = "New client",
        fields = {
            { text = "", hint = "Client name" },
            { text = "", hint = "Short code for photo tags, e.g. ACME (optional)" },
        },
        buttons = {
            {
                { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
                {
                    text = "Create",
                    is_enter_default = true,
                    callback = function()
                        local f = dialog:getFields()
                        local name = (f[1] or ""):gsub("^%s+", ""):gsub("%s+$", "")
                        if name == "" then
                            UIManager:show(InfoMessage:new{ text = "Enter a client name.", timeout = 2 })
                            return
                        end
                        UIManager:close(dialog)
                        local client = Store.createClient(name, f[2])
                        self:rebuild()
                        self:openClient(client.slug)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function ClientList:confirmDelete(c)
    UIManager:show(ConfirmBox:new{
        text = "Delete " .. c.name .. "?\n\nIt is moved to onboarder/trash, not erased.",
        ok_text = "Delete",
        ok_callback = function()
            Store.trashClient(c.slug)
            self:rebuild()
        end,
    })
end

function ClientList:onClose()
    if self.view then
        self.locking = true
        self.view:onClose()
    end
    Sync.lock()
    UIManager:close(self, "full")
    if self.on_close then self.on_close() end
    return true
end

return ClientList
