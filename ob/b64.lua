--[[--
Standard base64 (RFC 4648, with padding).

@module ob.b64
--]]

local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift
local byte, char, concat = string.byte, string.char, table.concat

local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local ENC, DEC = {}, {}
for i = 1, 64 do
    local c = ALPHA:sub(i, i)
    ENC[i - 1] = c
    DEC[byte(c)] = i - 1
end

local M = {}

function M.encode(s)
    local out = {}
    for i = 1, #s, 3 do
        local a, b, c = byte(s, i, i + 2)
        local n = bor(lshift(a, 16), lshift(b or 0, 8), c or 0)
        out[#out + 1] = ENC[rshift(n, 18)] .. ENC[band(rshift(n, 12), 63)]
            .. (b and ENC[band(rshift(n, 6), 63)] or "=")
            .. (c and ENC[band(n, 63)] or "=")
    end
    return concat(out)
end

--- Returns nil for anything that isn't valid base64.
function M.decode(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("%s", "")
    if #s % 4 ~= 0 then return nil end
    local out = {}
    for i = 1, #s, 4 do
        local c1, c2, c3, c4 = byte(s, i, i + 3)
        local a, b = DEC[c1], DEC[c2]
        local pad3, pad4 = c3 == 61, c4 == 61 -- "="
        local c = pad3 and 0 or DEC[c3]
        local d = pad4 and 0 or DEC[c4]
        if not (a and b and c and d) then return nil end
        if (pad3 and not pad4) or ((pad3 or pad4) and i + 3 ~= #s) then return nil end
        local n = bor(lshift(a, 18), lshift(b, 12), lshift(c, 6), d)
        if pad3 then
            out[#out + 1] = char(rshift(n, 16))
        elseif pad4 then
            out[#out + 1] = char(rshift(n, 16), band(rshift(n, 8), 255))
        else
            out[#out + 1] = char(rshift(n, 16), band(rshift(n, 8), 255), band(n, 255))
        end
    end
    return concat(out)
end

return M
