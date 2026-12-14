local member, scoped, skillRank, listReady = true, true, 225, true
UnitName = function() return "Current Crafter", "Realm" end
UnitGUID = function() return "Player-6941-CURRENT" end
time = function() return 1797200000 end
GetProfessions = function() if listReady then return 1, nil, 3 end end
GetProfessionInfo = function(index)
  if index == 1 then return "Tailoring", nil, skillRank, 300, 1, 0, 197 end
  if index == 3 then return "Cooking", nil, 150, 225, 1, 0, 185 end
end
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
VirtuousAddonDB = {
  professionScans = { ["Player-6941-CURRENT"] = { ["197"] = { scannedAt = 1234, recipes = { { id = 100 } } } } },
  professionDirectory = {
    { id = 100, name = "Robe Recipe", profession = { id = 197, name = "Tailoring" }, crafters = { { characterName = "Zed", realm = "Realm", discordName = "Zed Discord" } } },
    { id = 100, name = "Robe Recipe", itemName = "Azure Robe", itemId = 200, profession = { id = 197, name = "Tailoring" }, category = "armor", armorType = "Cloth", slot = "Chest", requiredSkill = 250, crafters = { { characterName = "Amy", realm = "Realm", discordName = "Amy Discord" }, { characterName = "Zed", realm = "Realm", discordName = "Zed Discord" } } },
    { id = 101, name = "Boots Recipe", itemName = "Cloth Boots", profession = { id = 197, name = "Tailoring" }, category = "armor", armorType = "Cloth", slot = "Feet", requiredSkill = 100, crafters = {} },
    { id = 100, name = "Enchant Boots", profession = { id = 333, name = "Enchanting" }, category = "enchant", requiredSkill = 200, crafters = {} },
    { id = 102, name = "Food Recipe", itemName = "Tasty Meal", profession = { id = 185, name = "Cooking" }, category = "consumable", requiredSkill = 50, crafters = { { characterName = "Cook", discordName = "Kitchen" } } },
    { id = 103, name = "Bag Recipe", profession = { id = 197, name = "Tailoring" }, category = "bags", crafters = {} },
  },
}
local addon = { IsGuildMember = function() return member end, HasProfessionDirectory = function() return scoped end }
assert(loadfile("Professions.lua"))("VirtuousCompanion", addon)

local own = addon:GetCharacterProfessions()
assert(#own == 2 and own[1].name == "Cooking" and own[2].name == "Tailoring", "Automatic profession list is available without opening a profession window")
assert(own[2].rank == 225 and own[2].maxRank == 300 and own[2].knownRecipeCount == 1 and own[2].lastScannedAt == 1234)
skillRank = 226
assert(addon:GetCharacterProfessions()[2].rank == 226, "The own-profession summary refreshes native skill ranks")
listReady = false
assert(#addon:GetCharacterProfessions() == 2, "A temporarily unavailable native list preserves the captured profession profile")
listReady = true

local all = addon:SearchProfessionDirectory("")
assert(#all == 5, "Catalogue entries without guild crafters remain visible, and only identical profession/recipe keys merge")
local robe = addon:SearchProfessionDirectory("azure")[1]
assert(robe.category == "armor" and robe.armorType == "Cloth" and #robe.crafters == 2 and robe.crafters[1].characterName == "Amy")
assert(#addon:GetProfessionCrafters(robe) == 2 and #addon:GetProfessionCrafters(100, 333) == 0, "Clicking a recipe returns every deduplicated character who can craft it")
assert(#VirtuousAddonDB.professionDirectory[1].crafters == 1, "Merging and sorting never mutate the authoritative cached directory")
assert(#addon:SearchProfessionDirectory("", { category = "armor" }) == 2)
assert(#addon:SearchProfessionDirectory("", { professionId = "197", armorType = "cloth", slot = "chest" }) == 1)
assert(#addon:SearchProfessionDirectory("", { availability = "known" }) == 2)
assert(#addon:SearchProfessionDirectory("", { availability = "unknown" }) == 3)
assert(#addon:SearchProfessionDirectory("", 197) == 3, "Legacy scalar profession filtering remains compatible")
assert(#addon:SearchProfessionDirectory("AMY DISCORD") == 1 and #addon:SearchProfessionDirectory("200") == 1)
assert(#addon:SearchProfessionDirectory("%") == 0, "Search remains literal rather than interpreting Lua patterns")
assert(addon:SearchProfessionDirectory("", { sort = "skill" })[1].requiredSkill == 50)
assert(#addon:SearchProfessionDirectory("", { sort = "availability" })[1].crafters == 2)
assert(addon:SearchProfessionDirectory("", { sort = "profession" })[1].profession.name == "Cooking")
local options = addon:GetProfessionFilterOptions()
assert(options.professions[1].value == "all" and #options.professions == 13, "Every profession is browsable independently of character ownership or cached recipes")
local professionLabels = {}
for _, option in ipairs(options.professions) do professionLabels[option.value] = option.label end
assert(professionLabels["171"] == "Alchemy" and professionLabels["164"] == "Blacksmithing" and professionLabels["393"] == "Skinning")
assert(options.categories[1].value == "all" and #options.categories == 5)
assert(#options.armorTypes == 2 and #options.slots == 3 and #options.availability == 3 and #options.sort == 4)
assert(addon:GetProfessionFilterOptions() == options and addon:SearchProfessionDirectory("azure")[1] == robe, "Repeated refreshes reuse normalized rows and filter options")
assert(VirtuousAddonDB.professionDirectory[1]._search == nil, "Cache metadata never changes the authoritative directory")

VirtuousAddonDB.professionDirectory = {
  { id = 999, name = "New enchant", profession = { id = 171, name = "Alchemy" }, category = "enchant", description = "Grants +5 Shadow Resistance", crafters = { { characterName = "New Crafter" } } },
}
local refreshed = addon:SearchProfessionDirectory("SHADOW RESISTANCE")[1]
assert(refreshed and refreshed.id == 999 and #addon:SearchProfessionDirectory("azure") == 0, "Replacing a synced table invalidates the cache and refreshes description search")
assert(addon:GetProfessionFilterOptions() ~= options and #addon:GetProfessionFilterOptions().armorTypes == 1)
assert(#addon:GetProfessionCrafters(robe) == 0 and addon:GetProfessionCrafters(refreshed)[1].characterName == "New Crafter", "Crafter lookup follows the current synced table rather than a selected old row")
scoped = false
assert(#addon:SearchProfessionDirectory("") == 0 and #addon:GetProfessionCrafters(robe) == 0, "A cached catalogue cannot cross the desktop guild scope")
assert(#addon:GetProfessionCrafters(refreshed) == 0 and #addon:GetProfessionFilterOptions().categories == 1, "A warmed cache cannot bypass directory scope through crafters or filters")
scoped = true
assert(addon:SearchProfessionDirectory("shadow")[1] == refreshed, "Restored access can reuse the same normalized snapshot")
member = false
assert(#addon:GetCharacterProfessions() == 0 and #addon:SearchProfessionDirectory("") == 0)
print("Profession catalogue: automatic character professions, unknown recipes, metadata merge, all crafters, filters, sorting and guild scope passed")
