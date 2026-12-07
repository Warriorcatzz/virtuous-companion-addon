-- Lua 5.1 integration simulation. Every client owns its globals, addon state and
-- SavedVariables; packets cross the real CHAT_MSG_ADDON event boundary.
local clients, network, history = {}, {}, {}
local deliveryHook
local tick, epoch = 0, os.time()
local names = { "Alice", "Bob", "Charlie", "Relay", "Receiver", "Observer", "Delta", "Echo" }
local PREFIX = "VIRTUOUS_P1"

local function client(name, database, options)
  options = options or {}
  local state = { name = name, guild = "Virtuous", frames = {}, refreshes = 0, timers = {}, learned = options.learned or {}, club = options.club, blankRealm = options.blankRealm }
  local env = setmetatable({}, { __index = _G })
  env._G, env.VirtuousAddonDB = env, database
  env.time = function() return epoch + math.floor(tick) end
  env.date, env.GetTime = os.date, function() return tick end
  env.strtrim = function(value) return value:gsub("^%s+", ""):gsub("%s+$", "") end
  env.UnitName = function() return state.name, "Eastern Plaguelands" end
  env.UnitGUID = function() return "Player-6941-" .. state.name end
  env.GetRealmName = function() return state.blankRealm and "" or "Eastern Plaguelands" end
  env.GetNormalizedRealmName = function() return state.blankRealm and "" or "CAMWOWEU4Realm7PvE" end
  env.GetBuildInfo = function() return "1.60.1", "71309", "Dec 7 2026", 160001 end
  env.IsInGuild = function() return state.guild ~= "" end
  env.GetGuildInfo = function(unit) assert(unit == "player"); return state.guild, "Raider", 4, state.blankRealm and "" or "Eastern Plaguelands" end
  env.GetNumGuildMembers = function() return #names end
  env.GetGuildRosterInfo = function(index)
    return names[index] .. "-EasternPlaguelands", "Raider", 4, 60, "Mage", "Stormwind", "", "", true
  end
  env.C_GuildInfo = { GuildRoster = function() end }
  env.C_Club = { GetGuildClubId = function() return state.club end }
  env.GetProfessions = function() return 1, 2 end
  env.GetProfessionInfo = function(index)
    if index == 1 then return "Engineering", nil, 40, 75, 1, 0, 202 end
    return "Mining", nil, 204, 225, 0, 10, 186
  end
  env.Enum = { SpellBookSpellBank = { Player = 42 } }
  env.C_SpellBook = {
    GetSpellBookItemInfo = function(index) return { spellID = index == 1 and 4036 or 2575 } end,
    IsSpellKnown = function(id) return id == 4036 or state.learned[id] == true end,
  }
  env.C_Timer = { After = function(delay, callback) state.timers[#state.timers + 1] = { at = tick + delay, callback = callback } end }
  env.ProfessionsFrame = { IsShown = function() return false end }

  env.InCombatLockdown = function() return state.combat == true end
  local randomSeed = #clients * 971 + 31
  env.math = setmetatable({ random = function(first, last)
    randomSeed = (randomSeed * 48271) % 2147483647
    local value = randomSeed / 2147483647
    if first and last then return first + math.floor(value * (last - first + 1)) end
    if first then return 1 + math.floor(value * first) end
    return value
  end }, { __index = math })
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix) assert(prefix == PREFIX or prefix == "VIRTUOUS_G1"); return true end,
    SendAddonMessage = function(prefix, message, channel, target)
      assert(channel == "GUILD" or channel == "WHISPER", "Only guild discovery or targeted guild-member whispers are allowed")
      assert(#prefix + #message <= 255, "Frames respect the game addon-message limit")
      if state.throttle then state.throttle = false; return 3 end
      local packet = { prefix, message, channel, state.name .. "-EasternPlaguelands", target = target, at = tick }
      network[#network + 1], history[#history + 1] = packet, packet
      return 0
    end,
  }
  env.CreateFrame = function()
    local frame = { scripts = {}, events = {} }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:SetScript(event, callback) self.scripts[event] = callback end
    state.frames[#state.frames + 1] = frame
    return frame
  end
  local addon = {}
  for _, filename in ipairs({ "Core.lua", "Bridge.lua", "GuildSharing.lua", "ProfessionSharingData.lua", "ProfessionSharing.lua", "Professions.lua" }) do
    setfenv(assert(loadfile(filename)), env)("VirtuousCompanion", addon)
  end
  function addon:RebuildDiscordRoster() end
  function addon:Refresh() state.refreshes = state.refreshes + 1 end
  function addon:CreateWindow() end
  state.env, state.addon = env, addon
  function state:event(event, ...)
    for _, frame in ipairs(self.frames) do
      if frame.events[event] and frame.scripts.OnEvent then frame.scripts.OnEvent(frame, event, ...) end
    end
  end
  function state:login()
    self:event("ADDON_LOADED", "VirtuousCompanion")
    self:event("PLAYER_LOGIN")
  end
  function state:receive(packet)
    self:event("CHAT_MSG_ADDON", packet[1], packet[2], packet[3], packet[4])
  end
  clients[#clients + 1] = state
  return state
end

local function targetName(value) return tostring(value or ""):match("^[^%s-]+") or "" end
local function pump(seconds)
  for _ = 1, seconds * 20 do
    tick = tick + 0.05
    for _, state in ipairs(clients) do
      local due, pending = {}, {}
      for _, timer in ipairs(state.timers) do
        if timer.at <= tick then due[#due + 1] = timer else pending[#pending + 1] = timer end
      end
      state.timers = pending
      for _, timer in ipairs(due) do timer.callback() end
      for _, frame in ipairs(state.frames) do if frame.scripts.OnUpdate then frame.scripts.OnUpdate(frame, 0.05) end end
    end
    local messages = network; network = {}
    for _, packet in ipairs(messages) do
      local deliveries = deliveryHook and deliveryHook(packet) or { packet }
      for _, delivery in ipairs(deliveries) do
        for _, state in ipairs(clients) do
          if delivery[3] == "GUILD" or targetName(delivery.target):lower() == state.name:lower() then state:receive(delivery) end
        end
      end
    end
  end
end

local function scan(name, ids, at, coverage, removed)
  local recipes = {}
  for _, id in ipairs(ids) do recipes[#recipes + 1] = { id = id, name = "Recipe " .. id } end
  return {
    scanId = "fixture:" .. name .. ":" .. tostring(at), scannedAt = epoch + at,
    complete = coverage == nil, catalogueVersion = coverage and "fixture-catalogue" or nil,
    checkedRecipeIds = coverage, removed = removed or nil,
    character = { guid = "Player-6941-" .. name, name = name, realm = "Eastern Plaguelands" },
    profession = { id = 202, name = "Engineering", rank = removed and 0 or 300, maxRank = removed and 0 or 300 },
    recipes = recipes,
  }
end
local function stamp(offset) return os.date("!%Y-%m-%dT%H:%M:%SZ", epoch + offset) end
local function database(name, snapshot)
  return { professionScans = { ["Player-6941-" .. name] = { ["202"] = snapshot } } }
end
local function prepare(state)
  for _ = 1, 2000 do if state.addon:PrepareProfessionSharingStep(25) then return state.addon:GetProfessionSharingRecords() end end
  error("Bounded preparation never completed")
end
local function copyRecords(state)
  local result = {}
  for key, record in pairs(prepare(state)) do
    assert(type(record.revision) == "number" and type(record.hash) == "string" and #record.hash == 16)
    assert(type(record.payload) == "string" and #record.payload <= 131072)
    result[#result + 1] = { key = key, payload = record.payload }
  end
  assert(#result > 0, "A learned profession produces shareable records")
  return result
end
local function accept(state, records, sender)
  for _, record in ipairs(records) do
    local work = coroutine.create(function() return state.addon:AcceptProfessionSharingRecord(record.key, record.payload, sender) end)
    for _ = 1, 1000 do
      local ok, result = coroutine.resume(work)
      assert(ok, result)
      if coroutine.status(work) == "dead" then assert(result ~= false, "A valid record should be accepted"); break end
    end
    assert(coroutine.status(work) == "dead", "Bounded record acceptance never completed")
  end
  prepare(state)
end
local function knows(state, id, name)
  for _, recipe in ipairs(state.addon:VisibleProfessionDirectory()) do
    if recipe.id == id then
      for _, crafter in ipairs(recipe.crafters or {}) do if crafter.characterName == name then return true end end
    end
  end
  return false
end
local function signature(state)
  local values = {}
  for _, recipe in ipairs(state.addon:VisibleProfessionDirectory()) do
    for _, crafter in ipairs(recipe.crafters or {}) do values[#values + 1] = tostring(recipe.profession.id) .. ":" .. recipe.id .. ":" .. crafter.characterName end
  end
  table.sort(values)
  return table.concat(values, "|")
end


-- A fresh client has neither a helper inbox nor a pre-populated profession
-- scan. Its candidates arrive from an authenticated guild member's older
-- catalogue; learned recipe truth comes only from the current native client.
clients, network, history = {}, {}, {}
names = { "Alice Fullname", "Bob Fullname", "Charlie Fullname" }
local directory = {}
for i = 1, 2494 do
  directory[#directory + 1] = { id = 10000 + i, name = "Catalogue recipe " .. i,
    profession = { id = i <= 1247 and 202 or 186, name = i <= 1247 and "Engineering" or "Mining" }, crafters = {} }
end
local helper = client("Alice", {
  lastSyncAt = stamp(0), desktopGuildScope = "virtuous@easternplaguelands",
  professionDirectoryGuildScope = "virtuous@easternplaguelands", professionDirectorySyncedAt = stamp(0),
  professionCatalogue = { version = "fixture-71139", build = "1.60.1.71139", coverage = "client-records", recipeCount = 2494, updatedAt = stamp(0) },
  professionDirectory = directory,
}, { club = 12345, learned = { [10001] = true, [12494] = true } })
-- Include learned Mining recipes in the first streamed metadata bucket, so
-- their return path is tested while most of the catalogue is still missing.
local freshLearned = { [10002] = true, [11248] = true, [11251] = true, [11252] = true, [11253] = true, [11254] = true }
local fresh = client("Bob", nil, { blankRealm = true, learned = freshLearned })
helper:login(); fresh:login()
assert(helper.addon:GuildScope() ~= fresh.addon:GuildScope(), "The regression needs asymmetric late guild API metadata")
assert(helper.addon:ProfessionSharingWireScope() == fresh.addon:ProfessionSharingWireScope())
-- Outdated directory IDs cannot prove absence and may not turn a native false
-- into a learned recipe. Mining deliberately has no opener readiness sentinel.
pump(180)
assert(knows(helper, 10001, "Alice Fullname") and knows(helper, 12494, "Alice Fullname"), "An older local catalogue still discovers explicit learned Engineering and Mining spells")
assert(#fresh.addon:VisibleProfessionDirectory() > 0, "A fresh guild client receives recipe candidates without a desktop app")
local earlyPositive = false
for _, row in ipairs(helper.addon:VisibleProfessionDirectory()) do
  for _, crafter in ipairs(row.crafters or {}) do if crafter.characterName == "Bob Fullname" then earlyPositive = true end end
end
assert(earlyPositive, "New addon-only positives reach another client before the full catalogue download finishes")
pump(1620)
assert(#fresh.addon:VisibleProfessionDirectory() == 2494, "A real 2,494-recipe catalogue completes in bounded background transfers")
assert(next(fresh.env.VirtuousAddonDB.professionPeerScans or {}), "A fresh guild client automatically scans candidates received from peers")
for _, state in ipairs({ helper, fresh }) do
  assert(knows(state, 10001, "Alice Fullname") and knows(state, 12494, "Alice Fullname"), "Helper native positives reach both members")
  assert(knows(state, 10002, "Bob Fullname") and knows(state, 11248, "Bob Fullname"), "Addon-only Engineering and Mining positives flow back to the helper")
  assert(not knows(state, 10003, "Bob Fullname"), "Unlearned candidates never become true")
end
assert(not fresh.addon:HasDesktopData(), "Peer metadata does not grant desktop authentication")
assert(next(fresh.env.VirtuousAddonDB.professionScans) == nil, "Peer-only positives stay out of authenticated complete scans")
-- Newer native unlearning supersedes a prior true observation from candidate
-- scanning; replaying the old positive scan cannot resurrect the profession.
local old = fresh.env.VirtuousAddonDB.professionPeerScans["Player-6941-Bob"]["202"]
fresh.env.GetProfessions = function() return 2 end
fresh.addon:ProfessionUnlearned(202)
prepare(fresh)
assert(not knows(fresh, 10002, "Bob Fullname"), "A newer native profession removal suppresses old positive-only observations")
-- Same-server scope aliases are compatible, but a known different guild club
-- is never an equivalent scope for cached or relayed records.
local conflicting = client("Charlie", nil, { club = 67890 }); conflicting:login(); prepare(conflicting)
clients, network, history = { helper, conflicting }, {}, {}
pump(300)
assert(#conflicting.addon:VisibleProfessionDirectory() == 0, "Known different guild clubs cannot negotiate a profession transfer")
local previousStore = helper.env.VirtuousAddonDB.professionShared
helper.club = 67890
helper:event("GUILD_ROSTER_UPDATE")
helper.addon:HasSharedProfessionDirectory()
assert(helper.env.VirtuousAddonDB.professionShared ~= previousStore, "A known guild-club change invalidates the previously scoped peer cache")
print("Fresh profession peers: old-build candidates, native-only truth, mining readiness, asymmetric guild scopes, catalogue bootstrap, and new removal watermarks passed")
