local frames, callback, api, currentGuid = {}, nil, {}, "Player-6941-TEST"
local now, filtered, linked, ready, missing, overflow, learnedProfession = 1796238000, false, false, true, false, false, true
local fixtureRoot = os.getenv("VIRTUOUS_WOW_UI_FIXTURES") or "../.tools"
local source = assert(io.open(fixtureRoot .. "/wow-forever-Professions.lua")):read("*a")
local types = assert(io.open(fixtureRoot .. "/wow-forever-TradeSkillUITypesDocumentation.lua")):read("*a")
assert(source:find("C_TradeSkillUI.GetFilteredRecipeIDs()", 1, true) and source:find("C_TradeSkillUI.IsTradeSkillReady()", 1, true))
assert(source:find("function Professions.AreAllSourcesUnfiltered()", 1, true) and types:find('Name = "learned", Type = "bool"', 1, true))
-- Every required native presence gate below is used by the same pinned client
-- implementation, rather than a Retail-only or guessed Classic API.
for _, name in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting", "IsTradeSkillReady", "GetBaseProfessionInfo", "GetRecipeInfo", "GetFilteredRecipeIDs", "GetOnlyShowMakeableRecipes", "GetOnlyShowSkillUpRecipes", "GetOnlyShowFirstCraftRecipes", "AreAnyInventorySlotsFiltered", "AnyRecipeCategoriesFiltered", "GetShowLearned", "GetRecipeItemNameFilter" }) do
  assert(source:find("C_TradeSkillUI." .. name .. "(", 1, true), "Required profession API is not verified in the pinned Forever source: " .. name)
