--[[
Onboarder: client walkthrough and onboarding checklist for KOReader.

Open it from its icon in the top menu bar, from Tools > Onboarder, or assign
"Open Onboarder" to a gesture in Settings > Taps and gestures > Gesture manager.
]]
local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

-- KOReader only adds this plugin's folder to the module path while main.lua
-- loads, so every module of ours is required here, up front.
local UI = require("ob/ui")
require("ob/symbols")
require("ob/draw")
require("ob/checklist")
require("ob/store")
require("ob/status")
require("ob/widgets")
require("ob/stylus")
require("ob/pen")
require("ob/inkbox")
require("ob/export")
require("ob/b64")
require("ob/crypto")
require("ob/keys")
require("ob/pinpad")
require("ob/github")
require("ob/setupfile")
local Topbar = require("ob/topbar")
local Sync = require("ob/sync")
require("ob/clientview")
local ClientList = require("ob/clientlist")

local function pluginDir()
    local src = debug.getinfo(1, "S").source or ""
    return src:match("^@(.*)/[^/]*$")
end

local Onboarder = WidgetContainer:extend{
    name = "onboarder",
    is_doc_only = false,
}

function Onboarder:onDispatcherRegisterActions()
    Dispatcher:registerAction("onboarder_open", {
        category = "none",
        event = "OnboarderOpen",
        title = _("Open Onboarder"),
        general = true,
    })
end

local topbar_done = false

-- Once per KOReader run (there is one plugin instance per file browser / book).
local function setupTopbar(plugin_dir)
    if topbar_done then return end
    topbar_done = true
    pcall(function()
        Topbar.installIcon(lfs, plugin_dir, DataStorage:getDataDir(), lfs.currentdir and lfs.currentdir())
    end)
    local open = function() UIManager:sendEvent(Event:new("OnboarderOpen")) end
    for _, mod in ipairs({ "apps/filemanager/filemanagermenu", "apps/reader/modules/readermenu" }) do
        local ok, class = pcall(require, mod)
        if ok then pcall(Topbar.patch, class, open) end
    end
end

function Onboarder:init()
    UI.plugin_dir = self.path or pluginDir()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    setupTopbar(UI.plugin_dir)
end

function Onboarder:addToMainMenu(menu_items)
    menu_items.onboarder = {
        text = _("Onboarder"),
        sorting_hint = "tools",
        sub_item_table = {
            { text = _("Open Onboarder"), callback = function() self:onOnboarderOpen() end },
            {
                text = _("Icon in the top menu bar"),
                checked_func = function() return Topbar.enabled() end,
                callback = function()
                    G_reader_settings:saveSetting(Topbar.SETTING, not Topbar.enabled())
                    UIManager:show(require("ui/widget/infomessage"):new{
                        text = _("Takes effect the next time the top menu opens."), timeout = 3 })
                end,
            },
        },
    }
end

-- Sleeping locks Onboarder: the open screens close, the key is forgotten and
-- the screen is repainted so no client details stay on the e-ink display.
-- Opening it again asks for the PIN (once sync is set up).
function Onboarder:lock()
    local list = self.list
    self.list = nil
    if list then list:onClose() end
    Sync.lock()
end

function Onboarder:onSuspend()
    if self.list then
        self:lock()
        UIManager:forceRePaint()
    else
        Sync.lock()
    end
end

function Onboarder:onOnboarderOpen()
    if self.list then return true end
    Sync.unlockToOpen(function()
        if self.list then return end
        self.list = ClientList:new{ on_close = function() self.list = nil end }
        UIManager:show(self.list)
    end)
    return true
end

return Onboarder
