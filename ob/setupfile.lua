--[[--
The one-time setup file, so the token and passphrase don't have to be typed
on the Kindle. Copy it to koreader/onboarder-setup.txt over USB:

    repo = owner/project-data
    folder = onboarder
    token = github_pat_...
    passphrase = your long passphrase

Onboarder reads it once, then overwrites and deletes it.

@module ob.setupfile
--]]

local M = { NAME = "onboarder-setup.txt" }

function M.parse(text)
    local out = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do
        if not line:match("^%s*#") then
            local k, v = line:match("^%s*([%w_]+)%s*[=:]%s*(.-)%s*$")
            if k and v ~= "" then
                out[k:lower()] = v
            end
        end
    end
    return out
end

function M.read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return M.parse(s or "")
end

--- Overwrite with zeros, then delete. (On flash storage this is best effort.)
function M.destroy(path)
    local f = io.open(path, "r+b")
    if f then
        local size = f:seek("end") or 0
        f:seek("set", 0)
        f:write(string.rep("\0", size))
        f:close()
    end
    os.remove(path)
end

return M
