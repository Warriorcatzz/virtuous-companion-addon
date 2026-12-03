-- Native readiness can settle after the SHOW event, and confirmed local
-- knowledge must be visible before the helper imports a server round-trip.
local now, visible, ready, changing, loading, member, scoped, professionKnown = 1796240000, true, false, false, false, true, true, true
local frames, timers, abandoned = {}, {}, nil
local guid, realmId = "Player-6941-0064F93B", nil
UnitName = function() return "Warriorcatz", "" end
UnitGUID = function() return guid end
GetNormalizedRealmName = function() return "" end
GetRealmName = function() return "" end
GetRealmID = function() return realmId end
GetProfessions = function() if professionKnown then return 1 end end
GetProfessionInfo = function() return "Engineering", nil, 40, 75, 4, 0, 202 end
time = function() return now end
EventRegistry = { RegisterCallback = function(_, event, handler) if event == "Professions.SkillAbandoned" then abandoned = handler end end }
CreateFrame = function()
  local frame = { events = {} }
  function frame:RegisterEvent(event) self.events[event] = true end
  function frame:SetScript(_, handler) self.handler = handler end
  frames[#frames + 1] = frame
  return frame
end
C_Timer = { After = function(delay, callback) timers[#timers + 1] = { delay = delay, callback = callback } end }
ProfessionsFrame = { IsShown = function() return visible end, CraftingPage = { IsShown = function() return visible end, RecipeList = { SearchBox = { GetText = function() return "" end } } } }
local fixtureRoot = os.getenv("VIRTUOUS_WOW_UI_FIXTURES") or "../.tools"
local source = assert(io.open(fixtureRoot .. "/wow-forever-Professions.lua")):read("*a")
-- Exercise the actual pinned helper, including its optional Pet Journal
-- dependency, instead of replacing its behavior with an always-true stub.
Professions = {}
assert(loadstring(assert(source:match("(function Professions.AreAllSourcesUnfiltered%(%)\n.-\nend)"))))()
C_PetJournal = nil
local ids = { 3918, 3919, 3920, 1230656, 999 }
local names = { [3918] = "Rough Blasting Powder", [3919] = "Rough Dynamite", [3920] = "Crafted Light Shot", [1230656] = "ReagentBot", [999] = "Not Learned" }
local api = {
  IsTradeSkillReady = function() return ready end,
  IsDataSourceChanging = function() return changing end,
  IsTradeSkillLinked = function() return false end, IsTradeSkillGuild = function() return false end,
  IsTradeSkillGuildMember = function() return false end, IsNPCCrafting = function() return false end,
  GetBaseProfessionInfo = function() return { professionID = 202, professionName = "Engineering" } end,
  GetAllRecipeIDs = function() return ids end,
  GetFilteredRecipeIDs = function() error("The unfiltered native recipe API must take precedence") end,
  GetRecipeInfo = function(id) if loading then return nil end; return { recipeID = id, name = names[id], learned = id ~= 999 } end,
  IsRecipeInBaseSkillLine = function() return true end,
  IsRecipeInSkillLine = function() error("A base-profession scan must use the base-skill-line predicate when present") end,
  GetOnlyShowMakeableRecipes = function() return false end, GetOnlyShowSkillUpRecipes = function() return false end,
  GetOnlyShowFirstCraftRecipes = function() return false end, AreAnyInventorySlotsFiltered = function() return false end,
  AnyRecipeCategoriesFiltered = function() return false end, GetShowLearned = function() return true end,
  GetRecipeItemNameFilter = function() return "" end,
}
C_TradeSkillUI = api
local other = { characterName = "Friendly Engineer", discordName = "Friendly Discord", realm = "server:6941", rank = 300, maxRank = 300 }
local staleSelf = { characterName = "Warriorcatz Moonstalker", discordName = "Old Display", realm = "server:6941", rank = 20, maxRank = 75 }
VirtuousAddonDB = {
  characters = { { id = "01234567-89ab-cdef-0123-456789abcdef", name = "Warriorcatz Moonstalker", wowName = "Warriorcatz" } },
  professionDirectory = {
    { id = 3918, name = names[3918], profession = { id = 202, name = "Engineering" }, category = "materials", crafters = { staleSelf, other } },
    { id = 3919, name = names[3919], profession = { id = 202, name = "Engineering" }, crafters = {} },
    { id = 3920, name = names[3920], profession = { id = 202, name = "Engineering" }, crafters = {} },
    { id = 1230656, name = names[1230656], profession = { id = 202, name = "Engineering" }, crafters = {} },
    { id = 999, name = names[999], profession = { id = 202, name = "Engineering" }, crafters = { staleSelf, other } },
    { id = 1, name = "Alphabetically first unknown", profession = { id = 202, name = "Engineering" }, crafters = {} },
  },
}
local addon = { IsGuildMember = function() return member end, HasDesktopData = function() return true end, HasProfessionDirectory = function() return scoped end }
function addon:DiscordNameForCharacter(name) return name == "Warriorcatz Moonstalker" and "Actual Discord Display" or "" end
assert(loadfile("Professions.lua"))("VirtuousCompanion", addon)
local function event(name) assert(frames[1].events[name]); frames[1].handler(frames[1], name) end
local function tick() local timer = table.remove(timers, 1); assert(timer, "Expected a queued scan"); timer.callback() end
local function drain() local attempts = 0; while #timers > 0 do tick(); attempts = attempts + 1; assert(attempts <= 20, "Scanning must be bounded") end; return attempts end

-- No TRADE_SKILL_SHOW: native visibility is sufficient to discover the open
-- own profession, and a delayed ready flag gets an automatic bounded retry.
event("TRADE_SKILL_DATA_SOURCE_CHANGED")
tick()
assert(VirtuousAddonDB.professionScanStatus.code == "not_ready" and #timers == 1)
ready = true; tick()
local scan = VirtuousAddonDB.professionScans[guid]["202"]
assert(scan.complete and #scan.recipes == 4 and scan.character.realm == "server:6941")
assert(VirtuousAddonDB.professionScanStatus.code == "success" and VirtuousAddonDB.professionScanStatus.recipeCount == 4)
assert(addon:ProfessionStatus():find("Recorded 4 learned Engineering", 1, true))

local sourceDirectory = VirtuousAddonDB.professionDirectory
local known = addon:SearchProfessionDirectory("", { availability = "known", sort = "availability" })
assert(#known == 5 and known[1].id == 3918 and #known[1].crafters == 2, "Current native knowledge immediately affects availability and sorting")
local localProvider
for _, provider in ipairs(addon:GetProfessionCrafters(3918, 202)) do if provider.isCurrentCharacter then localProvider = provider end end
assert(localProvider and localProvider.characterName == "Warriorcatz Moonstalker" and localProvider.characterGuid == guid)
assert(localProvider.characterId == VirtuousAddonDB.characters[1].id and localProvider.discordName == "Actual Discord Display")
assert(#addon:GetProfessionCrafters(999, 202) == 1 and addon:GetProfessionCrafters(999, 202)[1] == other, "A complete own snapshot removes stale own knowledge while retaining other guild crafters")
assert(#sourceDirectory[1].crafters == 2 and sourceDirectory[1].crafters[1] == staleSelf, "The local overlay never mutates imported server data")
assert(addon:SearchProfessionDirectory("", { sort = "availability" })[1] == known[1], "Warm local-overlay searches retain cached normalized rows")

-- A new local snapshot invalidates the cache even when the desktop directory
-- table has not changed; another saved character must never supply knowledge.
ids = { 3918, 999 }
event("NEW_RECIPE_LEARNED"); drain()
assert(VirtuousAddonDB.professionDirectory == sourceDirectory and #addon:GetProfessionCrafters(3919, 202) == 0)
assert(addon:SearchProfessionDirectory("rough blasting")[1] ~= known[1])
VirtuousAddonDB.professionScans["Player-6941-OTHER"] = { ["202"] = scan }
guid = "Player-6941-NEW"
assert(#addon:GetProfessionCrafters(3919, 202) == 0, "A different current GUID cannot use an alternate character's scan")
guid = "Player-6941-0064F93B"

-- A missing Pet Journal helper on a client without GetAllRecipeIDs fails
-- safely, retaining the complete scan and avoiding filtered-view retry loops.
local latest = VirtuousAddonDB.professionScans[guid]["202"]
api.GetAllRecipeIDs = nil
local ok = addon:ScanProfessions()
assert(not ok and VirtuousAddonDB.professionScanStatus.code == "filters_unavailable" and VirtuousAddonDB.professionScans[guid]["202"] == latest)
event("TRADE_SKILL_LIST_UPDATE"); assert(drain() == 1)
api.GetAllRecipeIDs = function() return ids end

api.GetAllRecipeIDs = function() return nil end
event("TRADE_SKILL_LIST_UPDATE"); tick()
assert(VirtuousAddonDB.professionScanStatus.code == "loading" and #timers == 1, "A ready source can still have an unloaded unfiltered recipe list")
api.GetAllRecipeIDs = function() return ids end
drain()
assert(VirtuousAddonDB.professionScanStatus.code == "success")

-- Changing/loading sources retry only a bounded number of times. A close
-- cancels queued work even if the native frame has not hidden until later.
changing = true; event("TRADE_SKILL_LIST_UPDATE"); tick()
assert(VirtuousAddonDB.professionScanStatus.code == "data_changing" and #timers == 1)
event("TRADE_SKILL_CLOSE"); visible = false; drain()
assert(VirtuousAddonDB.professionScans[guid]["202"] == latest)
visible, changing, loading = true, false, true
event("TRADE_SKILL_LIST_UPDATE"); assert(drain() == 8)
assert(VirtuousAddonDB.professionScanStatus.code == "loading" and VirtuousAddonDB.professionScans[guid]["202"] == latest)
loading = false; realmId = 7788
event("PLAYER_REGEN_ENABLED"); drain()
assert(VirtuousAddonDB.professionScans[guid]["202"].character.realm == "server:7788", "A native realm ID is preferred when the display realm is absent")

professionKnown = false; abandoned(nil, 202)
assert(VirtuousAddonDB.professionScanStatus.code == "unlearned")
assert(#addon:GetProfessionCrafters(3918, 202) == 1 and addon:GetProfessionCrafters(3918, 202)[1] == other, "Explicit unlearning immediately removes the own overlay and stale own server providers")
scoped = false
assert(#addon:SearchProfessionDirectory("") == 0 and #addon:GetProfessionCrafters(3918, 202) == 0, "A warmed local overlay cannot bypass guild scope")
member = false
assert(not addon:ScanProfessions() and VirtuousAddonDB.professionScanStatus.code == "not_member")
print("Native professions: automatic readiness retries, complete API selection, realmless identity, immediate own knowledge and safe replacement passed")
