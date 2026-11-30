--[[
Onboarder's icon in KOReader's top menu bar (next to the other tabs): one tap
from the file browser or a book opens Onboarder.

Approach adapted from Ink Away's ink/topbar.lua
(https://github.com/EmirErtorer/ink-away.koplugin, MIT License,
Copyright (c) 2026 Emir Devlet Ertörer): KOReader finds a tab icon by name in
<data>/icons (read at start-up) and resources/icons (read at once), so the SVG
is copied to both; the menus' setUpdateItemTable is wrapped to add the tab.
It can be turned off in Tools > Onboarder.
]]
local Topbar = {}

Topbar.SETTING = "onboarder_topbar_icon" -- shown unless set to false
Topbar.ICON = "onboarder.tab"            -- onboarder.tab.svg in an icons folder
Topbar.SOURCE = "/assets/onboarder.tab.svg"

function Topbar.enabled()
    return not (G_reader_settings and G_reader_settings:readSetting(Topbar.SETTING) == false)
end

local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- Copy the SVG where KOReader looks for icons, unless an identical copy is there.
function Topbar.installIcon(lfs, plugin_dir, data_dir, cwd)
    local data = readAll(plugin_dir .. Topbar.SOURCE)
    if not data then return 0 end
    local n = 0
    for _, dir in ipairs({ data_dir and (data_dir .. "/icons"), cwd and (cwd .. "/resources/icons") }) do
        pcall(function()
            if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
            local dst = dir .. "/" .. Topbar.ICON .. ".svg"
            if readAll(dst) ~= data then
                local out = io.open(dst, "wb")
                if not out then return end
                out:write(data)
                out:close()
            end
            n = n + 1
        end)
    end
    return n
end

-- Add the tab before the last one (the main menu). Does nothing if it's there.
function Topbar.insertTab(tabs, callback)
    if type(tabs) ~= "table" then return false end
    for _, t in ipairs(tabs) do
        if t.icon == Topbar.ICON then return false end
    end
    table.insert(tabs, math.max(1, #tabs), { icon = Topbar.ICON, remember = false, callback = callback })
    return true
end

-- Wrap a menu class so every top menu built from it has the tab.
function Topbar.patch(menu_class, on_tap)
    if not menu_class or menu_class.__onboarder_topbar then return false end
    local orig = menu_class.setUpdateItemTable
    if type(orig) ~= "function" then return false end
    menu_class.__onboarder_topbar = true
    menu_class.setUpdateItemTable = function(self, ...)
        orig(self, ...)
        if not Topbar.enabled() then return end
        Topbar.insertTab(self.tab_item_table, function()
            local UIManager = require("ui/uimanager")
            UIManager:nextTick(function()
                -- close the top menu first, so Onboarder opens over the book or file browser
                local mc = self.menu_container
                if mc then
                    local tm = mc[1]
                    if tm and tm.close_callback then tm.close_callback() else UIManager:close(mc) end
                    self.menu_container = nil
                end
                on_tap()
            end)
        end)
    end
    return true
end

return Topbar
