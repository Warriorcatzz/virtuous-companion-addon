-- Large real metadata maps must not be copied by native spell-query getters
-- or synchronously rebuilt by a visible professions page on every record.
local epoch, guild, frames = 1796680800, "virtuous@server-6941", {}
local clock, maximumSlice, resumes = 0, 0, 0
local environment = setmetatable({}, { __index = _G })
environment._G = environment
environment.time, environment.date = function() return epoch end, os.date
environment.GetBuildInfo = function() return "1.60.1", "71309" end
environment.UnitGUID = function() return "Player-6941-Alice" end
environment.GetNumGuildMembers = function() return 2 end
local names = { "Alice Sunflower", "Bob Stormcloud" }
environment.GetGuildRosterInfo = function(index) return names[index] end
environment.debugprofilestop = function() return clock end
environment.coroutine = setmetatable({ resume = function(...)
  -- Model a measurable cost per work slice without wall-clock-sensitive tests.
  clock, resumes = clock + 0.2, resumes + 1
  return coroutine.resume(...)
end }, { __index = coroutine })
local addon = {
  IsGuildMember = function() return true end,
  GuildScope = function() return guild end,
  GuildIdentity = function() return { server = "6941", realms = {} } end,
  GuildScopeMatches = function(_, scope) return scope == guild end,
  HasDesktopData = function() return true end,
  GuildPeerIdentity = function(_, name) return name end,
  ProfessionSharingRefreshNeeded = function() frames.refreshed = (frames.refreshed or 0) + 1 end,
}
local database = {
  professionDirectoryGuildScope = guild, professionDirectorySyncedAt = epoch - 10,
  professionDirectory = {}, professionScans = {}, professionPeerScans = {},
}
environment.VirtuousAddonDB = database
for id = 1, 1000 do
  database.professionDirectory[id] = {
    id = id, name = "Recipe " .. id, profession = { id = 202, name = "Engineering" }, category = "other",
    crafters = { { characterName = "Bob Stormcloud", realm = "server:6941", rank = 300, maxRank = 300, scannedAt = epoch - 20 } },
  }
end
setfenv(assert(loadfile("ProfessionSharingData.lua")), environment)("VirtuousCompanion", addon)

local candidates = addon:GetSharedProfessionRecipeCandidates()
assert(candidates == database.professionShared.recipes, "Native candidates are the read-only shared map, not a display copy")
assert(#addon:VisibleProfessionDirectory(true) == 0, "The first background request returns immediately before building metadata")
local firstIndex, firstProjection
for step = 1, 10000 do
  addon:ProfessionSharingRosterChanged()
  -- New observations can arrive faster than a large full pass completes.
  if step % 2 == 0 then addon:ProfessionSharingChanged() end
  local started, previousResumes = clock, resumes
  local ready = addon:PrepareProfessionSharingStep(100)
  maximumSlice = math.max(maximumSlice, clock - started)
  assert(resumes - previousResumes < 20, "The millisecond deadline stops before the count-only 100-resume budget")
  if ready and next(addon:GetProfessionSharingRecords()) then firstIndex = firstIndex or step end
  local visible = addon:VisibleProfessionDirectory(true)
  if #visible == 1000 then
    firstProjection = firstProjection or step
    assert(#visible[1].crafters == 1, "Incremental projection preserves dated guild crafter observations")
  end
  if firstIndex and firstProjection then break end
end
assert(firstIndex and firstProjection, "Repeated local/roster events cannot starve the index or completed display snapshot")
assert(maximumSlice < 2, "Work yields between small slices, including nested record encoding")
assert((frames.refreshed or 0) > 0, "A completed background projection requests a coalesced UI refresh")

-- Finish the coalesced follow-up. Unchanged guild roster notifications must
-- then leave the published index generation stable instead of rebuilding it.
for _ = 1, 5000 do addon:PrepareProfessionSharingStep(100) end
local settledGeneration = addon:GetProfessionSharingGeneration()
for _ = 1, 100 do addon:ProfessionSharingRosterChanged(); addon:PrepareProfessionSharingStep(100) end
assert(addon:GetProfessionSharingGeneration() == settledGeneration, "An unchanged alias map does not invalidate the index")

local old = addon:VisibleProfessionDirectory()
database.professionDirectory[1001] = { id = 1001, name = "New recipe", profession = { id = 202, name = "Engineering" } }
addon:ProfessionSharingChanged()
assert(addon:VisibleProfessionDirectory(true) == old and #old == 1000, "Background updates retain the previous complete view")
for _ = 1, 5000 do
  addon:PrepareProfessionSharingStep(100)
  if #addon:VisibleProfessionDirectory(true) == 1001 then break end
end
assert(#addon:VisibleProfessionDirectory(true) == 1001, "A later metadata change eventually publishes a complete replacement")

names[2] = "Bob Newname"
assert(addon:ProfessionSharingRosterChanged(), "Actual guild aliases still trigger canonical identity migration")
assert(not addon:ProfessionSharingRosterChanged(), "The same new alias map is coalesced")
guild = "virtuous@server-9999"
assert(#addon:VisibleProfessionDirectory(true) == 0, "A guild/scope change never exposes the previous guild's completed view")
print("Profession background data: bounded slices, immediate candidates, non-starving rebuilds, alias coalescing, and guild-safe complete views passed")
