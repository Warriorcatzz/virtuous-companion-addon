-- Public raid availability is guild-wide; visibility follows the current
-- character's authoritative event access, never the sharing desktop's team.
local clients, network, history, tick, epoch = {}, {}, {}, 0, os.time()
local names = { "Helper", "Blue Main", "Blue Alt", "Purple Main", "Multi Member", "Unknown", "No Team", "Relay", "Sam One", "Sam Two" }
local guids = {}; for index, name in ipairs(names) do guids[name] = "Player-6941-" .. string.format("%08x", index) end
local function stamp(offset) return os.date("!%Y-%m-%dT%H:%M:%SZ", epoch + offset) end
local function client(name, character)
  local state = { name = name, character = character or name, guild = "Virtuous", frames = {} }
  local env = setmetatable({}, { __index = _G })
  env._G = env
  env.time, env.date, env.GetTime = function() return epoch + math.floor(tick) end, os.date, function() return tick end
  env.strtrim = function(value) return value:gsub("^%s+", ""):gsub("%s+$", "") end
  env.UnitName, env.UnitGUID = function() return state.name end, function() return guids[state.character] end
  env.GetNormalizedRealmName, env.GetRealmName = function() return "Realm" end, function() return "Realm" end
  env.IsInGuild = function() return state.guild ~= "" end
  env.GetGuildInfo = function() return state.guild, "Raider", 4, "Realm" end
  env.GetNumGuildMembers = function() return #names end
  env.GetGuildRosterInfo = function(index)
    return names[index] .. "-Realm", "Raider", 4, 60, "Mage", "", "", "", true, nil, nil, nil, nil, nil, nil, nil, guids[names[index]]
  end
  env.C_GuildInfo = { GuildRoster = function() end }
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix) assert(prefix == "VIRTUOUS_G1"); return true end,
    SendAddonMessage = function(prefix, message, channel)
      assert(channel == "GUILD" and #prefix + #message <= 255)
      local packet = { prefix, message, channel, state.name .. "-Realm" }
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
  for _, filename in ipairs({ "Core.lua", "Bridge.lua", "GuildSharing.lua" }) do setfenv(assert(loadfile(filename)), env)("VirtuousCompanion", addon) end
  function addon:RebuildDiscordRoster() end
  function addon:Refresh() end
  function addon:CreateWindow() end
  state.env, state.addon = env, addon
  function state:event(event, ...)
    for _, frame in ipairs(self.frames) do if frame.events[event] and frame.scripts.OnEvent then frame.scripts.OnEvent(frame, event, ...) end end
  end
  function state:login(inbox)
    env.VirtuousDesktopInbox = inbox
    self:event("ADDON_LOADED", "VirtuousCompanion"); self:event("PLAYER_LOGIN")
  end
  clients[#clients + 1] = state
  return state
end
local function pump(seconds)
  for _ = 1, seconds * 4 do
    tick = tick + 0.25
    for _, state in ipairs(clients) do
      for _, frame in ipairs(state.frames) do if frame.scripts.OnUpdate then frame.scripts.OnUpdate(frame, 0.25) end end
    end
    local packets = network; network = {}
    for _, packet in ipairs(packets) do for _, state in ipairs(clients) do state.addon:ReceiveGuildMessage(unpack(packet)) end end
  end
end
local function raid(id, team)
  return { id = id, title = team .. " raid", teamName = team, startsAt = stamp(86400), signups = { { characterName = "Public raider" } } }
end
local publicRaids = { raid("blue", "Blue"), raid("purple", "Purple"), raid("shared", "Blue + Purple"), raid("invite", "Green invites Blue") }
local rows = {
  { wowName = "Helper", raidIds = { "blue", "shared", "invite" } },
  { wowName = "Blue Main", raidIds = { "blue", "shared", "invite" } },
  { wowName = "Blue Alt", raidIds = { "blue", "shared", "invite" } },
  { wowName = "Purple Main", raidIds = { "purple", "shared" } },
  { wowName = "Multi Member", raidIds = { "blue", "purple", "shared", "invite" } },
  { wowName = "No Team", raidIds = {} }, { wowName = "Relay", raidIds = { "purple", "shared" } },
  { wowName = "Sam One", raidIds = { "blue" } }, { wowName = "Sam Two", raidIds = { "purple" } },
  { wowName = "Sam", raidIds = { "blue", "purple" } }, -- Ambiguous native alias must not grant a union.
}
local function inbox(offset, accessRows)
  return { protocol = 1, generatedAt = stamp(offset), raids = { {
    id = "blue", title = "My Blue raid", teamName = "Blue", startsAt = stamp(86400), signups = {}, mySignup = { status = "PRIVATE_SIGNUP" },
  } }, guildRaids = publicRaids, raidAccess = { revision = stamp(offset), rows = accessRows or rows },
    characters = { { id = "PRIVATE_CHARACTER", name = "Helper" } }, tickets = {}, discordRoster = {} }
end
local function expectIds(state, expected)
  local actual = {}
  for _, entry in ipairs(state.addon:VisibleRaids()) do actual[#actual + 1] = entry.id end
  table.sort(actual); table.sort(expected)
  assert(table.concat(actual, ",") == table.concat(expected, ","), state.name .. " sees only its permitted events: " .. table.concat(actual, ","))
end

local helper, blue, alt, purple = client("Helper"), client("Blue Main"), client("Blue Alt"), client("Purple Main")
local multi, unknown, noTeam, sam = client("Multi Member"), client("Unknown"), client("No Team"), client("Sam", "Sam One")
helper:login(inbox(0)); blue:login(); alt:login(); purple:login(); multi:login(); unknown:login(); noTeam:login(); sam:login()
blue.env.VirtuousAddonDB.guildShared = { scope = blue.addon:GuildScope(), teams = { Blue = { revision = stamp(0):gsub("[%-%:TZ]", ""), raids = { publicRaids[1] } } } }
expectIds(blue, {})
assert(not blue.addon:IsRaidAccessReady() and not blue.addon:CanViewRaid(publicRaids[1]), "Legacy public raids never imply membership")
pump(120)
expectIds(blue, { "blue", "shared", "invite" }); expectIds(alt, { "blue", "shared", "invite" })
expectIds(purple, { "purple", "shared" }); expectIds(multi, { "blue", "purple", "shared", "invite" })
expectIds(unknown, {}); expectIds(noTeam, {}); expectIds(sam, { "blue" })
assert(not unknown.addon:IsRaidAccessReady() and noTeam.addon:IsRaidAccessReady())
assert(unknown.addon:RaidEmptyMessage() ~= noTeam.addon:RaidEmptyMessage(), "Missing information differs from a known empty schedule")
assert(not blue.addon:CanViewRaid({ id = "purple", teamName = "Blue", guildShared = true }), "Client labels and flags cannot grant event access")
assert(helper.addon:VisibleRaids()[1].mySignup.status == "PRIVATE_SIGNUP" and not helper.addon:CanViewRaid("purple"), "Personal authenticated raids remain isolated")
local wire = {}; for _, packet in ipairs(history) do wire[#wire + 1] = packet[2] end
assert(not table.concat(wire):find("PRIVATE_", 1, true), "Access sharing exports no account identifiers or personal signup state")

-- Repeated control messages and UI/click checks must reuse immutable wire
-- records and the current character's permission set, rather than hashing or
-- scanning the whole guild access map again on each invocation.
local accessVersion
for _, packet in ipairs(history) do if packet[4] == "Helper-Realm" and packet[2]:match("^V:a:") then accessVersion = packet[2] end end
assert(accessVersion)
blue.addon:ReceiveGuildMessage("VIRTUOUS_G1", accessVersion, "GUILD", "Helper-Realm")
assert(blue.addon:CanViewRaid("blue"))
local originalByte, bytes = string.byte, 0
string.byte = function(...) bytes = bytes + 1; return originalByte(...) end
local originalIdentity, lookups = blue.addon.GuildPeerIdentity, 0
blue.addon.GuildPeerIdentity = function(self, ...) lookups = lookups + 1; return originalIdentity(self, ...) end
for _ = 1, 100 do
  blue.addon:ReceiveGuildMessage("VIRTUOUS_G1", accessVersion, "GUILD", "Helper-Realm")
  assert(blue.addon:CanViewRaid("blue"))
end
string.byte, blue.addon.GuildPeerIdentity = originalByte, originalIdentity
assert(bytes < 10000, "Warm control packets hash only tiny team identifiers, never cached public payloads")
assert(lookups <= 110, "Warm permission checks do not re-scan every character alias")

-- Access changes independently from raid content. A move between teams must
-- replace the previous permission set, rather than unioning old and new IDs.
history = {}
helper.env.VirtuousDesktopInbox = inbox(121, { { wowName = "Blue Main", raidIds = { "purple" } } })
helper.addon:ConsumeDesktopInbox(); pump(120)
expectIds(blue, { "purple" }); expectIds(alt, {})
local accessHeader = false
for _, packet in ipairs(history) do
  local dataset = packet[2]:match("^H:[%d%-]+:([dt%da-f]+):")
  if dataset then assert(dataset == "a", "Unchanged raids/directories do not retransmit for an access-only change"); accessHeader = true end
end
assert(accessHeader, "The access-only dataset travels through the real wire protocol")
local oldAccessPackets = history
helper.env.VirtuousDesktopInbox = inbox(242, {})
helper.addon:ConsumeDesktopInbox(); pump(120)
expectIds(blue, {}); assert(not blue.addon:IsRaidAccessReady())
for _, packet in ipairs(oldAccessPackets) do blue.addon:ReceiveGuildMessage(unpack(packet)) end
expectIds(blue, {})

-- A cached access snapshot remains relayable with its original version. Empty
-- newer snapshots above already prove removal; use a fresh full snapshot here.
helper.env.VirtuousDesktopInbox = inbox(363); helper.addon:ConsumeDesktopInbox(); pump(120)
local originalRevision = blue.env.VirtuousAddonDB.guildShared.access.revision
helper.guild = ""; helper:event("PLAYER_GUILD_UPDATE")
local relay = client("Relay"); relay:login(); pump(120)
expectIds(relay, { "purple", "shared" })
assert(relay.env.VirtuousAddonDB.guildShared.access.revision == originalRevision and not relay.addon:HasDesktopData(), "Relays preserve authoritative access age")
tick = tick + 8 * 86400
expectIds(relay, {}); assert(not relay.addon:IsRaidAccessReady(), "Expired access cannot authorize cached guild raids")
print("Raid team access: authoritative Blue/Purple/alt/shared/invited visibility, ambiguous aliases, access-only changes, removals and relay expiry passed")
