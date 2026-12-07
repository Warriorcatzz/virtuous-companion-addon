-- A guild member without desktop credentials can discover actual learned
-- spells from shared/cached recipe IDs without borrowing negative coverage.
local guid, now, member, desktop = "Player-6941-PEER", 1796670000, true, false
local frames, timers, changes, refreshes = {}, {}, 0, 0
local learned = { [3918] = true, [2657] = true, [4036] = true }
local visible, itemAPI, invalidRecipe = false, true, nil
UnitName = function() return "Fresh Crafter", "Realm" end
UnitGUID = function() return guid end
GetRealmName = function() return "Realm" end
GetBuildInfo = function() return "1.60.1", "71309" end
IsLoggedIn = function() return true end
time = function() return now end
GetProfessions = function() return 1, 2, nil, 4 end
GetProfessionInfo = function(index)
  if index == 1 then return "Engineering", nil, 40, 75, 1, 0, 202 end
  if index == 2 then return "Mining", nil, 204, 225, 0, 10, 186 end
  if index == 4 then return "Herbalism", nil, 5, 75, 0, 20, 182 end
end
Enum = { SpellBookSpellBank = { Player = 42 } }
C_SpellBook = {
  GetSpellBookItemInfo = function(index, bank) assert(bank == 42); if itemAPI then return { spellID = index == 1 and 4036 or 99999 } end end,
  IsSpellKnown = function(id, bank) assert(bank == 42); if id == invalidRecipe then return nil end; return learned[id] == true end,
}
ProfessionsFrame = { IsShown = function() return visible end, CraftingPage = { IsShown = function() return visible end } }
C_TradeSkillUI = {
  IsTradeSkillReady = function() return true end, IsTradeSkillLinked = function() return false end, IsTradeSkillGuild = function() return false end,
  IsTradeSkillGuildMember = function() return false end, IsNPCCrafting = function() return false end,
  GetBaseProfessionInfo = function() return { professionID = 202, professionName = "Engineering" } end,
  GetAllRecipeIDs = function() return { 3918, 3919, 3920 } end,
  GetRecipeInfo = function(id) return { learned = learned[id] == true, name = "Recipe " .. id } end,
  IsRecipeInBaseSkillLine = function() return true end,
}
CreateFrame = function()
  local frame = { events = {} }
  function frame:RegisterEvent(event) self.events[event] = true end
  function frame:SetScript(_, handler) self.handler = handler end
  frames[#frames + 1] = frame
  return frame
end
C_Timer = { After = function(_, callback) timers[#timers + 1] = callback end }
local own = { characterName = "Fresh Crafter", realm = "Realm", scannedAt = now - 60 }
local directory = {
  { id = 3918, name = "Rough Blasting Powder", profession = { id = 202, name = "Engineering" }, crafters = {} },
  { id = 3919, name = "Rough Dynamite", profession = { id = 202, name = "Engineering" }, crafters = { own } },
  { id = 3920, name = "Crafted Light Shot", profession = { id = 202, name = "Engineering" }, crafters = {} },
  { id = 2657, name = "Smelt Copper", profession = { id = 186, name = "Mining" }, crafters = {} },
  { id = 2658, name = "Smelt Silver", profession = { id = 186, name = "Mining" }, crafters = { own } },
}
VirtuousAddonDB = {}
local addon = {
  IsGuildMember = function() return member end, HasDesktopData = function() return desktop end,
  HasProfessionDirectory = function() return member end, GuildScopeMatches = function() return true end,
  VisibleProfessionDirectory = function() return directory end,
  ProfessionSharingChanged = function() changes = changes + 1 end, Refresh = function() refreshes = refreshes + 1 end,
}
assert(loadfile("Professions.lua"))("VirtuousCompanion", addon)
local function mine() return VirtuousAddonDB.professionPeerScans[guid] or {} end
assert(addon:PullKnownProfessionRecipes(), "Shared recipe IDs work without any desktop directory or catalogue")
local engineering, mining = mine()["202"], mine()["186"]
assert(engineering and engineering.positiveOnly and engineering.complete == false and #engineering.recipes == 1 and engineering.recipes[1].id == 3918)
assert(mining and #mining.recipes == 1 and mining.recipes[1].id == 2657, "Mining with no opener still supplies actual true recipe observations")
assert(next(VirtuousAddonDB.professionScans) == nil and VirtuousAddonDB.professionCatalogue == nil and VirtuousAddonDB.lastSyncAt == nil, "Peer scans neither impersonate desktop credentials nor enter its authenticated upload field")
assert(#engineering.checkedRecipeIds == 1 and #mining.checkedRecipeIds == 1 and #engineering.checkedRecipes == 1)
assert(engineering.build == "1.60.1.71309" and mining.build == "1.60.1.71309")
local function summary(id)
  for _, profession in ipairs(addon:GetCharacterProfessions()) do if profession.id == id then return profession end end
end
assert(summary(202).knownRecipeCount == 1 and summary(202).lastScannedAt == engineering.scannedAt)
assert(summary(186).knownRecipeCount == 1 and summary(186).lastScannedAt == mining.scannedAt, "Addon-only profession summaries count peer candidate observations")
assert(#addon:GetProfessionCrafters(3918, 202) == 1 and #addon:GetProfessionCrafters(2657, 186) == 1, "Fresh native positives are immediately visible locally")
assert(#addon:GetProfessionCrafters(3919, 202) == 1 and #addon:GetProfessionCrafters(2658, 186) == 1, "False queries from an incomplete peer list never erase existing observations")
assert(addon:PullKnownProfessionRecipes() and mine()["202"] == engineering and mine()["186"] == mining, "Unchanged queries do not churn timestamps or restart sharing")

-- A complete native window remains authoritative over older positive scans.
now = now + 30
visible, learned[3918], learned[3919] = true, nil, true
assert(addon:RefreshProfessionRecipes(), "Refresh prefers a loaded own profession window")
local native = VirtuousAddonDB.professionScans[guid]["202"]
assert(native.complete and #native.recipes == 1 and native.recipes[1].id == 3919)
assert(summary(202).knownRecipeCount == 1 and summary(202).lastScannedAt == native.scannedAt, "A complete newer native count replaces old peer knowledge")
assert(#addon:GetProfessionCrafters(3918, 202) == 0 and #addon:GetProfessionCrafters(3919, 202) == 1, "A newer complete native scan suppresses older peer positives")
visible = false

-- The installed client's real failure: its catalogue was 71139, while the
-- running client was 71309. Those IDs can still discover positives safely.
desktop = true
VirtuousAddonDB.professionDirectory = directory
VirtuousAddonDB.professionCatalogue = { version = "fixture-71139", build = "1.60.1.71139", coverage = "client-records", recipeCount = 5 }
now, learned[3918], learned[3919] = now + 30, true, nil
assert(addon:PullKnownProfessionRecipes())
assert(VirtuousAddonDB.professionScans[guid]["202"] == native, "An old-build catalogue cannot replace a complete native snapshot")
assert(mine()["202"] ~= engineering and #mine()["202"].checkedRecipeIds == 1 and mine()["202"].recipes[1].id == 3918)
assert(#addon:GetProfessionCrafters(3918, 202) == 1 and #addon:GetProfessionCrafters(3919, 202) == 1, "New true knowledge is added, while old-build false queries do not delete native observations")
assert(summary(202).knownRecipeCount == 2 and summary(202).lastScannedAt == mine()["202"].scannedAt, "Newer peer positives add to the native count without duplicates")

-- Current full coverage permits negative queries independently per skill.
-- Neither a gathering skill without an opener, nor one loading recipe query,
-- can stop a ready Engineering scan.
VirtuousAddonDB.professionCatalogue.build = "1.60.1.71309"
now = now + 30
invalidRecipe = 2657
assert(addon:PullKnownProfessionRecipes())
local updated = VirtuousAddonDB.professionScans[guid]["202"]
assert(updated ~= native and updated.complete == false and updated.catalogueVersion == "fixture-71139")
assert(#updated.recipes == 1 and updated.recipes[1].id == 3918 and #updated.checkedRecipeIds == 3)
assert(VirtuousAddonDB.professionScans[guid]["186"] == nil, "Missing Mining readiness never certifies negatives")
assert(#addon:GetProfessionCrafters(3919, 202) == 0 and #addon:GetProfessionCrafters(2658, 186) == 1)
assert(summary(202).knownRecipeCount == 1 and summary(202).lastScannedAt == updated.scannedAt, "Newer checked native negatives suppress older positives in the count")
invalidRecipe = nil

-- Native true queries remain useful when no opener API is available at all.
local getItem = C_SpellBook.GetSpellBookItemInfo
C_SpellBook.GetSpellBookItemInfo = nil
learned[2658], now = true, now + 30
assert(addon:PullKnownProfessionRecipes() and #mine()["186"].recipes == 2)
assert(VirtuousAddonDB.professionScans[guid]["202"] == updated)
C_SpellBook.GetSpellBookItemInfo = getItem

-- Metadata arrives in many chunks; only one deferred capture is queued.
addon:ScheduleProfessionRecipePull(); addon:ScheduleProfessionRecipePull(); addon:ScheduleProfessionRecipePull()
assert(#timers == 1)
local callbacks = 0
while #timers > 0 do local timer = table.remove(timers, 1); timer(); callbacks = callbacks + 1; assert(callbacks <= 3) end
assert(refreshes == 1 and callbacks == 2 and changes >= 3, "Peer notifications coalesce into one scan and one UI refresh")
local lastPositive = mine()["186"]
assert(VirtuousAddonDB.professionScans[guid]["186"] == nil)
addon:ProfessionUnlearned(186)
local removed = VirtuousAddonDB.professionScans[guid]["186"]
assert(removed.complete and removed.removed and removed.scannedAt > lastPositive.scannedAt, "An addon-only character's real unlearn event creates a newer native tombstone from its peer scan")
assert(#addon:GetProfessionCrafters(2657, 186) == 0 and #addon:GetProfessionCrafters(2658, 186) == 0, "Unlearning suppresses every earlier positive observation")
assert(summary(186).knownRecipeCount == 0 and summary(186).lastScannedAt == removed.scannedAt)
-- A later positive observation represents relearning. Another unlearn in the
-- same wall-clock second must advance the tombstone instead of reusing it.
lastPositive.scannedAt, lastPositive.scanId = removed.scannedAt + 1, "relearned-peer-positive"
addon:ProfessionUnlearned(186)
assert(VirtuousAddonDB.professionScans[guid]["186"].scannedAt > lastPositive.scannedAt)
member = false
assert(not addon:PullKnownProfessionRecipes() and VirtuousAddonDB.professionScanStatus.code == "not_member")
assert(#addon:SearchProfessionDirectory("") == 0)
print("Peer profession capture: fresh addon-only candidates, cached build changes, positive-only facts, per-profession readiness, native precedence and coalesced refresh passed")
