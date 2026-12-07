-- Lua 5.1 integration simulation. Every client owns its globals, addon state and
-- SavedVariables; packets cross the real CHAT_MSG_ADDON event boundary.
local clients, network, history = {}, {}, {}
local deliveryHook
local tick, epoch = 0, os.time()
local names = { "Alice", "Bob", "Charlie", "Relay", "Receiver", "Observer", "Delta", "Echo" }
local PREFIX = "VIRTUOUS_P1"

local function client(name, database, guild)
  local state = { name = name, guild = guild or "Virtuous", frames = {}, refreshes = 0 }
  local env = setmetatable({}, { __index = _G })
  env._G, env.VirtuousAddonDB = env, database
  env.time = function() return epoch + math.floor(tick) end
  env.date, env.GetTime = os.date, function() return tick end
  env.strtrim = function(value) return value:gsub("^%s+", ""):gsub("%s+$", "") end
  env.UnitName = function() return state.name, "Eastern Plaguelands" end
  env.UnitGUID = function() return "Player-6941-" .. state.name end
  env.GetRealmName = function() return "Eastern Plaguelands" end
  env.GetNormalizedRealmName = function() return "EasternPlaguelands" end
  env.GetBuildInfo = function() return "1.60.1", "71139", "Nov 25 2026", 160001 end
  env.IsInGuild = function() return state.guild ~= "" end
  env.GetGuildInfo = function(unit) assert(unit == "player"); return state.guild, "Raider", 4, "Eastern Plaguelands" end
  env.GetNumGuildMembers = function() return #names end
  env.GetGuildRosterInfo = function(index)
    return names[index] .. "-EasternPlaguelands", "Raider", 4, 60, "Mage", "Stormwind", "", "", true
  end
  env.C_GuildInfo = { GuildRoster = function() end }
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
  for _, filename in ipairs({ "Core.lua", "Bridge.lua", "GuildSharing.lua", "ProfessionSharingData.lua", "ProfessionSharing.lua" }) do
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

local function targetName(value) return tostring(value or ""):match("^[^-]+") or "" end
local function pump(seconds)
  for _ = 1, seconds * 20 do
    tick = tick + 0.05
    for _, state in ipairs(clients) do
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

-- Complementary knowledge converges in both directions, including a third
-- addon-only client, without granting desktop actions or mutating own scans.
local alice = client("Alice", database("Alice", scan("Alice", { 101, 999 }, -100)))
local bob = client("Bob", database("Bob", scan("Bob", { 202 }, -80)))
local viewer = client("Charlie")
alice.env.VirtuousAddonDB.tickets = { { id = "PRIVATE_TICKET", messages = { { content = "PRIVATE_REPLY" } } } }
alice.env.VirtuousAddonDB.cursor = "PRIVATE_CURSOR"
alice.env.VirtuousAddonDB.characters = { { id = "PRIVATE_CHARACTER", name = "PRIVATE_NAME" } }
alice.env.VirtuousAddonDB.officerTools = { authorized = true, entries = { { name = "PRIVATE_OFFICER" } } }
alice:login(); bob:login(); viewer:login()
alice.throttle = true
pump(480)
for _, state in ipairs({ alice, bob, viewer }) do
  assert(knows(state, 101, "Alice") and knows(state, 202, "Bob"), "Complementary recipe/crafter knowledge converges in both directions")
