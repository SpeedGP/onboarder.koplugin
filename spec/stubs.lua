local _settings = {}
G_reader_settings = setmetatable({
  isTrue = function(_, k) return _settings[k] == true end,
  nilOrTrue = function(_, k) return _settings[k] == nil or _settings[k] == true end,
  saveSetting = function(_, k, v) _settings[k] = v end,
  readSetting = function(_, k, d) if _settings[k] == nil then return d end return _settings[k] end,
}, { __index = function() return function(_, k, default) return default end end })
G_defaults = G_reader_settings
-- KOReader environment for running Onboarder's screens off-device.
-- Real: widget, containers, groups, spans, linewidget, geometry, gesturerange, event, size.
-- Stubbed: screen buffer, text/image rendering, UIManager, dialogs, storage.
unpack = unpack or table.unpack
loadstring = loadstring or load
local SW, SH = 1860, 2480
local DATA = TEST_DATA

local function stubAll(t) return setmetatable(t or {}, { __index = function() return function() end end }) end

package.preload["bit"] = function()
  return { band = function(a, b) return a & b end, bor = function(...) local r = 0 for _, v in ipairs({ ... }) do r = r | v end return r end,
           lshift = function(a, n) return (a << n) & 0xffffffff end, rshift = function(a, n) return (a & 0xffffffff) >> n end,
           bxor = function(a, b) return a ~ b end, bnot = function(a) return ~a end, tobit = function(a) return a end }
