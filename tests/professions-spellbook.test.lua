-- The native 71139 IsPlayerSpell alias calls the modern function below:
-- https://github.com/reckhou/WoWBlzCode/blob/main/Forever/BlizzardInterfaceCode/Interface/AddOns/Blizzard_DeprecatedSpellBook/Deprecated_SpellBook.lua
-- Recipe candidates are metadata; only an explicit native true is knowledge.
local now, ready, listReady, member, scoped, visible = 1796241000, true, true, true, true, false
local frames, timers, queried = {}, {}, {}
local guid, names = "Player-6941-SPELLS", { [3918] = "Rough Blasting Powder", [3919] = "Rough Dynamite", [3920] = "Crafted Light Shot", [2657] = "Smelt Copper", [2658] = "Smelt Silver", [888] = "Native Recipe Outside Catalogue" }
local learned = { [3918] = true, [3920] = true, [2657] = true, [888] = true }
local invalidId, errorId
UnitName = function() return "Engineer", "" end
UnitGUID = function() return guid end
GetRealmName = function() return "" end
time = function() return now end
GetBuildInfo = function() return "1.60.1", "71139", "Nov 25 2026", 160001 end
GetProfessions = function() if listReady then return 1, 2 end end
GetProfessionInfo = function(index)
  if index == 1 then return "Engineering", nil, 40, 75, 1, 0, 202 end
  return "Mining", nil, 5, 75, 1, 10, 186
