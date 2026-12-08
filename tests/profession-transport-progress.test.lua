-- Exercise the real transport independently from native scanning and data
-- projection, so continuous observations and simultaneous offers are explicit.
local clock, clients, network, history, beforeDelivery = 0, {}, {}, {}, nil
local PREFIX = "VIRTUOUS_P1"
local function fingerprint(value)
  local a, b, rolling = 1, 0, 5381
  for i = 1, #value do
    local byte = value:byte(i)
    a = (a + byte) % 65521; b = (b + a) % 65521
    rolling = (rolling * 33 + byte) % 4294967296
  end
  return string.format("%08x%08x", b * 65536 + a, rolling)
end
local function envelope(payload)
  return { payload = payload, hash = fingerprint(payload), revision = 1700000000 }
end
local function reset() clock, clients, network, history, beforeDelivery = 0, {}, {}, {}, nil end
local function client(name, records, legacyOffers)
  local state = { name = name, records = records or {}, generation = 0, revision = 0, frames = {}, sentAt = -100, legacyOffersIgnored = 0 }
  local env = setmetatable({}, { __index = _G })
  env.VirtuousAddonDB = {}
  env.GetTime, env.time = function() return clock end, function() return 1700000000 + math.floor(clock) end
  env.UnitName, env.GetBuildInfo = function() return name end, function() return "1.60.1", "71309" end
  -- Identical jitter deliberately makes the two clients offer in one frame.
  env.math = setmetatable({ random = function() return 0 end }, { __index = math })
  env.C_ChatInfo = { RegisterAddonMessagePrefix = function() return true end }
  env.CreateFrame = function()
    local frame = { scripts = {} }
    function frame:RegisterEvent() end
    function frame:SetScript(event, callback) self.scripts[event] = callback end
    state.frames[#state.frames + 1] = frame
    return frame
  end
  local addon = {}
  function addon:GuildScope() return "Virtuous:server6941" end
  function addon:ProfessionSharingWireScope() return self:GuildScope() end
  function addon:GuildIdentity() return { club = 215699082 } end
  function addon:GuildPeerIdentity(sender)
    if sender == "Alice" or sender == "Bob" then return sender:lower() end
  end
  function addon:GuildPeerOnline(sender)
    return self:GuildPeerIdentity(sender) ~= nil and not (state.offlinePeers or {})[sender]
  end
  function addon:TryGuildAddonSend(prefix, message, channel, target)
    assert(prefix == PREFIX and #prefix + #message <= 255)
    if clock - state.sentAt < 0.25 - 0.00001 then return false end
    state.sentAt = clock
    if legacyOffers and message:match("^O|") then state.legacyWaiting = true end
    local packet = { message = message, channel = channel, target = target, sender = name, at = clock }
    network[#network + 1], history[#history + 1] = packet, packet
    return true
  end
  function addon:PrepareProfessionSharingStep() return true end
  function addon:GetProfessionSharingRecords() return state.records end
  function addon:GetProfessionSharingGeneration() return state.generation end
  function addon:GetProfessionSharingLocalRevision() return state.revision end
  function addon:AcceptProfessionSharingRecord(key, payload)
    local previous = state.records[key]
    local changed = not previous or previous.payload ~= payload
    if changed then state.records[key] = envelope(payload); state.generation = state.generation + 1 end
    return true, changed
  end
  function addon:Refresh() end
  setfenv(assert(loadfile("ProfessionSharing.lua")), env)("VirtuousCompanion", addon)
  if legacyOffers then
    -- Published 0.13.1 unconditionally ignores an O while waiting after its
    -- own O. Retain that wire behavior without shipping a historical addon.
    local receive = addon.ReceiveProfessionMessage
    function addon:ReceiveProfessionMessage(prefix, message, channel, sender)
      if state.legacyWaiting and channel == "GUILD" and message:match("^O|") then
        state.legacyOffersIgnored = state.legacyOffersIgnored + 1
        return
      end
      if message:match("^A|") then state.legacyWaiting = false end
      return receive(self, prefix, message, channel, sender)
    end
  end
  state.addon, state.env = addon, env
  clients[#clients + 1] = state
  addon:StartProfessionSharing()
  return state
end
local function pump(seconds, onTick)
  for _ = 1, seconds * 20 do
    clock = clock + 0.05
    if onTick then onTick() end
    for _, state in ipairs(clients) do
      for _, frame in ipairs(state.frames) do frame.scripts.OnUpdate(frame, 0.05) end
    end
    local packets = network; network = {}
    for _, packet in ipairs(packets) do
      if not beforeDelivery or beforeDelivery(packet) ~= false then
        for _, state in ipairs(clients) do
          if packet.channel == "GUILD" or packet.target == state.name then
            state.addon:ReceiveProfessionMessage(PREFIX, packet.message, packet.channel, packet.sender)
          end
        end
      end
    end
  end
end

-- Every incoming record advances generation. An index must still finish,
-- rather than resetting its 64-bucket finalization on every observation.
local churn = client("Alice", { ["r:202:100"] = envelope("recipe candidate") })
pump(45, function() churn.generation = churn.generation + 1 end)
assert(#history > 0, "An index becomes discoverable while the live generation changes every frame")

reset()
local alice = client("Alice", { ["r:202:101"] = envelope("Alice recipe") })
local bob = client("Bob", { ["r:202:102"] = envelope("Bob recipe") })
pump(45)
assert(alice.records["r:202:102"] and bob.records["r:202:101"], "Simultaneous reciprocal offers elect an initiator and exchange data promptly")
local firstOffers = {}
for _, packet in ipairs(history) do
  if packet.message:match("^O|") and not firstOffers[packet.sender] then firstOffers[packet.sender] = packet.at end
end
assert(firstOffers.Alice and firstOffers.Alice == firstOffers.Bob, "The test exercises offers sent before either peer receives the other")

-- Either identity may be the sole updated player. An older peer always waits
-- after simultaneous offers, so the new peer must initiate in both cases.
for _, oldName in ipairs({ "Alice", "Bob" }) do
  reset()
  alice = client("Alice", { ["r:202:105"] = envelope("Alice mixed recipe") }, oldName == "Alice")
  bob = client("Bob", { ["r:202:106"] = envelope("Bob mixed recipe") }, oldName == "Bob")
  pump(45)
  assert(alice.records["r:202:106"] and bob.records["r:202:105"], "A sole updated client exchanges both directions with a waiting 0.13.1 peer")
  assert((oldName == "Alice" and alice or bob).legacyOffersIgnored > 0, "The mixed-version test reaches the older peer's reciprocal-offer wait")
end

reset()
alice = client("Alice", { ["r:202:103"] = envelope("old snapshot") })
bob = client("Bob")
local changed = false
beforeDelivery = function(packet)
  -- Keep this case independent from the simultaneous-offer regression.
  if packet.sender == "Bob" and packet.message:match("^[ST]|") then return false end
  if not changed and packet.message:match("^O|") and packet.target == nil then
    changed = true
    alice.records["r:202:103"] = envelope("new native observation")
    alice.generation, alice.revision = alice.generation + 1, alice.revision + 1
  end
end
pump(60)
assert(changed and bob.records["r:202:103"] and bob.records["r:202:103"].payload == "new native observation",
  "A session using an old index renews when a newly indexed local observation is available")

-- Large legacy envelope hashing yields within the same frame budget used by
-- small-record indexing. Diagnostics retain fixed fields, never packet logs.
reset()
alice = client("Alice", { ["r:202:104"] = envelope("1:x1:y" .. string.rep("z", 130000)) })
local profileAt, profileCalls, maximumCalls, profileTime = nil, 0, 0, 0
alice.env.debugprofilestop = function()
  if profileAt ~= clock then profileAt, profileCalls = clock, 0 end
  profileCalls = profileCalls + 1
  maximumCalls = math.max(maximumCalls, profileCalls)
  profileTime = profileTime + 0.4
  return profileTime
end
pump(12)
assert(maximumCalls > 0 and maximumCalls <= 4, "Indexing checks a one millisecond budget between bounded coroutine steps")
assert(#history > 0, "A large legacy record finishes indexing across bounded frames")
alice.addon:ReceiveProfessionMessage(PREFIX, "S|0000000000000000|71309|ffffffffffffffff", "GUILD", "Unknown")
local diagnostic = alice.addon:ProfessionSharingStatus()
assert(diagnostic.lastReceiveSender == "Unknown" and diagnostic.rejected.identity == 1, "A rejected guild identity is diagnosable without verbose packet logs")
assert(diagnostic.lastSentAt and diagnostic.lastSentType and not diagnostic.log)

-- Disconnect during a large transfer. Membership alone must not keep the
-- session alive and send hundreds of chunks to the missing player.
reset()
alice = client("Alice", { ["r:202:107"] = envelope(string.rep("x", 10000)) })
bob = client("Bob")
local disconnectedAt
beforeDelivery = function(packet)
  if disconnectedAt and packet.sender == "Bob" then return false end
  if not disconnectedAt and packet.sender == "Alice" and packet.message:match("^D|") then
    disconnectedAt = clock
    alice.offlinePeers = { Bob = true }
  end
end
pump(45)
assert(disconnectedAt, "The fixture disconnects an active multi-chunk peer")
for _, packet in ipairs(history) do
  assert(not (packet.at > disconnectedAt and packet.sender == "Alice" and packet.channel == "WHISPER" and packet.target == "Bob"), "A disconnected peer receives no further automatic chunks or retries")
end
assert(alice.addon:ProfessionSharingStatus().phase == "idle", "An offline peer ends the active profession session")

print("Profession transport: generation churn, mixed-version reciprocal offers, indexed renewal, frame budgets and bounded diagnostics passed")
