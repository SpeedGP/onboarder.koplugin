--[[
Saving and loading, encrypted. Every change is written to disk right away
(so moving between tabs, phases or screens never loses anything), and every
file holding client data is sealed with the master key that the PIN unlocks
(AES-256-GCM, ob/keys.lua). Nothing can be read or written while locked.

Layout on the Kindle:
  koreader/onboarder/clients/<random id>/client.json      choices, checks, progress, name
  koreader/onboarder/clients/<random id>/ink/<n>.json     handwriting for one box
  koreader/onboarder/trash/<random id>-<date>/            deleted clients (still encrypted)
  koreader/onboarder/exports/                             plain files made by Export, for copying off
  koreader/onboarder/sync.lua                             wrapped key, sealed token (see sync.lua)

Folder and file names are random or hashed, so they don't reveal clients.
]]
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local crypto = require("ob/crypto")
local keys = require("ob/keys")

local Store = {}

Store.root = DataStorage:getDataDir() .. "/onboarder"
Store.key = nil -- the master key, set by Sync while unlocked

local AAD_CLIENT = "onboarder/v1/local/client"
local AAD_INK = "onboarder/v1/local/ink"

function Store.setKey(key)
    Store.key = key
end

function Store.unlocked()
    return Store.key ~= nil
end

local function needKey()
    if not Store.key then error("Onboarder is locked", 2) end
    return Store.key
end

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

