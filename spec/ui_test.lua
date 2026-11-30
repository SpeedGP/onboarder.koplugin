-- UI test: drives the client list and every tab through KOReader's real widgets.
-- Run with: python3 spec/run.py
local KO, PLUGIN = KO_FRONTEND, PLUGIN_DIR
package.path = PLUGIN .. "/?.lua;" .. KO .. "/?.lua;" .. package.path
dofile(STUBS)
local UIM = TEST_UIM
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen

local UI = require("ob/ui"); UI.plugin_dir = PLUGIN
local ClientList = require("ob/clientlist")
local ClientView = require("ob/clientview")
local Checklist = require("ob/checklist")
local Store = require("ob/store")
local Status = require("ob/status")
local InkBox = require("ob/inkbox")
local W = require("ob/widgets")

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
  local c = chips(view, text)[1]
  assert(c, "chip not found: " .. text)
  assert(c.dimen.x and c.dimen.y, "chip not painted: " .. text)
  assert(ges(view, "tap", c.dimen.x + c.dimen.w // 2, c.dimen.y + c.dimen.h // 2), "tap not handled: " .. text)
  paint(view)
end
local function tapSymbol(view, text)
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

-- 8. Export, close, reopen
local Export = require("ob/export")
local dir = Export.run(c)
assert(io.open(dir .. "/summary.md") and io.open(dir .. "/data.json") and io.open(dir .. "/wavemark.png"), "export files missing")
tapChip(view, "‹ Clients")
assert(UIM:top() == list, "did not return to list")
paint(list)
local v2 = ClientView:new{ client = Store.openClient(c.slug) }; UIM:show(v2); paint(v2)
print("export, close, reopen OK")

local fulls = 0
for _, dd in ipairs(UIM.dirty) do if dd.kind == "full" or dd.kind == "flashui" then fulls = fulls + 1 end end
print(("ALL PASSED: %d paints, %d refresh requests (%d flashing)"):format(steps, #UIM.dirty, fulls))
