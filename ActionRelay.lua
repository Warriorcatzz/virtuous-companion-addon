local _, Virtuous = ...

-- Authenticated guild desktops are witnesses for member actions. Credentials,
-- personal inboxes and officer privileges never enter this transport.
local PREFIX, CHUNK, MAX_BYTES, MAX_QUEUE = "VIRTUOUS_A1", 180, 6144, 100
local TYPES = {
  ["raid.signup"] = { "eventId", "action", "raidRole" },
  ["ticket.material.create"] = { "materials", "purpose", "bis", "notes" },
  ["ticket.absence.create"] = { "firstDate", "lastDate", "reason" },
  ["ticket.reply"] = { "ticketKind", "ticketId", "message" },
}
local scope, scopeHash, registered, elapsed, serial = nil, nil, false, 0, 0
local peers, incoming, completed, attempts, sentReceipts = {}, {}, {}, {}, {}
local outgoing, nextAdvertisement, nextQuery = nil, 0, 0
local function clock() return GetTime() end
local function combat() return InCombatLockdown and InCombatLockdown() end
local function hash(value)
  local a, b, rolling = 1, 0, 5381
  for i = 1, #value do local byte = value:byte(i); a = (a + byte) % 65521; b = (b + a) % 65521; rolling = (rolling * 33 + byte) % 4294967296 end
  return string.format("%08x%08x", b * 65536 + a, rolling)