end
Enum = { SpellBookSpellBank = { Player = 42 } }
IsSpellKnown = function() error("The deprecated spell-in-book alias must never determine learned recipes") end
IsPlayerSpell = function() error("Use the modern native function directly") end
CastSpellByName = function() error("Automatic recipe capture must not cast or open a profession") end
C_SpellBook = {
  GetSpellBookItemInfo = function(index, bank)
    assert(bank == 42)
    return { spellID = index == 1 and 4036 or 2575 }
  end,
  IsSpellKnown = function(id, bank)
    assert(bank == 42, "Recipe checks must use the current player's native spell bank")
    queried[id] = (queried[id] or 0) + 1
    if id == 4036 or id == 2575 then return ready end
    if id == errorId then error("Spell data loading") end
    if id == invalidId then return nil end
    return learned[id] == true
  end,
}
ProfessionsFrame = { IsShown = function() return visible end, CraftingPage = { IsShown = function() return visible end } }
C_TradeSkillUI = setmetatable({}, { __index = function() error("Closed-window capture must not read the open trade-skill source") end })
CreateFrame = function()
  local frame = { events = {} }
  function frame:RegisterEvent(event) self.events[event] = true end
  function frame:SetScript(_, handler) self.handler = handler end
  frames[#frames + 1] = frame
  return frame
end
C_Timer = { After = function(_, callback) timers[#timers + 1] = callback end }
local friendly = { characterName = "Friendly Engineer", discordName = "Friendly", realm = "server:6941", rank = 300, maxRank = 300 }
local staleSelf = { characterName = "Engineer Fullname", discordName = "Actual Discord", realm = "server:6941", rank = 40, maxRank = 75 }
local directory = {}
for _, id in ipairs({ 3918, 3919, 3920, 2657, 2658 }) do
  directory[#directory + 1] = { id = id, name = names[id], profession = { id = id >= 3918 and 202 or 186, name = id >= 3918 and "Engineering" or "Mining" }, crafters = id == 3919 and { staleSelf, friendly } or {} }
end
-- A duplicate row is not a second candidate; full coverage is counted by key.
directory[#directory + 1] = directory[1]
VirtuousAddonDB = {
  characters = { { id = "registered-id", name = "Engineer Fullname", wowName = "Engineer" } },
  professionCatalogue = { version = "fixture-71139", build = "1.60.1.71139", recipeCount = 5, coverage = "client-records" },
  professionDirectory = directory,
  professionScans = { [guid] = { ["202"] = { complete = true, character = { guid = guid, name = "Engineer", realm = "server:6941" }, profession = { id = 202, name = "Engineering", rank = 40, maxRank = 75 }, recipes = { { id = 888, name = names[888] } }, scannedAt = now - 60, scanId = "old-native" } } },
}
local addon = { IsGuildMember = function() return member end, HasDesktopData = function() return true end, HasProfessionDirectory = function() return scoped end }
function addon:DiscordNameForCharacter() return "Actual Discord" end
assert(loadfile("Professions.lua"))("VirtuousCompanion", addon)
local function event(name) assert(frames[1].events[name]); frames[1].handler(frames[1], name) end
local function drain() local count = 0; while #timers > 0 do local timer = table.remove(timers, 1); timer(); count = count + 1; assert(count <= 20) end; return count end
local function mine() return VirtuousAddonDB.professionScans[guid] end
local old = mine()["202"]
assert(not addon:PullKnownProfessionRecipes() and VirtuousAddonDB.professionScanStatus.code == "spells_not_ready" and mine()["202"] == old)

event("PLAYER_LOGIN"); drain()
local engineering, mining = mine()["202"], mine()["186"]
assert(engineering ~= old and engineering.complete == false and engineering.catalogueVersion == "fixture-71139")
assert(#engineering.recipes == 3 and #engineering.checkedRecipeIds == 4 and engineering.recipes[3].id == 3920, "Automatic capture includes checked native recipes outside catalogue coverage")
assert(mining.complete == false and #mining.recipes == 1 and mining.recipes[1].id == 2657)
assert(queried[3918] and queried[2657] and queried[888], "Login queries every owned profession without opening one")
assert(VirtuousAddonDB.professionScanStatus.code == "spell_success")
assert(#addon:GetProfessionCrafters(3918, 202) == 1 and addon:GetProfessionCrafters(3918, 202)[1].isCurrentCharacter)
assert(#addon:GetProfessionCrafters(3919, 202) == 1 and addon:GetProfessionCrafters(3919, 202)[1] == friendly, "Verified false removes only the stale own provider")
assert(#addon:GetProfessionCrafters(888, 202) == 1, "A confirmed outside-catalogue learned recipe remains locally visible")

-- An unchecked server observation added after the scan is preserved by the
-- partial overlay until it is actually queried or a complete native scan runs.
local nextDirectory = {}
for _, row in ipairs(directory) do nextDirectory[#nextDirectory + 1] = row end
nextDirectory[#nextDirectory + 1] = { id = 777, name = "New Outside Observation", profession = { id = 202, name = "Engineering" }, crafters = { staleSelf } }
VirtuousAddonDB.professionDirectory = nextDirectory
assert(#addon:GetProfessionCrafters(777, 202) == 1, "Partial knowledge cannot erase an unchecked own server observation")

learned[3919] = true
event("SPELLS_CHANGED"); drain()
assert(mine()["202"] ~= engineering and #mine()["202"].recipes == 4 and queried[777])
assert(#addon:GetProfessionCrafters(777, 202) == 0, "A newly checked false is reflected immediately")
engineering, mining = mine()["202"], mine()["186"]
assert(addon:PullKnownProfessionRecipes() and mine()["202"] == engineering and mine()["186"] == mining, "Unchanged automatic knowledge keeps scan identity and time")

local function unchanged(code)
  assert(not addon:PullKnownProfessionRecipes() and VirtuousAddonDB.professionScanStatus.code == code)
  assert(mine()["202"] == engineering and mine()["186"] == mining, "An incomplete pull must preserve every profession")
end
local function positiveOnly()
  assert(addon:PullKnownProfessionRecipes())
  assert(mine()["202"] == engineering and mine()["186"] == mining, "Unsafe negative coverage must preserve authenticated snapshots")
  local peer = VirtuousAddonDB.professionPeerScans[guid]
  assert(peer and peer["202"].positiveOnly and #peer["202"].checkedRecipeIds == #peer["202"].recipes)
end
VirtuousAddonDB.professionCatalogue.build = "1.60.1.1"; positiveOnly()
VirtuousAddonDB.professionCatalogue.build = "1.60.1.71139"
VirtuousAddonDB.professionCatalogue.recipeCount = 7; positiveOnly()
VirtuousAddonDB.professionCatalogue.recipeCount = 5
listReady = false; unchanged("spells_not_ready"); listReady = true
ready = false; positiveOnly(); ready = true
invalidId = 2657
assert(addon:PullKnownProfessionRecipes() and mine()["186"] == mining, "A loading Mining query does not block ready Engineering")
engineering, invalidId = mine()["202"], nil
errorId = 2657
assert(addon:PullKnownProfessionRecipes() and mine()["186"] == mining)
engineering, errorId = mine()["202"], nil
local nativeKnown = C_SpellBook.IsSpellKnown
C_SpellBook.IsSpellKnown = nil; unchanged("spell_api_unavailable"); C_SpellBook.IsSpellKnown = nativeKnown

-- A valid ready result may be empty: it explicitly covers only this catalogue
-- version, never a global complete replacement or an implicit unlearn event.
learned = {}
assert(addon:PullKnownProfessionRecipes())
assert(mine()["202"].complete == false and #mine()["202"].recipes == 0 and mine()["202"].profession.rank == 40)
assert(mine()["186"].complete == false and #mine()["186"].recipes == 0)
assert(#mine()["202"].checkedRecipes > 0, "Checked recipe labels survive a negative result for later relearning")
learned[888] = true
assert(addon:PullKnownProfessionRecipes() and mine()["202"].recipes[1].id == 888, "Relearning a saved outside-catalogue candidate can be detected without opening the window")

-- A complete native scan remains complete when an automatic query confirms
-- exactly the same learned recipe set, rather than toggling upload modes.
visible = true
learned = { [3918] = true }
nextDirectory[1].itemId, nextDirectory[1].itemName = 4357, "Catalogue Produced Item"
C_TradeSkillUI = {
  IsTradeSkillReady = function() return true end, IsTradeSkillLinked = function() return false end, IsTradeSkillGuild = function() return false end,
  IsTradeSkillGuildMember = function() return false end, IsNPCCrafting = function() return false end,
  GetBaseProfessionInfo = function() return { professionID = 202, professionName = "Engineering" } end,
  GetAllRecipeIDs = function() return { 3918 } end, GetRecipeInfo = function() return { learned = true, name = "Different Native Recipe Label" } end,
  IsRecipeInBaseSkillLine = function() return true end,
}
assert(addon:ScanProfessions())
local native = mine()["202"]
visible = false
assert(native.complete == true and native.catalogueVersion == nil and addon:PullKnownProfessionRecipes() and mine()["202"] == native)
assert(native.recipes[1].name == "Different Native Recipe Label" and native.recipes[1].itemId == nil, "Identical known IDs retain native completeness even when catalogue labels/output metadata differ")

-- Close cancels a stale queued native scan and pulls all professions after
-- the frame closes, including professions not opened during this login.
visible = true
event("TRADE_SKILL_SHOW")
event("TRADE_SKILL_CLOSE")
visible = false
C_TradeSkillUI = setmetatable({}, { __index = function() error("A cancelled native scan must not run after CLOSE") end })
learned[2658] = true
drain()
assert(mine()["186"].recipes[1].id == 2658 and mine()["202"] == native, "Closing one profession automatically refreshes every owned profession")

scoped = false; unchanged = nil
assert(not addon:PullKnownProfessionRecipes() and mine()["202"] == native and #addon:SearchProfessionDirectory("") == 0)
member = false
assert(not addon:PullKnownProfessionRecipes() and VirtuousAddonDB.professionScanStatus.code == "not_member")
print("Spellbook professions: closed-window login and spell updates, exact build and coverage, true-only knowledge, safe partial replacement and native preservation passed")
