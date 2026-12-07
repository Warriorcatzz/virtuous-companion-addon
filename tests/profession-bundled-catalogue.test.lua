-- A fresh addon carries its own public catalogue. Guild observations remain
-- separate, and never mutate the immutable browser/native-query baseline.
local epoch, scope, desktop = 1796680800, "virtuous@server-6941", false
local environment = setmetatable({}, { __index = _G })
environment._G = environment
environment.time, environment.date = function() return epoch end, os.date
environment.GetBuildInfo = function() return "1.60.1", "71309" end
environment.UnitGUID = function() return "Player-6941-Alice" end
environment.GetNumGuildMembers = function() return 1 end
environment.GetGuildRosterInfo = function() return "Alice" end
local database = { professionScans = {}, professionPeerScans = {} }
environment.VirtuousAddonDB = database
local member = true
local addon = {
  IsGuildMember = function() return member end,
  GuildScope = function() return scope end,
  GuildIdentity = function() return { server = "6941", realms = {} } end,
  GuildScopeMatches = function(_, value) return value == scope end,
  HasDesktopData = function() return desktop end,
  GuildPeerIdentity = function(_, name) return name == "Alice" and name or nil end,
}
for _, name in ipairs({ "RecipeCatalogue.lua", "ProfessionSharingData.lua" }) do
  setfenv(assert(loadfile(name)), environment)("VirtuousCompanion", addon)
end
local bundle = addon:GetBundledProfessionCatalogue()
assert(bundle.recipeCount == 2494 and #bundle.recipes == 2494 and bundle.browser.rows == bundle.recipes)
assert(bundle.build == "1.60.1.71139", "The original source build remains explicit; it is not promoted to live coverage")
local first = addon:VisibleProfessionDirectory(true)
assert(first == bundle.recipes and #first == 2494, "The first display is complete without desktop data, timers, preparation or a peer")
local candidates, revision = addon:GetSharedProfessionRecipeCandidates()
local count = 0
for key, recipe in pairs(candidates) do
  count = count + 1
  assert(key == "r:" .. recipe._key and #recipe.crafters == 0)
  assert(not recipe.discordName and not recipe.characterName and not recipe.guid, "The bundled source contains public metadata only")
end
assert(count == 2494)
for _ = 1, 100 do addon:ProfessionSharingChanged() end
local same, unchanged = addon:GetSharedProfessionRecipeCandidates()
assert(same == candidates and unchanged == revision, "Character notifications do not copy or churn 2,494 native candidates")

local learned = assert(bundle.browser.indexed["202:3918"])
database.professionScans["Player-6941-Alice"] = { ["202"] = {
  scannedAt = epoch - 10, complete = true, build = "1.60.1.71309",
  character = { name = "Alice", realm = "server:6941", guid = "Player-6941-Alice" },
  profession = { id = 202, name = "Engineering", rank = 40, maxRank = 75 },
  recipes = { { id = learned.id, name = learned.name } },
} }
addon:ProfessionSharingChanged()
local function prepare()
  for _ = 1, 20000 do if addon:PrepareProfessionSharingStep(25) then return end end
  error("Bundled source preparation did not finish")
end
prepare()
local providerRow, unchangedRows = nil, 0
for _, row in ipairs(addon:VisibleProfessionDirectory()) do
  local seed = bundle.browser.indexed[tostring(row.profession.id) .. ":" .. row.id]
  if row == seed then unchangedRows = unchangedRows + 1 end
  if row.profession.id == 202 and row.id == 3918 then providerRow = row end
end
assert(unchangedRows == 2493 and providerRow and #providerRow.crafters == 1, "Only observed provider rows need mutable display overlays")
assert(providerRow ~= learned and #learned.crafters == 0, "Provider updates cannot mutate the public baseline")
local records = addon:GetProfessionSharingRecords()
assert(records["r:202:3918"] and records["r:" .. bundle.recipes[1]._key], "Full deterministic public metadata remains available to older peers")
local originalHash = records["r:202:3918"].hash

-- A later authenticated desktop catalogue can correct metadata without
-- changing the shipped seed or converting it into negative scan evidence.
desktop = true
database.professionDirectoryGuildScope = scope
database.professionCatalogue = { updatedAt = epoch - 1, version = "fixture-updated-catalogue" }
database.professionDirectory = { { id = 3918, name = "Updated blasting powder", profession = { id = 202, name = "Engineering" }, category = "materials" } }
addon:ProfessionSharingChanged()
prepare()
local updated, newRevision = addon:GetSharedProfessionRecipeCandidates()
assert(updated == candidates and newRevision > unchanged and updated["r:202:3918"].name == "Updated blasting powder")
assert(addon:GetProfessionSharingRecords()["r:202:3918"].hash ~= originalHash, "Real desktop metadata corrections remain shareable deltas")
assert(learned.name ~= "Updated blasting powder", "The shipped catalogue remains immutable after an update")

scope = "virtuous@server-9999"
assert(addon:VisibleProfessionDirectory(true) == bundle.recipes, "A new guild scope gets only the public baseline immediately")
local reset = addon:GetSharedProfessionRecipeCandidates()
assert(reset["r:202:3918"] == learned, "Old guild metadata overrides cannot survive a scope change")
member = false
local denied = addon:GetSharedProfessionRecipeCandidates()
assert(#addon:VisibleProfessionDirectory(true) == 0 and next(denied) == nil, "Guild-only observations remain gated")
print("Bundled professions: instant 2,494 public rows, stable candidates, immutable provider overlays, legacy export and desktop corrections passed")
