-- A large live candidate stream must not run a full spell scan or rebuild the
-- profession browser in the CHAT_MSG_ADDON / UI refresh call stack.
local guid, now, member, combat = "Player-6941-BUDGET", 1796670000, true, false
local clock, timers, frames, queries, refreshes, changes = 0, {}, {}, 0, 0, 0
local guildScope, build = "server:6941", "71309"
local learned = { [10001] = true, [10021] = true, [10031] = true, [4036] = true }
local rows, candidates = {}, {}
for index = 1, 3000 do
  local row = { id = 10000 + index, name = string.format("Recipe %04d", index), profession = { id = 202, name = "Engineering" }, crafters = {} }
  rows[index], candidates["202:" .. row.id] = row, row
end
UnitName = function() return "Budget Crafter", "Realm" end
UnitGUID = function() return guid end
GetNormalizedRealmName = function() return "Realm" end
GetBuildInfo = function() return "1.60.1", build end
IsLoggedIn = function() return true end
InCombatLockdown = function() return combat end
time = function() return now end
GetProfessions = function() return 1 end
GetProfessionInfo = function() return "Engineering", nil, 40, 75, 1, 0, 202 end
Enum = { SpellBookSpellBank = { Player = 42 } }
C_SpellBook = {
  GetSpellBookItemInfo = function() return { spellID = 4036 } end,
  IsSpellKnown = function(id) queries = queries + 1; return learned[id] == true end,
}
CreateFrame = function()
  local frame = {}
  function frame:RegisterEvent() end
  function frame:SetScript(_, handler) self.handler = handler end
  frames[#frames + 1] = frame
  return frame
end
C_Timer = { After = function(delay, callback) timers[#timers + 1] = { at = clock + delay, callback = callback } end }
VirtuousAddonDB = {}
local addon = {
  IsGuildMember = function() return member end, HasDesktopData = function() return false end,
  HasProfessionDirectory = function() return member end, ProfessionSharingWireScope = function() return guildScope end,
  GetSharedProfessionRecipeCandidates = function() return candidates, 1 end,
  VisibleProfessionDirectory = function(_, background) assert(background == true, "Scheduled detection must never ask for the UI projection"); return rows end,
  ProfessionSharingChanged = function() changes = changes + 1 end, Refresh = function() refreshes = refreshes + 1 end,
}
assert(loadfile("Professions.lua"))("VirtuousCompanion", addon)
local maxQueries, callbacks = 0, 0
local function tick()
  table.sort(timers, function(a, b) return a.at < b.at end)
  local timer = table.remove(timers, 1)
  clock = timer.at
  local before = queries
  timer.callback()
  maxQueries = math.max(maxQueries, queries - before)
  callbacks = callbacks + 1
  assert(queries - before <= 33, "A single timer callback must never query thousands of native spells")
end
local function drain()
  local start = callbacks
  while #timers > 0 do tick(); assert(callbacks - start < 2000, "Background preparation must finish") end
end
addon:ScheduleProfessionRecipePull()
addon:ScheduleProfessionRecipePull()
addon:ScheduleProfessionRecipePull()
assert(queries == 0 and #timers == 1, "Incoming metadata only queues one deferred native scan")
drain()
assert(queries == 3001 and maxQueries <= 33 and callbacks > 80)
assert(changes == 1 and refreshes == 1 and #VirtuousAddonDB.professionPeerScans[guid]["202"].recipes == 3)
local snapshot = VirtuousAddonDB.professionPeerScans[guid]["202"]
local before = queries
for _ = 1, 5 do addon:ScheduleProfessionRecipePull(); drain() end
assert(queries - before == 5, "Unchanged batches query only the readiness sentinel, reusing cached true AND false native results")
assert(changes == 1 and refreshes == 1 and VirtuousAddonDB.professionPeerScans[guid]["202"] == snapshot, "Unchanged batches do not churn upload identities, timestamps or the UI")
local extra = { id = 14001, name = "New Shared Candidate", profession = { id = 202, name = "Engineering" }, crafters = {} }
rows[#rows + 1], candidates["202:14001"], learned[14001] = extra, extra, true
before = queries
addon:ScheduleProfessionRecipePull(); drain()
assert(queries - before == 2 and changes == 2 and refreshes == 2, "Only a newly shared ID needs another native query")
assert(#VirtuousAddonDB.professionPeerScans[guid]["202"].recipes == 4)
-- A real spellbook event invalidates booleans and discovers newly learned IDs.
learned[10002] = true
before = queries
frames[1].handler(frames[1], "SPELLS_CHANGED"); drain()
assert(queries - before == 3002 and changes == 3 and #VirtuousAddonDB.professionPeerScans[guid]["202"].recipes == 5)
-- Background CPU work pauses during combat, including a queued large build.
combat, before = true, queries
addon:ScheduleProfessionRecipePull(); tick(); tick()
assert(queries == before and #timers == 1)
combat = false; drain()
-- Browser preparation returns immediately, then builds a complete sorted view
-- across many bounded callbacks. Crafters are ready without a sync rebuild.
local search = addon:SearchProfessionDirectory("", { background = true })
assert(#search == 0 and #timers == 1, "A cold UI request must not synchronously rebuild thousands of recipe rows")
local buildCallbacks = callbacks
drain()
assert(callbacks - buildCallbacks > 100, "Copying, indexing and sorting a large browser view must yield repeatedly")
search = addon:SearchProfessionDirectory("", { background = true })
assert(#search == 3001 and #timers == 0 and search[1].name == "New Shared Candidate")
assert(#addon:GetProfessionCrafters(14001, 202, true) == 1 and #timers == 0)
local options = addon:GetProfessionFilterOptions(true)
assert(#options.professions == 13 and #timers == 0, "All profession filters remain available without scheduling another catalogue build")
-- Changing guild/build identity while a browser build is suspended cannot
-- publish or return its old guild projection afterward.
local previousGuildRecipe = { id = 15000, name = "Previous Guild Recipe", profession = { id = 164, name = "Blacksmithing" }, crafters = {} }
local replaced = {}
for index, row in ipairs(rows) do replaced[index] = row end
replaced[#replaced + 1], rows = previousGuildRecipe, replaced
addon:SearchProfessionDirectory("", { background = true }); tick()
guildScope, rows = "other-guild", { { id = 15001, name = "Current Guild Recipe", profession = { id = 164, name = "Blacksmithing" }, crafters = {} } }
assert(#addon:SearchProfessionDirectory("", { background = true }) == 0)
drain()
assert(#addon:SearchProfessionDirectory("Previous Guild Recipe", { background = true }) == 0)
assert(#addon:SearchProfessionDirectory("Current Guild Recipe", { background = true }) == 1)
-- Force another large build, then move to a new client build before resume.
rows = replaced
addon:SearchProfessionDirectory("", { background = true }); tick()
build, rows = "71400", { { id = 15002, name = "Current Build Recipe", profession = { id = 164, name = "Blacksmithing" }, crafters = {} } }
assert(#addon:SearchProfessionDirectory("", { background = true }) == 0)
drain()
assert(#addon:SearchProfessionDirectory("Previous Guild Recipe", { background = true }) == 0)
assert(#addon:SearchProfessionDirectory("Current Build Recipe", { background = true }) == 1)
member = false
assert(#addon:SearchProfessionDirectory("", { background = true }) == 0, "Warmed views cannot cross an authorization change")
print("Profession work budget: 3001 candidates, <=33 native queries per callback, cached deltas, no unchanged refresh churn, combat pause and asynchronous browser build passed")