local function hex(bytes)
    return (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function randomId()
    return hex(crypto.randomBytes(8))
end

-- Overwrite a file with zeros, then delete it (best effort on flash).
function Store.shred(path)
    local f = io.open(path, "r+b")
    if f then
        local size = f:seek("end") or 0
        f:seek("set", 0)
        f:write(string.rep("\0", size))
        f:close()
    end
    os.remove(path)
end

local function rmTree(path)
    if lfs.attributes(path, "mode") ~= "directory" then
        Store.shred(path)
        return
    end
    for name in lfs.dir(path) do
        if name ~= "." and name ~= ".." then rmTree(path .. "/" .. name) end
    end
    os.remove(path)
end
Store.rmTree = rmTree

---------------------------------------------------------------------------
-- Sealed files: JSON, encrypted, written atomically (temp file + rename).
---------------------------------------------------------------------------
function Store.writeSealed(path, data, aad)
    local env = keys.seal(needKey(), json.encode(data), aad)
    local tmp = path .. ".tmp"
    local f = assert(io.open(tmp, "wb"))
    f:write(json.encode(env))
    f:close()
    assert(os.rename(tmp, path))
end

-- Returns the data, nil if the file doesn't exist, or raises if it can't be opened.
function Store.readSealed(path, aad)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    local ok, env = pcall(json.decode, text)
    local plain = ok and keys.open(needKey(), env, aad)
    if not plain then error("couldn't decrypt " .. path, 2) end
    return json.decode(plain)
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
    Store.writeSealed(self:path("client.json"), self.data, AAD_CLIENT)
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

-- Each box's ink lives in its own file, named by a number kept in the
-- client file, so file names don't say what's in them.
function Client:inkFile(key, create)
    local n = self.data.inkfiles[key]
    if not n and create then
        self.data.next_ink = (self.data.next_ink or 0) + 1
        n = self.data.next_ink
        self.data.inkfiles[key] = n
    end
    return n and self:path(string.format("ink/%d.json", n))
end

local function cleanInk(d)
    d = d or {}
    d.strokes = d.strokes or {}
    d.stamps = d.stamps or {}
    return d
end

function Client:loadInk(key)
    if self.ink_cache[key] then return self.ink_cache[key] end
    local file = self:inkFile(key, false)
    local d = cleanInk(file and Store.readSealed(file, AAD_INK .. "/" .. key))
    self.ink_cache[key] = d
    return d
end

function Client:saveInk(key, data)
    Store.writeSealed(self:inkFile(key, true), data, AAD_INK .. "/" .. key)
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

-- Fill in anything a client file from an older version lacks.
local function normalize(d)
    for _, k in ipairs({ "values", "inkcount", "inkfiles", "instances", "pages", "done", "tabs" }) do
        if type(d[k]) ~= "table" then d[k] = {} end
    end
    d.phase = d.phase or "walkthrough"
    return d
end

local function newClient(id, data, base)
    local dir = (base or (Store.root .. "/clients")) .. "/" .. id
    Store.mkdirp(dir .. "/ink")
    return setmetatable({ slug = id, id = id, dir = dir, data = normalize(data), ink_cache = {} }, Client)
end

local function openClient(id)
    local data = Store.readSealed(Store.root .. "/clients/" .. id .. "/client.json", AAD_CLIENT)
    return newClient(id, data or {})
end

---------------------------------------------------------------------------
-- Client list
---------------------------------------------------------------------------
function Store.listClients()
    needKey()
    local base = Store.root .. "/clients"
    Store.mkdirp(base)
    local out = {}
    for name in lfs.dir(base) do
        local dir = base .. "/" .. name
        if name ~= "." and name ~= ".." and lfs.attributes(dir, "mode") == "directory"
                and lfs.attributes(dir .. "/client.json", "mode") then
            local ok, data = pcall(Store.readSealed, dir .. "/client.json", AAD_CLIENT)
            if ok and data then
                out[#out + 1] = { slug = name, name = data.name or "?", code = data.code or "",
                    updated = data.updated or 0 }
            else
                logger.warn("onboarder: couldn't open client", name)
            end
        end
    end
    table.sort(out, function(a, b) return a.updated > b.updated end)
    return out
end

function Store.createClient(name, code)
    local id = randomId()
    while lfs.attributes(Store.root .. "/clients/" .. id, "mode") do id = randomId() end
    local c = newClient(id, {})
    c.data.name = name
    code = (code or ""):upper():gsub("[^%w]", "")
    if code == "" then code = name:upper():gsub("[^%w]", ""):sub(1, 4) end
    c.data.code = code
    c.data.created = os.time()
    c:save()
    return c
end

function Store.openClient(id)
    return openClient(id)
end

-- Deleting moves the (still encrypted) folder to onboarder/trash.
function Store.trashClient(id)
    local trash = Store.root .. "/trash"
    Store.mkdirp(trash)
    return os.rename(Store.root .. "/clients/" .. id, trash .. "/" .. id .. "-" .. os.date("%Y%m%d-%H%M%S"))
end

---------------------------------------------------------------------------
-- One-time migration of clients saved by earlier, unencrypted versions
-- (client.lua + ink/*.lua). Each is re-saved encrypted under a new random id,
-- then the plaintext copy is overwritten and deleted. Returns how many.
---------------------------------------------------------------------------
local function migrateDir(dir, dest_base)
    local old = LuaSettings:open(dir .. "/client.lua").data
    if type(old) ~= "table" then return false end
    local id = randomId()
    local c = newClient(id, old, dest_base)
    c.data.inkfiles, c.data.next_ink = {}, 0
    local inkdir = dir .. "/ink"
    for key in pairs(c.data.inkcount) do
        local file = inkdir .. "/" .. key:gsub("[^%w%._-]", "_") .. ".lua"
        if lfs.attributes(file, "mode") then
            local ink = cleanInk(LuaSettings:open(file).data)
            Store.writeSealed(c:inkFile(key, true), ink, AAD_INK .. "/" .. key)
        end
    end
    c:save()
    rmTree(dir)
    return true
end

function Store.migratePlaintext()
    needKey()
    local count = 0
    for _, base in ipairs({ Store.root .. "/clients", Store.root .. "/trash" }) do
        if lfs.attributes(base, "mode") == "directory" then
            local dirs = {}
            for name in lfs.dir(base) do
                if name ~= "." and name ~= ".." and lfs.attributes(base .. "/" .. name .. "/client.lua", "mode") then
                    dirs[#dirs + 1] = base .. "/" .. name
                end
            end
            for _, dir in ipairs(dirs) do
                local ok, err = pcall(migrateDir, dir, base)
                if ok and err then
                    count = count + 1
                elseif not ok then
                    logger.warn("onboarder: migration failed for", dir, err)
                end
            end
        end
    end
    return count
end

return Store
