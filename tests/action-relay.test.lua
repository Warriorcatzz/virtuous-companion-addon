-- Lua 5.1 integration simulation. Each client owns independent globals and
-- SavedVariables; actions cross the native CHAT_MSG_ADDON event boundary.
local clients, network, history = {}, {}, {}
local tick, epoch = 0, os.time()
local deliveryHook
local names = { "Alice", "Bob", "Courier", "Backup", "Receiver", "Outsider" }
local PREFIX, SCOPE = "VIRTUOUS_A1", "virtuous@easternplaguelands"

local function client(name, database, guild)
  local state = { name = name, guild = guild or "Virtuous", frames = {}, notices = {}, refreshes = 0 }
  local env = setmetatable({}, { __index = _G })
  env._G, env.VirtuousAddonDB = env, database
  env.time = function() return epoch + math.floor(tick) end
  env.date, env.GetTime = os.date, function() return tick end
  env.strtrim = function(value) return tostring(value):gsub("^%s+", ""):gsub("%s+$", "") end
  env.UnitName = function() return state.name, "Eastern Plaguelands" end
  env.UnitGUID = function() return "Player-6941-" .. state.name end
  env.UnitFactionGroup = function() return "Alliance" end
  env.GetRealmName = function() return "Eastern Plaguelands" end
  env.GetNormalizedRealmName = function() return "EasternPlaguelands" end
  env.IsInGuild = function() return state.guild ~= "" end
  env.GetGuildInfo = function(unit) assert(unit == "player"); return state.guild, "Raider", 4, "Eastern Plaguelands" end
  env.GetNumGuildMembers = function() return #names end
  env.GetGuildRosterInfo = function(index)
    return names[index] .. "-EasternPlaguelands", "Raider", 4, 60, "Mage", "Stormwind", "", "", true
  end
  env.C_GuildInfo = { GuildRoster = function() end }
  env.InCombatLockdown = function() return state.combat == true end
  env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, message) state.notices[#state.notices + 1] = message end }
  local seed = (#clients + 1) * 971 + 31
  env.math = setmetatable({ random = function(first, last)
    seed = (seed * 48271) % 2147483647
    local value = seed / 2147483647
    if first and last then return first + math.floor(value * (last - first + 1)) end
    if first then return 1 + math.floor(value * first) end
    return value
  end }, { __index = math })
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix)
      assert(prefix == PREFIX or prefix == "VIRTUOUS_G1", "Only the expected guild protocols register")
      return true
    end,
    SendAddonMessage = function(prefix, message, channel, target)
      assert(channel == "GUILD" or channel == "WHISPER", "Only discovery or verified-member whispers are allowed")
      assert(#prefix + #message <= 255, "Every frame respects the addon-message size limit")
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
  for _, filename in ipairs({ "Core.lua", "Bridge.lua", "GuildSharing.lua", "ActionRelay.lua" }) do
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
  function state:login(inbox)
    self.env.VirtuousDesktopInbox = inbox
    self:event("ADDON_LOADED", "VirtuousCompanion")
    self:event("PLAYER_LOGIN")
  end
  function state:receive(packet) self:event("CHAT_MSG_ADDON", packet[1], packet[2], packet[3], packet[4]) end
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

local function copy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for key, entry in pairs(value) do result[copy(key)] = copy(entry) end
  return result
end
local function stamp(offset) return os.date("!%Y-%m-%dT%H:%M:%SZ", epoch + (offset or 0)) end
local function helperDatabase()
  return { lastSyncAt = stamp(), desktopGuildScope = SCOPE,
    relay = { protocol = 1, supported = true, expiresAt = epoch + 86400, scope = SCOPE } }
end

local function restartWorld()
  clients, network, history = {}, {}, {}
  deliveryHook = nil
end
local function db(state) return state.env.VirtuousAddonDB end
local function queue(state, id, action)
  local ok, eventId = state.addon:QueueEvent("raid.signup", { eventId = id or "raid-1", action = action or "signup", raidRole = "" })
  assert(ok, eventId)
  return db(state).outbox[#db(state).outbox]
end
local function receipt(envelope, status)
  return { id = envelope.id, fingerprint = envelope.fingerprint, origin = copy(envelope.origin), status = status or "accepted", message = "" }
end

-- An addon-only member queues an action without pairing. The native sender is
-- the authority for the courier envelope; delivery acknowledgements are only
-- durable local storage and never remove the member's original action.
local alice = client("Alice")
local courier = client("Courier", helperDatabase())
db(courier).tickets = { { id = "PRIVATE_TICKET", messages = { { content = "PRIVATE_TICKET_BODY" } } } }
db(courier).characters = { { id = "PRIVATE_CHARACTER", name = "Courier" } }
db(courier).officerTools = { authorized = true, entries = { { name = "PRIVATE_OFFICER" } } }
alice:login(); courier:login()
assert(not alice.addon:HasDesktopData())
assert(alice.addon:CanRelayEvent("raid.signup") and alice.addon:CanRelayEvent("ticket.absence.create"))
assert(not alice.addon:CanRelayEvent("guild.rank") and not alice.addon:CanRelayEvent("officer.promote"), "Relay never authorizes officer actions")
db(alice).guildShared = { scope = SCOPE, teams = {}, access = { revision = stamp(), rows = { { wowName = "Alice", raidIds = { "raid-1" } } } } }
assert(not alice.addon:QueueRaidSignup({ id = "another-team-raid", guildShared = true }, "signup"), "Another team's raid cannot queue through a helper")
assert(alice.addon:QueueRaidSignup({ id = "raid-1", guildShared = true }, "signup", ""), "The actual signup action works from an addon-only shared raid view")
local own = db(alice).outbox[1]
own.payload.actorDiscordId, own.payload.characterId = "PRIVATE_OWNER_OVERRIDE", "PRIVATE_CHARACTER_OVERRIDE"
own.private = "PRIVATE_OWN_EVENT_FIELD"
local canonical, canonicalWire = alice.addon:ActionRelayEnvelope(own)
assert(canonical and canonical.fingerprint == alice.addon:ActionRelayFingerprint(canonicalWire))
assert(canonical.payload.actorDiscordId == nil and canonical.payload.characterId == nil and canonical.private == nil, "Canonical action envelopes allowlist transferable fields")
for _, mutation in ipairs({
  function(event) event.type = "officer.promote" end,
  function(event) event.createdAt = epoch + math.floor(tick) + 301 end,
  function(event) event.sequence = 2147483648 end,
  function(event) event.character.guid = "Other-6941-Alice" end,
  function(event) event.payload.eventId = string.rep("X", 1001) end,
}) do
  local invalid = copy(own); mutation(invalid)
  assert(alice.addon:ActionRelayEnvelope(invalid) == nil, "Malformed or unbounded actions never become transport payloads")
end
courier.throttle = true
pump(180)
assert(#db(courier).relayOutbox == 1, "A verified guild member's action reaches an available desktop courier")
local forwarded = db(courier).relayOutbox[1]
assert(forwarded.id == own.id and forwarded.type == "raid.signup")
assert(forwarded.origin.name == "Alice" and forwarded.origin.guid == "Player-6941-Alice")
assert(forwarded.payload.eventId == "raid-1" and forwarded.payload.action == "signup")
assert(type(forwarded.fingerprint) == "string" and #forwarded.fingerprint == 16)
assert(#db(alice).outbox == 1, "A courier's durable packet ACK is not server acceptance")
assert(not alice.addon:HasDesktopData() and #db(alice).tickets == 0 and not db(alice).officerTools.authorized, "Relaying never imports another person's private permissions")
local previous = {}
for _, packet in ipairs(history) do
  if previous[packet[4]] then assert(packet.at - previous[packet[4]] >= 0.249, "Public sharing and action relay share a four-message budget") end
  previous[packet[4]] = packet.at
  assert(not packet[2]:find("PRIVATE_", 1, true), "Unknown fields and private cached account data never enter the relay wire")
  if packet[1] == PREFIX and packet[2]:match("^[HD]|") then assert(packet[3] == "WHISPER", "Action bodies are sent only to the selected courier") end
end
pump(180)
assert(#db(courier).relayOutbox == 1 and #db(alice).outbox == 1, "Retries are idempotent while the owner waits for a server receipt")

-- A receipt must refer to the exact queued content and character. Unrelated,
-- stale, retryable and unsolicited receipts cannot delete an action.
local matching = receipt(forwarded)
local wrong = copy(matching); wrong.fingerprint = "0000000000000000"
assert(not alice.addon:ApplyActionRelayReceipt(wrong, "Courier-EasternPlaguelands"))
wrong = copy(matching); wrong.origin.name = "Bob"
assert(not alice.addon:ApplyActionRelayReceipt(wrong, "Courier-EasternPlaguelands"))
assert(not alice.addon:ApplyActionRelayReceipt(matching, "Outsider-EasternPlaguelands"), "Only a courier assigned this exact event may return its receipt")
wrong = copy(matching); wrong.status = "retry"
alice.addon:ApplyActionRelayReceipt(wrong, "Courier-EasternPlaguelands")
assert(#db(alice).outbox == 1, "Retryable responses retain the original action")
db(courier).relayReceipts = { matching }
courier.addon:ActionRelayInboxChanged()
pump(180)
assert(#db(alice).outbox == 0, "The server's exact terminal receipt completes the original member's pending action")
assert(not alice.addon:HasDesktopData() and #db(alice).tickets == 0, "A receipt never grants access to the courier's personal inbox")
local nextOwn = queue(alice, "raid-1", "withdraw")
assert(nextOwn.id ~= own.id)
assert(alice.addon:ApplyActionRelayReceipt(matching, "Courier-EasternPlaguelands"), "An exact completed receipt is acknowledged without repeating its side effects")
assert(#db(alice).outbox == 1, "A late signup receipt cannot delete the following withdrawal")

-- Captured frames cannot become authority merely by changing a name, channel,
-- prefix or scope. The native sender must match the immutable origin.
local captured = {}
for _, packet in ipairs(history) do
  if packet[1] == PREFIX and packet[4] == "Alice-EasternPlaguelands" and packet[2]:match("^[HD]|") then captured[#captured + 1] = copy(packet) end
end
assert(#captured > 1, "The action crossed a real chunked transport")
restartWorld()
local verifier = client("Receiver", helperDatabase()); verifier:login()
for _, sender in ipairs({ "Intruder-EasternPlaguelands", "Alice-AnotherRealm", "Bob-EasternPlaguelands" }) do
  for _, packet in ipairs(captured) do local candidate = copy(packet); candidate[4] = sender; verifier:receive(candidate) end
  assert(#db(verifier).relayOutbox == 0, "Non-members, another realm and an origin/sender mismatch cannot submit captured action packets")
end
for _, packet in ipairs(captured) do
  local candidate = copy(packet); candidate[3] = "GUILD"; verifier:receive(candidate)
  candidate = copy(packet); candidate[1] = "OTHER_PREFIX"; verifier:receive(candidate)
  candidate = copy(packet)
  if candidate[2]:match("^H|") then candidate[2] = candidate[2]:gsub("^H|[^|]+|", "H|0000000000000000|", 1) end
  verifier:receive(candidate)
end
assert(#db(verifier).relayOutbox == 0, "Bulk guild broadcasts and another scope are rejected")
verifier.addon:ReceiveActionRelay(PREFIX, string.rep("X", 256), "WHISPER", "Alice-EasternPlaguelands")
assert(#db(verifier).relayOutbox == 0)
for _, packet in ipairs(captured) do verifier:receive(packet) end
assert(#db(verifier).relayOutbox == 1, "A valid current-guild origin is accepted after malformed traffic")
for _, packet in ipairs(captured) do verifier:receive(packet) end
assert(#db(verifier).relayOutbox == 1, "Replayed chunks cannot duplicate the durable courier action")

-- The transfer is atomic under missing, reordered and duplicate chunks. A
-- lost storage acknowledgement retries safely without losing the source.
restartWorld()
local sender = client("Alice")
local receiver = client("Courier", helperDatabase())
sender:login(); receiver:login()
local payload = { firstDate = "2026-12-10", lastDate = "2026-12-11", reason = string.rep("private reason ", 65) }
assert(sender.addon:QueueEvent("ticket.absence.create", payload))
local streams, lostFinal, lostAck = {}, false, false
deliveryHook = function(packet)
  if packet[1] ~= PREFIX then return { packet } end
  local txid, total = packet[2]:match("^H|[^|]+|[er]|([^|]+)|[^|]+|(%d+)|")
  if txid then streams[txid] = streams[txid] or { total = tonumber(total), chunks = {} }; return { packet } end
  local id, part = packet[2]:match("^D|([^|]+)|(%d+)|")
  if id and streams[id] and packet[4] == "Alice-EasternPlaguelands" then
    part = tonumber(part)
    local stream = streams[id]
    if part == stream.total and not lostFinal then
      lostFinal = true
      assert(#db(receiver).relayOutbox == 0, "An incomplete transfer cannot append even a partial action")
      return {}
    end
    stream.chunks[part] = packet
    if part % 2 == 0 or part == stream.total then
      local result = { packet }
      if stream.chunks[part - 1] then result[#result + 1] = stream.chunks[part - 1] end
      result[#result + 1] = packet
      return result
    end
    return {}
  end
  if packet[2]:match("^K|") and packet[4] == "Courier-EasternPlaguelands" and not lostAck then lostAck = true; return {} end
  return { packet }
end
pump(240)
assert(lostFinal and lostAck, "The fixture actually interrupted both the payload and its storage acknowledgement")
assert(#db(receiver).relayOutbox == 1 and #db(sender).outbox == 1, "Selective retries recover one atomic durable action while retaining the source")
assert(db(receiver).relayOutbox[1].payload.reason == payload.reason, "Reordered chunks preserve the private action text exactly")
for _, packet in ipairs(history) do
  if packet[1] == PREFIX and packet[3] == "GUILD" then assert(not packet[2]:find("private reason", 1, true), "Discovery never broadcasts private ticket text") end
end
deliveryHook = nil

-- Relay traffic pauses in combat and stops immediately on the character's
-- guild departure, even though its account still contains desktop data.
restartWorld()
local fighter = client("Alice")
local helper = client("Courier", helperDatabase())
fighter.combat, helper.combat = true, true
fighter:login(); helper:login(); queue(fighter, "raid-combat")
pump(30)
for _, packet in ipairs(history) do assert(packet[1] ~= PREFIX, "Action relay does no network work during combat") end
assert(#db(helper).relayOutbox == 0 and #db(fighter).outbox == 1)
fighter.combat, helper.combat = false, false
pump(180)
assert(#db(helper).relayOutbox == 1, "The pending action resumes after combat")
helper.guild = "Another Guild"; helper:event("PLAYER_GUILD_UPDATE")
fighter.guild = "Another Guild"; fighter:event("PLAYER_GUILD_UPDATE")
local count = #history
pump(45)
for index = count + 1, #history do assert(history[index][1] ~= PREFIX, "Membership loss cancels discovery and transfers") end
assert(not fighter.addon:CanRelayEvent("raid.signup"))
assert(not fighter.addon:QueueEvent("raid.signup", { eventId = "raid-blocked", action = "signup" }))

restartWorld()
local waiting = client("Alice")
local expiredDB = helperDatabase(); expiredDB.relay.expiresAt = epoch + math.floor(tick) - 1
local expired = client("Courier", expiredDB)
waiting:login(); expired:login(); queue(waiting, "raid-expired")
pump(180)
assert(#db(expired).relayOutbox == 0 and #db(waiting).outbox == 1, "An expired desktop capability cannot witness new actions")

-- Account-wide SavedVariables can contain an action belonging to another
-- character. Only the currently logged-in origin may ask a guild witness.
restartWorld()
local oldQueue = { outbox = { copy(own) } }
local alt = client("Bob", oldQueue)
local altHelper = client("Courier", helperDatabase())
alt:login(); altHelper:login(); pump(180)
assert(#db(altHelper).relayOutbox == 0 and #db(alt).outbox == 1, "A different guild alt cannot attest the original character's action")
alt.name = "Alice"; alt:event("PLAYER_ENTERING_WORLD"); pump(180)
assert(#db(altHelper).relayOutbox == 1, "The preserved action resumes when its originating character returns")

restartWorld()
local materials = client("Alice")
local materialHelper = client("Courier", helperDatabase())
materials:login(); materialHelper:login()
assert(materials.addon:QueueMaterialTicket("Copper", "New helm", "", ""), "An addon-only member can submit the actual material form without their own desktop character directory")
pump(180)
assert(#db(materialHelper).relayOutbox == 1 and db(materialHelper).relayOutbox[1].type == "ticket.material.create")
assert(db(materialHelper).relayOutbox[1].payload.characterId == nil, "The guild service resolves registered ownership rather than receiving an arbitrary character ID")

-- Ignore corrupt persisted relay entries on load and keep valid durable work.
restartWorld()
local damagedDB = helperDatabase()
damagedDB.relayOutbox = { false, {}, 1, copy(forwarded) }
damagedDB.relayReceipts = { false, {}, 1 }
local damaged = client("Courier", damagedDB)
local healthy, errorMessage = pcall(function() damaged:login(); pump(10) end)
assert(healthy, "Malformed SavedVariables must not disable the addon: " .. tostring(errorMessage))
assert(#db(damaged).relayOutbox == 1 and db(damaged).relayOutbox[1].fingerprint == forwarded.fingerprint, "Invalid persisted records are isolated without discarding valid queued work")

restartWorld()
local damagedSource = client("Alice", { outbox = { false, {}, 1 } })
healthy, errorMessage = pcall(function() damagedSource:login(); pump(10) end)
assert(healthy, "Malformed original action entries must not stop background work: " .. tostring(errorMessage))

-- Forever fills club IDs late. A compatible change from realm scope to the
-- same guild's club must preserve the capability and both durable queues.
restartWorld()
local late = client("Alice")
local lateHelper = client("Courier")
local function helperInbox()
  return { protocol = 1, generatedAt = stamp(math.floor(tick)), tickets = {}, raids = {}, characters = {},
    acknowledgedEventIds = {}, relay = { protocol = 1, supported = true, expiresAt = epoch + math.floor(tick) + 3600 } }
end
late:login(); lateHelper:login(helperInbox())
queue(late, "raid-late-club")
db(lateHelper).relayOutbox = { copy(forwarded) }
local club = 12345
local clubs = { GetGuildClubId = function() return club end, GetClubInfo = function() return { name = "Virtuous" } end }
late.env.C_Club, lateHelper.env.C_Club = clubs, clubs
late:event("PLAYER_GUILD_UPDATE"); lateHelper:event("PLAYER_GUILD_UPDATE")
assert(lateHelper.addon:HasDesktopData(), "The previous desktop inbox still belongs to the same live guild")
assert(db(lateHelper).relay and db(lateHelper).relay.scope == "virtuous@club-12345", "A compatible late guild club rebinds the current desktop capability")
assert(#db(lateHelper).relayOutbox == 1, "A late club ID cannot discard already witnessed durable work")
pump(180)
assert(#db(lateHelper).relayOutbox == 2, "An action queued before guild identifiers settled still reaches the same guild witness")

local oldKnownClub = queue(late, "raid-prior-club")
db(late).outbox = { oldKnownClub }
club = 67890
late:event("PLAYER_GUILD_UPDATE"); lateHelper:event("PLAYER_GUILD_UPDATE")
assert(not lateHelper.addon:HasDesktopData() and db(lateHelper).relay == nil, "Known different guild clubs cannot share a capability")
local otherGuildHelper = client("Backup"); otherGuildHelper.env.C_Club = clubs; otherGuildHelper:login(helperInbox())
pump(180)
assert(#db(otherGuildHelper).relayOutbox == 0 and #db(late).outbox == 1, "An action tied to a known prior guild cannot cross into another guild club")

-- An offline origin and lost receipt acknowledgements must not monopolize a
-- courier. A new receipt transfer still completes after the original action
-- has already been removed, and later members can discover the helper.
restartWorld()
local absent = client("Alice")
local patient = client("Courier", helperDatabase())
absent:login(); patient:login(); queue(absent, "raid-before-offline"); pump(90)
assert(#db(patient).relayOutbox == 1)
local offlineReceipt = receipt(db(patient).relayOutbox[1])
clients = { patient } -- The character logs out; its SavedVariables survive.
db(patient).relayReceipts = { offlineReceipt }; patient.addon:ActionRelayInboxChanged()
pump(360)
local newcomer = client("Bob"); newcomer:login(); queue(newcomer, "raid-newcomer"); pump(180)
assert(#db(patient).relayOutbox == 1 and db(patient).relayOutbox[1].origin.name == "Bob", "An offline recipient cannot starve helper discovery and another member's action")
clients[#clients + 1] = absent
local loseUntil, lostReceiptAcks, receiptTransfers = tick + 160, 0, {}
deliveryHook = function(packet)
  if packet[1] == PREFIX and packet[4] == "Courier-EasternPlaguelands" then
    local id = packet[2]:match("^H|[^|]+|r|([^|]+)|")
    if id then receiptTransfers[id] = true end
  elseif packet[1] == PREFIX and packet[4] == "Alice-EasternPlaguelands" and packet[2]:match("^K|") and tick < loseUntil then
    lostReceiptAcks = lostReceiptAcks + 1
    return {}
  end
  return { packet }
end
pump(420)
assert(#db(absent).outbox == 0, "The durable receipt eventually reaches a returning origin")
assert(lostReceiptAcks > 0, "The fixture actually lost accepted-receipt acknowledgements")
local transferCount = 0; for _ in pairs(receiptTransfers) do transferCount = transferCount + 1 end
assert(transferCount >= 2, "Receipt recovery crossed a fresh transfer ID after the original action was already completed")
deliveryHook = nil
queue(absent, "raid-after-receipt-retry"); pump(180)
assert(#db(patient).relayOutbox == 2, "Duplicate terminal receipts never block a later original action")
local previousSend = {}
for _, packet in ipairs(history) do
  if previousSend[packet[4]] then assert(packet.at - previousSend[packet[4]] >= 0.249, "Long-lived retries preserve the global four-message budget") end
  previousSend[packet[4]] = packet.at
end

print("Action relay: addon-only queueing, guild witnesses, chunk recovery, exact receipts, privacy and bounded background traffic passed")
