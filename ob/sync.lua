--[[
Encrypted upload of a client export to a private GitHub repo, reusing the
encryption from kindleinbox.koplugin.

TO ENABLE: copy these files from kindleinbox.koplugin/ki/ into ob/ and
change every require("ki/...") inside them to require("ob/..."):
    crypto.lua  b64.lua  keys.lua  pinpad.lua
In keys.lua change the labels: "kindleinbox/v1/item" -> "onboarder/v1/item",
"/check" and "/pin" likewise, and format = "kindleinbox" -> "onboarder".
Use a separate repo (or folder) with its own keyinfo.json and passphrase.
Until those files are present, the Sync button is hidden and nothing here runs.

How it works (same model as kindleinbox):
  passphrase -> master key (only during setup, never stored)
  master key wrapped with a 6-digit PIN, stored on the Kindle
  GitHub token stored sealed with the master key
  each upload = one sealed bundle (summary.md, data.json, all PNGs) written
  to items/<random>.bin with the commit message "Add item"

One-time setup: put koreader/onboarder-setup.json on the Kindle:
    { "repo": "owner/name", "branch": "main",
      "token": "<fine-grained token, contents read+write, this repo only>",
      "passphrase": "<long passphrase>" }
The repo must already contain keyinfo.json for that passphrase. The setup
file is deleted after it is read.

Everything that depends on the exact kindleinbox APIs is in the ADAPTER
section below; check it against the copied files.
]]
local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Export = require("ob/export")
local Store = require("ob/store")

local ok_keys, keys = pcall(require, "ob/keys")
local ok_b64, b64 = pcall(require, "ob/b64")
local ok_pin, PinPad = pcall(require, "ob/pinpad")
local ok_crypto, crypto = pcall(require, "ob/crypto")

local Sync = {
    available = ok_keys and ok_b64 and ok_pin,
    master = nil, -- in memory only while unlocked
}

local LABEL_BUNDLE = "onboarder/v1/bundle"
local LABEL_TOKEN = "onboarder/v1/token"
local MAX_PIN_TRIES = 5
local SETUP_FILE = DataStorage:getDataDir() .. "/onboarder-setup.json"

---------------------------------------------------------------------------
-- ADAPTER: the only places that assume kindleinbox's function names.
---------------------------------------------------------------------------
local Adapter = {}

-- keys.seal may return a string or a table envelope; we always store a string.
function Adapter.seal(master, plaintext, label)
    local env = keys.seal(master, plaintext, label)
    if type(env) == "table" then env = Export.json(env) end
    return env
end

function Adapter.open(master, env, label)
    local ok, rapidjson = pcall(require, "rapidjson")
    local ok_open, text = pcall(keys.open, master, env, label)
    if ok_open and text then return text end
    if ok and type(env) == "string" then
        local decoded = rapidjson.decode(env)
        if decoded then return keys.open(master, decoded, label) end
    end
    return nil
end

function Adapter.b64encode(s) return b64.encode(s) end
function Adapter.b64decode(s) return b64.decode(s) end

function Adapter.randomHex(n)
    if ok_crypto and crypto.randomBytes then
        return (crypto.randomBytes(n):gsub(".", function(c) return string.format("%02x", c:byte()) end))
    end
    local t = {}
    for i = 1, n do t[i] = string.format("%02x", math.random(0, 255)) end
    return table.concat(t)
end

-- Ask for a PIN with kindleinbox's pin pad; callback(pin) or callback(nil) on cancel.
function Adapter.askPin(title, callback)
    local pad = PinPad:new{ title = title, callback = callback, cancel_callback = function() callback(nil) end }
    UIManager:show(pad)
end

---------------------------------------------------------------------------
-- Local state: wrapped master key, sealed token, failed PIN count.
---------------------------------------------------------------------------
local function settings()
    Store.mkdirp(Store.root)
    return LuaSettings:open(Store.root .. "/sync.lua")
end

function Sync.isSetUp()
    local s = settings()
    return s.data.wrapped ~= nil and s.data.token_env ~= nil
end

function Sync.lock()
    Sync.master = nil
end

