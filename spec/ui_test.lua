-- UI test: drives the client list and every tab through KOReader's real widgets.
-- Run with: python3 spec/run.py
local KO, PLUGIN = KO_FRONTEND, PLUGIN_DIR
package.path = PLUGIN .. "/?.lua;" .. KO .. "/?.lua;" .. package.path
dofile(STUBS)
local UIM = TEST_UIM
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen

-- A stand-in PIN pad that records what's shown (the real one needs a font renderer).
TEST_pinpads = {}
package.preload["ob/pinpad"] = function()
  local P = {}
  function P:new(o) o = o or {}; setmetatable(o, { __index = P }); table.insert(TEST_pinpads, o); return o end
  function P:close() TEST_UIM:close(self) end
  function P:setPrompt(t) self.prompt = t end
  return P
end
local UI = require("ob/ui"); UI.plugin_dir = PLUGIN
local ClientList = require("ob/clientlist")
local ClientView = require("ob/clientview")
local Checklist = require("ob/checklist")
local Store = require("ob/store")
local Status = require("ob/status")
local InkBox = require("ob/inkbox")
local W = require("ob/widgets")
local TESTKEY = string.rep("k", 32) -- stands in for the PIN-unlocked master key
Store.setKey(TESTKEY)

local steps = 0
local function paint(w, label)
  UIM:runTicks()
  w:paintTo(Screen.bb, 0, 0)
  steps = steps + 1
end
local function ges(w, kind, x, y, extra)
  local g = { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = 0 }
  for k, v in pairs(extra or {}) do g[k] = v end
  local handled = w:handleEvent(Event:new("Gesture", g))
  UIM:runTicks()
  return handled