end
function Virtuous:ActionRelayFingerprint(value) return hash(value) end
local function digest(value) return type(value) == "string" and #value == 16 and value:match("^[%da-f]+$") end
local function text(value, maximum)
  assert(type(value) == "string" and #value <= maximum and not value:find("%z"), "Invalid action field")
  return value
end
local function integer(value, maximum)
  local n = tonumber(value)
  assert(n and n == math.floor(n) and n >= 0 and n <= maximum, "Invalid action number")
  return n
end
local function pack(fields)
  local parts = {}; for _, value in ipairs(fields) do value = tostring(value); parts[#parts + 1] = #value .. ":" .. value end
  local wire = table.concat(parts); assert(#wire <= MAX_BYTES, "Action too large"); return wire
end
local function reader(wire)
  local cursor = 1
  return function(limit)
    local first, last, length = wire:find("^(%d+):", cursor)
    assert(first and last - first <= 4, "Invalid action encoding")
    length = tonumber(length); assert(length <= limit and last + length <= #wire, "Invalid action length")
    local value = wire:sub(last + 1, last + length); cursor = last + length + 1
    return value
  end, function() assert(cursor == #wire + 1, "Unexpected action fields") end
end
local function eventWire(event, allowExpired)
  local origin, fields = event.origin, TYPES[event.type]
  assert(type(origin) == "table" and fields, "Unsupported action")
  local createdAt = integer(event.createdAt, 4102444800)
  assert((allowExpired or createdAt >= time() - 7 * 86400) and createdAt <= time() + 300, "Expired action")
  local sequence = integer(event.sequence, 2147483647)
  assert(sequence >= 1, "Missing action sequence")
  local values = { "1", text(event.id, 200), event.type, string.format("%.0f", createdAt), tostring(sequence),
    text(origin.guid, 80), text(origin.name, 100), text(origin.realm, 100) }
  assert(event.id ~= "" and origin.name ~= "" and origin.guid:match("^Player%-%d+%-.+$"), "Missing action identity")
  assert(event.id:match("^[%w%._:%-]+$") and not origin.name:find("%c") and not origin.realm:find("%c"), "Invalid action identity")
  assert(type(event.payload) == "table", "Missing action payload")
  local payload = event.payload
  if event.type == "raid.signup" then
    assert(type(payload.eventId) == "string" and #payload.eventId > 0 and #payload.eventId <= 80 and (payload.action == "signup" or payload.action == "withdraw"), "Invalid signup")
    assert(payload.raidRole == "" or payload.raidRole == "Tank" or payload.raidRole == "Melee", "Invalid raid role")
  elseif event.type == "ticket.material.create" then assert(type(payload.materials) == "string" and payload.materials:find("%S") and type(payload.purpose) == "string" and payload.purpose:find("%S"), "Missing material request")
  elseif event.type == "ticket.absence.create" then assert(type(payload.firstDate) == "string" and payload.firstDate:match("^%d%d%d%d%-%d%d%-%d%d$") and type(payload.lastDate) == "string" and payload.lastDate:match("^%d%d%d%d%-%d%d%-%d%d$") and type(payload.reason) == "string" and payload.reason:find("%S"), "Invalid absence request")
  elseif event.type == "ticket.reply" then assert((payload.ticketKind == "material" or payload.ticketKind == "absence") and type(payload.ticketId) == "string" and #payload.ticketId > 0 and #payload.ticketId <= 80 and type(payload.message) == "string" and payload.message:find("%S"), "Invalid ticket reply") end
  for _, name in ipairs(fields) do values[#values + 1] = text(event.payload[name] or "", 1000) end
  return pack(values)
end
function Virtuous:ActionRelayEnvelope(event)
  if type(event) ~= "table" or not TYPES[event.type] or type(event.character) ~= "table" then return nil end
  local envelope = { id = event.id, type = event.type, createdAt = event.createdAt,
    sequence = event.sequence or tonumber(tostring(event.id):match(":(%d+)$")) or 0,
    origin = { guid = event.character.guid, name = event.character.name, realm = event.character.realm or "" }, payload = {} }
  for _, name in ipairs(TYPES[event.type]) do envelope.payload[name] = tostring(event.payload and event.payload[name] or "") end
  local ok, wire = pcall(eventWire, envelope, true)
  if not ok then return nil end
  envelope.fingerprint = hash(wire)
  return envelope, wire
end
local function decodeEvent(wire)
  local get, done = reader(wire)
  assert(get(1) == "1", "Wrong action protocol")
  local event = { id = get(200), type = get(32), createdAt = tonumber(get(12)), sequence = tonumber(get(10)),
    origin = { guid = get(80), name = get(100), realm = get(100) }, payload = {} }
  assert(TYPES[event.type], "Unsupported action")
  for _, name in ipairs(TYPES[event.type]) do event.payload[name] = get(1000) end
  done(); assert(eventWire(event) == wire, "Noncanonical action")
  event.fingerprint = hash(wire); return event
end
local function receiptWire(receipt)
  assert(type(receipt.origin) == "table" and digest(receipt.fingerprint), "Invalid action receipt")
  assert(receipt.status == "accepted" or receipt.status == "rejected" or receipt.status == "retry", "Invalid action status")
  return pack({ "1", text(receipt.id, 200), receipt.fingerprint, text(receipt.origin.guid, 80),
    text(receipt.origin.name, 100), text(receipt.origin.realm, 100), receipt.status, text(receipt.message or "", 300) })
end
local function decodeReceipt(wire)
  local get, done = reader(wire); assert(get(1) == "1")
  local receipt = { id = get(200), fingerprint = get(16), origin = { guid = get(80), name = get(100), realm = get(100) }, status = get(8), message = get(300) }
  done(); assert(receiptWire(receipt) == wire); return receipt
end
local function key(event) return event.origin.guid .. ":" .. event.id .. ":" .. event.fingerprint end
local function sameOrigin(a, b) return a and b and a.guid == b.guid and a.name == b.name and a.realm == b.realm end
local function ready()
  local relay = VirtuousAddonDB.relay
  return relay and relay.protocol == 1 and relay.supported == true and type(relay.expiresAt) == "number"
    and relay.expiresAt > time() and relay.scope == scope and Virtuous:HasDesktopData()
end
function Virtuous:CanRelayEvent(eventType) return self:IsGuildMember() and TYPES[eventType] ~= nil end
function Virtuous:ApplyActionRelayReceipt(receipt, sender)
  if not self:IsGuildMember() or type(receipt) ~= "table" then return false end
  local ok = pcall(receiptWire, receipt); if not ok then return false end
  local assignments = VirtuousAddonDB.actionRelayAssignments or {}
  local cache = VirtuousAddonDB.actionRelayCompleted or {}
  VirtuousAddonDB.actionRelayCompleted = cache
  local previous = cache[receipt.fingerprint]
  if sender then
    local identity, assigned = self:GuildPeerIdentity(sender), false
    for peer in pairs(assignments[receipt.fingerprint] or (previous and previous.peers) or {}) do
      if identity and (peer == identity or self:GuildPeerIdentity(peer) == identity) then assigned = true; break end
    end
    if not assigned then return false end
  end
  for index, event in ipairs(VirtuousAddonDB.outbox or {}) do
    local envelope = self:ActionRelayEnvelope(event)
    if envelope and envelope.id == receipt.id and envelope.fingerprint == receipt.fingerprint and sameOrigin(envelope.origin, receipt.origin) then
      if receipt.status == "retry" then return true end
      local total, oldest, oldestAt = 0, nil, math.huge
      for fingerprint, entry in pairs(cache) do
        if type(entry) ~= "table" or type(entry.at) ~= "number" or entry.at < time() - 7 * 86400 then cache[fingerprint] = nil
        else total = total + 1; if entry.at < oldestAt then oldest, oldestAt = fingerprint, entry.at end end
      end
      if total >= 128 then cache[oldest] = nil end
      cache[receipt.fingerprint] = { id = receipt.id, origin = receipt.origin, status = receipt.status, at = time(), peers = assignments[receipt.fingerprint] or {} }
      table.remove(VirtuousAddonDB.outbox, index)
      assignments[receipt.fingerprint] = nil
      if event.type == "raid.signup" then
        VirtuousAddonDB.actionRelayStatus = VirtuousAddonDB.actionRelayStatus or {}
        VirtuousAddonDB.actionRelayStatus[tostring(event.payload.eventId)] = { action = event.payload.action, status = receipt.status, at = time(), message = receipt.message }
      end
      if receipt.status == "rejected" then self:Notify((receipt.message ~= "" and receipt.message or "The action could not be accepted."):gsub("|", "||")) end
      if self.Refresh then self:Refresh() end
      return true
    end
  end
  return previous and previous.id == receipt.id and previous.status == receipt.status and sameOrigin(previous.origin, receipt.origin) and previous.at >= time() - 7 * 86400 or false
end
function Virtuous:ActionRelayInboxChanged()
  if not VirtuousAddonDB then return end
  VirtuousAddonDB.relayOutbox = type(VirtuousAddonDB.relayOutbox) == "table" and VirtuousAddonDB.relayOutbox or {}
  VirtuousAddonDB.relayReceipts = type(VirtuousAddonDB.relayReceipts) == "table" and VirtuousAddonDB.relayReceipts or {}
  local retained, receipts = {}, {}
  for _, receipt in ipairs(VirtuousAddonDB.relayReceipts) do
    if #receipts >= 256 then break end
    if pcall(receiptWire, receipt) then
      receipts[#receipts + 1] = receipt
      if receipt.status ~= "retry" then retained[key(receipt)] = true end
      self:ApplyActionRelayReceipt(receipt)
    end
  end
  VirtuousAddonDB.relayReceipts = receipts
  local pending = {}
  for _, event in ipairs(VirtuousAddonDB.relayOutbox) do
    if pcall(eventWire, event, true) and digest(event.fingerprint) and not retained[key(event)] and #pending < MAX_QUEUE then pending[#pending + 1] = event end
  end
  VirtuousAddonDB.relayOutbox = pending
  nextAdvertisement = math.min(nextAdvertisement, clock() + 1 + math.random() * 4)
end
local function send(message, channel, target)
  if not scope or Virtuous:GuildScope() ~= scope or combat() then return false end
  return Virtuous:TryGuildAddonSend(PREFIX, message, channel or "WHISPER", target)
end
local function header(stream)
  return "H|" .. scopeHash .. "|" .. stream.kind .. "|" .. stream.id .. "|" .. stream.hash .. "|" .. stream.total .. "|" .. #stream.wire
end
local controls = {}
local function control(message, address)
  if #controls < 32 then controls[#controls + 1] = { message, address } end
end
local function start(kind, wire, address, marker)
  serial = serial + 1
  outgoing = { kind = kind, wire = wire, address = address, peer = Virtuous:GuildPeerIdentity(address), marker = marker,
    id = tostring(serial), hash = hash(wire), total = math.ceil(#wire / CHUNK), part = 0, at = -100, started = clock(), retries = 0 }
end
local function acceptEvent(event, sender)
  if not ready() then return false end
  local identity = Virtuous:GuildPeerIdentity(sender)
  if not identity or Virtuous:GuildPeerIdentity(event.origin.name) ~= identity then return false end
  if event.origin.realm ~= "" and Virtuous:GuildPeerIdentity(event.origin.name .. "-" .. event.origin.realm) ~= identity then return false end
  local server = (UnitGUID("player") or ""):match("^Player%-(%d+)%-")
  if server and event.origin.guid:match("^Player%-(%d+)%-") ~= server then return false end
  for _, receipt in ipairs(VirtuousAddonDB.relayReceipts or {}) do
    if receipt.id == event.id and sameOrigin(receipt.origin, event.origin) and receipt.fingerprint == event.fingerprint then sentReceipts[key(receipt)] = nil; return true end
  end
  local pending = VirtuousAddonDB.relayOutbox or {}; VirtuousAddonDB.relayOutbox = pending
  for _, previous in ipairs(pending) do
    if previous.id == event.id and previous.origin.guid == event.origin.guid then return previous.fingerprint == event.fingerprint end
  end
  if #pending >= MAX_QUEUE then return false end
  pending[#pending + 1] = event
  return true
end
function Virtuous:ResetActionRelay()
  scope, scopeHash, outgoing = nil, nil, nil
  peers, incoming, completed, attempts, sentReceipts, controls = {}, {}, {}, {}, {}, {}
end
function Virtuous:StartActionRelay()
  local current = self:GuildScope(); if not current or current == scope then return end
  self:ResetActionRelay()
  local register = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix or RegisterAddonMessagePrefix
  if not register then return end
  if not registered then local ok, value = pcall(register, PREFIX); if not ok or value == false then return end; registered = true end
  scope, scopeHash = current, hash(current)
  nextAdvertisement, nextQuery = clock() + 2 + math.random() * 6, clock() + 3 + math.random() * 5
  self:ActionRelayInboxChanged()
end
function Virtuous:ReceiveActionRelay(prefix, message, channel, sender)
  if prefix ~= PREFIX or type(message) ~= "string" or #message > 240 or not scope or self:GuildScope() ~= scope then return end
  local identity = self:GuildPeerIdentity(sender)
  if not identity or identity == self:GuildPeerIdentity(UnitName("player")) or combat() then return end
  if channel == "GUILD" then
    local guild, expires = message:match("^C|([%da-f]+)|(%d+)$")
    if guild == scopeHash and #expires <= 12 then
      expires = tonumber(expires)
      if expires > time() and expires <= time() + 86400 + 300 then peers[identity] = { address = sender, untilAt = clock() + math.min(240, expires - time()) } end
    elseif message == "Q|" .. scopeHash and ready() then nextAdvertisement = math.min(nextAdvertisement, clock() + 1 + math.random() * 4) end
    return
  end
  if channel ~= "WHISPER" then return end
  local guild, kind, id, fingerprint, total, bytes = message:match("^H|([%da-f]+)|([er])|(%d+)|([%da-f]+)|(%d+)|(%d+)$")
  if id then
    total, bytes = tonumber(total), tonumber(bytes)
    if guild ~= scopeHash or #id > 12 or not digest(fingerprint) or bytes < 1 or bytes > MAX_BYTES or total ~= math.ceil(bytes / CHUNK) or (kind == "e" and not ready()) then return end
    local completedKey = identity .. ":" .. id
    if completed[completedKey] and completed[completedKey].hash == fingerprint then control("K|" .. id, sender); return end
    local stream = incoming[identity]
    if stream then if stream.id == id and stream.hash == fingerprint then control("Y|" .. id, sender) end; return end
    local count = 0; for _ in pairs(incoming) do count = count + 1 end; if count >= 2 then return end
    incoming[identity] = { id = id, kind = kind, hash = fingerprint, total = total, bytes = bytes, parts = {}, count = 0, at = clock(), started = clock(), address = sender }
    control("Y|" .. id, sender); return
  end
  id = message:match("^Y|(%d+)$")
  if id then if outgoing and outgoing.id == id and outgoing.peer == identity then outgoing.part, outgoing.at = math.max(1, outgoing.part), clock() end; return end
  id = message:match("^K|(%d+)$")
  if id then
    if outgoing and outgoing.id == id and outgoing.peer == identity then
      if outgoing.kind == "r" then sentReceipts[outgoing.marker] = math.huge end
      outgoing = nil
    end
    return
  end
  local missing
  id, missing = message:match("^N|(%d+)|([%d,]+)$")
  if id then
    local stream = outgoing; if not stream or stream.id ~= id or stream.peer ~= identity or #missing > 80 then return end
    if missing == "0" then stream.part = 0; stream.at = -100
    else
      local retry = {}; for part in missing:gmatch("%d+") do part = tonumber(part); if part < 1 or part > stream.total or #retry >= 16 then return end; retry[#retry + 1] = part end
      stream.retry = retry
    end
    return
  end
  local part, body
  id, part, body = message:match("^D|(%d+)|(%d+)|(.*)$"); if not id then return end
  local stream = incoming[identity]; part = tonumber(part)
  if not stream then if completed[identity .. ":" .. id] then control("K|" .. id, sender) end; return end
  if stream.id ~= id or part < 1 or part > stream.total or #body ~= (part < stream.total and CHUNK or stream.bytes - (stream.total - 1) * CHUNK) then return end
  if stream.parts[part] then if stream.parts[part] ~= body then incoming[identity] = nil end; return end
  stream.parts[part], stream.count, stream.at = body, stream.count + 1, clock()
  if stream.count ~= stream.total then return end
  incoming[identity] = nil
  local wire = table.concat(stream.parts); if #wire ~= stream.bytes or hash(wire) ~= stream.hash then return end
  local ok, accepted = pcall(function()
    if stream.kind == "e" then return acceptEvent(decodeEvent(wire), sender) end
    return self:ApplyActionRelayReceipt(decodeReceipt(wire), sender)
  end)
  if not ok or not accepted then return end
  local count = 0; for _ in pairs(completed) do count = count + 1 end; if count >= 128 then completed = {} end
  completed[identity .. ":" .. id] = { hash = stream.hash, at = clock() }
  control("K|" .. id, sender)
end
local function work()
  for identity, stream in pairs(incoming) do
    if not Virtuous:GuildPeerIdentity(stream.address) or clock() - stream.started > 120 then incoming[identity] = nil
    elseif clock() - stream.at > 4 then
      local missing = {}; for i = 1, stream.total do if not stream.parts[i] then missing[#missing + 1] = i; if #missing == 16 then break end end end
      control("N|" .. stream.id .. "|" .. table.concat(missing, ","), stream.address); stream.at = clock()
    end
  end
  for id, entry in pairs(completed) do if clock() - entry.at > 300 then completed[id] = nil end end
  if #controls > 0 then local entry = controls[1]; if not Virtuous:GuildPeerIdentity(entry[2]) or send(entry[1], "WHISPER", entry[2]) then table.remove(controls, 1) end; return end
  if outgoing then
    local stream = outgoing
    if not Virtuous:GuildPeerIdentity(stream.address) or clock() - stream.started > 120 then
      if stream.kind == "r" then sentReceipts[stream.marker] = clock() + 300 + math.random() * 60 end
      outgoing = nil; return
    end
    local retry = stream.retry and #stream.retry > 0
    local part = retry and stream.retry[1] or stream.part
    if part == 0 then
      if clock() - stream.at > 5 and send(header(stream), "WHISPER", stream.address) then stream.at = clock(); stream.retries = stream.retries + 1; if stream.retries > 12 then outgoing = nil end end
    elseif part <= stream.total then
      if send("D|" .. stream.id .. "|" .. part .. "|" .. stream.wire:sub((part - 1) * CHUNK + 1, part * CHUNK), "WHISPER", stream.address) then
        if retry then table.remove(stream.retry, 1) else stream.part = part + 1 end; stream.at = clock()
      end
    elseif clock() - stream.at > 8 then stream.part, stream.at = 0, -100 end
    return
  end
  -- Keep discovery fair even when a missing player has old receipts waiting.
  if ready() and clock() >= nextAdvertisement then
    if send("C|" .. scopeHash .. "|" .. math.min(VirtuousAddonDB.relay.expiresAt, time() + 86400), "GUILD") then nextAdvertisement = clock() + 120 + math.random() * 30 end
    return
  end
  -- Return only a correlated result, never the desktop user's personal inbox.
  for _, receipt in ipairs(VirtuousAddonDB.relayReceipts or {}) do
    local marker = key(receipt)
    if (sentReceipts[marker] or 0) <= clock() then
      local target = receipt.origin.name .. (receipt.origin.realm ~= "" and ("-" .. receipt.origin.realm) or "")
      if Virtuous:GuildPeerIdentity(target) and Virtuous:GuildPeerIdentity(target) ~= Virtuous:GuildPeerIdentity(UnitName("player")) then
        local ok, wire = pcall(receiptWire, receipt)
        if ok then start("r", wire, target, marker); sentReceipts[marker] = clock() + 120; return end
      end
    end
  end
  for _, event in ipairs(VirtuousAddonDB.outbox or {}) do
    if type(event) == "table" and type(event.character) == "table" and event.character.guid == UnitGUID("player") and (not event.guildScope or Virtuous:GuildScopeMatches(event.guildScope, event.guildIdentity)) then
      local envelope, wire = Virtuous:ActionRelayEnvelope(event)
      if envelope and envelope.createdAt < time() - 7 * 86400 then
        Virtuous:ApplyActionRelayReceipt({ id = envelope.id, fingerprint = envelope.fingerprint, origin = envelope.origin, status = "rejected", message = "This queued action expired. Submit it again if it is still needed." })
        return
      end
      if envelope and (attempts[envelope.fingerprint] or 0) <= clock() then
        local selected, selectedIdentity
        for identity, peer in pairs(peers) do
          if peer.untilAt > clock() and Virtuous:GuildPeerIdentity(peer.address) then
            if not selected or (peer.last or -1000) < (selected.last or -1000) then selected, selectedIdentity = peer, identity end
          end
        end
        if selected then
          VirtuousAddonDB.actionRelayAssignments = VirtuousAddonDB.actionRelayAssignments or {}
          local assignments = VirtuousAddonDB.actionRelayAssignments
          assignments[envelope.fingerprint] = assignments[envelope.fingerprint] or {}
          assignments[envelope.fingerprint][selectedIdentity] = time()
          attempts[envelope.fingerprint], selected.last = clock() + 120, clock()
          start("e", wire, selected.address, envelope.fingerprint); return
        end
      end
    end
  end
  if #VirtuousAddonDB.outbox > 0 and clock() >= nextQuery then
    if send("Q|" .. scopeHash, "GUILD") then nextQuery = clock() + 30 + math.random() * 15 end
  end
end
local frame = CreateFrame("Frame")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:SetScript("OnEvent", function(_, _, ...) Virtuous:ReceiveActionRelay(...) end)
frame:SetScript("OnUpdate", function(_, delta)
  elapsed = elapsed + delta; if elapsed < 0.05 then return end; elapsed = 0
  if not scope then return end
  if Virtuous:GuildScope() ~= scope then Virtuous:UpdateGuildAccess(); return end
  if combat() then
    if outgoing then outgoing.started, outgoing.at = clock(), clock() end
    for _, stream in pairs(incoming) do stream.started, stream.at = clock(), clock() end
    return
  end
  work()
end)
