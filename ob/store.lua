--[[
Saving and loading. Every change is written to disk right away, so moving
between tabs, phases or screens never loses anything.

Layout on the Kindle:
  koreader/onboarder/clients/<slug>/client.lua      choices, checks, progress
  koreader/onboarder/clients/<slug>/ink/<key>.lua   handwriting for one box
  koreader/onboarder/exports/<slug>-<date>/          exports (see export.lua)
]]
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Store = {}

Store.root = DataStorage:getDataDir() .. "/onboarder"

function Store.mkdirp(path)
    local cur = path:sub(1, 1) == "/" and "" or nil
    for part in path:gmatch("[^/]+") do
        cur = cur and (cur .. "/" .. part) or part
        if lfs.attributes(cur, "mode") == nil then
            local ok, err = lfs.mkdir(cur)
            if not ok then logger.warn("onboarder: mkdir failed", cur, err) end
        end
    end
end

function Store.slugify(name)
    local s = (name or ""):lower():gsub("[^%w]+", "-"):gsub("^-+", ""):gsub("-+$", "")
    if s == "" then s = "client" end
    return s
end

local function safeFile(key)
    return (key:gsub("[^%w%._-]", "_"))
end

---------------------------------------------------------------------------
-- Client
---------------------------------------------------------------------------
local Client = {}
Client.__index = Client

function Client:path(sub)
    return self.dir .. (sub and ("/" .. sub) or "")
end

function Client:save()
    self.data.updated = os.time()
    self.settings:flush()
    self.last_saved = os.time()
end

function Client:get(key)
    return self.data.values[key]
end

function Client:set(key, value)
    self.data.values[key] = value
    self:save()
end

function Client:inkCount(key)
    return self.data.inkcount[key] or 0
end

function Client:loadInk(key)
    if self.ink_cache[key] then return self.ink_cache[key] end
    local s = LuaSettings:open(self:path("ink/" .. safeFile(key) .. ".lua"))
    local d = s.data
    d.strokes = d.strokes or {}
    d.stamps = d.stamps or {}
    self.ink_cache[key] = d
    self.ink_settings[key] = s
    return d
end

function Client:saveInk(key, data)
    local s = self.ink_settings[key]
    if not s then
        s = LuaSettings:open(self:path("ink/" .. safeFile(key) .. ".lua"))
        self.ink_settings[key] = s
    end
    s.data = data
    s:flush()
    self.ink_cache[key] = data
    self.data.inkcount[key] = #data.strokes + #data.stamps
    self:save()
end

function Client:instances(sec_key)
    return self.data.instances[sec_key] or 1
end

function Client:addInstance(sec_key)
    self.data.instances[sec_key] = self:instances(sec_key) + 1
    self:save()
    return self.data.instances[sec_key]
end

function Client:pages(sec_key)
    return self.data.pages[sec_key] or 1
end

function Client:addPage(sec_key)
    self.data.pages[sec_key] = self:pages(sec_key) + 1
    self:save()
    return self.data.pages[sec_key]
end

function Client:isDone(sec_key)
    return self.data.done[sec_key] == true
end

function Client:setDone(sec_key, done)
    self.data.done[sec_key] = done or nil
    self:save()
end

function Client:savedLabel()
    if not self.last_saved then return "" end
    return "Saved " .. os.date("%I:%M %p", self.last_saved):gsub("^0", "")
end

local function openClient(slug)
    local dir = Store.root .. "/clients/" .. slug
    Store.mkdirp(dir .. "/ink")
    local settings = LuaSettings:open(dir .. "/client.lua")
    local d = settings.data
    d.values = d.values or {}
    d.inkcount = d.inkcount or {}
    d.instances = d.instances or {}
    d.pages = d.pages or {}
    d.done = d.done or {}
    d.tabs = d.tabs or {}
    d.phase = d.phase or "walkthrough"
    return setmetatable({
        slug = slug, dir = dir, settings = settings, data = d,
        ink_cache = {}, ink_settings = {},
    }, Client)
end

---------------------------------------------------------------------------
-- Client list
---------------------------------------------------------------------------
function Store.listClients()
    local base = Store.root .. "/clients"
    Store.mkdirp(base)
    local out = {}
    for name in lfs.dir(base) do
        if name ~= "." and name ~= ".." and lfs.attributes(base .. "/" .. name, "mode") == "directory" then
            local s = LuaSettings:open(base .. "/" .. name .. "/client.lua")
            out[#out + 1] = {
                slug = name,
                name = s.data.name or name,
                code = s.data.code or "",
                updated = s.data.updated or 0,
            }
        end
    end
    table.sort(out, function(a, b) return a.updated > b.updated end)
    return out
end

function Store.createClient(name, code)
    local slug = Store.slugify(name)
    local base = Store.root .. "/clients/"
    local final, n = slug, 2
    while lfs.attributes(base .. final, "mode") do
        final = slug .. "-" .. n
        n = n + 1
    end
    local c = openClient(final)
    c.data.name = name
    code = (code or ""):upper():gsub("[^%w]", "")
    if code == "" then code = name:upper():gsub("[^%w]", ""):sub(1, 4) end
    c.data.code = code
    c.data.created = os.time()
    c:save()
    return c
end

function Store.openClient(slug)
    return openClient(slug)
end

-- Deleting moves the folder to onboarder/trash so nothing is lost by accident.
function Store.trashClient(slug)
    local trash = Store.root .. "/trash"
    Store.mkdirp(trash)
    local dest = trash .. "/" .. slug .. "-" .. os.date("%Y%m%d-%H%M%S")
    return os.rename(Store.root .. "/clients/" .. slug, dest)
end

return Store
