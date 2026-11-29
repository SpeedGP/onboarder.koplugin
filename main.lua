--[[
Onboarder: client walkthrough and onboarding checklist for KOReader.

Open it from the top menu (Tools > Onboarder), or assign "Open Onboarder"
to a gesture in Settings > Taps and gestures > Gesture manager.
]]
local Dispatcher = require("dispatcher")
local UIManager = require("ui/uimanager")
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
require("ob/inkbox")
require("ob/export")
require("ob/b64")
require("ob/crypto")
require("ob/keys")
require("ob/pinpad")
require("ob/github")
require("ob/setupfile")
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

function Onboarder:init()
    UI.plugin_dir = self.path or pluginDir()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function Onboarder:addToMainMenu(menu_items)
    menu_items.onboarder = {
        text = _("Onboarder"),
        sorting_hint = "tools",
        callback = function() self:onOnboarderOpen() end,
    }
end

-- Forget the unlocked sync key whenever the Kindle sleeps. (The PIN pad
-- closes itself on suspend; no decrypted data is ever shown on screen.)
function Onboarder:onSuspend()
    Sync.lock()
end

function Onboarder:onOnboarderOpen()
    UIManager:show(ClientList:new{})
    return true
end

return Onboarder
