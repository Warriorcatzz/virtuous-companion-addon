-- A saved guild cache must survive login before native guild APIs are ready,
-- and logging into another character on the same account.
local epoch = os.time()
local state = { guild = "Virtuous", ready = true, club = 12345, build = "71309", frames = {} }
local environment = setmetatable({}, { __index = _G })
environment._G = environment
environment.time, environment.date, environment.GetTime = function() return epoch end, os.date, os.clock
environment.strtrim = function(value) return value:gsub("^%s+", ""):gsub("%s+$", "") end
environment.UnitName = function() return "Alice", "" end
environment.UnitGUID = function() return "Player-6941-0000A11C" end
environment.IsInGuild = function() return state.ready and state.guild ~= "" end
environment.GetGuildInfo = function() if state.ready then return state.guild, "Raider", 4, "" end end
environment.GetRealmName, environment.GetNormalizedRealmName = function() return "" end, function() return "" end
environment.GetBuildInfo = function() return "1.60.1", state.build end
environment.C_Club = { GetGuildClubId = function() if state.ready and state.guild ~= "" then return state.club end end }
environment.GetNumGuildMembers = function() return state.ready and 2 or 0 end
environment.GetGuildRosterInfo = function(index)
  local name, guid = index == 1 and "Alice" or "Bob", index == 1 and "Player-6941-0000A11C" or "Player-6941-0000B0B0"
  return name, "Raider", 4, 60, "Mage", "", "", "", index == 1, nil, nil, nil, nil, nil, nil, nil, guid
end
environment.CreateFrame = function()
  local frame = { events = {}, scripts = {} }
  function frame:RegisterEvent(event) self.events[event] = true end
  function frame:SetScript(event, callback) self.scripts[event] = callback end
  state.frames[#state.frames + 1] = frame
  return frame
end
local addon = {}
for _, file in ipairs({ "Core.lua", "GuildSharing.lua", "RecipeCatalogue.lua", "ProfessionSharingData.lua" }) do
  setfenv(assert(loadfile(file)), environment)("VirtuousCompanion", addon)
end
local shared = { scope = "virtuous@club-12345", build = "1.60.1.71309",
  identity = { club = "12345", server = "6941", realms = {} }, recipes = {}, characters = {} }
for index, recipe in ipairs(addon:GetBundledProfessionCatalogue().recipes) do
  if index > 501 then break end
  local id = tostring(recipe.profession.id)
  local character = shared.characters[id]
  if not character then
    character = { name = "Bob", realm = "server:6941", guid = "Player-6941-0000B0B0", profession = recipe.profession,
      metaAt = epoch - 10, completeAt = epoch - 10, removed = false, baseKnown = {}, facts = {} }
    shared.characters[id] = character
  end
  character.baseKnown[recipe.id] = true
end
local database = { professionShared = shared }
environment.VirtuousAddonDB = database
local function event(name)
  for _, frame in ipairs(state.frames) do
    if frame.events[name] and frame.scripts.OnEvent then frame.scripts.OnEvent(frame, name, "VirtuousCompanion") end
  end
end
local function crafts()
  local total = 0
  for _, row in ipairs(addon:VisibleProfessionDirectory()) do if #row.crafters > 0 then total = total + 1 end end
  return total
end
event("ADDON_LOADED")
event("PLAYER_LOGIN")
assert(crafts() == 501, "All saved crafts are visible without receiving peer data, including an offline crafter")

state.ready = false
event("PLAYER_GUILD_UPDATE")
assert(database.professionShared == shared, "Temporarily unavailable guild APIs must not delete SavedVariables")
assert(crafts() == 0 and not addon:HasSharedProfessionDirectory(), "Unavailable guild identity grants no profession access")
assert(next(addon:GetProfessionSharingRecords()) == nil, "An unavailable guild cannot advertise saved records")
event("PLAYER_LOGIN")
assert(database.professionShared == shared, "Login must retain the cache until guild information is ready")
state.ready = true
event("GUILD_ROSTER_UPDATE")
assert(database.professionShared == shared and crafts() == 501, "The same guild recovers all crafts without a new download")

state.guild = "Another Guild"
event("PLAYER_GUILD_UPDATE")
assert(database.professionShared == shared and crafts() == 0, "A nonmember alt hides, but does not erase, the account's profession cache")
assert(next(addon:GetProfessionSharingRecords()) == nil, "A nonmember alt cannot share cached records")
state.guild = "Virtuous"
event("PLAYER_GUILD_UPDATE")
assert(crafts() == 501, "Returning to a guild character restores the cached directory")

state.club = 67890
event("PLAYER_GUILD_UPDATE")
assert(crafts() == 0 and database.professionShared ~= shared, "A known different guild cannot inherit cached crafts")
database.professionShared = shared
state.club, state.build = 12345, "71310"
assert(crafts() == 0 and database.professionShared ~= shared, "A different client build cannot inherit incompatible knowledge")
print("Profession persistence: 501 saved crafts survive delayed guild login and nonmember alts while scope/build checks remain enforced")
