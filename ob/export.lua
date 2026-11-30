--[[
Export one client. The Export button writes plain files (for copying off the
Kindle) to koreader/onboarder/exports/<client>-<date>/ ; Sync uses
Export.files() instead, which keeps everything in memory:

  summary.md    every phase, section and field, with handwriting linked as images
  data.json     the same in machine-readable form (incl. diagram symbol positions)
  ink/*.png     one image per handwritten box, page and diagram page
  wavemark.png  logo for the summary

Upload the folder (plus your phone photos and the redacted runbook) and the
onboarding document gets built from it.
]]
local Blitbuffer = require("ffi/blitbuffer")
local logger = require("logger")

local Checklist = require("ob/checklist")
local Draw = require("ob/draw")
local Status = require("ob/status")
local Store = require("ob/store")
local UI = require("ob/ui")

local Export = {}

---------------------------------------------------------------------------
-- Minimal JSON encoder (keeps the plugin free of extra dependencies)
---------------------------------------------------------------------------
local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" then return false end
        n = n + 1
    end
    return n == #t
end

local function enc(v, indent)
    indent = indent or ""
    local t = type(v)
    if t == "nil" then return "null" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "null" end
        if v == math.floor(v) then return string.format("%d", v) end
        return string.format("%.2f", v)
    end
    if t == "string" then
        return '"' .. v:gsub('[%c"\\]', function(c)
            local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
            return map[c] or string.format("\\u%04x", c:byte())
        end) .. '"'
    end
    if t == "table" then
        local inner = indent .. "  "
        local parts = {}
        if isArray(v) then
            if #v == 0 then return "[]" end
            for _, x in ipairs(v) do parts[#parts + 1] = inner .. enc(x, inner) end
            return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
        end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = tostring(k) end
        table.sort(keys)
        if #keys == 0 then return "{}" end
        for _, k in ipairs(keys) do
            parts[#parts + 1] = inner .. enc(k) .. ": " .. enc(v[k], inner)
        end
        return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
    end
    return "null"
end
Export.json = enc

---------------------------------------------------------------------------
local function writeFile(path, text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end

local function copyFile(src, dst)
    local f = io.open(src, "rb")
    if not f then return false end
    local data = f:read("*a")
    f:close()
    writeFile(dst, data)
    return true
end

local function fileName(key)
    return (key:gsub("[^%w%._-]", "_")) .. ".png"
end

-- Render one box's ink to PNG bytes (nil if it has none). KOReader writes
-- PNGs only to files, so this goes through a temp file that is shredded at once.
local function renderPNG(client, key)
    if client:inkCount(key) == 0 then return nil end
    local data = client:loadInk(key)
    local w, h = math.floor(data.w or 400), math.floor(data.h or 100)
    if w < 1 or h < 1 then return nil end
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    bb:fill(UI.WHITE)
    Draw.ink(bb, data, 0, 0, w, h, UI.pen, UI.BLACK)
    Store.mkdirp(Store.root)
    local tmp = Store.root .. "/.render.png"
    local ok, err = pcall(function() bb:writePNG(tmp) end)
    bb:free()
    local png
    if ok then
        local f = io.open(tmp, "rb")
        if f then png = f:read("*a"); f:close() end
    else
        logger.warn("onboarder: PNG render failed", key, err)
    end
    Store.shred(tmp)
    return png
end

local STATUS_TEXT = { none = "not started", partial = "in progress", done = "done" }

-- Build the export, handing each file to put(relative_path, bytes).
function Export.build(client, put)
    UI.init()
    local function renderInk(c, key)
        local png = renderPNG(c, key)
        if not png then return nil end
        local rel = "ink/" .. fileName(key)
        put(rel, png)
        return rel
    end

    local d = client.data
    local slug = Store.slugify(d.name)
    local md = {
        "![Wavemark](wavemark.png)", "",
        "# " .. (d.name or slug),
        "",
        "- Photo tag code: **" .. (d.code or "") .. "**",
        "- Exported: " .. os.date("%Y-%m-%d %H:%M"),
        "",
        "_Handwriting is included as images. Nothing was converted to text on the device._",
        "",
    }
    local out = {
        client = { name = d.name, code = d.code, slug = slug, created = d.created,
            exported = os.date("%Y-%m-%dT%H:%M:%S") },
        phases = {},
    }

    local function add(line) md[#md + 1] = line end

    for _, phase in ipairs(Checklist.phases) do
        local pstat = Status.phase(client, phase)
        add("## " .. phase.title .. " (" .. STATUS_TEXT[pstat] .. ")")
        add("")
        local jphase = { id = phase.id, title = phase.title, status = pstat, sections = {} }
        out.phases[#out.phases + 1] = jphase

        for _, sec in ipairs(phase.sections) do
            local base = Status.baseKey(phase, sec)
            local sstat = Status.section(client, phase, sec)
            add("### " .. sec.title .. " (" .. STATUS_TEXT[sstat] .. ")")
            add("")
            local jsec = { id = sec.id, title = sec.title, status = sstat, marked_done = client:isDone(base) }
            jphase.sections[#jphase.sections + 1] = jsec

            if sec.kind == "form" then
                jsec.items = {}
                local count = sec.repeat_label and client:instances(base) or 1
                for inst = 1, count do
                    local sk = Status.sectionKey(phase, sec, inst)
                    local tag = Status.photoTag(client, sec, inst)
                    local jitem = { index = inst, photo_tag = tag, fields = {} }
                    jsec.items[#jsec.items + 1] = jitem
                    if sec.repeat_label then
                        add("#### " .. sec.repeat_label .. " " .. inst .. (tag and (" · photo tag " .. tag) or ""))
                    elseif tag then
                        add("Photo tag: **" .. tag .. "**")
                    end
                    add("")
                    for _, f in ipairs(sec.fields) do
                        if f.type == "header" then
                            add("**" .. f.label .. "**")
                        elseif f.type ~= "help" then
                            local key = Status.fieldKey(sk, f)
                            local jf = { id = f.id, label = f.label, type = f.type }
                            if f.type == "ink" then
                                local rel = renderInk(client, key)
                                jf.ink = rel
                                add("- " .. f.label .. ": " .. (rel and ("![" .. f.label .. "](" .. rel .. ")") or "_blank_"))
                            elseif f.type == "choice" then
                                jf.value = client:get(key)
                                add("- " .. f.label .. ": " .. (jf.value or "_not set_"))
                            elseif f.type == "check" then
                                jf.checked = client:get(key) == true
                                add("- [" .. (jf.checked and "x" or " ") .. "] " .. f.label)
                            elseif f.type == "mark" then
                                jf.mark = client:get(key)
                                local box = ({ done = "x", na = "-", problem = "!" })[jf.mark] or " "
                                add("- [" .. box .. "] " .. f.label)
                            end
                            jitem.fields[#jitem.fields + 1] = jf
                        end
                    end
                    -- a long section is split into pages on the Kindle, each with a notes area
                    jitem.notes_ink = {}
                    for np = 1, 50 do
                        local notes = renderInk(client, Status.notesKey(sk, np))
                        if notes then
                            jitem.notes_ink[#jitem.notes_ink + 1] = notes
                            add("")
                            add("Notes: ![notes](" .. notes .. ")")
                        end
                    end
                    add("")
                end
            else
                jsec.pages = {}
                for p = 1, client:pages(base) do
                    local key = Status.pageKey(phase, sec, p)
                    local rel = renderInk(client, key)
                    local jp = { page = p, ink = rel }
                    if sec.kind == "diagram" and client:inkCount(key) > 0 then
                        local data = client:loadInk(key)
                        jp.canvas = { w = data.w, h = data.h }
                        jp.stamps = {}
                        for _, st in ipairs(data.stamps or {}) do
                            jp.stamps[#jp.stamps + 1] = { symbol = st.sym, x = st.x, y = st.y, size = st.s }
                        end
                    end
                    jsec.pages[#jsec.pages + 1] = jp
                    add("Page " .. p .. ": " .. (rel and ("![" .. sec.title .. " page " .. p .. "](" .. rel .. ")") or "_blank_"))
                end
                add("")
            end
        end
    end

    put("summary.md", table.concat(md, "\n") .. "\n")
    put("data.json", enc(out) .. "\n")
end

-- Export button: plain files in koreader/onboarder/exports/<client>-<date>/,
-- meant for copying off the Kindle. Returns the folder.
function Export.run(client)
    local dir = string.format("%s/exports/%s-%s", Store.root, Store.slugify(client.data.name), os.date("%Y-%m-%d-%H%M"))
    Store.mkdirp(dir .. "/ink")
    if UI.plugin_dir then copyFile(UI.plugin_dir .. "/assets/wavemark.png", dir .. "/wavemark.png") end
    Export.build(client, function(rel, bytes) writeFile(dir .. "/" .. rel, bytes) end)
    return dir
end

-- Sync: the same files in memory ({ [path] = bytes }); nothing readable is left on disk.
function Export.files(client)
    local files = {}
    Export.build(client, function(rel, bytes) files[rel] = bytes end)
    return files
end

return Export
