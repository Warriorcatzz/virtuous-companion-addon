-- Skill ranks are native observations, independent of recipe readiness or
-- catalogue build coverage. The desktop uploads them through the existing API.
local now, guid = 1797200000, "Player-6941-SKILLS"
local miningRank, miningMax, miningKnown, engineeringKnown, herbalismKnown = 268, 300, true, false, false
local empty, invalid, member = false, false, true
local frame, abandoned
UnitName = function() return "Crafter", "Realm" end
UnitGUID = function() return guid end
GetRealmName = function() return "Realm" end
GetBuildInfo = function() return "1.60.1", "71346" end
GetProfessions = function()
  if empty then return end
  return miningKnown and 1 or nil, engineeringKnown and 2 or nil, herbalismKnown and 3 or nil
end
GetProfessionInfo = function(index)
  if index == 1 then return "Mining", nil, invalid and 0 or miningRank, miningMax, 0, 0, 186 end
  if index == 2 then return "Engineering", nil, 40, 75, 0, 0, 202 end
  return "Herbalism", nil, 5, 75, 0, 0, 182
end
time = function() return now end
EventRegistry = { RegisterCallback = function(_, event, handler)
  assert(event == "Professions.SkillAbandoned"); abandoned = handler
end }
CreateFrame = function()
  frame = { events = {} }
  function frame:RegisterEvent(event) self.events[event] = true end
  function frame:SetScript(_, handler) self.handler = handler end
  return frame
end
local old = { scanId = "old-native", scannedAt = now - 900000, complete = true,
  character = { guid = guid, name = "Crafter", realm = "Realm" },
  profession = { id = 186, name = "Mining", rank = 59, maxRank = 150 }, recipes = { { id = 2657, name = "Smelt Copper" } } }
VirtuousAddonDB = {
  professionScans = { [guid] = { ["186"] = old } },
  professionProfiles = { [guid] = { character = old.character,
    professions = { { id = 186, name = "Mining", rank = 268, maxRank = 300 } } } },
  professionCatalogue = { build = "1.60.1.71139", coverage = "client-records", version = "old-build", recipeCount = 1 },
}
local addon = { IsGuildMember = function() return member end }
assert(loadfile("Professions.lua"))("VirtuousCompanion", addon)
local function event(name) assert(frame.events[name]); frame.handler(frame, name) end
local function observation(id)
  for _, profession in ipairs(VirtuousAddonDB.professionProfiles[guid].professions) do if profession.id == id then return profession end end
end

event("PLAYER_LOGIN")
local mining = observation(186)
assert(mining.rank == 268 and mining.maxRank == 300 and mining.observedAt == now)
assert(mining.observationId:match("^[%w%.%_:%-]+$") and #mining.observationId <= 128)
assert(VirtuousAddonDB.professionScans[guid]["186"] == old and old.scannedAt == now - 900000 and old.profession.rank == 59,
  "Capturing a current skill must not refresh old recipe knowledge or its date")
assert(not addon:PullKnownProfessionRecipes(), "The skill observation does not need a usable recipe API or current catalogue")
now = now + 60; event("SKILL_LINES_CHANGED")
assert(observation(186) == mining, "Repeated unchanged native captures keep the exact observation and original time")

-- Empty/loading native results are not fresh observations or unlearning.
empty = true; event("SKILL_LINES_CHANGED")
local fallback, fresh = addon:CaptureProfessionList()
assert(not fresh and fallback[1] == mining and observation(186).observedAt == mining.observedAt)
empty, invalid = false, true; event("SKILL_LINES_CHANGED")
assert(observation(186) == mining, "A zero/loading rank cannot create an unlearn observation")
invalid, miningKnown, engineeringKnown = false, false, true
local current = addon:CaptureProfessionList()
assert(#current == 1 and current[1].id == 202 and observation(186) == mining,
  "An absent row preserves its last observation without becoming a fresh native recipe source")

miningKnown = true; miningRank = 269; event("SKILL_LINES_CHANGED")
local increased = observation(186)
assert(increased ~= mining and increased.rank == 269 and increased.observedAt == now and increased.observationId ~= mining.observationId)
old.scannedAt = now + 3
miningRank = 270; event("SKILL_LINES_CHANGED")
assert(observation(186).observedAt > increased.observedAt and observation(186).observedAt > old.scannedAt,
  "Changes remain ordered above prior skill evidence, including same-second legacy recipe clock increments")
assert(VirtuousAddonDB.professionScans[guid]["186"] == old and #old.recipes == 1)

-- A profession with no recipes can still supply an explicit negative and
-- later relearn, independently of whether it ever produced a recipe scan.
herbalismKnown = true; event("SKILL_LINES_CHANGED")
local herb = observation(182)
assert(herb.rank == 5 and not VirtuousAddonDB.professionScans[guid]["182"])
herbalismKnown = false; abandoned(nil, 182)
local removed = observation(182)
assert(removed.rank == 0 and removed.maxRank == 0 and removed.removed and removed.observedAt > herb.observedAt)
assert(not VirtuousAddonDB.professionScans[guid]["182"], "A skill-only unlearn must not invent recipe knowledge")
assert(observation(186).rank == 270 and observation(202).rank == 40, "Unlearning only affects the explicit profession ID")
abandoned(nil, 182)
assert(observation(182) == removed, "Duplicate unlearn notifications keep their observation identity")
herbalismKnown = true; event("SKILL_LINES_CHANGED")
local relearned = observation(182)
assert(not relearned.removed and relearned.rank == 5 and relearned.observedAt > removed.observedAt and relearned.observationId ~= herb.observationId)

local before = VirtuousAddonDB.professionProfiles[guid]
member = false; now = now + 60
assert(addon:CaptureProfessionList() == nil and VirtuousAddonDB.professionProfiles[guid] == before)
print("Profession skills: native timestamps, independent recipe clocks, old catalogue, empty/loading preservation, no-recipe unlearn and monotonic identities passed")