end
assert(not viewer.addon:HasDesktopData() and #viewer.env.VirtuousAddonDB.outbox == 0)
assert(next(viewer.env.VirtuousAddonDB.professionScans) == nil, "Relayed scans must never become the receiver's uploadable own scans")
assert(not viewer.addon:QueueAbsenceTicket("2026-12-01", "2026-12-02", "Away"))
local previousSend = {}
for _, packet in ipairs(history) do
  assert(not packet[2]:find("PRIVATE_", 1, true), "Account, ticket and officer fields never enter peer messages")
  if previousSend[packet[4]] then assert(packet.at - previousSend[packet[4]] >= 0.249, "Old and new sharing protocols jointly send at most four frames per second") end
  previousSend[packet[4]] = packet.at
end
local dataBefore = 0
for _, packet in ipairs(history) do if packet[1] == PREFIX and packet[2]:match("^D|") then dataBefore = dataBefore + 1 end end
assert(dataBefore > 0, "The scenario transfers real chunked recipe data")
pump(360)
local dataAfter = 0
for _, packet in ipairs(history) do if packet[1] == PREFIX and packet[2]:match("^D|") then dataAfter = dataAfter + 1 end end
assert(dataAfter == dataBefore, "Unchanged clients compare hashes without resending recipe payloads")

-- Test conflict semantics with independent caches, without relying on network
-- discovery timing. The payload is always produced by the real source builder.
clients, network = {}, {}
local receiver = client("Receiver"); receiver:login()
local source = client("Alice", database("Alice", scan("Alice", { 101, 999 }, -100))); source:login()
local old = copyRecords(source)
accept(receiver, old, "Alice")
source.env.VirtuousAddonDB.professionScans["Player-6941-Alice"]["202"] = scan("Alice", { 102 }, -50, { 101, 102 })
source.addon:ProfessionSharingChanged()
local partial = copyRecords(source)
accept(receiver, partial, "Alice")
assert(not knows(receiver, 101, "Alice") and knows(receiver, 102, "Alice"), "A partial scan applies checked positives and negatives")
assert(knows(receiver, 999, "Alice"), "A partial scan preserves knowledge outside its checked coverage")
source.env.VirtuousAddonDB.professionScans["Player-6941-Alice"]["202"] = scan("Alice", { 103 }, -20)
source.addon:ProfessionSharingChanged()
local complete = copyRecords(source)
accept(receiver, complete, "Alice")
assert(knows(receiver, 103, "Alice") and not knows(receiver, 999, "Alice") and not knows(receiver, 102, "Alice"), "A newer complete scan replaces older knowledge")
source.env.VirtuousAddonDB.professionScans["Player-6941-Alice"]["202"] = scan("Alice", {}, 0, nil, true)
source.addon:ProfessionSharingChanged()
accept(receiver, copyRecords(source), "Alice")
accept(receiver, old, "Alice"); accept(receiver, partial, "Alice"); accept(receiver, complete, "Alice")
assert(not knows(receiver, 101, "Alice") and not knows(receiver, 102, "Alice") and not knows(receiver, 103, "Alice") and not knows(receiver, 999, "Alice"), "Unlearn watermarks prevent stale relay resurrection")

local first = client("Alice", database("Alice", scan("Alice", { 111 }, 10, { 111, 112 }))); first:login()
local second = client("Alice", database("Alice", scan("Alice", { 112 }, 10, { 111, 112 }))); second:login()
local firstRecords, secondRecords = copyRecords(first), copyRecords(second)
local left, right = client("Delta"), client("Echo"); left:login(); right:login()
accept(left, firstRecords, "Alice"); accept(left, secondRecords, "Alice")
accept(right, secondRecords, "Alice"); accept(right, firstRecords, "Alice")
assert(signature(left) == signature(right), "Equal-time conflicts converge independent of arrival order")

local desktop = client("Observer", {
  lastSyncAt = stamp(0), desktopGuildScope = "virtuous@easternplaguelands",
  professionDirectoryGuildScope = "virtuous@easternplaguelands", professionDirectorySyncedAt = stamp(0),
  professionDirectory = {
    { id = 555, name = "Desktop-only recipe", profession = { id = 202, name = "Engineering" }, crafters = {
      { characterName = "Alice", realm = "Eastern Plaguelands", discordName = "Alice Discord", rank = 300, maxRank = 300, scannedAt = stamp(-100) },
      { characterName = "Bob", realm = "Eastern Plaguelands", discordName = "Bob Discord", rank = 300, maxRank = 300, scannedAt = stamp(-100) },
    } },
  },
})
desktop:login(); prepare(desktop)
assert(knows(desktop, 555, "Alice") and knows(desktop, 555, "Bob"))
local fresher = client("Alice", database("Alice", scan("Alice", { 666 }, 20, { 555, 666 }))); fresher:login()
accept(desktop, copyRecords(fresher), "Alice")
assert(not knows(desktop, 555, "Alice") and knows(desktop, 555, "Bob") and knows(desktop, 666, "Alice"), "New peer negatives override stale desktop positives only for the observed crafter")
assert(#desktop.env.VirtuousAddonDB.professionDirectory[1].crafters == 2, "Peer merges do not mutate the downloaded directory")

local fullNameDesktop = client("Observer", {
  lastSyncAt = stamp(0), desktopGuildScope = "virtuous@easternplaguelands",
  professionDirectoryGuildScope = "virtuous@easternplaguelands", professionDirectorySyncedAt = stamp(0),
  professionDirectory = {
    { id = 777, name = "Stale registered name", profession = { id = 202, name = "Engineering" }, crafters = {
      { characterName = "Alice Fullname", realm = "Eastern Plaguelands", discordName = "Alice Discord", rank = 300, maxRank = 300, scannedAt = stamp(-100) },
    } },
  },
})
local shortNameSource = client("Alice", database("Alice", scan("Alice", { 888 }, 30)))
for _, state in ipairs({ fullNameDesktop, shortNameSource }) do
  state.env.GetGuildRosterInfo = function(index)
    return (names[index] == "Alice" and "Alice Fullname" or names[index]) .. "-EasternPlaguelands", "Raider", 4, 60, "Mage", "Stormwind", "", "", true
  end
  state:login()
end
prepare(fullNameDesktop)
accept(fullNameDesktop, copyRecords(shortNameSource), "Alice Fullname")
assert(not knows(fullNameDesktop, 777, "Alice Fullname") and knows(fullNameDesktop, 888, "Alice Fullname"), "Unique current guild aliases join native first names with registered full names")

-- Forever can populate full guild names after the player's first scan. An
-- early short-name export and a later full-name unlearn still describe one
-- character; delivery order must not leave the early craft claim alive.
local lateSource = client("Alice", database("Alice", scan("Alice", { 889 }, 45))); lateSource:login()
local earlyShortRecords = copyRecords(lateSource)
lateSource.env.GetGuildRosterInfo = function(index)
  return (names[index] == "Alice" and "Alice Fullname" or names[index]) .. "-EasternPlaguelands", "Raider", 4, 60, "Mage", "Stormwind", "", "", true
end
lateSource:event("GUILD_ROSTER_UPDATE")
lateSource.env.VirtuousAddonDB.professionScans["Player-6941-Alice"]["202"] = scan("Alice", {}, 50, nil, true)
lateSource.addon:ProfessionSharingChanged()
local lateFullRecords = copyRecords(lateSource)
local lateFirst, earlyFirst = client("Delta"), client("Echo")
for _, state in ipairs({ lateFirst, earlyFirst }) do
  state.env.GetGuildRosterInfo = lateSource.env.GetGuildRosterInfo
  state:login()
end
accept(lateFirst, lateFullRecords, "Alice Fullname"); accept(lateFirst, earlyShortRecords, "Alice Fullname")
accept(earlyFirst, earlyShortRecords, "Alice Fullname"); accept(earlyFirst, lateFullRecords, "Alice Fullname")
for _, state in ipairs({ lateSource, lateFirst, earlyFirst }) do
  assert(not knows(state, 889, "Alice") and not knows(state, 889, "Alice Fullname"), "Late full-name discovery cannot split an earlier positive from a newer unlearn watermark (" .. state.name .. ")")
end

for _, state in ipairs({ desktop, receiver }) do
  local originalInfo, originalCount = state.env.GetGuildRosterInfo, state.env.GetNumGuildMembers
  state.env.GetNumGuildMembers = function() return #names - 1 end
  state.env.GetGuildRosterInfo = function(index) return originalInfo(index + 1) end
  state:event("GUILD_ROSTER_UPDATE")
  assert(not knows(state, 666, "Alice"), "A former guild crafter disappears from a warmed profession view")
  if state == desktop then assert(knows(state, 555, "Bob"), "Removing one guild member preserves other guild crafters") end
  state.env.GetGuildRosterInfo, state.env.GetNumGuildMembers = originalInfo, originalCount
  state:event("GUILD_ROSTER_UPDATE")
end
assert(knows(desktop, 666, "Alice"), "Returning guild members can use their retained observations")
accept(receiver, old, "Alice")
assert(not knows(receiver, 101, "Alice"), "Membership changes do not discard durable unlearn watermarks")

local beforeMalformed = signature(left)
for _, record in ipairs(firstRecords) do
  local work = coroutine.create(function() return left.addon:AcceptProfessionSharingRecord(record.key, record.payload .. "invalid trailing fields", "Alice") end)
  for _ = 1, 1000 do
    local ok, result = coroutine.resume(work)
    assert(ok, result)
    if coroutine.status(work) == "dead" then assert(result == false, "Malformed payloads must be rejected"); break end
  end
  assert(coroutine.status(work) == "dead")
end
for _, packet in ipairs({
  { PREFIX, string.rep("D", 241), "WHISPER", "Alice-EasternPlaguelands" },
  { PREFIX, "Q:0000000000000000", "GUILD", "Stranger-EasternPlaguelands" },
  { PREFIX, "H:1:999999:invalid", "WHISPER", "Alice-EasternPlaguelands" },
  { "ANOTHER_PREFIX", "D:1:1:loadstring('bad')", "WHISPER", "Alice-EasternPlaguelands" },
}) do left:receive(packet) end
assert(signature(left) == beforeMalformed, "Malformed streams and nonmembers cannot change a warmed directory")

local largeIds = {}; for id = 20001, 20500 do largeIds[#largeIds + 1] = id end
local largeDatabase = database("Alice", scan("Alice", largeIds, 40))
largeDatabase.professionScans["Player-6941-Bob"] = { ["202"] = scan("Bob", { 29999 }, 40) }
local bounded = client("Alice", largeDatabase); bounded:login()
assert(not bounded.addon:PrepareProfessionSharingStep(1), "A large source is prepared incrementally rather than in one frame")
assert(next(bounded.addon:GetProfessionSharingRecords()) == nil, "An incomplete source index is not published")
prepare(bounded)
assert(knows(bounded, 20001, "Alice") and knows(bounded, 20500, "Alice"))
assert(not knows(bounded, 29999, "Bob"), "An account-wide scan for a different logged-out character cannot establish guild observations")
local budget = bounded.addon:ProfessionSharingDataStatus()
assert(budget.bytes <= 8 * 1024 * 1024 and budget.observations <= 200000, "Normal preparation respects aggregate cache budgets")

local rich = client("Observer", {
  lastSyncAt = stamp(0), desktopGuildScope = "virtuous@easternplaguelands",
  professionDirectoryGuildScope = "virtuous@easternplaguelands", professionDirectorySyncedAt = stamp(0),
  professionCatalogue = { build = "1.60.1.71139", updatedAt = stamp(-100) },
  professionDirectory = {
    { id = 4567, name = "Rich catalogue recipe", profession = { id = 202, name = "Engineering" }, category = "armor", armorType = "Plate", slot = "Chest", description = "Requires rare engineering materials", crafters = {} },
  },
})
local sparse = client("Receiver", {
  lastSyncAt = stamp(0), desktopGuildScope = "virtuous@easternplaguelands",
  professionDirectoryGuildScope = "virtuous@easternplaguelands", professionDirectorySyncedAt = stamp(0),
  professionCatalogue = { build = "1.60.1.71139", updatedAt = stamp(-200) },
  professionDirectory = {
    { id = 4567, name = "Minimal desktop recipe", profession = { id = 202, name = "Engineering" }, crafters = {} },
  },
})
local nativeMetadata = client("Alice", database("Alice", scan("Alice", { 4567 }, 60)))
rich:login(); sparse:login(); nativeMetadata:login()
local richRecords = copyRecords(rich)
accept(rich, copyRecords(nativeMetadata), "Alice")
accept(sparse, richRecords, "Observer")
for _, state in ipairs({ rich, sparse }) do
  local recipe
  for _, candidate in ipairs(state.addon:VisibleProfessionDirectory()) do if candidate.id == 4567 then recipe = candidate; break end end
  assert(recipe and recipe.name == "Rich catalogue recipe" and recipe.category == "armor" and recipe.armorType == "Plate" and recipe.slot == "Chest" and recipe.description == "Requires rare engineering materials", "Rich catalogue metadata survives newer minimal scans and enriches an existing sparse desktop row")
end
assert(sparse.env.VirtuousAddonDB.professionDirectory[1].armorType == nil, "Metadata enrichment preserves the raw desktop snapshot")

-- Current membership gates warmed caches and traffic immediately; an alt in a
-- different guild cannot access account-wide knowledge or resume an old queue.
clients = { viewer }
viewer.combat = true
local combatStart = #history
pump(20)
for index = combatStart + 1, #history do assert(history[index][1] ~= PREFIX, "Profession transfer work pauses in combat") end
viewer.combat = false
viewer.guild = "Another Guild"
viewer:event("PLAYER_GUILD_UPDATE")
assert(#viewer.addon:VisibleProfessionDirectory() == 0, "Leaving Virtuous hides cached profession data")
local departureStart = #history
pump(20)
for index = departureStart + 1, #history do assert(history[index][4] ~= "Charlie-EasternPlaguelands", "Leaving the guild cancels all queued sends") end
local alt = client("Observer", viewer.env.VirtuousAddonDB, "Another Guild"); alt:login()
assert(#alt.addon:VisibleProfessionDirectory() == 0 and not alt.addon:HasDesktopData())

-- A raid's worth of clients starting together must converge through targeted
-- exchanges and relays rather than broadcasting every recipe to every client.
clients, network, history = {}, {}, {}
names = { "Alice", "Bob" }
for index = 3, 40 do names[index] = "Peer" .. index end
local raid = {
  client("Alice", database("Alice", scan("Alice", { 9001 }, -100))),
  client("Bob", database("Bob", scan("Bob", { 9002 }, -90))),
}
for index = 3, 40 do raid[index] = client(names[index]) end
for _, state in ipairs(raid) do state:login() end
pump(900)
local guildFrames, privateFrames, payloadFrames, lastRaidSend = 0, 0, 0, {}
for _, state in ipairs(raid) do
  assert(knows(state, 9001, "Alice") and knows(state, 9002, "Bob"), "Forty simultaneous clients converge through bounded peer exchanges")
end
for _, packet in ipairs(history) do
  if lastRaidSend[packet[4]] then assert(packet.at - lastRaidSend[packet[4]] >= 0.249, "The shared four-frame budget holds with forty active clients") end
  lastRaidSend[packet[4]] = packet.at
  if packet[1] == PREFIX then
    if packet[3] == "GUILD" then guildFrames = guildFrames + 1 else privateFrames = privateFrames + 1 end
    if packet[2]:match("^D|") then payloadFrames = payloadFrames + 1; assert(packet[3] == "WHISPER", "Recipe chunks are never broadcast to the entire guild") end
  end
end
assert(guildFrames < 40 * 30, "Forty clients do not create an all-to-all discovery storm")
assert(payloadFrames < 2000, "Relays do not repeatedly flood clients with the same small recipe set")

-- Exercise real multi-chunk recovery. Reorder and duplicate two chunks, then
-- lose the final character chunk once; the receiver must request only missing
-- pieces and must not expose partially received crafter knowledge.
clients, network, history = {}, {}, {}
names = { "Alice", "Receiver" }
local manyIds = {}; for id = 10001, 10100 do manyIds[#manyIds + 1] = id end
local lossSource = client("Alice", database("Alice", scan("Alice", manyIds, -10)))
local lossReceiver = client("Receiver")
lossSource:login(); lossReceiver:login()
local transfer, held, reordered, dropped, missingRequested, atomic = nil, nil, false, false, false, false
local droppedKinds, dropKinds = {}, { A = true, B = true, H = true, D = true, K = true }
deliveryHook = function(packet)
  if packet[1] ~= PREFIX then return { packet } end
  local kind = packet[2]:match("^([A-Z])|")
  if dropKinds[kind] and not droppedKinds[kind] then droppedKinds[kind] = true; return {} end
  if packet[2]:match("^N|") and dropped then missingRequested = true end
  if packet[3] ~= "WHISPER" or targetName(packet.target) ~= "Receiver" then return { packet } end
  local sid, id, key, total = packet[2]:match("^H|([^|]+)|([^|]+)|d|([^|]+)|[%da-f]+|(%d+)|%d+$")
  if not transfer and key and key:match("^c:") and tonumber(total) > 2 then transfer = { sid = sid, id = id, total = tonumber(total) } end
  local dataSid, dataId, part = packet[2]:match("^D|([^|]+)|([^|]+)|(%d+)|")
  if not transfer or dataSid ~= transfer.sid or dataId ~= transfer.id then return { packet } end
  part = tonumber(part)
  if not reordered then
    if not held then held = packet; return {} end
    reordered = true
    local old = held; held = nil
    return { packet, old, old }
  end
  if part == transfer.total and not dropped then
    atomic = not knows(lossReceiver, 10001, "Alice")
    dropped = true
    return {}
  end
  return { packet }
end
pump(480)
deliveryHook = nil
assert(reordered and dropped and atomic, "A real partial character record stays invisible during reordered, duplicated and lost chunks")
assert(missingRequested, "A receiver explicitly requests missing chunks")
assert(knows(lossReceiver, 10001, "Alice") and knows(lossReceiver, 10100, "Alice"), "The missing chunk retry completes the record without losing recipes")
for kind in pairs(dropKinds) do assert(droppedKinds[kind], "The simulation must drop a real " .. kind .. " packet") end

clients, network, history = {}, {}, {}
names = { "Alice", "Receiver" }
local guarded = client("Receiver"); guarded:login()
pump(45)
local discovery
for _, packet in ipairs(history) do if packet[1] == PREFIX and packet[2]:match("^S|") then discovery = packet[2]; break end end
assert(discovery)
local validScope, validBuild = discovery:match("^S|([^|]+)|([^|]+)|")
guarded:receive({ PREFIX, "S|0000000000000000|" .. validBuild .. "|ffffffffffffffff", "GUILD", "Alice-EasternPlaguelands" })
guarded:receive({ PREFIX, "S|" .. validScope .. "|99999|ffffffffffffffff", "GUILD", "Alice-EasternPlaguelands" })
pump(10)
for _, packet in ipairs(history) do assert(packet[1] ~= PREFIX or not packet[2]:match("^O|"), "Different guild scopes and client builds do not negotiate a transfer") end

local corruptionIds = {}; for id = 30001, 30020 do corruptionIds[#corruptionIds + 1] = id end
local corruptSource = client("Alice", database("Alice", scan("Alice", corruptionIds, -10))); corruptSource:login()
local corruptTransfer, corruptDuplicate, corruptAtomic = nil, false, false
deliveryHook = function(packet)
  if packet[1] ~= PREFIX or packet[3] ~= "WHISPER" or targetName(packet.target) ~= "Receiver" then return { packet } end
  local sid, id, key, total = packet[2]:match("^H|([^|]+)|([^|]+)|d|([^|]+)|[%da-f]+|(%d+)|%d+$")
  if not corruptTransfer and key and key:match("^c:") and tonumber(total) > 1 then corruptTransfer = { sid = sid, id = id } end
  local dataSid, dataId = packet[2]:match("^D|([^|]+)|([^|]+)|%d+|")
  if corruptTransfer and dataSid == corruptTransfer.sid and dataId == corruptTransfer.id and not corruptDuplicate then
    corruptDuplicate = true
    corruptAtomic = not knows(guarded, 30001, "Alice")
    local last = packet[2]:sub(-1)
    local broken = { packet[1], packet[2]:sub(1, -2) .. (last == "!" and "?" or "!"), packet[3], packet[4], target = packet.target, at = packet.at }
    return { packet, broken }
  end
  return { packet }
end
pump(480)
deliveryHook = nil
assert(corruptDuplicate and corruptAtomic, "Conflicting duplicate chunks cannot expose an incomplete record")
assert(knows(guarded, 30001, "Alice") and knows(guarded, 30020, "Alice"), "A damaged stream recovers in a later bounded exchange")
print(string.format("Profession sharing: all semantics passed; 40-client simulation used %d discovery/offer, %d private and %d data frames over 15 minutes", guildFrames, privateFrames, payloadFrames))
