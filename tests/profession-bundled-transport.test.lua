-- Two addon-only guild members already share the public catalogue bundled
-- with the addon. Their initial exchange should carry character observations,
-- rather than redistributing the common 2,494 public recipe records.
local clients, network, history, tick, epoch = {}, {}, {}, 0, os.time()
local names = { "Alice Fullname", "Jag Ben" }
local function client(name, server, recipeId, recipeName)
  local guid = "Player-" .. server .. "-" .. name
  local scan = { scanId = "bundled:" .. name, scannedAt = epoch, complete = true,
    character = { guid = guid, name = name, realm = "server:" .. server },
    profession = { id = 202, name = "Engineering", rank = 300, maxRank = 300 },
    recipes = { { id = recipeId, name = recipeName } } }
  local state = { name = name, frames = {}, refreshes = 0 }
  local env = setmetatable({}, { __index = _G })
  env._G, env.VirtuousAddonDB = env, { professionScans = { [guid] = { ["202"] = scan } } }
  env.GetTime, env.time = function() return tick end, function() return epoch + math.floor(tick) end
  env.date = os.date
  env.strtrim = function(value) return value:gsub("^%s+", ""):gsub("%s+$", "") end
  env.UnitName, env.UnitGUID = function() return name, "" end, function() return guid end
  env.GetRealmName, env.GetNormalizedRealmName = function() return "" end, function() return "" end
  env.GetBuildInfo = function() return "1.60.1", "71309" end
  env.IsInGuild = function() return true end
  env.GetGuildInfo = function() return "Virtuous", "Raider", 4, "" end
  env.GetNumGuildMembers = function() return #names end
  env.GetGuildRosterInfo = function(index) return names[index], "Raider", 4, 60, "Mage", "", "", "", true end
  env.C_GuildInfo = { GuildRoster = function() end }
  env.C_Club = { GetGuildClubId = function() return 215699082 end }
  env.InCombatLockdown = function() return false end
  -- Match discovery timing to cover reciprocal offers as well as common-seed
  -- fingerprints. Different native servers still share one verified club.
  env.math = setmetatable({ random = function() return 0 end }, { __index = math })
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, message, channel, target)
      assert(#prefix + #message <= 255)
      local packet = { prefix, message, channel, name, target = target }
      network[#network + 1], history[#history + 1] = packet, packet
      return 0
    end,
  }
  env.CreateFrame = function()
    local frame = { events = {}, scripts = {} }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:SetScript(event, callback) self.scripts[event] = callback end
    state.frames[#state.frames + 1] = frame
    return frame
  end
  local addon = {}
  for _, filename in ipairs({ "Core.lua", "Bridge.lua", "GuildSharing.lua", "RecipeCatalogue.lua", "ProfessionSharingData.lua", "ProfessionSharing.lua" }) do
    setfenv(assert(loadfile(filename)), env)("VirtuousCompanion", addon)
  end
  function addon:CreateWindow() end
  function addon:RebuildDiscordRoster() end
  function addon:Refresh() state.refreshes = state.refreshes + 1 end
  state.env, state.addon = env, addon
  function state:event(event, ...)
    for _, frame in ipairs(self.frames) do
      if frame.events[event] and frame.scripts.OnEvent then frame.scripts.OnEvent(frame, event, ...) end
    end
  end
  state:event("ADDON_LOADED", "VirtuousCompanion")
  state:event("PLAYER_LOGIN")
  clients[#clients + 1] = state
  return state
end
local function pump(seconds)
  for _ = 1, seconds * 20 do
    tick = tick + 0.05
    for _, state in ipairs(clients) do
      for _, frame in ipairs(state.frames) do if frame.scripts.OnUpdate then frame.scripts.OnUpdate(frame, 0.05) end end
    end
    local packets = network; network = {}
    for _, packet in ipairs(packets) do
      for _, state in ipairs(clients) do
        if packet[3] == "GUILD" or packet.target == state.name then state:event("CHAT_MSG_ADDON", packet[1], packet[2], packet[3], packet[4]) end
      end
    end
  end
end
local function knows(state, id, crafterName)
  for _, recipe in ipairs(state.addon:VisibleProfessionDirectory()) do
    if recipe.id == id then
      for _, crafter in ipairs(recipe.crafters or {}) do if crafter.characterName == crafterName then return true end end
    end
  end
  return false
end

local alice = client("Alice Fullname", "6941", 3918, "Rough Blasting Powder")
local jag = client("Jag Ben", "6945", 3919, "Rough Dynamite")
pump(120)
for _, state in ipairs(clients) do
  assert(not state.addon:HasDesktopData(), "Bundled public recipes never grant desktop authentication")
  assert(#state.addon:VisibleProfessionDirectory() == 2494, "Both addon-only clients have the complete public catalogue")
  assert(knows(state, 3918, "Alice Fullname") and knows(state, 3919, "Jag Ben"), "Character recipe observations exchange across the shared guild club")
end
local recipeStreams, characterStreams = 0, 0
for _, packet in ipairs(history) do
  if packet[1] == "VIRTUOUS_P1" and packet[2]:match("^H|") then
    if packet[2]:match("^H|[^|]+|[^|]+|b|") or packet[2]:match("^H|[^|]+|[^|]+|d|r:") then recipeStreams = recipeStreams + 1 end
    if packet[2]:match("^H|[^|]+|[^|]+|d|c:") then characterStreams = characterStreams + 1 end
  end
end
assert(characterStreams > 0, "The test transfers actual character observations")
assert(recipeStreams == 0, "Identical bundled public metadata does not generate recipe payload transfers")
print("Bundled profession transport: common public fingerprints skip recipe payloads while addon-only character truth exchanges")
