--[[
Encrypted upload of a client export to a private GitHub repo, using the
Kindle crypto kit (crypto, b64, keys, pinpad, github, setupfile in ob/).

  passphrase -> master key (PBKDF2, only at setup; never stored)
  master key wrapped with a 6-digit PIN, stored on the Kindle
  GitHub token stored sealed with the master key
  each Sync = one sealed bundle (summary.md, data.json, all PNGs) written to
  <folder>/items/<random>.json with the commit message "Add item"

Everything lives under one folder of the repo (default "onboarder/"), so a
single private repo can hold every project's data side by side, e.g.
inbox/ for Kindle Inbox and onboarder/ for this app. Each folder has its own
keyinfo.json; use a different passphrase per app.

One-time setup: copy koreader/onboarder-setup.txt to the Kindle over USB:

    repo = owner/project-data
    folder = onboarder          (optional; this is the default)
    token = github_pat_...      (fine-grained, Contents read + write, this repo only)
    passphrase = four or five random words

If the folder has no keyinfo.json yet, Onboarder creates it from the
passphrase. The setup file is overwritten and deleted once it's used.
Decrypt on a computer with tools/decrypt.mjs.
]]
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local json = require("json")
local logger = require("logger")

local Export = require("ob/export")
local Github = require("ob/github")
local PinPad = require("ob/pinpad")
local Store = require("ob/store")
local b64 = require("ob/b64")
local crypto = require("ob/crypto")
local keys = require("ob/keys")
local setupfile = require("ob/setupfile")

local Sync = {
    available = true,
    key = nil, -- master key, in memory only while unlocked
}

local AAD_TOKEN = "onboarder/v1/token"
local AAD_BUNDLE = "onboarder/v1/bundle"
local DEFAULT_FOLDER = "onboarder"
local MAX_PIN_TRIES = 5
local SETUP_FILE = DataStorage:getDataDir() .. "/" .. setupfile.NAME