end
-- Find widgets of a class anywhere in a tree.
local function find(root, pred, out)
  out = out or {}
  if type(root) ~= "table" then return out end
  if pred(root) then out[#out + 1] = root end
  for _, child in ipairs(root) do find(child, pred, out) end
  return out
end
local function chips(view, text)
  return find(view, function(t) return getmetatable(t) and t.text == text and t.ges_events and t.ges_events.TapChip end)
end
local function tapChip(view, text)
  TEST_clock = TEST_clock + 2 -- a finger tap, well after any pen activity
  local c = chips(view, text)[1]
  assert(c, "chip not found: " .. text)
  assert(c.dimen.x and c.dimen.y, "chip not painted: " .. text)
  assert(ges(view, "tap", c.dimen.x + c.dimen.w // 2, c.dimen.y + c.dimen.h // 2), "tap not handled: " .. text)
  paint(view)
end
local function tapSymbol(view, text)
  TEST_clock = TEST_clock + 2
  local c = find(view, function(t) return getmetatable(t) and t.text == text and t.icon and t.icon.sym end)[1]
  assert(c, "symbol chip not found: " .. text)
  assert(ges(view, "tap", c.dimen.x + c.dimen.w // 2, c.dimen.y + c.dimen.h // 2), "tap not handled: " .. text)
  paint(view)
end
local function onScreen(view, label)
  -- every painted InkBox must be fully on screen
  for _, box in pairs(view.boxes) do
    local d = box.dimen
    assert(d.x >= 0 and d.y >= 0 and d.x + d.w <= Screen:getWidth() and d.y + d.h <= Screen:getHeight(),
      ("%s: box %s off screen (%d,%d %dx%d)"):format(label, box.key, d.x, d.y, d.w, d.h))
  end
end
local function strokeIn(view, box)
  TEST_clock = TEST_clock + 2
  local d = box.dimen
  local x0, y0 = d.x + d.w * 0.2, d.y + d.h * 0.5
  ges(view, "touch", x0, y0)
  for i = 1, 6 do ges(view, "pan", x0 + i * d.w * 0.08, y0 + ((i % 2 == 0) and 4 or -4)) end
  ges(view, "pan_release", x0 + 6 * d.w * 0.08, y0)
end

-- 1. Client list, empty, then with a client
local list = ClientList:new{}
UIM:show(list); paint(list, "empty list")
local c = Store.createClient("Test Dental Office", "TEST")
list:rebuild(); paint(list, "list with client")
print("client list OK")

-- 2. Open the client from the list
tapChip(list, "Test Dental Office   ·   TEST   ·   Walkthrough")
local view = UIM:top()
assert(getmetatable(view) and view.client, "client view did not open")
print("opened on tab:", view:section().id, "phase:", view:phase().id)
c = view.client -- the screen works on its own copy loaded from disk
paint(view, "open")

-- 3. Every phase and tab
local tabs_seen, worst = 0, { h = 0 }
for _, phase in ipairs(Checklist.phases) do
  view:setPhase(phase.id); paint(view, phase.id)
  for _, sec in ipairs(phase.sections) do
    view:setTab(sec.id); paint(view, sec.id)
    onScreen(view, phase.id .. "/" .. sec.id)
    tabs_seen = tabs_seen + 1
    -- the notes area must not be squeezed to the minimum (content overflow)
    local notes = view.boxes[Status.notesKey(Status.sectionKey(phase, sec, 1))]
    if notes then
      local bottom = notes.dimen.y + notes.dimen.h
      if notes.dimen.h <= UI.line_h * 3 then print(("  NOTE: %s/%s is tight: notes area at minimum height"):format(phase.id, sec.id)) end
    end
  end
end
print("painted all " .. tabs_seen .. " tabs OK")

-- 4. Writing in fields, choices, checks, repeats
view:setPhase("walkthrough"); view:setTab("printers"); paint(view)
local wt = Checklist.byPhase.walkthrough
local ipkey = Status.fieldKey(Status.sectionKey(wt, wt.byId.printers, 1), { id = "ip" })
local ipbox = view.boxes[ipkey]; assert(ipbox, "IP box missing")
strokeIn(view, ipbox); paint(view)
assert(c:inkCount(ipkey) == 1, "stroke not saved, count=" .. c:inkCount(ipkey))
ges(view, "tap", ipbox.dimen.x + 30, ipbox.dimen.y + 30); paint(view)       -- a dot
assert(c:inkCount(ipkey) == 2, "dot not saved")
-- quick flick
local d = view.boxes[ipkey].dimen
ges(view, "touch", d.x + 40, d.y + 40)
ges(view, "swipe", d.x + 40, d.y + 40, { direction = "east", distance = 120 }); paint(view)
assert(c:inkCount(ipkey) == 3, "swipe not saved")
tapChip(view, "Network")
assert(c:get(Status.fieldKey(Status.sectionKey(wt, wt.byId.printers, 1), { id = "connection" })) == "Network", "choice not saved")
tapChip(view, "Network")
assert(c:get(Status.fieldKey(Status.sectionKey(wt, wt.byId.printers, 1), { id = "connection" })) == nil, "choice not cleared")
tapChip(view, "+ Add printer")
assert(c:instances("walkthrough.printers") == 2 and view.inst["walkthrough.printers"] == 2, "add printer failed")
tapChip(view, "‹")
assert(view.inst["walkthrough.printers"] == 1, "prev printer failed")
assert(view.boxes[ipkey] and #view.boxes[ipkey].data.strokes == 3, "printer 1 ink not shown after switching back")
print("ink, choices, repeats OK")

-- 5. Eraser, undo, status icons, done toggle
tapChip(view, "Eraser"); assert(view.tool == "eraser")
local box = view.boxes[ipkey]
local s1 = box.data.strokes[1]
local ex = box.dimen.x + box.inset + s1[1] * box.iw / box.data.w
local ey = box.dimen.y + box.inset + s1[2] * box.ih / box.data.h
ges(view, "touch", ex, ey); paint(view)
assert(c:inkCount(ipkey) == 2, "eraser did not remove stroke, count=" .. c:inkCount(ipkey))
tapChip(view, "Pen")
tapChip(view, "Undo"); paint(view)
assert(c:inkCount(ipkey) == 1, "undo failed, count=" .. c:inkCount(ipkey))
tapChip(view, "Mark section done")
assert(c:isDone("walkthrough.printers"), "done toggle failed")
tapChip(view, "Section marked done")
assert(not c:isDone("walkthrough.printers"))
-- check field
view:setPhase("onboarding"); view:setTab("accounts"); paint(view)
tapChip(view, "GDAP relationship")
assert(c:get("onboarding.accounts.acct3") == true, "check failed")
print("eraser, undo, done, checks OK")

-- 6. Diagram: stamp + pages; Notes pages
view:setPhase("walkthrough"); view:setTab("diagram"); paint(view)
tapSymbol(view, "Firewall"); assert(view.tool == "stamp:firewall")
local dkey = Status.pageKey(wt, wt.byId.diagram, 1)
local canvas = view.boxes[dkey]
ges(view, "tap", canvas.dimen.x + canvas.dimen.w // 2, canvas.dimen.y + canvas.dimen.h // 2); paint(view)
assert(#c:loadInk(dkey).stamps == 1 and view.tool == "pen", "stamp failed")
-- stamp near the edge must clip, not crash
tapSymbol(view, "Server")
ges(view, "tap", canvas.dimen.x + 3, canvas.dimen.y + 3); paint(view)
strokeIn(view, view.boxes[dkey]); paint(view)
tapChip(view, "+ Page"); assert(view.page["walkthrough.diagram"] == 2)
view:setTab("notes"); paint(view)
strokeIn(view, view.boxes[Status.pageKey(wt, wt.byId.notes, 1)]); paint(view)
print("diagram and notes OK")

-- 7. Stroke started in one box and finished in another commits both
view:setTab("overview"); paint(view)
local ok_keys = {}
for k, b in pairs(view.boxes) do if not k:match("__notes") then ok_keys[#ok_keys + 1] = b end end
table.sort(ok_keys, function(a, b) return a.dimen.x < b.dimen.x or (a.dimen.x == b.dimen.x and a.dimen.y < b.dimen.y) end)
local b1, b2 = ok_keys[1], ok_keys[2]
ges(view, "touch", b1.dimen.x + 10, b1.dimen.y + 20)
ges(view, "pan", b1.dimen.x + 40, b1.dimen.y + 25)
ges(view, "pan", b2.dimen.x + 10, b2.dimen.y + 20)
ges(view, "pan", b2.dimen.x + 60, b2.dimen.y + 25)
ges(view, "pan_release", b2.dimen.x + 60, b2.dimen.y + 25); paint(view)
assert(c:inkCount(b1.key) == 1 and c:inkCount(b2.key) == 1, "cross-box stroke lost")
print("cross-box strokes OK")

-- 8. Direct pen input (Scribe stylus hook) with palm rejection
local inp = require("device").input
assert(inp.stylus_callback, "pen hook not registered by the client view")
view:setPhase("walkthrough"); view:setTab("overview"); paint(view)
local wt2 = Checklist.byPhase.walkthrough
local function boxFor(id) return view.boxes[Status.fieldKey(Status.sectionKey(wt2, wt2.byId.overview, 1), { id = id })] end
local function frame(slot, id, x, y, tool) return inp.stylus_callback(inp, { slot = slot, id = id, x = x, y = y, tool = tool, timev = 0 }) end
local users = boxFor("users")
local ux, uy = users.dimen.x + 30, users.dimen.y + 40
local before = c:inkCount(users.key)
-- a short, quick "1": down, two moves, up. The first frame must already ink.
assert(frame(0, 7, ux, uy, 1) == true, "pen down not taken")
assert(users.cur and #users.cur == 2, "pen down did not start a stroke immediately")
frame(0, 7, ux + 2, uy + 20, 1); frame(0, 7, ux + 3, uy + 40, 1)
assert(frame(0, -1, ux + 3, uy + 40, 1) == true)
UIM:runTicks(); paint(view)
assert(c:inkCount(users.key) == before + 1 and #c:loadInk(users.key).strokes[before + 1] == 6, "short pen stroke not saved whole")
-- a palm resting on another box: swallowed, never inks, contact dropped from gestures
local comp = boxFor("computers")
local cb = c:inkCount(comp.key)
assert(frame(1, 9, comp.dimen.x + 50, comp.dimen.y + 50, 2) == true, "palm not swallowed")
frame(1, 9, comp.dimen.x + 80, comp.dimen.y + 60, 2); frame(1, -1, comp.dimen.x + 80, comp.dimen.y + 60, 2)
assert(c:inkCount(comp.key) == cb and inp.dropped > 0, "palm inked or wasn't dropped")
-- a finger on a box no longer inks once the pen has been used
UIM:runTicks(); paint(view)
assert(view.finger_ink_off, "finger ink not turned off after pen use")
strokeIn(view, comp); paint(view)
assert(c:inkCount(comp.key) == cb, "finger inked after pen use")
-- the pen on a button is passed through as a tap
local chip = chips(view, "Eraser")[1]
assert(frame(0, 8, chip.dimen.x + 5, chip.dimen.y + 5, 1) == false, "pen on a button was swallowed")
assert(frame(0, 8, chip.dimen.x + 6, chip.dimen.y + 6, 1) == false)
frame(0, -1, chip.dimen.x + 6, chip.dimen.y + 6, 1)
-- a stroke that leaves its box stays in it: two pieces, nothing outside
local n0 = c:inkCount(users.key)
frame(0, 10, ux, uy, 1); frame(0, 10, ux + 40, uy, 1)
frame(0, 10, users.dimen.x + users.dimen.w + 50, uy, 1)    -- outside (over the next box)
frame(0, 10, ux + 60, uy + 5, 1); frame(0, 10, ux + 80, uy + 5, 1)
frame(0, -1, ux + 80, uy + 5, 1); UIM:runTicks(); paint(view)
assert(c:inkCount(users.key) == n0 + 2, "stroke leaving the box not split, count " .. c:inkCount(users.key) - n0)
assert(c:inkCount(comp.key) == cb, "stroke leaked into the next box")
-- the eraser end (tool 2 on the pen's slot) erases
local s1 = c:loadInk(users.key).strokes[1]
local ex = users.dimen.x + users.inset + s1[1] * users.iw / users.data.w
local ey = users.dimen.y + users.inset + s1[2] * users.ih / users.data.h
local n1 = c:inkCount(users.key)
frame(0, 11, ex, ey, 2); frame(0, -1, ex, ey, 2); UIM:runTicks(); paint(view)
assert(c:inkCount(users.key) == n1 - 1, "eraser end did not erase")
-- a dialog on top: the pen goes to the dialog, not the box beneath
local dlg = { name = "dialog" }; UIM:show(dlg)
local n2 = c:inkCount(users.key)
assert(frame(0, 12, ux, uy, 1) == false, "pen under a dialog was swallowed")
frame(0, 12, ux + 30, uy, 1); frame(0, -1, ux + 30, uy, 1)
UIM:close(dlg); UIM:runTicks()
assert(c:inkCount(users.key) == n2, "pen inked under a dialog")
-- diagram stamp with the pen
view:setTab("diagram"); paint(view)
tapSymbol(view, "Switch")
local cv = view.boxes[Status.pageKey(wt2, wt2.byId.diagram, view.page["walkthrough.diagram"] or 1)]
local st0 = #c:loadInk(cv.key).stamps
frame(0, 13, cv.dimen.x + 300, cv.dimen.y + 300, 1); frame(0, -1, cv.dimen.x + 300, cv.dimen.y + 300, 1)
UIM:runTicks(); paint(view)
assert(#c:loadInk(cv.key).stamps == st0 + 1 and view.tool == "pen", "pen stamp failed")
print("pen input + palm rejection OK")

-- 9. Export, close, reopen
local Export = require("ob/export")
local dir = Export.run(c)
assert(io.open(dir .. "/summary.md") and io.open(dir .. "/data.json") and io.open(dir .. "/wavemark.png"), "export files missing")
tapChip(view, "‹ Clients")
assert(UIM:top() == list, "did not return to list")
assert(inp.stylus_callback == nil, "pen hook not released on close")
paint(list)
local v2 = ClientView:new{ client = Store.openClient(c.slug) }; UIM:show(v2); paint(v2)
print("export, close, reopen OK")

local fulls = 0
for _, dd in ipairs(UIM.dirty) do if dd.kind == "full" or dd.kind == "flashui" then fulls = fulls + 1 end end
-- 10. Encryption at rest
local lfs = require("libs/libkoreader-lfs")
local function walk(dir, fn)
  for name in lfs.dir(dir) do
    if name ~= "." and name ~= ".." then
      local p = dir .. "/" .. name
      if lfs.attributes(p, "mode") == "directory" then walk(p, fn) else fn(p, name) end
    end
  end
end
local nfiles = 0
walk(Store.root .. "/clients", function(p)
  local f = io.open(p, "rb"); local raw = f:read("*a"); f:close()
  nfiles = nfiles + 1
  assert(not raw:find("Test Dental Office", 1, true), "client name readable in " .. p)
  assert(not raw:find("walkthrough", 1, true), "field data readable in " .. p)
  assert(not p:lower():find("dental", 1, true), "client name in a file or folder name: " .. p)
end)
assert(nfiles > 5, "expected encrypted files, found " .. nfiles)
-- a changed byte is rejected
local cfile = Store.root .. "/clients/" .. c.slug .. "/client.json"
local f = io.open(cfile, "rb"); local good = f:read("*a"); f:close()
local env = require("json").decode(good)
env.ct = (env.ct:sub(1, 10) == "AAAAAAAAAA" and "B" or "A") .. env.ct:sub(2)
f = io.open(cfile, "wb"); f:write(require("json").encode(env)); f:close()
assert(not pcall(Store.openClient, c.slug), "tampered file was accepted")
f = io.open(cfile, "wb"); f:write(good); f:close()
-- the wrong key opens nothing; no key (locked) does nothing at all
Store.setKey(string.rep("x", 32))
assert(not pcall(Store.openClient, c.slug) and #Store.listClients() == 0, "wrong key opened data")
Store.setKey(nil)
assert(not pcall(Store.listClients), "storage readable while locked")
Store.setKey(TESTKEY)
assert(#Store.listClients() == 1)
-- migration of a client saved by the earlier, unencrypted version
local LuaSettings = require("luasettings")
local olddir = Store.root .. "/clients/old-acme"
Store.mkdirp(olddir .. "/ink")
local okey = "walkthrough.firewall.model"
local oc = LuaSettings:open(olddir .. "/client.lua")
oc.data = { name = "Old Acme", code = "OLD", values = { ["walkthrough.firewall.mgmt"] = "Cloud portal" },
  inkcount = { [okey] = 2 }, instances = {}, pages = {}, done = {}, tabs = {}, phase = "walkthrough", updated = 1 }
oc:flush()
local oi = LuaSettings:open(olddir .. "/ink/" .. okey .. ".lua")
oi.data = { w = 300, h = 100, strokes = { { 1, 2, 3, 4 }, { 5, 6 } }, stamps = {} }; oi:flush()
assert(Store.migratePlaintext() == 1, "migration didn't run")
assert(lfs.attributes(olddir, "mode") == nil, "plaintext copy not deleted")
local found
for _, e in ipairs(Store.listClients()) do if e.name == "Old Acme" then found = e end end
assert(found and not found.slug:find("acme"), "migrated client missing or named after the client")
local mc = Store.openClient(found.slug)
assert(mc:get("walkthrough.firewall.mgmt") == "Cloud portal" and #mc:loadInk(okey).strokes == 2, "migrated data wrong")
Store.trashClient(found.slug)
-- Sync's in-memory export: everything present, nothing left on disk
local before_exports = {}
if lfs.attributes(Store.root .. "/exports", "mode") then walk(Store.root .. "/exports", function(p) before_exports[p] = true end) end
local files = require("ob/export").files(Store.openClient(c.slug))
assert(files["summary.md"] and files["data.json"] and files["summary.md"]:find("Test Dental Office", 1, true), "in-memory export incomplete")
local npng = 0 for k in pairs(files) do if k:match("^ink/.+%.png$") then npng = npng + 1 end end
assert(npng > 0, "in-memory export has no handwriting images")
assert(lfs.attributes(Store.root .. "/.render.png", "mode") == nil, "render temp file left behind")
if lfs.attributes(Store.root .. "/exports", "mode") then
  walk(Store.root .. "/exports", function(p) assert(before_exports[p], "sync export wrote a file: " .. p) end)
end
print("encryption at rest + migration OK")

-- 11. PIN on open and lock on sleep (main.lua + sync)
UIM:close(v2)
local Sync = require("ob/sync")
local keys = require("ob/keys")
keys.unwrapWithPin = function(wrapped, pin) if pin == "246810" then return TESTKEY end end
Store.setKey(nil)
local Onboarder = dofile(PLUGIN .. "/main.lua")
local plugin = Onboarder:new{ ui = { menu = { registerToMainMenu = function() end } }, path = PLUGIN }
-- not set up yet: setup comes first (everything saved is encrypted with its key)
plugin:onOnboarderOpen(); UIM:runTicks()
assert(plugin.list == nil, "list opened before setup")
local setup_prompt = UIM:top()
assert(setup_prompt and setup_prompt.name == "ui/widget/confirmbox", "setup wasn't offered")
UIM:close(setup_prompt)
-- set up: opening needs the PIN
local LuaSettings = require("luasettings")
local st = LuaSettings:open(Store.root .. "/sync.lua")
st.data.config = { owner = "o", repo = "r", folder = "onboarder" }
st.data.token_env = { v = 1 }; st.data.keyinfo = { v = 1 }; st.data.wrapped = { v = 1 }; st:flush()
assert(Sync.isSetUp())
local stack_before = #UIM.stack
plugin:onOnboarderOpen(); UIM:runTicks()
assert(plugin.list == nil, "list opened without a PIN")
local pad = TEST_pinpads[#TEST_pinpads]
assert(pad and pad.on_submit, "no PIN pad shown on open")
UIM:show(pad)
assert(pad.on_submit("111111", pad) ~= nil and plugin.list == nil, "wrong PIN let you in")
pad.on_submit("246810", pad); UIM:runTicks()
assert(plugin.list and Sync.key == TESTKEY and Store.unlocked(), "right PIN didn't open the list")
assert(#Store.listClients() == 1, "unlocked list can't read clients")
-- open a client, then sleep: everything closes, key forgotten, pen released
plugin.list:openClient(c.slug); UIM:runTicks()
assert(inp.stylus_callback ~= nil, "pen not taken")
plugin:onSuspend(); UIM:runTicks()
assert(plugin.list == nil and Sync.key == nil and not Store.unlocked() and inp.stylus_callback == nil, "sleep didn't lock everything")
for _, w in ipairs(UIM.stack) do assert(not w.client and w ~= pad, "a screen stayed open after sleep") end
-- and opening again asks again
local pads = #TEST_pinpads
plugin:onOnboarderOpen()
assert(#TEST_pinpads == pads + 1 and plugin.list == nil, "reopening didn't ask for the PIN")
print("PIN on open, lock on sleep OK")


-- 12. Checklists from JSON, your edited copies, and validation
UIM:close(UIM:top() or {})
Store.setKey(TESTKEY)
local Checklist = require("ob/checklist")
assert(#Checklist.phases == 3 and Checklist.byPhase.hardening and #Checklist.byPhase.hardening.sections >= 3, "built-in JSON not loaded")
local marks = 0
for _, sec in ipairs(Checklist.byPhase.hardening.sections) do for _, f in ipairs(sec.fields or {}) do if f.type == "mark" then marks = marks + 1 end end end
assert(marks >= 10, "example hardening items missing: " .. marks)
assert(Checklist.byPhase.walkthrough.byId.closets.repeat_label == "Closet" and Checklist.byPhase.walkthrough.byId.ups, "closets/ups not split")
local json = require("json")
Store.mkdirp(Checklist.user_dir)
local uf = io.open(Checklist.user_dir .. "/onboarding.json", "w"); uf:write("{ not json"); uf:close()
Checklist.load()
assert(#Checklist.warnings == 1 and Checklist.byPhase.onboarding.source == "built-in", "broken copy not rejected")
local mine = json.decode(io.open(Checklist.builtin_dir .. "/onboarding.json"):read("*a"))
table.insert(mine.sections[1].fields, { id = "extra", type = "check", label = "My extra item" })
uf = io.open(Checklist.user_dir .. "/onboarding.json", "w"); uf:write(json.encode(mine)); uf:close()
Checklist.load()
assert(#Checklist.warnings == 0 and Checklist.byPhase.onboarding.source == "yours", "your copy not used")
mine.sections[1].fields[2].id = mine.sections[1].fields[3].id -- duplicate id
uf = io.open(Checklist.user_dir .. "/onboarding.json", "w"); uf:write(json.encode(mine)); uf:close()
Checklist.load()
assert(#Checklist.warnings == 1 and Checklist.warnings[1]:find("used twice"), "duplicate id not caught")
os.remove(Checklist.user_dir .. "/onboarding.json")
-- your own hardening checklist replaces the example: here a long one, for paging
local long = { id = "hardening", title = "Hardening", icon = "hardening", sections = {
  { id = "h0", title = "0 Before", fields = { { id = "scope", type = "mark", label = "Get a written scope", detail = "Who approves changes.\nCheck: names and phone numbers." } } },
  { id = "h9", title = "9 Network", fields = {} } } }
for k = 1, 40 do
  table.insert(long.sections[2].fields, { id = "n" .. k, type = "mark", label = "Network item " .. k,
    detail = "A longer explanation of what to look at for item " .. k .. ", wrapping onto a second line on the Kindle.\nCheck: the firewall." })
end
uf = io.open(Checklist.user_dir .. "/hardening.json", "w"); uf:write(json.encode(long)); uf:close()
Checklist.load()
assert(Checklist.byPhase.hardening.source == "yours" and #Checklist.byPhase.hardening.sections == 2, "own hardening file not used")
print("JSON checklists OK")

-- 13. Hardening marks, long-section paging, hide tabs, diagram room, closets, palm
local v3 = ClientView:new{ client = Store.openClient(c.slug) }; UIM:show(v3); paint(v3)
c = v3.client
v3:setPhase("hardening"); v3:setTab("h0"); paint(v3)
local hk = "hardening.h0.scope"
local seen = {}
for _ = 1, 4 do tapChip(v3, "Get a written scope"); seen[#seen + 1] = tostring(c:get(hk)) end
assert(table.concat(seen, ",") == "done,na,problem,nil", "mark cycle wrong: " .. table.concat(seen, ","))
v3:setTab("h9"); paint(v3); onScreen(v3, "hardening/h9")
local nav = chips(v3, "›")
assert(v3.fpage and v3.fpage["hardening.h9"] == 1 and #nav > 0, "long section not paged")
local pages_label = find(v3, function(t) return type(t.text) == "string" and t.text:match("^Page 1 of %d+$") end)[1]
assert(pages_label, "no page counter on a long section")
tapChip(v3, "›"); assert(v3.fpage["hardening.h9"] == 2, "next page failed"); onScreen(v3, "hardening/h9 p2")
assert(v3.boxes["hardening.h9.__notes.p2"], "page 2 has no notes area of its own")
-- every tab of every phase fits on screen, tabs shown and hidden
for _, hide in ipairs({ false, true }) do
  G_reader_settings:saveSetting("onboarder_hide_tabs", hide)
  for _, ph in ipairs(Checklist.phases) do
    v3:setPhase(ph.id)
    for _, sec in ipairs(ph.sections) do v3:setTab(sec.id); v3:rebuildUI(); paint(v3); onScreen(v3, ph.id .. "/" .. sec.id) end
  end
end
-- diagram: plenty of room, more with tabs hidden
v3:setPhase("walkthrough"); v3:setTab("diagram")
local function canvasH() v3:rebuildUI(); paint(v3); for k, b in pairs(v3.boxes) do if k:match("diagram") then return b.dimen.h end end end
G_reader_settings:saveSetting("onboarder_hide_tabs", false); local with_tabs = canvasH()
tapChip(v3, "Hide tabs"); assert(G_reader_settings:isTrue("onboarder_hide_tabs"), "hide tabs didn't toggle")
local hidden = canvasH()
assert(#find(v3, function(t) return t.text == "Overview" and t.ges_events end) == 0, "tabs still shown")
assert(with_tabs > Screen:getHeight() * 0.45 and hidden > with_tabs, ("diagram too small: %d / %d"):format(with_tabs, hidden))
tapChip(v3, "Show tabs")
-- closets repeat
v3:setTab("closets"); paint(v3)
tapChip(v3, "+ Add closet"); assert(c:instances("walkthrough.closets") == 2, "add closet failed")
-- palm: finger taps are ignored while the pen is near, and always in Pen only mode
v3:setPhase("onboarding"); v3:setTab("accounts"); paint(v3)
local function fingerTap(text)
  local ch = chips(v3, text)[1]
  ges(v3, "tap", ch.dimen.x + 5, ch.dimen.y + 5); paint(v3)
end
local acct = "onboarding.accounts.acct1"
local before1 = c:get(acct)
inp.stylus_callback(inp, { slot = 0, id = -1, x = 10, y = 10, tool = 1 })   -- pen hovering nearby
fingerTap("AD admin created")
assert(c:get(acct) == before1, "palm tap went through while the pen was near")
TEST_clock = TEST_clock + 2
fingerTap("AD admin created")
assert(c:get(acct) ~= before1, "finger tap ignored long after the pen")
tapChip(v3, "Pen only"); assert(G_reader_settings:isTrue("onboarder_pen_only"))
local before2 = c:get(acct)
TEST_clock = TEST_clock + 10
fingerTap("AD admin created")
assert(c:get(acct) == before2, "finger tap went through in Pen only mode")
-- ...but the pen can still tap it
local ch = chips(v3, "AD admin created")[1]
assert(inp.stylus_callback(inp, { slot = 0, id = 21, x = ch.dimen.x + 5, y = ch.dimen.y + 5, tool = 1 }) == false)
inp.stylus_callback(inp, { slot = 0, id = -1, x = ch.dimen.x + 5, y = ch.dimen.y + 5, tool = 1 })
ges(v3, "tap", ch.dimen.x + 5, ch.dimen.y + 5); paint(v3)
assert(c:get(acct) ~= before2, "pen tap on a button was blocked in Pen only mode")
G_reader_settings:saveSetting("onboarder_pen_only", false)
-- Kaseya apps listed
v3:setTab("datto"); paint(v3)
for _, name in ipairs({ "Datto Backup (BCDR / endpoint)", "RocketCyber (SOC agent)", "INKY (email protection)", "Spanning (M365 backup)" }) do
  assert(chips(v3, name)[1], "missing onboarding item: " .. name)
end
-- export includes marks
local files = require("ob/export").files(c)
assert(files["summary.md"]:find("Get a written scope", 1, true), "hardening not in export")
UIM:close(v3)
os.remove(Checklist.user_dir .. "/hardening.json")
Checklist.load()
print("marks, paging, hide tabs, diagram, closets, palm OK")

-- 14. Top menu bar icon
local Topbar = require("ob/topbar")
local tabs = { { icon = "a" }, { icon = "main" } }
assert(Topbar.insertTab(tabs, function() end) and tabs[2].icon == Topbar.ICON and not Topbar.insertTab(tabs, function() end), "tab insert wrong")
local FakeMenu = { setUpdateItemTable = function(self) self.tab_item_table = { { icon = "x" }, { icon = "main" } } end }
assert(Topbar.patch(FakeMenu, function() end) and not Topbar.patch(FakeMenu, function() end))
local m = setmetatable({}, { __index = FakeMenu }); m:setUpdateItemTable()
assert(#m.tab_item_table == 3 and m.tab_item_table[2].icon == Topbar.ICON, "menu not patched")
local icon_dir = TEST_DATA .. "/icondir"
assert(Topbar.installIcon(lfs, PLUGIN, icon_dir, nil) == 1 and io.open(icon_dir .. "/icons/onboarder.tab.svg"), "icon not installed")
print("top menu icon OK")

print(("ALL PASSED: %d paints, %d refresh requests (%d flashing)"):format(steps, #UIM.dirty, fulls))