end
package.preload["ffi"] = function() return stubAll({ cdef = function() end }) end
package.preload["dbg"] = function() return stubAll() end
package.preload["depgraph"] = function() return stubAll() end
TEST_clock = 100 -- seconds; tests move it forward
package.preload["ui/time"] = function() return { s = function(x) return x end, now = function() return TEST_clock end } end
package.preload["ui/bidi"] = function() return stubAll({ mirroredUILayout = function() return false end }) end
package.preload["util"] = function() return { arrayReverse = function(t) local n = #t for i = 1, n // 2 do t[i], t[n - i + 1] = t[n - i + 1], t[i] end end } end
package.preload["logger"] = function() return stubAll({ warn = function(...) print("WARN", ...) end }) end
package.preload["gettext"] = function() return function(s) return s end end

-- Screen buffer that fails loudly on out-of-bounds drawing.
local function newBB(w, h, name)
  local bb = { w = w, h = h, name = name or "bb", ops = 0 }
  local function check(op, x, y, ww, hh)
    assert(type(x) == "number" and type(y) == "number" and type(ww) == "number" and type(hh) == "number",
      op .. ": non-number argument")
    assert(x == x and y == y and ww == ww and hh == hh, op .. ": NaN argument")
    if ww <= 0 or hh <= 0 then return end
    if x < 0 or y < 0 or x + ww > w + 0.5 or y + hh > h + 0.5 then
      error(("%s on %s out of bounds: %.1f,%.1f %.1fx%.1f in %dx%d"):format(op, bb.name, x, y, ww, hh, w, h))
    end
    bb.ops = bb.ops + 1
  end
  function bb:paintRect(x, y, ww, hh, c) assert(c ~= nil, "paintRect: nil color"); check("paintRect", x, y, ww, hh) end
  function bb:paintBorder(x, y, ww, hh, bw, c) check("paintBorder", x, y, ww, hh) end
  function bb:paintInnerBorder(x, y, ww, hh, bw, c) check("paintInnerBorder", x, y, ww, hh) end
  function bb:paintRoundedRect(x, y, ww, hh, c) check("paintRoundedRect", x, y, ww, hh) end
  function bb:blitFrom(src, dx, dy, sx, sy, ww, hh)
    assert(src and src.w, "blitFrom: missing source buffer (freed?)")
    check("blitFrom(dest)", dx, dy, ww, hh)
    assert(sx + ww <= src.w + 0.5 and sy + hh <= src.h + 0.5, "blitFrom: source rect too big")
  end
  function bb:fill() end
  function bb:free() bb.freed = true; bb.w = nil end
  function bb:writePNG(p) local f = assert(io.open(p, "wb")); f:write("PNG"); f:close() end
  function bb:getWidth() return w end
  function bb:getHeight() return h end
  return setmetatable(bb, { __index = function(_, k) return function() end end })
end
TEST_newBB = newBB

package.preload["ffi/blitbuffer"] = function()
  local function c(v) return { v = v } end
  return setmetatable({ COLOR_WHITE = c(255), COLOR_BLACK = c(0), COLOR_DARK_GRAY = c(68), COLOR_LIGHT_GRAY = c(204),
    COLOR_GRAY_E = c(238), COLOR_GRAY = c(136), COLOR_WEB_GRAY = c(153), TYPE_BB8 = 1,
    new = function(w, h) return newBB(w, h, "own") end, gray = function(v) return c(v) end,
    isColor8 = function() return true end, ColorRGB32 = function() return c(0) end },
    { __index = function(_, k) if k:match("^COLOR_") then return c(128) end end })
end

local screen_bb = newBB(SW, SH, "screen")
package.preload["device"] = function()
  local Screen = { bb = screen_bb }
  function Screen:scaleBySize(v) return math.floor(v * 1.875 + 0.5) end
  function Screen:getWidth() return SW end
  function Screen:getHeight() return SH end
  function Screen:getSize() return { w = SW, h = SH } end
  function Screen:getDPI() return 300 end
  -- Kindle Scribe-like input: Wacom pen, KOReader 2026.07 stylus hook.
  local input = { group = {}, wacom_protocol = true, dropped = 0 }
  function input:registerStylusCallback(cb) self.stylus_callback = cb end
  function input:unregisterStylusCallback() self.stylus_callback = nil end
  input.gesture_detector = { getContact = function(_, key) return { key = key } end,
    dropContact = function() input.dropped = input.dropped + 1 end }
  return stubAll({ screen = Screen, input = input, hasKeys = function() return false end,
    hasKeyboard = function() return false end, isTouchDevice = function() return true end,
    isAndroid = function() return false end })
end

package.preload["ui/font"] = function() return { getFace = function(_, name, size) return { size = size or 20 } end } end

local Widget -- loaded lazily below
local function textSize(text, face, max_w)
  local w = #tostring(text) * math.floor((face and face.size or 20) * 1.1)
  if max_w and w > max_w then w = max_w end
  return w, math.floor((face and face.size or 20) * 2.2)
end
package.preload["ui/widget/textwidget"] = function()
  local Geom = require("ui/geometry")
  local TW = require("ui/widget/widget"):extend{ text = "", face = nil, max_width = nil }
  function TW:getSize() assert(type(self.text) == "string", "TextWidget text must be a string"); local w, h = textSize(self.text, self.face, self.max_width); return Geom:new{ w = w, h = h } end
  function TW:paintTo(bb, x, y) local s = self:getSize(); bb:paintRect(x, y, s.w, s.h, {}) end
  function TW:setText(t) self.text = t end
  function TW:free() end
  return TW
end
package.preload["ui/widget/textboxwidget"] = function()
  local Geom = require("ui/geometry")
  local TB = require("ui/widget/widget"):extend{ text = "", face = nil, width = 400 }
  function TB:getSize()
    assert(self.width and self.width > 0, "TextBoxWidget needs width")
    local cw = math.floor((self.face and self.face.size or 20) * 1.1)
    local lines = math.max(1, math.ceil(#self.text * cw / self.width))
    return Geom:new{ w = self.width, h = lines * math.floor((self.face and self.face.size or 20) * 2.2) }
  end
  function TB:paintTo(bb, x, y) local s = self:getSize(); bb:paintRect(x, y, s.w, s.h, {}) end
  function TB:free() end
  return TB
end
package.preload["ui/widget/imagewidget"] = function()
  local Geom = require("ui/geometry")
  local IW = require("ui/widget/widget"):extend{}
  function IW:init() local f = io.open(self.file, "rb"); assert(f, "image missing: " .. tostring(self.file)); f:close() end
  function IW:getSize() return Geom:new{ w = self.width, h = self.height } end
  function IW:paintTo(bb, x, y) bb:paintRect(x, y, self.width, self.height, {}) end
  return IW
end

-- UIManager: records refreshes, runs nextTick work on demand.
local UIM = { stack = {}, dirty = {}, ticks = {}, _window_stack = {} }
function UIM:show(w) table.insert(self.stack, w); table.insert(self._window_stack, { widget = w }); if w.onShow then w:onShow() end end
function UIM:close(w, refresh)
  for i = #self.stack, 1, -1 do if self.stack[i] == w then table.remove(self.stack, i) end end
  for i = #self._window_stack, 1, -1 do if self._window_stack[i].widget == w then table.remove(self._window_stack, i) end end
  local Event = require("ui/event")
  if w.handleEvent then w:handleEvent(Event:new("CloseWidget")) end
end
function UIM:setDirty(w, how, region)
  local kind, reg = how, region
  if type(how) == "function" then kind, reg = how() end
  assert(type(kind) == "string", "setDirty: refresh type missing")
  if reg then assert(reg.x and reg.y and reg.w and reg.h, "setDirty: bad region") end
  table.insert(self.dirty, { w = w, kind = kind })
end
function UIM:nextTick(fn) table.insert(self.ticks, fn) end
function UIM:scheduleIn(_, fn) table.insert(self.ticks, fn) end
function UIM:runTicks() while #self.ticks > 0 do table.remove(self.ticks, 1)() end end
function UIM:forceRePaint() end
function UIM:unschedule() end
function UIM:top() return self.stack[#self.stack] end
package.preload["ui/uimanager"] = function() return UIM end
TEST_UIM = UIM

local function dialog(name)
  return function()
    local D = { name = name }
    function D:new(o) o = o or {}; setmetatable(o, { __index = D }); return o end
    function D:onShowKeyboard() end
    function D:getFields() return self.test_fields or {} end
    function D:getInputText() return "" end
    return D
  end
end
for _, n in ipairs({ "ui/widget/infomessage", "ui/widget/confirmbox", "ui/widget/inputdialog",
  "ui/widget/multiinputdialog", "ui/widget/notification", "ui/widget/buttontable", "ui/widget/titlebar" }) do
  package.preload[n] = dialog(n)
end
package.preload["ui/network/manager"] = function() return { runWhenOnline = function(_, fn) fn() end } end
package.preload["dispatcher"] = function() return stubAll() end
package.preload["datastorage"] = function() return { getDataDir = function() return DATA end } end
package.preload["libs/libkoreader-lfs"] = function()
  return { attributes = function(p, k) return TEST_attr(p) end,
           mkdir = function(p) TEST_mkdir(p); return true end,
           dir = function(p) local t = TEST_ls(p); local i = 0; return function() i = i + 1; return t[i] end end }
end
package.preload["luasettings"] = function()
  local LS = {}; LS.__index = LS
  local function ser(v)
    if type(v) == "table" then local o = { "{" } for k, x in pairs(v) do o[#o + 1] = "[" .. (type(k) == "string" and ("%q"):format(k) or tostring(k)) .. "]=" .. ser(x) .. "," end o[#o + 1] = "}" return table.concat(o) end
    if type(v) == "string" then return ("%q"):format(v) end
    if type(v) == "number" then return ("%.17g"):format(v) end
    return tostring(v)
  end
  function LS:open(path) local s = setmetatable({ file = path, data = {} }, LS); local f = io.open(path); if f then f:close(); s.data = dofile(path) end; return s end
  function LS:flush() local f = assert(io.open(self.file, "w")); f:write("return " .. ser(self.data)); f:close() end
  return LS
end

-- JSON (KOReader ships one as "json"; this is a small stand-in).
package.preload["json"] = function()
  local J = {}
  local function isArray(t) local n = 0 for k in pairs(t) do if type(k) ~= "number" then return false end n = n + 1 end return n == #t end
  local function enc(v)
    local t = type(v)
    if t == "nil" then return "null" elseif t == "boolean" then return tostring(v)
    elseif t == "number" then return (v == math.floor(v) and string.format("%d", v) or string.format("%.17g", v))
    elseif t == "string" then return '"' .. v:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
    elseif t == "table" then
      local parts = {}
      if isArray(v) then for _, x in ipairs(v) do parts[#parts + 1] = enc(x) end return "[" .. table.concat(parts, ",") .. "]" end
      for k, x in pairs(v) do parts[#parts + 1] = enc(tostring(k)) .. ":" .. enc(x) end
      return "{" .. table.concat(parts, ",") .. "}"
    end
    error("can't encode " .. t)
  end
  function J.encode(v) return enc(v) end
  function J.decode(s)
    local i = 1
    local function ws() i = s:find("[^ \t\r\n]", i) or #s + 1 end
    local val
    local function str()
      local out, j = {}, i + 1
      while true do
        local c = s:sub(j, j)
        if c == '"' then i = j + 1; return table.concat(out) end
        if c == "\\" then
          local e = s:sub(j + 1, j + 1)
          if e == "u" then out[#out + 1] = string.char(tonumber(s:sub(j + 2, j + 5), 16) % 256); j = j + 6
          else out[#out + 1] = ({ n = "\n", t = "\t", r = "\r" })[e] or e; j = j + 2 end
        else out[#out + 1] = c; j = j + 1 end
        assert(j <= #s + 1, "unterminated string")
      end
    end
    function val()
      ws()
      local c = s:sub(i, i)
      if c == "{" then
        local t = {}; i = i + 1; ws()
        if s:sub(i, i) == "}" then i = i + 1; return t end
        while true do ws(); local k = str(); ws(); assert(s:sub(i, i) == ":"); i = i + 1; t[k] = val(); ws()
          local d = s:sub(i, i); i = i + 1; if d == "}" then return t end; assert(d == ",", "bad object") end
      elseif c == "[" then
        local t = {}; i = i + 1; ws()
        if s:sub(i, i) == "]" then i = i + 1; return t end
        while true do t[#t + 1] = val(); ws(); local d = s:sub(i, i); i = i + 1; if d == "]" then return t end; assert(d == ",", "bad array") end
      elseif c == '"' then return str()
      elseif s:sub(i, i + 3) == "true" then i = i + 4; return true
      elseif s:sub(i, i + 4) == "false" then i = i + 5; return false
      elseif s:sub(i, i + 3) == "null" then i = i + 4; return nil
      else local num = s:match("^-?[%d.eE+-]+", i); assert(num, "bad json at " .. i); i = i + #num; return tonumber(num) end
    end
    return val()
  end
  return J
end

-- Stand-in for ob/crypto (the real one needs LuaJIT's FFI). Same interface;
-- a keyed XOR stream plus a keyed tag, so a wrong key, IV, label or changed
-- byte is rejected exactly where real AES-GCM would reject it.
package.preload["ob/crypto"] = function()
  local M = { IV_LEN = 12, TAG_LEN = 16, KEY_LEN = 32 }
  local seed = 12345
  function M.randomBytes(n) local t = {} for k = 1, n do seed = (seed * 1103515245 + 12345) % 2147483648; t[k] = string.char(seed % 256) end return table.concat(t) end
  local function h(s, salt) local a, b = 5381, 52711 for k = 1, #s do local c = s:byte(k); a = (a * 33 + c) % 4294967296; b = (b * 31 + c + salt) % 4294967296 end return a, b end
  local function stream(key, iv, n) local t, a, b = {}, h(key .. iv, 7) for k = 1, n do a = (a * 1664525 + 1013904223 + b) % 4294967296; t[k] = a % 256 end return t end
  local function tag(key, iv, ct, aad) local parts = {} for k = 1, 4 do local a, b = h(key .. iv .. (aad or "") .. ct, k); parts[k] = string.char(a % 256, (a // 256) % 256, b % 256, (b // 256) % 256) end return table.concat(parts) end
  function M.pbkdf2(pass, salt, iter, len) local out = {} for k = 1, (len or 32) do local a = h(pass .. salt .. k, iter % 97); out[k] = string.char(a % 256) end return table.concat(out) end
  function M.gcmEncrypt(key, iv, pt, aad)
    assert(#key == 32 and #iv == 12, "bad key or IV length")
    local ks, out = stream(key, iv, #pt), {}
    for k = 1, #pt do out[k] = string.char(pt:byte(k) ~ ks[k]) end
    local ct = table.concat(out)
    return ct .. tag(key, iv, ct, aad)
  end
  function M.gcmDecrypt(key, iv, data, aad)
    if #key ~= 32 or #iv ~= 12 or #data < 16 then return nil end
    local ct, tg = data:sub(1, #data - 16), data:sub(#data - 15)
    if tag(key, iv, ct, aad) ~= tg then return nil end
    local ks, out = stream(key, iv, #ct), {}
    for k = 1, #ct do out[k] = string.char(ct:byte(k) ~ ks[k]) end
    return table.concat(out)
  end
  return M
end
