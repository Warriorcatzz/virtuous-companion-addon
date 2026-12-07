-- A fresh addon-only member must use the shipped recipe browser immediately,
-- then overlay native/guild knowledge cooperatively without rebuilding it.
local epoch, clock, timers, queries, refreshQueued = os.time(), 0, {}, 0, false
local guid, desktop = "Player-6941-BUNDLED", false
local guild, learned = "virtuous@club-215699082", { [3918] = true, [2657] = true, [4036] = true }
UnitGUID = function() return guid end
UnitName = function() return "Bundled Crafter", "Realm" end
GetNormalizedRealmName = function() return "Realm" end
GetRealmName = function() return "Realm" end
GetBuildInfo = function() return "1.60.1", "71309" end
GetTime = function() return clock end
time = function() return epoch + math.floor(clock) end
date = os.date
InCombatLockdown = function() return false end
IsLoggedIn = function() return true end
GetProfessions = function() return 1, 2 end
GetProfessionInfo = function(index)
  if index == 1 then return "Engineering", nil, 40, 75, 1, 0, 202 end
  return "Mining", nil, 204, 225, 0, 10, 186
end
GetNumGuildMembers = function() return 1 end
GetGuildRosterInfo = function() return "Bundled Crafter" end
Enum = { SpellBookSpellBank = { Player = 42 } }
C_SpellBook = {
  GetSpellBookItemInfo = function() return { spellID = 4036 } end,
  IsSpellKnown = function(id) queries = queries + 1; return learned[id] == true end,
}
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
C_Timer = { After = function(delay, callback) timers[#timers + 1] = { at = clock + delay, callback = callback } end }
VirtuousAddonDB = {}
local addon = {
  IsGuildMember = function() return true end, HasDesktopData = function() return desktop end,
  GuildScope = function() return guild end, GuildIdentity = function() return { server = "6941", club = "215699082", realms = {} } end,
  GuildScopeMatches = function(_, scope) return scope == guild end, GuildPeerIdentity = function(_, name) return name end,
}
for _, filename in ipairs({ "RecipeCatalogue.lua", "ProfessionSharingData.lua", "Professions.lua" }) do
  assert(loadfile(filename))("VirtuousCompanion", addon)
end
function addon:HasProfessionDirectory() return self:HasSharedProfessionDirectory() end
local visible
function addon:Refresh() visible = self:SearchProfessionDirectory("", { background = true }) end
function addon:ProfessionSharingRefreshNeeded()
  if refreshQueued then return end
  refreshQueued = true
  C_Timer.After(0, function() refreshQueued = false; self:Refresh() end)
end
local seed = assert(addon:GetBundledProfessionCatalogue())
local immediate = addon:SearchProfessionDirectory("", { background = true })
assert(#immediate == 2494 and immediate == seed.browser.rows, "A fresh first request returns all precomputed rows without copying or sorting them")
assert(queries == 0, "Opening the browser must not synchronously query native recipe spells")
local options, professions = addon:GetProfessionFilterOptions(true), {}
for _, option in ipairs(options.professions) do professions[option.value] = true end
assert(#options.professions == 13 and professions["164"] and professions["197"] and professions["333"], "All twelve professions are ready without desktop or peer data")
local maxQueries, callbacks = 0, 0
local function drain()
  local start = callbacks
  while #timers > 0 do
    table.sort(timers, function(a, b) return a.at < b.at end)
    local timer = table.remove(timers, 1)
    clock = timer.at
    local before = queries
    timer.callback()
    maxQueries = math.max(maxQueries, queries - before)
    assert(queries - before <= 33, "Native bootstrap remains bounded even with the whole catalogue already present")
    callbacks = callbacks + 1
    assert(callbacks - start < 10000, "Bundled overlay preparation must settle")
  end
end
addon:ScheduleProfessionRecipePull(); drain()
assert(#visible == 2494 and maxQueries <= 33)
assert(visible[1] == seed.browser.rows[1], "Unchanged recipe rows retain their immutable shipped objects")
assert(#addon:GetProfessionCrafters(3918, 202, true) == 1 and #addon:GetProfessionCrafters(2657, 186, true) == 1, "A fresh member discovers native Engineering and Mining recipes from its bundled IDs")
assert(#seed.browser.indexed["202:3918"].crafters == 0, "Native overlays never mutate the shared bundled metadata")
local peer = VirtuousAddonDB.professionPeerScans[guid]
assert(peer and peer["202"].positiveOnly and peer["186"].positiveOnly and next(VirtuousAddonDB.professionScans) == nil, "An old-build public catalogue licenses true facts only")
-- A pre-existing native observation stays true when the old-build seed now
-- returns false: its candidate IDs never establish complete negative coverage.
VirtuousAddonDB.professionScans[guid] = { ["202"] = {
  complete = true, scannedAt = epoch - 60, scanId = "prior-native", build = "1.60.1.71309",
  character = { guid = guid, name = "Bundled Crafter", realm = "Realm" },
  profession = { id = 202, name = "Engineering", rank = 40, maxRank = 75 },
  recipes = { { id = 3919, name = "Rough Dynamite" } },
} }
addon:Refresh(); drain()
assert(#addon:GetProfessionCrafters(3919, 202, true) == 1, "False old-build candidate queries cannot erase a complete native observation")
-- A newer desktop record can override the shipped metadata. The unchanged
-- catalogue remains available while that replacement is prepared in slices.
desktop = true
VirtuousAddonDB.lastSyncAt = os.date("!%Y-%m-%dT%H:%M:%SZ", epoch)
VirtuousAddonDB.professionDirectoryGuildScope = guild
VirtuousAddonDB.professionDirectorySyncedAt = epoch
VirtuousAddonDB.professionCatalogue = { version = "desktop-newer", build = "1.60.1.71139", coverage = "client-records", recipeCount = 1, updatedAt = epoch }
VirtuousAddonDB.professionDirectory = { { id = 3918, name = "Updated Powder", itemName = "Updated Powder", profession = { id = 202, name = "Engineering" }, category = "materials", crafters = {} } }
addon:ProfessionSharingChanged(); addon:Refresh(); drain()
assert(#visible == 2494 and #addon:SearchProfessionDirectory("Updated Powder", { background = true }) == 1, "A current desktop override updates the recipe without discarding the bundled catalogue")
assert(#addon:GetProfessionCrafters(3919, 202, true) == 1)
print("Bundled profession browser: immediate 2494 rows/all 12 professions, immutable precomputed baseline, bounded native bootstrap, positive-only old-build truth and newer desktop override passed")
