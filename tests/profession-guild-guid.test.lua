-- A cached short RP name can become ambiguous when another guild member has
-- the same first name. Native guild GUIDs still identify the real crafter.
local epoch, guild = os.time(), "Virtuous"
local guids = { "Player-6941-0000A11C", "Player-6945-0000BEEF", "Player-6945-0000CAFE" }
local names = { "Alice Sunflower", "Jag Ben", "Jag Thorn" }
local availableGUIDs = true
local environment = setmetatable({}, { __index = _G })
environment._G = environment
environment.time, environment.date, environment.GetTime = function() return epoch end, os.date, os.clock
environment.UnitName = function() return "Alice", "" end
environment.UnitGUID = function() return guids[1] end
environment.IsInGuild = function() return guild ~= "" end
environment.GetGuildInfo = function() return guild, "Raider", 4, "" end
environment.GetRealmName, environment.GetNormalizedRealmName = function() return "" end, function() return "" end
environment.GetBuildInfo = function() return "1.60.1", "71309" end
environment.GetNumGuildMembers = function() return #names end
environment.GetGuildRosterInfo = function(index)
  return names[index], "Raider", 4, 60, "Mage", "", "", "", true, nil, nil, nil, nil, nil, nil, nil, availableGUIDs and guids[index] or nil
end
environment.C_Club = { GetGuildClubId = function() return 215699082 end }
environment.CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
environment.strtrim = function(value) return value:gsub("^%s+", ""):gsub("%s+$", "") end
local facts = {}
for _, id in ipairs({ 12585, 12586, 12587, 12589, 12594, 12595, 12596, 12597, 12599, 12758, 19790, 19814, 19815, 19825, 19831, 19833, 23486 }) do
  facts[id] = { at = epoch - 10, known = true }
end
local database = { professionShared = {
  scope = "virtuous@club-215699082", build = "1.60.1.71309", identity = { club = "215699082", server = "6941", realms = {} }, recipes = {},
  characters = { ["legacy-short-name"] = { name = "Jag", realm = "server:6945", guid = guids[2], discordName = "Jagben",
    profession = { id = 202, name = "Engineering", rank = 300, maxRank = 300 }, metaAt = epoch - 10,
    completeAt = 0, removed = false, baseKnown = {}, facts = facts } },
} }
environment.VirtuousAddonDB = database
local addon = {}
for _, file in ipairs({ "Core.lua", "GuildSharing.lua", "RecipeCatalogue.lua", "ProfessionSharingData.lua", "Professions.lua" }) do
  setfenv(assert(loadfile(file)), environment)("VirtuousCompanion", addon)
end
addon:InitializeDatabase()
addon:RefreshGuildPeers()
assert(not addon:GuildPeerIdentity("Jag"), "The ambiguous first name alone is not guild authentication")
assert(addon:GuildPeerNameByGUID(guids[2]) == "Jag Ben")
local identity, display = addon:GuildCharacterIdentity("Jag", guids[2])
assert(identity == "jag ben" and display == "Jag Ben", "The verified native GUID resolves an old short name")
local denied, _, reason = addon:GuildCharacterIdentity("Jag Ben", "Player-6945-0000FADE")
assert(not denied and reason == "guid_mismatch", "An unknown GUID cannot claim a member whose native GUID is known")

local count = 0
for _, row in ipairs(addon:VisibleProfessionDirectory()) do
  for _, crafter in ipairs(row.crafters) do if crafter.characterName == "Jag Ben" then count = count + 1 end end
end
assert(count == 17, "All 17 cached positives survive ambiguous first-name membership checks")
local thorium = addon:SearchProfessionDirectory("Thorium Grenade", { professionId = "202" })
local regularGrenade
for _, row in ipairs(thorium) do if row.id == 19790 then regularGrenade = row end end
assert(regularGrenade and #regularGrenade.crafters == 1 and regularGrenade.crafters[1].characterName == "Jag Ben", "The real derived browser joins ordinary Thorium Grenade to the GUID-verified crafter")
assert(regularGrenade.crafters[1].characterGuid == guids[2])

-- A bad cached dataset cannot merge into and hide the good native identity.
database.professionShared.characters["mismatched-guid"] = { name = "Jag Ben", realm = "server:6945", guid = "Player-6945-0000FADE",
  profession = { id = 202, name = "Engineering", rank = 300, maxRank = 300 }, metaAt = epoch, completeAt = 0,
  removed = false, baseKnown = {}, facts = { [19790] = { at = epoch, known = true } } }
addon:ProfessionSharingChanged()
local visible = addon:VisibleProfessionDirectory()
for _, row in ipairs(visible) do
  if row.id == 19790 and row.profession.id == 202 then assert(#row.crafters == 1 and row.crafters[1].characterGuid == guids[2]) end
end
assert(database.professionSyncStatus.lastOmittedReason == "guid_mismatch" and database.professionSyncStatus.lastOmittedName == "Jag Ben")
assert(database.professionSyncStatus.omittedCrafterReasons.guid_mismatch == 1 and database.professionSyncStatus.omittedCrafters == 1, "Omission diagnostics count the rejected dataset once, not every recipe")

-- GUID metadata can arrive after the initial roster; that change invalidates
-- the display even though all visible roster names stayed the same.
availableGUIDs = false
addon:RefreshGuildPeers(); addon:ProfessionSharingRosterChanged()
assert(not addon:GuildPeerNameByGUID(guids[2]))
availableGUIDs = true
addon:RefreshGuildPeers()
assert(addon:ProfessionSharingRosterChanged(), "Late native GUIDs are a real roster-identity change")
assert(not addon:ProfessionSharingRosterChanged())
guild = ""
assert(not addon:GuildPeerNameByGUID(guids[2]) and not addon:GuildCharacterIdentity("Jag", guids[2]), "Cached GUIDs do not authorize a character outside Virtuous")
print("Profession guild GUIDs: ambiguous RP names retain all 17 crafts and Thorium Grenade; mismatches are rejected and diagnosed")