end
UnitName = function() return "Crafter", "" end
UnitGUID = function() return currentGuid end
GetNormalizedRealmName = function() return "" end
GetRealmName = function() return "Eastern Plaguelands" end
time = function() return now end
GetProfessions = function() if learnedProfession then return 1, 2 end end
GetProfessionInfo = function(index) return index == 1 and "Alchemy" or "Enchanting", nil, 300, 300, 1, 0, index == 1 and 171 or 333 end
GetItemInfo = function(id) if id == 1001 then return "Healing Potion" end end
EventRegistry = { RegisterCallback = function(_, event, handler) assert(event == "Professions.SkillAbandoned"); callback = handler end }
Professions = { AreAllSourcesUnfiltered = function() return true end }
ProfessionsFrame = { CraftingPage = { RecipeList = { SearchBox = { GetText = function() return filtered and "potion" or "" end } } } }
CreateFrame = function()
  local frame = { events = {} }
  function frame:RegisterEvent(event) self.events[event] = true end
  function frame:SetScript(_, handler) self.handler = handler end
  frames[#frames + 1] = frame
  return frame
end
api.IsTradeSkillReady = function() return ready end
api.IsTradeSkillLinked = function() return linked end
api.IsTradeSkillGuild = function() return false end
api.IsTradeSkillGuildMember = function() return false end
api.IsNPCCrafting = function() return false end
api.GetBaseProfessionInfo = function() return { professionID = 171, professionName = "Alchemy" } end
api.GetFilteredRecipeIDs = function()
  local ids = { 11, 12, 13 }
  if overflow then for index = 14, 2015 do ids[#ids + 1] = index end end
  return ids
end
api.GetRecipeInfo = function(id)
  if missing and id == 12 then return nil end
  return { recipeID = id, learned = id ~= 13, name = id == 11 and "Healing Potion" or "Other Recipe" }
end
api.GetRecipeSchematic = function(id) return { outputItemID = id == 11 and 1001 or nil } end
api.IsRecipeInSkillLine = function() return true end
api.GetOnlyShowMakeableRecipes = function() return false end
api.GetOnlyShowSkillUpRecipes = function() return false end
api.GetOnlyShowFirstCraftRecipes = function() return false end
api.AreAnyInventorySlotsFiltered = function() return false end
api.AnyRecipeCategoriesFiltered = function() return false end
api.GetShowLearned = function() return true end
api.GetRecipeItemNameFilter = function() return "" end
C_TradeSkillUI = api
VirtuousAddonDB = { outbox = { { id = "existing-action" } } }
local addon = { IsGuildMember = function() return true end }
assert(loadfile("Professions.lua"))("VirtuousCompanion", addon)
local function event(name) assert(frames[1].events[name]); frames[1].handler(frames[1], name) end
event("PLAYER_LOGIN")
assert(#VirtuousAddonDB.professionProfiles[currentGuid].professions == 2, "Login records professions and ranks without inventing a recipe scan")
assert(next(VirtuousAddonDB.professionScans) == nil)
event("TRADE_SKILL_SHOW")
local first = VirtuousAddonDB.professionScans[currentGuid]["171"]
assert(first.complete and #first.recipes == 2 and first.recipes[1].id == 11 and first.recipes[2].id == 12)
assert(first.recipes[1].itemId == 1001 and first.recipes[1].itemName == "Healing Potion")
assert(first.character.realm == "Eastern Plaguelands" and first.scannedAt == now)
assert(first.scanId:match("^[%w%.%_:%-]+$") and #first.scanId <= 128)
assert(#VirtuousAddonDB.outbox == 1, "Recipe snapshots must never flood the action outbox")
now = now + 30; event("TRADE_SKILL_LIST_UPDATE")
assert(VirtuousAddonDB.professionScans[currentGuid]["171"] == first, "Unchanged recipe content keeps its identity and original scan time")

for _, scenario in ipairs({ "filtered", "loading", "linked", "not-ready", "too-large" }) do
  filtered, missing, linked, ready, overflow = scenario == "filtered", scenario == "loading", scenario == "linked", scenario ~= "not-ready", scenario == "too-large"
  event("TRADE_SKILL_LIST_UPDATE")
  assert(VirtuousAddonDB.professionScans[currentGuid]["171"] == first, scenario .. " must keep the previous complete scan")
end
filtered, missing, linked, ready, overflow = false, false, false, true, false
event("TRADE_SKILL_CLOSE"); api.GetFilteredRecipeIDs = function() return {} end
local scanned, reason = addon:ScanProfessions()
assert(not scanned and type(reason) == "string" and VirtuousAddonDB.professionScans[currentGuid]["171"] == first, "Closing the window cannot erase recipes, and the UI receives a useful reason")
event("TRADE_SKILL_SHOW")
assert(VirtuousAddonDB.professionScans[currentGuid]["171"] == first, "An empty/loading list is not an unlearn operation")

-- Enchanting is a modern Forever profession too; it need not produce an item.
api.GetBaseProfessionInfo = function() return { professionID = 333, professionName = "Enchanting" } end
api.GetFilteredRecipeIDs = function() return { 12 } end
event("TRADE_SKILL_DATA_SOURCE_CHANGED")
local enchanting = VirtuousAddonDB.professionScans[currentGuid]["333"]
assert(enchanting and #enchanting.recipes == 1 and enchanting.recipes[1].itemId == nil)
assert(VirtuousAddonDB.professionScans[currentGuid]["171"] == first, "Scanning another profession preserves existing scans")
currentGuid = "Player-6941-ALT"; event("TRADE_SKILL_SHOW")
assert(VirtuousAddonDB.professionScans[currentGuid]["333"] and VirtuousAddonDB.professionScans["Player-6941-TEST"]["333"] == enchanting)
currentGuid = "Player-6941-TEST"; learnedProfession = false; callback(nil, 171)
local removed = VirtuousAddonDB.professionScans[currentGuid]["171"]
assert(removed.complete and removed.removed and #removed.recipes == 0 and removed.profession.rank == 0)
assert(VirtuousAddonDB.professionScans[currentGuid]["333"] == enchanting, "Explicit unlearning clears only that profession and character")

-- Changes in one wall-clock second must remain strictly ordered for server
-- replacement and must not reuse an idempotency ID from an older recipe set.
local sameSecond = now
learnedProfession = true
api.GetBaseProfessionInfo = function() return { professionID = 171, professionName = "Alchemy" } end
api.GetFilteredRecipeIDs = function() return { 11, 12 } end
event("TRADE_SKILL_SHOW")
local relearned = VirtuousAddonDB.professionScans[currentGuid]["171"]
assert(relearned.scannedAt > removed.scannedAt and relearned.fingerprint == first.fingerprint and relearned.scanId ~= first.scanId)
api.GetFilteredRecipeIDs = function() return { 11, 12, 14 } end
event("NEW_RECIPE_LEARNED")
local recipeLearned = VirtuousAddonDB.professionScans[currentGuid]["171"]
assert(recipeLearned.scannedAt > relearned.scannedAt and #recipeLearned.recipes == 3)
learnedProfession = false; callback(nil, 171)
local sameSecondRemoved = VirtuousAddonDB.professionScans[currentGuid]["171"]
assert(sameSecondRemoved.scannedAt > recipeLearned.scannedAt and sameSecondRemoved.scanId ~= removed.scanId)
learnedProfession = true; event("TRADE_SKILL_SHOW")
local final = VirtuousAddonDB.professionScans[currentGuid]["171"]
assert(final.scannedAt > sameSecondRemoved.scannedAt and final.fingerprint == recipeLearned.fingerprint and final.scanId ~= recipeLearned.scanId)
event("TRADE_SKILL_LIST_UPDATE")
assert(now == sameSecond and VirtuousAddonDB.professionScans[currentGuid]["171"] == final, "Unchanged content keeps its identity after rapid learn/unlearn/relearn events")

VirtuousAddonDB.professionDirectory = {
  { id = 11, name = "Healing Potion", itemId = 1001, profession = { id = 171, name = "Alchemy" }, crafters = { { characterName = "Friendly Crafter", discordName = "Guild Name" } } },
  { id = 12, name = "Enchant Weapon", profession = { id = 333, name = "Enchanting" }, crafters = {} },
}
assert(#addon:SearchProfessionDirectory("FRIENDLY") == 1 and #addon:SearchProfessionDirectory("1001") == 1)
assert(#addon:SearchProfessionDirectory("", 333) == 1 and #addon:SearchProfessionDirectory("missing") == 0)
addon.IsGuildMember = function() return false end
local profile = VirtuousAddonDB.professionProfiles[currentGuid]
assert(addon:CaptureProfessionList() == nil and VirtuousAddonDB.professionProfiles[currentGuid] == profile)
assert(not addon:ScanProfessions() and #addon:SearchProfessionDirectory("") == 0, "Non-guild characters cannot record or read the directory")
print("Professions: complete learned snapshots, filters, loading, enchanting, alternate characters, unlearning and directory search passed")
