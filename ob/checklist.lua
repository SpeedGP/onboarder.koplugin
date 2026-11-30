--[[
The checklist, loaded from JSON so it can be changed without touching code.

  <plugin>/checklists/index.json         the phases, in order
  <plugin>/checklists/<phase>.json       built-in phase definitions
  koreader/onboarder/checklists/<phase>.json   your edited copy: used instead,
                                         and kept when the plugin is updated

A file that can't be read or doesn't validate falls back to the built-in
one, and the problem is listed in Checklist.warnings (shown on the start
screen). The format is described in each file's "_help" entry.

Phase:   { id, title, icon, sections = [...] }
Section: { id, title, kind = form|diagram|notes, tag, repeat, fields = [...] }
Field:   { id, type = ink|choice|check|mark|header|help, label, detail, w, options }
]]
local DataStorage = require("datastorage")
local json = require("json")
local logger = require("logger")

local Checklist = { phases = {}, byPhase = {}, warnings = {} }

-- Field types that count toward a section's progress.
Checklist.countable = { ink = true, choice = true, check = true, mark = true }

local TYPES = { ink = true, choice = true, check = true, mark = true, header = true, help = true }
local KINDS = { form = true, diagram = true, notes = true }

local function pluginDir()
    local src = debug.getinfo(1, "S").source or ""
    local dir = src:match("^@(.*)/ob/[^/]*$")
    return dir or "."
end

Checklist.builtin_dir = pluginDir() .. "/checklists"
Checklist.user_dir = DataStorage:getDataDir() .. "/onboarder/checklists"

local function readJSON(path)
    local f = io.open(path, "rb")
    if not f then return nil, "missing" end
    local text = f:read("*a")
    f:close()
    local ok, data = pcall(json.decode, text)
    if not ok or type(data) ~= "table" then return nil, "not valid JSON" end
    return data
end

local function share(w)
    if w == nil then return 1 end
    if type(w) == "number" then return w end
    local a, b = tostring(w):match("^%s*(%d+)%s*/%s*(%d+)%s*$")
    if a then return tonumber(a) / tonumber(b) end
    return tonumber(w)
end

-- Check a phase and fill in defaults. Returns the phase, or nil and a reason.
local function validate(p, want_id)
    if type(p) ~= "table" then return nil, "not an object" end
    if p.id ~= want_id then return nil, "id should be \"" .. want_id .. "\"" end
    if type(p.title) ~= "string" then return nil, "missing title" end
    if type(p.sections) ~= "table" or #p.sections == 0 then return nil, "no sections" end
    p.byId = {}
    for si, s in ipairs(p.sections) do
        local where = "section " .. si
        if type(s.id) ~= "string" or s.id == "" then return nil, where .. ": missing id" end
        where = "section " .. s.id
        if p.byId[s.id] then return nil, where .. ": id used twice" end
        if type(s.title) ~= "string" then return nil, where .. ": missing title" end
        s.kind = s.kind or "form"
        if not KINDS[s.kind] then return nil, where .. ": unknown kind " .. tostring(s.kind) end
        if s["repeat"] ~= nil then
            if type(s["repeat"]) ~= "string" then return nil, where .. ": repeat must be a name" end
            s.repeat_label = s["repeat"]
        end
        if s.kind == "form" then
            if type(s.fields) ~= "table" or #s.fields == 0 then return nil, where .. ": no fields" end
            local ids = {}
            for fi, f in ipairs(s.fields) do
                local fw = where .. ", field " .. fi
                if type(f) ~= "table" or not TYPES[f.type] then return nil, fw .. ": unknown type " .. tostring(f and f.type) end
                if type(f.label) ~= "string" then return nil, fw .. ": missing label" end
                if f.type ~= "header" and f.type ~= "help" then
                    if type(f.id) ~= "string" or f.id == "" then return nil, fw .. ": missing id" end
                    if ids[f.id] then return nil, fw .. ": id \"" .. f.id .. "\" used twice" end
                    ids[f.id] = true
                end
                if f.type == "choice" and (type(f.options) ~= "table" or #f.options == 0) then
                    return nil, fw .. ": choice needs options"
                end
                f.w = share(f.w)
                if not f.w or f.w <= 0 or f.w > 1 then return nil, fw .. ": bad width" end
                if f.type == "header" or f.type == "help" or f.type == "choice" then f.w = 1 end
            end
        end
        p.byId[s.id] = s
    end
    return p
end

local function loadPhase(id)
    local user_path = Checklist.user_dir .. "/" .. id .. ".json"
    local data, err = readJSON(user_path)
    if data then
        local p, why = validate(data, id)
        if p then
            p.source = "yours"
            return p
        end
        table.insert(Checklist.warnings, id .. ".json (your copy): " .. why .. ". Using the built-in one.")
    elseif err ~= "missing" then
        table.insert(Checklist.warnings, id .. ".json (your copy): " .. err .. ". Using the built-in one.")
    end
    local builtin, berr = readJSON(Checklist.builtin_dir .. "/" .. id .. ".json")
    if not builtin then error("Onboarder: built-in checklist " .. id .. ".json: " .. tostring(berr)) end
    local p, why = validate(builtin, id)
    if not p then error("Onboarder: built-in checklist " .. id .. ".json: " .. why) end
    p.source = "built-in"
    return p
end

function Checklist.load()
    Checklist.phases, Checklist.byPhase, Checklist.warnings = {}, {}, {}
    local index = readJSON(Checklist.user_dir .. "/index.json") or readJSON(Checklist.builtin_dir .. "/index.json")
    local ids = index and index.phases or { "walkthrough", "onboarding", "hardening" }
    for _, id in ipairs(ids) do
        local ok, p = pcall(loadPhase, id)
        if ok then
            table.insert(Checklist.phases, p)
            Checklist.byPhase[id] = p
        else
            logger.warn(p)
            table.insert(Checklist.warnings, tostring(p))
        end
    end
end

Checklist.load()

return Checklist