local function notify(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

---------------------------------------------------------------------------
-- GitHub
---------------------------------------------------------------------------
local function githubRequest(method, path, token, body)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local socketutil = require("socketutil")
    local s = settings()
    local url = "https://api.github.com/repos/" .. s.data.repo .. "/contents/" .. path
    if method == "GET" then url = url .. "?ref=" .. (s.data.branch or "main") end
    local resp = {}
    local headers = {
        ["Authorization"] = "Bearer " .. token,
        ["User-Agent"] = "onboarder-koplugin",
        ["Accept"] = method == "GET" and "application/vnd.github.raw+json" or "application/vnd.github+json",
        ["X-GitHub-Api-Version"] = "2022-11-28",
    }
    if body then
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = tostring(#body)
    end
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local _, code = https.request{
        url = url, method = method, headers = headers,
        source = body and ltn12.source.string(body) or nil,
        sink = ltn12.sink.table(resp),
    }
    socketutil:reset_timeout()
    return tonumber(code), table.concat(resp)
end

---------------------------------------------------------------------------
-- Setup and unlock
---------------------------------------------------------------------------
local function readSetupFile()
    local f = io.open(SETUP_FILE, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    local rapidjson = require("rapidjson")
    return rapidjson.decode(text)
end

local function deleteSetupFile()
    -- overwrite before removing so the token/passphrase don't linger
    local f = io.open(SETUP_FILE, "wb")
    if f then f:write(string.rep("0", 512)); f:close() end
    os.remove(SETUP_FILE)
end

function Sync.setup(done)
    local cfg = readSetupFile()
    if not cfg or not cfg.repo or not cfg.token or not cfg.passphrase then
        notify("Put onboarder-setup.json (repo, branch, token, passphrase) in the koreader folder first.")
        return
    end
    local s = settings()
    s.data.repo, s.data.branch = cfg.repo, cfg.branch or "main"
    local code, body = githubRequest("GET", "keyinfo.json", cfg.token)
    if code ~= 200 then
        notify("Couldn't read keyinfo.json from " .. cfg.repo .. " (HTTP " .. tostring(code) .. ").")
        return
    end
    local keyinfo = require("rapidjson").decode(body)
    local master = keys.masterKey(cfg.passphrase, keyinfo)
    if not master then
        notify("The passphrase doesn't match keyinfo.json.")
        return
    end
    Adapter.askPin("Choose a 6-digit PIN", function(pin)
        if not pin then return end
        Adapter.askPin("Enter the PIN again", function(pin2)
            if pin2 ~= pin then
                notify("PINs didn't match. Setup not finished; the setup file was kept.")
                return
            end
            s.data.wrapped = keys.wrapWithPin(master, pin)
            s.data.token_env = Adapter.seal(master, cfg.token, LABEL_TOKEN)
            s.data.failed = 0
            s:flush()
            deleteSetupFile()
            Sync.master = master
            notify("Sync is set up. The setup file was deleted.", 3)
            if done then done() end
        end)
    end)
end

function Sync.unlock(done)
    if Sync.master then return done() end
    local s = settings()
    Adapter.askPin("Enter PIN to sync", function(pin)
        if not pin then return end
        local master = keys.unwrapWithPin(s.data.wrapped, pin)
        if not master then
            s.data.failed = (s.data.failed or 0) + 1
            if s.data.failed >= MAX_PIN_TRIES then
                s.data.wrapped, s.data.token_env, s.data.failed = nil, nil, 0
                s:flush()
                notify("Too many wrong PINs. The key was deleted; run setup again with the passphrase.")
            else
                s:flush()
                notify(string.format("Wrong PIN (%d of %d tries).", s.data.failed, MAX_PIN_TRIES), 2)
            end
            return
        end
        s.data.failed = 0
        s:flush()
        Sync.master = master
        done()
    end)
end

---------------------------------------------------------------------------
-- Upload
---------------------------------------------------------------------------
local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function collect(dir)
    local files = {}
    for _, name in ipairs({ "summary.md", "data.json" }) do
        local data = readFile(dir .. "/" .. name)
        if data then files[name] = Adapter.b64encode(data) end
    end
    if lfs.attributes(dir .. "/ink", "mode") == "directory" then
        for name in lfs.dir(dir .. "/ink") do
            if name:match("%.png$") then
                files["ink/" .. name] = Adapter.b64encode(readFile(dir .. "/ink/" .. name))
            end
        end
    end
    return files
end

local function upload(client)
    local s = settings()
    local token = Adapter.open(Sync.master, s.data.token_env, LABEL_TOKEN)
    if not token then
        notify("Couldn't open the saved token. Run setup again.")
        return
    end
    local dir = Export.run(client)
    local bundle = Export.json({
        format = "onboarder", v = 1, client = client.slug, name = client.data.name,
        exported = os.date("%Y-%m-%dT%H:%M:%S"), files = collect(dir),
    })
    local env = Adapter.seal(Sync.master, bundle, LABEL_BUNDLE)
    local path = "items/" .. Adapter.randomHex(16) .. ".bin"
    local body = Export.json({ message = "Add item", content = Adapter.b64encode(env), branch = s.data.branch })
    local code, resp = githubRequest("PUT", path, token, body)
    if code == 201 or code == 200 then
        notify("Synced (encrypted).", 3)
    else
        logger.warn("onboarder: upload failed", code, resp)
        notify("Upload failed (HTTP " .. tostring(code) .. "). The export is still on the Kindle:\n" .. dir)
    end
end

function Sync.push(client)
    if not Sync.available then return end
    local function go()
        Sync.unlock(function()
            local NetworkMgr = require("ui/network/manager")
            NetworkMgr:runWhenOnline(function() upload(client) end)
        end)
    end
    if Sync.isSetUp() then go() else Sync.setup(go) end
end

return Sync