---------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------
local function info(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

local function busy(text)
    local w = InfoMessage:new{ text = text }
    UIManager:show(w)
    UIManager:forceRePaint()
    return w
end

local function state()
    Store.mkdirp(Store.root)
    return LuaSettings:open(Store.root .. "/sync.lua")
end

-- HTTP on KOReader's socket.http (which also does https), with a body for PUT.
local function httpRequest(req)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local sink = {}
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local code, headers, status = socket.skip(1, http.request{
        url = req.url,
        method = req.method or "GET",
        headers = req.headers,
        source = req.body and ltn12.source.string(req.body) or nil,
        sink = ltn12.sink.table(sink),
    })
    socketutil:reset_timeout()
    if headers == nil then
        return nil, tostring(status or code or "network unreachable")
    end
    return code, table.concat(sink)
end

local function folderOf(config)
    local f = (config.folder or DEFAULT_FOLDER):gsub("^/+", ""):gsub("/+$", "")
    return f
end

local function inFolder(config, path)
    local f = folderOf(config)
    return f == "" and path or (f .. "/" .. path)
end

local function githubFor(config, token)
    return Github.new{
        request = httpRequest, json = json,
        owner = config.owner, repo = config.repo, branch = config.branch or "main",
        token = token,
    }
end

function Sync.isSetUp()
    local d = state().data
    return d.config ~= nil and d.token_env ~= nil and d.keyinfo ~= nil
end

-- The master key also encrypts everything stored on the Kindle (store.lua).
local function setKey(key)
    Sync.key = key
    Store.setKey(key)
    if key then
        local ok, n = pcall(Store.migratePlaintext)
        if ok and n > 0 then
            info(string.format("Encrypted %d client(s) saved by an earlier version.", n), 3)
        elseif not ok then
            logger.warn("Onboarder: migration failed:", n)
        end
    end
end

function Sync.lock()
    Sync.key = nil
    Store.setKey(nil)
    collectgarbage()
end

---------------------------------------------------------------------------
-- PIN
---------------------------------------------------------------------------
-- Two-step "choose, then confirm". done(wrapped) gets the PIN-wrapped key.
local function choosePin(master, done)
    local first
    local choose = "Choose a 6-digit PIN"
    UIManager:show(PinPad:new{
        title = "Onboarder sync",
        prompt = choose,
        on_submit = function(pin, pad)
            if not first then
                if pin == pin:sub(1, 1):rep(#pin) then
                    return "Too easy to guess. Pick a PIN that isn't one digit repeated."
                end
                first = pin
                pad:setPrompt("Enter the same PIN again")
                return
            end
            if pin ~= first then
                first = nil
                pad:setPrompt(choose)
                return "The PINs didn't match. Start again."
            end
            local wrapped = keys.wrapWithPin(master, pin)
            pad:close()
            done(wrapped)
        end,
    })
end

local askPassphrase

local function askPin(done)
    local s = state()
    UIManager:show(PinPad:new{
        title = "Onboarder sync",
        prompt = "Enter your PIN",
        on_submit = function(pin, pad)
            local key = keys.unwrapWithPin(s.data.wrapped, pin)
            if key then
                s.data.failed = 0
                s:flush()
                setKey(key)
                pad:close()
                done()
                return
            end
            s.data.failed = (s.data.failed or 0) + 1
            local left = MAX_PIN_TRIES - s.data.failed
            if left <= 0 then
                s.data.wrapped, s.data.failed = nil, 0
                s:flush()
                pad:close()
                UIManager:show(InfoMessage:new{
                    text = "Too many wrong PINs, so the PIN has been erased.\n\nEnter your passphrase to unlock and choose a new PIN.",
                    dismiss_callback = function() askPassphrase(done) end,
                })
                return
            end
            s:flush()
            return string.format("Wrong PIN. %d tries left.", left)
        end,
    })
end

askPassphrase = function(done)
    local dialog
    dialog = InputDialog:new{
        title = "Onboarder sync passphrase",
        text_type = "password",
        buttons = {{
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Unlock", is_enter_default = true, callback = function()
                local pass = dialog:getInputText()
                UIManager:close(dialog)
                local s = state()
                local w = busy("Checking passphrase…\n(this takes a few seconds)")
                local ok, key = pcall(keys.masterKey, pass, s.data.keyinfo)
                UIManager:close(w)
                if not ok or not key then return info("That passphrase isn't right.") end
                choosePin(key, function(wrapped)
                    s.data.wrapped, s.data.failed = wrapped, 0
                    s:flush()
                    setKey(key)
                    done()
                end)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function unlock(done)
    if Sync.key then return done() end
    if state().data.wrapped then askPin(done) else askPassphrase(done) end
end

-- Opening Onboarder. Everything on the Kindle is encrypted with the master
-- key, so the first open runs setup (passphrase + PIN); after that the PIN.
function Sync.unlockToOpen(done)
    if Sync.key then return done() end
    if Sync.isSetUp() then return unlock(done) end
    Sync.startSetup(done)
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
local function finishSetup(config, token, keyinfo, key, file_path, done)
    choosePin(key, function(wrapped)
        local s = state()
        s.data.config = config
        s.data.keyinfo = keyinfo
        s.data.token_env = keys.seal(key, token, AAD_TOKEN)
        s.data.wrapped = wrapped
        s.data.failed = 0
        s:flush()
        if file_path then setupfile.destroy(file_path) end
        setKey(key)
        info("Sync is set up.", 2)
        if done then done() end
    end)
end

local function setupWith(cfg, file_path, done)
    local owner, repo = Github.splitRepo(cfg.repo)
    if not owner then return info("Setup: the repo should look like owner/name.") end
    if not cfg.token or cfg.token == "" then return info("Setup: the token is missing.") end
    if not cfg.passphrase or cfg.passphrase == "" then return info("Setup: the passphrase is missing.") end
    local folder = (cfg.folder or DEFAULT_FOLDER):gsub("^%s+", ""):gsub("%s+$", "")
    if folder:find("%.%.") then return info("Setup: the folder name can't contain '..'.") end
    local config = { owner = owner, repo = repo, branch = cfg.branch or "main", folder = folder }
    local token, passphrase = cfg.token, cfg.passphrase
    cfg.passphrase = nil

    NetworkMgr:runWhenOnline(function()
        local gh = githubFor(config, token)
        local w = busy("Contacting GitHub…")
        local keyinfo, err = gh:readJSON(inFolder(config, "keyinfo.json"))
        UIManager:close(w)

        if not keyinfo and err ~= "missing" then
            return info("Couldn't read the repo: " .. tostring(err))
        end

        if keyinfo then
            w = busy("Checking passphrase…\n(this takes a few seconds)")
            local ok, key, why = pcall(keys.masterKey, passphrase, keyinfo)
            UIManager:close(w)
            if not ok then
                logger.warn("Onboarder: key derivation failed:", key)
                return info("Couldn't check the passphrase (see crash.log).")
            end
            if not key then
                if why == "format" then return info(inFolder(config, "keyinfo.json") .. " isn't an Onboarder keyinfo. Is the folder right?") end
                return info("That passphrase doesn't match " .. inFolder(config, "keyinfo.json") .. ".")
            end
            return finishSetup(config, token, keyinfo, key, file_path, done)
        end

        -- New, empty repo: create keyinfo.json from the passphrase.
        UIManager:show(ConfirmBox:new{
            text = config.owner .. "/" .. config.repo .. " has no " .. inFolder(config, "keyinfo.json") .. " yet.\n\nCreate it from this passphrase? Keep the passphrase somewhere safe: without it the data can't be decrypted.",
            ok_text = "Create",
            ok_callback = function()
                local w2 = busy("Creating keys…\n(this takes a few seconds)")
                local ok, new_info, key = pcall(keys.createKeyInfo, passphrase)
                if not ok then
                    UIManager:close(w2)
                    logger.warn("Onboarder: createKeyInfo failed:", new_info)
                    return info("Couldn't create the keys (see crash.log).")
                end
                local put_ok, put_err = gh:put(inFolder(config, "keyinfo.json"), json.encode(new_info), "Add keyinfo")
                UIManager:close(w2)
                if not put_ok then return info("Couldn't save keyinfo.json: " .. tostring(put_err)) end
                finishSetup(config, token, new_info, key, file_path, done)
            end,
        })
    end)
end

local function manualSetup(done)
    local dialog
    dialog = MultiInputDialog:new{
        title = "Set up Onboarder sync",
        fields = {
            { description = "Repository", text = "", hint = "owner/project-data" },
            { description = "Folder in the repo", text = DEFAULT_FOLDER },
            { description = "GitHub token (Contents read + write, this repo only)", text = "", hint = "github_pat_…" },
            { description = "Passphrase", text = "", text_type = "password" },
        },
        buttons = {{
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Set up", callback = function()
                local f = dialog:getFields()
                UIManager:close(dialog)
                setupWith({ repo = f[1], folder = f[2], token = f[3], passphrase = f[4] }, nil, done)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Sync.startSetup(done)
    local cfg = setupfile.read(SETUP_FILE)
    if cfg then return setupWith(cfg, SETUP_FILE, done) end
    UIManager:show(ConfirmBox:new{
        text = "Onboarder needs to be set up first: it encrypts everything it saves with your passphrase.\n\nEasiest: copy " .. setupfile.NAME .. " into the koreader folder over USB (see the README), then open Onboarder again.\n\nOr type the details in now.",
        ok_text = "Type them in",
        ok_callback = function() manualSetup(done) end,
    })
end

---------------------------------------------------------------------------
-- Upload
---------------------------------------------------------------------------
local function randomName()
    return (crypto.randomBytes(12):gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function upload(client)
    local s = state()
    local token = keys.open(Sync.key, s.data.token_env, AAD_TOKEN)
    if not token then return info("Couldn't open the saved token. Set sync up again.") end
    local w = busy("Encrypting and uploading…")
    local ok, err = pcall(function()
        local files = {}
        for rel, bytes in pairs(Export.files(client)) do files[rel] = b64.encode(bytes) end
        local bundle = Export.json({
            format = "onboarder-bundle", v = 1, client = Store.slugify(client.data.name), name = client.data.name,
            exported = os.date("%Y-%m-%dT%H:%M:%S"), files = files,
        })
        local env = keys.seal(Sync.key, bundle, AAD_BUNDLE)
        local put_ok, put_err = githubFor(s.data.config, token):put(
            inFolder(s.data.config, "items/" .. randomName() .. ".json"), json.encode(env), "Add item")
        if not put_ok then error(put_err, 0) end
    end)
    UIManager:close(w)
    if ok then
        info("Synced (encrypted).", 3)
    else
        logger.warn("Onboarder: upload failed:", err)
        info("Upload failed: " .. tostring(err) .. "\n\nNothing was lost; try Sync again later.")
    end
end

function Sync.push(client)
    local function go()
        unlock(function()
            NetworkMgr:runWhenOnline(function() upload(client) end)
        end)
    end
    if Sync.isSetUp() then go() else Sync.startSetup(function() NetworkMgr:runWhenOnline(function() upload(client) end) end) end
end

return Sync
