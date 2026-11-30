--[[
Keys for stored values, photo tags, and progress (not started / in
progress / done) for sections and phases.
]]
local Checklist = require("ob/checklist")

local Status = {}

-- "walkthrough.printers.2" for repeating sections, "walkthrough.firewall" otherwise.
function Status.sectionKey(phase, sec, inst)
    local k = phase.id .. "." .. sec.id
    if sec.repeat_label then k = k .. "." .. (inst or 1) end
    return k
end

-- Done flags and instance counts are kept per section, not per instance.
function Status.baseKey(phase, sec)
    return phase.id .. "." .. sec.id
end

function Status.fieldKey(sec_key, field)
    return sec_key .. "." .. field.id
end

-- The handwritten notes area of a form section. A section too long for the
-- screen is split into pages, each with its own notes area.
function Status.notesKey(sec_key, page)
    if page and page > 1 then return sec_key .. ".__notes.p" .. page end
    return sec_key .. ".__notes"
end

-- A mark field cycles through these; any of the three counts as answered.
Status.MARKS = { "done", "na", "problem" }
function Status.nextMark(cur)
    if cur == nil then return "done" end
    for i, m in ipairs(Status.MARKS) do
        if m == cur then return Status.MARKS[i + 1] end
    end
    return nil
end

function Status.pageKey(phase, sec, page)
    return phase.id .. "." .. sec.id .. ".p" .. page
end

function Status.photoTag(client, sec, inst)
    if not sec.tag then return nil end
    return string.format("%s-%s%02d", client.data.code or "", sec.tag, inst or 1)
end

local function filled(client, key, field)
    if field.type == "ink" then return client:inkCount(key) > 0 end
    if field.type == "choice" then return client:get(key) ~= nil end
    if field.type == "check" then return client:get(key) == true end
    if field.type == "mark" then return client:get(key) ~= nil end
    return false
end

-- Returns "none", "partial" or "done".
function Status.section(client, phase, sec)
    local base = Status.baseKey(phase, sec)
    if client:isDone(base) then return "done" end
    if sec.kind ~= "form" then
        for p = 1, client:pages(base) do
            if client:inkCount(Status.pageKey(phase, sec, p)) > 0 then return "partial" end
        end
        return "none"
    end
    local total, have = 0, 0
    for inst = 1, (sec.repeat_label and client:instances(base) or 1) do
        local sk = Status.sectionKey(phase, sec, inst)
        for _, f in ipairs(sec.fields) do
            if Checklist.countable[f.type] then
                total = total + 1
                if filled(client, Status.fieldKey(sk, f), f) then have = have + 1 end
            end
        end
        if client:inkCount(Status.notesKey(sk)) > 0 and have == 0 then have = 0.5 end
    end
    if have == 0 then return "none" end
    if have >= total then return "done" end
    return "partial"
end

function Status.phase(client, phase)
    local all_done, any = true, false
    for _, sec in ipairs(phase.sections) do
        local s = Status.section(client, phase, sec)
        if s ~= "done" then all_done = false end
        if s ~= "none" then any = true end
    end
    if all_done then return "done" end
    return any and "partial" or "none"
end

return Status
