-- Run with Lua 5.1. Each mocked client has its own globals and SavedVariables;
-- messages travel through the same event boundary as the real guild channel.
local clients, network, history = {}, {}, {}
local tick, epoch = 0, os.time()
local names = { "Publisher", "Viewer", "Other", "Relay", "Alt" }
local fixtureRoot = os.getenv("VIRTUOUS_WOW_UI_FIXTURES") or "../.tools"
local guildAPI = assert(io.open(fixtureRoot .. "/wow-forever-GuildInfoDocumentation.lua")):read("*a")
local guildEvents = {}
for event in guildAPI:gmatch('LiteralName = "([A-Z_]+)"') do guildEvents[event] = true end
assert(guildEvents.PLAYER_GUILD_UPDATE and guildEvents.GUILD_ROSTER_UPDATE)
local function stamp(offset) return os.date("!%Y-%m-%dT%H:%M:%SZ", epoch + (offset or 0)) end

local function client(name, database, guild)
  local state = { name = name, guild = guild or "Virtuous", frames = {}, refreshes = 0, windows = 0 }
  local env = setmetatable({}, { __index = _G })
  env._G = env
  env.VirtuousAddonDB = database
  env.time = function() return epoch + math.floor(tick) end
  env.date = os.date
  env.GetTime = function() return tick end
  env.strtrim = function(value) return value:gsub("^%s+", ""):gsub("%s+$", "") end
  env.UnitName = function() return state.name end
  env.UnitGUID = function() return "Player-TEST-" .. state.name end
  env.GetNormalizedRealmName = function() return "CAMWOWEU4Realm7PvE" end
  env.GetRealmName = function() return "Eastern Plaguelands" end
  env.IsInGuild = function() return state.guild ~= "" end
  env.GetGuildInfo = function(unit) assert(unit == "player"); return state.guild, "Raider", 4, "Eastern Plaguelands" end
  env.GetNumGuildMembers = function() return #names end
  env.GetGuildRosterInfo = function(index) return names[index] .. "-EasternPlaguelands" end
  env.C_GuildInfo = { GuildRoster = function() end }
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix) assert(prefix == "VIRTUOUS_G1"); return true end,
    SendAddonMessage = function(prefix, message, channel)
      assert(channel == "GUILD" and #prefix + #message <= 255, "Every frame respects the addon-message size limit")
      if state.throttle then state.throttle = false; return 3 end
      local packet = { prefix, message, channel, state.name .. "-EasternPlaguelands", at = tick }
      network[#network + 1], history[#history + 1] = packet, packet
      return 0
    end,
  }
  env.CreateFrame = function()
    local frame = { scripts = {}, events = {} }
    function frame:RegisterEvent(event)
      if event:find("GUILD", 1, true) then assert(guildEvents[event], "Unsupported Forever guild event: " .. event) end
      self.events[event] = true
    end
    function frame:SetScript(event, callback) self.scripts[event] = callback end
    state.frames[#state.frames + 1] = frame
    return frame
  end
  local addon = {}
  for _, filename in ipairs({ "Core.lua", "Bridge.lua", "GuildSharing.lua" }) do setfenv(assert(loadfile(filename)), env)("VirtuousCompanion", addon) end
  function addon:RebuildDiscordRoster() state.rebuilt = (state.rebuilt or 0) + 1 end
  function addon:Refresh() state.refreshes = state.refreshes + 1 end
  function addon:CreateWindow() state.windows = state.windows + 1 end
  state.env, state.addon = env, addon
  function state:event(event, arg) self.frames[1].scripts.OnEvent(self.frames[1], event, arg) end
  function state:login(inbox)
    self.env.VirtuousDesktopInbox = inbox
    self:event("ADDON_LOADED", "VirtuousCompanion")
    self:event("PLAYER_LOGIN")
  end
  function state:receive(packet) self.addon:ReceiveGuildMessage(unpack(packet)) end
  clients[#clients + 1] = state
  return state
end

local function pump(seconds)
  for _ = 1, seconds * 4 do
    tick = tick + 0.25
    for _, state in ipairs(clients) do state.frames[2].scripts.OnUpdate(state.frames[2], 0.25) end
    local messages = network; network = {}
    for _, packet in ipairs(messages) do
      for _, state in ipairs(clients) do state:receive(packet) end
    end
  end
end

local function inbox(offset, team, title, directory)
  if not directory then
    directory = { { wowName = "Publisher", discordName = "Guild Display", ownerCharacter = "Publisher", discordId = "PRIVATE_DISCORD_ID" } }
    for index = 1, 80 do directory[#directory + 1] = { wowName = "Character" .. index, discordName = "Guild member " .. index } end
  end
  return {
    protocol = 1, generatedAt = stamp(offset), cursor = "PRIVATE_CURSOR",
    acknowledgedEventIds = { "PRIVATE_EVENT" },
    tickets = { { id = "PRIVATE_TICKET", messages = { { content = "PRIVATE_REPLY" } } } },
    characters = { { id = "PRIVATE_CHARACTER", wowName = "Publisher" } },
    officerTools = { authorized = true, entries = { { name = "PRIVATE_OFFICER" } }, recruitment = { teams = { { id = "blue", macros = { "PRIVATE_RECRUITMENT" } } } } },
    notices = { "PRIVATE_NOTICE" },
    discordRoster = directory,
    raidAccess = { revision = stamp(offset), rows = {
      { wowName = "Viewer", raidIds = { "Team A-raid", "Team B-raid" } },
      { wowName = "Relay", raidIds = { "Team A-raid", "Team B-raid" } },
    } },
    raids = { { id = team .. "-raid", title = title or "Guild raid", teamName = team, startsAt = stamp(86400),
      signupCharacterId = "PRIVATE_MAIN_ID", signupCharacterName = "PRIVATE_MAIN_NAME", mySignup = { status = "PRIVATE_SIGNUP" },
      signups = { { characterName = "Raider", discordId = "PRIVATE_SIGNUP_ID" } } } },
  }
end

local publisher = client("Publisher")
local viewer = client("Viewer")
publisher:login(inbox(0, "Team A"))
viewer:login()
publisher.throttle = true
pump(40)
local db = viewer.env.VirtuousAddonDB
assert(db.lastSyncAt == nil and #db.tickets == 0 and #db.characters == 0 and not db.officerTools.authorized)
assert(db.cursor == nil and #db.outbox == 0, "Peers never change authentication, acknowledgements or actions")
assert(not viewer.addon:HasDesktopData())
assert(viewer.addon:VisibleDiscordRoster()[1].discordName == "Guild Display")
assert(viewer.addon:VisibleDiscordRoster()[1].ownerCharacter == nil, "The legacy directory wire format stays unchanged")
assert(viewer.addon:VisibleCharacterLinks()[1].ownerCharacter == "Publisher", "Addon-only members receive public owner links as a separate dated dataset")
local raids = viewer.addon:VisibleRaids()
assert(#raids == 1 and raids[1].guildShared and raids[1].teamName == "Team A")
assert(raids[1].signups[1].characterName == "Raider" and not raids[1].signupCharacterId and not raids[1].mySignup)
assert(not viewer.addon:QueueRaidSignup(raids[1], "signup"))
assert(not viewer.addon:QueueAbsenceTicket("2026-12-01", "2026-12-02", "Away"))
assert(publisher.addon:VisibleRaids()[1].mySignup.status == "PRIVATE_SIGNUP", "Personal desktop view remains intact")

local firstData, firstVersion, firstRequest
local wire = {}
local previous = {}
for index, packet in ipairs(history) do
  local body = packet[2]
  wire[#wire + 1] = body
  if body:match("^V:") then firstVersion = firstVersion or index end
  if body:match("^R:") then firstRequest = firstRequest or index end
  if body:match("^D:") then firstData = firstData or index end
  if previous[packet[4]] then assert(packet.at - previous[packet[4]] >= 0.25, "A client sends at most four frames per second") end
  previous[packet[4]] = packet.at
end
assert(firstVersion < firstRequest and firstRequest < firstData, "Compare version/hash metadata and explicitly request data before transferring")
assert(not table.concat(wire):find("PRIVATE_", 1, true), "Private ticket/account/officer fields never enter the wire format")

-- Real multi-chunk frames: apply atomically, check the content hash, tolerate
-- reordered/duplicate chunks, and discard interrupted streams after timeout.
local directoryHeader, directoryFrames, transferId
directoryFrames = {}
for _, packet in ipairs(history) do
  if packet[4] == "Publisher-EasternPlaguelands" then
    local id, dataset = packet[2]:match("^H:([%d%-]+):([dt%da-f]+):")
    if dataset == "d" and not directoryHeader then directoryHeader, transferId = packet, id end
    if transferId and packet[2]:match("^D:([%d%-]+):") == transferId then directoryFrames[#directoryFrames + 1] = packet end
  end
end
assert(directoryHeader and #directoryFrames > 2, "Fixture must exercise chunk reassembly")
local isolated = client("Relay")
table.remove(clients) -- Deliver only the packets this scenario chooses.
isolated:login()
isolated:receive(directoryHeader)
for index = 1, #directoryFrames - 1 do isolated:receive(directoryFrames[index]) end
assert(isolated.env.VirtuousAddonDB.guildShared == nil, "Partial transfers never replace a snapshot")
local last = directoryFrames[#directoryFrames]
local corrupt = { last[1], last[2]:sub(1, -2) .. "!", last[3], last[4] }
isolated:receive(corrupt)
assert(isolated.env.VirtuousAddonDB.guildShared == nil, "A changed chunk fails the final hash check")
isolated:receive(directoryHeader)
for index = #directoryFrames, 1, -1 do isolated:receive(directoryFrames[index]); isolated:receive(directoryFrames[index]) end
assert(#isolated.addon:VisibleDiscordRoster() == 81, "Out-of-order and duplicate chunks reassemble once")
isolated.env.VirtuousAddonDB.guildShared = nil
isolated:receive(directoryHeader)
isolated:receive(directoryFrames[1])
local oldTick = tick
tick = tick + 241
isolated.frames[2].scripts.OnUpdate(isolated.frames[2], 0.25)
for index = 2, #directoryFrames do isolated:receive(directoryFrames[index]) end
assert(isolated.env.VirtuousAddonDB.guildShared == nil, "Timed-out transfers cannot finish later")
tick = oldTick
network = {} -- Discard the isolated client's discovery request.

-- Identical content at a newer revision only updates metadata.
history = {}
publisher.env.VirtuousDesktopInbox = inbox(45, "Team A")
publisher.addon:ConsumeDesktopInbox()
pump(310)
local dataFrames = 0
for _, packet in ipairs(history) do if packet[2]:match("^D:") then dataFrames = dataFrames + 1 end end
assert(dataFrames == 0, "Unchanged content does not transfer again after a fresh desktop sync")
assert(viewer.env.VirtuousAddonDB.guildShared.teams["Team A"].revision == stamp(45):gsub("[%-%:TZ]", ""))

-- A different team can be added without losing the existing team's snapshot.
local other = client("Other")
other:login(inbox(360, "Team B", "Second team"))
pump(45)
raids = viewer.addon:VisibleRaids()
assert(#raids == 2, "Team B must not erase Team A")

-- Removing the last raid in a team's newer complete snapshot clears that team.
local cancelled = inbox(410, "Team A", "Cancelled", {})
cancelled.raids = {}
publisher.env.VirtuousDesktopInbox = cancelled
publisher.addon:ConsumeDesktopInbox()
pump(310)
raids = viewer.addon:VisibleRaids()
assert(#raids == 1 and raids[1].teamName == "Team B", "Newer empty team snapshots remove cancelled raids")
assert(#viewer.addon:VisibleDiscordRoster() == 0, "Newer empty directories clear stale Discord links")
local latest = viewer.env.VirtuousAddonDB.guildShared
viewer:receive(directoryHeader)
for _, packet in ipairs(directoryFrames) do viewer:receive(packet) end
assert(latest == viewer.env.VirtuousAddonDB.guildShared and #viewer.addon:VisibleDiscordRoster() == 0, "An old version/hash cannot replace newer data")

-- Addon-only clients relay cached public data; no desktop required at the relay.
publisher.guild, other.guild = "", ""
publisher:event("PLAYER_GUILD_UPDATE"); other:event("PLAYER_GUILD_UPDATE")
local relay = client("Relay")
relay:login()
pump(45)
assert(#relay.addon:VisibleRaids() == 1 and not relay.addon:HasDesktopData())

-- Other channels, non-members, oversize data and malformed headers are ignored.
local before = relay.env.VirtuousAddonDB.guildShared
for _, packet in ipairs({
  { "VIRTUOUS_G1", "Q:0000000000000000", "WHISPER", "Viewer" },
  { "VIRTUOUS_G1", "Q:0000000000000000", "GUILD", "Stranger" },
  { "VIRTUOUS_G1", "H:1:d:20991231235959:0000000000000000:999999", "GUILD", "Viewer" },
  { "VIRTUOUS_G1", string.rep("D", 241), "GUILD", "Viewer" },
  { "VIRTUOUS_G1", "D:1:1:1:loadstring('bad')", "GUILD", "Viewer" },
}) do relay:receive(packet) end
assert(before == relay.env.VirtuousAddonDB.guildShared)

-- Leaving immediately disables sharing and every action, with no guild-alt bypass.
local oldScope = relay.addon:GuildScope()
relay.guild = "Another Guild"
relay:event("PLAYER_GUILD_UPDATE")
assert(not relay.addon:IsGuildMember() and relay.env.VirtuousAddonDB.guildShared == nil)
assert(#relay.addon:VisibleRaids() == 0 and #relay.addon:VisibleDiscordRoster() == 0)
assert(not relay.addon:QueueEvent("ticket.absence.create", {}))
local oldCount = #history
pump(5)
for index = oldCount + 1, #history do assert(history[index][4] ~= "Relay-EasternPlaguelands") end
local alt = client("Alt", publisher.env.VirtuousAddonDB, "Another Guild")
alt:login(inbox(0, "Team A"))
assert(alt.windows == 0 and alt.env.VirtuousDesktopInbox ~= nil, "Non-guild alt cannot open or import account-wide data")
assert(not alt.addon:QueueMaterialTicket("Item", "Reason", "", ""))
assert(#alt.addon:VisibleRaids() == 0)
assert(oldScope ~= nil)

-- Forever can leave both realm APIs empty. Membership and tab creation must
-- still work; scope uses the current guild club or the player's server GUID.
local realmLess = client("Alt")
realmLess.env.GetNormalizedRealmName = function() return "" end
realmLess.env.GetRealmName = function() return "" end
realmLess.env.GetGuildInfo = function() return "Virtuous", "Raider", 4, "" end
realmLess.env.UnitGUID = function() return "Player-6941-0064F93B" end
realmLess:login(inbox(0, "Team Scope"))
assert(realmLess.addon:IsGuildMember() and realmLess.windows > 0, "A blank realm cannot hide guild tabs")
assert(realmLess.addon:GuildScope() == "virtuous@server-6941")
assert(realmLess.addon:HasDesktopData())
realmLess.env.C_Club = { GetGuildClubId = function() return 12345 end, GetClubInfo = function() return { name = "Virtuous" } end }
realmLess.env.GetGuildInfo = function() return nil end
realmLess:event("PLAYER_GUILD_UPDATE")
assert(realmLess.addon:IsGuildMember() and realmLess.addon:GuildScope() == "virtuous@club-12345", "Current guild club can supply delayed unit guild info")
local scopeDB = realmLess.env.VirtuousAddonDB
assert(realmLess.addon:HasDesktopData() and scopeDB.desktopGuildScope == "virtuous@club-12345", "A delayed club ID must retain the matching desktop inbox")
assert(scopeDB.officerTools.authorized and scopeDB.tickets[1].id == "PRIVATE_TICKET")
assert(#realmLess.addon:VisibleDiscordRoster() == 81 and realmLess.addon:VisibleRaids()[1].mySignup.status == "PRIVATE_SIGNUP")
assert(scopeDB.desktopPublic.scope == "virtuous@club-12345", "Rebind public data to the current wire scope")
assert(scopeDB.desktopPublic.officerTools == nil and scopeDB.desktopPublic.tickets == nil and scopeDB.desktopPublic.characters == nil, "Scope migration never publishes private capabilities")

realmLess.env.C_Club.GetGuildClubId = function() return nil end
realmLess.env.GetGuildInfo = function() return "Virtuous", "Raider", 4, "" end
realmLess:event("PLAYER_GUILD_UPDATE")
assert(realmLess.addon:HasDesktopData() and scopeDB.desktopGuildScope == "virtuous@server-6941", "Known same-guild identity survives temporary club API loss")
assert(scopeDB.desktopGuildIdentity.club == "12345" and scopeDB.desktopPublic.scope == scopeDB.desktopGuildScope)
realmLess.env.GetRealmName = function() return "Eastern Plaguelands" end
realmLess:event("GUILD_ROSTER_UPDATE")
assert(realmLess.addon:HasDesktopData() and scopeDB.desktopGuildScope == "virtuous@easternplaguelands", "A delayed realm name preserves the same server's desktop data")
realmLess.env.GetRealmName = function() return "" end
realmLess.env.C_Club.GetGuildClubId = function() return 12345 end
realmLess:event("PLAYER_GUILD_UPDATE")
assert(realmLess.addon:HasDesktopData() and scopeDB.desktopGuildScope == "virtuous@club-12345")
scopeDB.professionDirectoryGuildScope = scopeDB.desktopGuildScope
scopeDB.professionDirectoryGuildIdentity = scopeDB.desktopGuildIdentity
assert(realmLess.addon:HasProfessionDirectory(), "Profession data follows its imported guild identity")

realmLess.env.C_Club.GetGuildClubId = function() return 67890 end
realmLess:event("PLAYER_GUILD_UPDATE")
assert(not realmLess.addon:HasDesktopData() and scopeDB.desktopGuildScope == "virtuous@club-12345", "Matching server ID must not bridge different known guild clubs")
assert(not realmLess.addon:HasProfessionDirectory(), "Cached professions cannot appear in another guild club")
realmLess.env.C_Club.GetGuildClubId = function() return 12345 end
realmLess.env.UnitGUID = function() return "Player-9999-0064F93B" end
realmLess:event("PLAYER_GUILD_UPDATE")
assert(not realmLess.addon:HasDesktopData(), "Matching club ID must not bridge different known servers")
assert(not realmLess.addon:HasProfessionDirectory(), "Cached professions cannot cross servers")
realmLess.env.UnitGUID = function() return "Player-6941-0064F93B" end
realmLess:event("PLAYER_GUILD_UPDATE")
assert(realmLess.addon:HasDesktopData())
assert(realmLess.addon:HasProfessionDirectory())
realmLess.env.C_Club.GetClubInfo = function() return { name = "Another Guild" } end
realmLess.env.GetGuildInfo = function() return nil end
realmLess:event("PLAYER_GUILD_UPDATE")
assert(not realmLess.addon:IsGuildMember() and not realmLess.addon:HasDesktopData(), "A different current guild club cannot grant access")

-- Upgrade an existing 0.9.4 realmless cache: it has no identity metadata yet.
local legacy = client("Alt", { lastSyncAt = stamp(), desktopGuildScope = "virtuous@server-6941", discordRoster = { { wowName = "Alt", discordName = "Cached member" } }, officerTools = { authorized = true, entries = {} } })
legacy.env.GetNormalizedRealmName = function() return "" end
legacy.env.GetRealmName = function() return "" end
legacy.env.GetGuildInfo = function() return "Virtuous", "Raider", 4, "" end
legacy.env.UnitGUID = function() return "Player-6941-0064F93B" end
legacy.env.C_Club = { GetGuildClubId = function() return 12345 end }
legacy:login()
assert(legacy.addon:HasDesktopData() and legacy.env.VirtuousAddonDB.desktopGuildScope == "virtuous@club-12345", "Upgrade must recover a matching legacy server scope when the club is already ready")
assert(legacy.addon:VisibleDiscordRoster()[1].discordName == "Cached member" and legacy.env.VirtuousAddonDB.officerTools.authorized)
legacy.env.UnitGUID = function() return "Player-9999-0064F93B" end
legacy.env.C_Club.GetGuildClubId = function() return nil end
legacy:event("PLAYER_GUILD_UPDATE")
assert(not legacy.addon:HasDesktopData(), "A legacy desktop cache cannot follow another server")
-- Owner-link revocation must bootstrap independently when the legacy display
-- directory is unchanged and the recipient missed the original announcement.
clients, network, history = {}, {}, {}
local ownerPublisher, ownerViewer = client("Publisher"), client("Viewer")
ownerPublisher:login(inbox(-60, "Owner Team", nil, { { wowName = "Publisher", discordName = "Guild Display", ownerCharacter = "Publisher" } }))
ownerViewer:login(); pump(45)
assert(#ownerViewer.addon:VisibleCharacterLinks() == 1)
local oldOwnerPackets = history
clients, history = { ownerPublisher }, {}
ownerPublisher.env.VirtuousDesktopInbox = inbox(-30, "Owner Team", nil, { { wowName = "Publisher", discordName = "Guild Display" } })
ownerPublisher.addon:ConsumeDesktopInbox(); pump(45)
clients = { ownerPublisher, ownerViewer }
ownerViewer.addon:ResetGuildSharing(); ownerViewer.addon:StartGuildSharing(); pump(90)
assert(#ownerViewer.addon:VisibleCharacterLinks() == 0, "Independent character-link discovery imports a newer empty replacement")
for _, packet in ipairs(oldOwnerPackets) do ownerViewer:receive(packet) end
pump(5)
assert(#ownerViewer.addon:VisibleCharacterLinks() == 0, "Replayed older owner links cannot resurrect a revoked association")
print("Guild sharing: version/hash negotiation, slow transfers, privacy, team merge, cancellation, relay, character access and owner-link revocation passed")
