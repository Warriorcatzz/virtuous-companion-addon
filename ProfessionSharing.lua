local _, Virtuous = ...

-- Guild discovery elects one partner; bulk data is whispered only to that
-- live guild member. There is no unsolicited guild-wide recipe broadcast.
local PREFIX, CHUNK, BUCKETS = "VIRTUOUS_P1", 180, 64
local MAX_BYTES, MAX_QUEUE, MAX_RECORDS = 131072, 32, 40000
local scope, scopeHash, build, selfId, registered
local index, indexing, currentSession, offer, waitingOffer
local nextDiscovery, elapsed, serial, refreshAt = 0, 0, 0, nil
local lastDataGeneration
local leases = {}
local function now() return GetTime() end
local function combat() return InCombatLockdown and InCombatLockdown() end
local function hash(value, incremental)
  local a, b, rolling = 1, 0, 5381
  for i = 1, #value do
    local byte = value:byte(i)
    a = (a + byte) % 65521; b = (b + a) % 65521
    rolling = (rolling * 33 + byte) % 4294967296
    if incremental and i % 4096 == 0 then coroutine.yield() end
  end
  return string.format("%08x%08x", b * 65536 + a, rolling)
end
local function digest(value) return type(value) == "string" and #value == 16 and value:match("^[%da-f]+$") end
local function validKey(value) return type(value) == "string" and #value <= 80 and (value:match("^r:%d+:%d+$") or value:match("^c:[%da-f]+:%d+$")) end
local function number(value, maximum, minimum)
  if type(value) ~= "string" or #value > 12 or not value:match("^%d+$") then return nil end
  local n = tonumber(value)
  if n < (minimum or 1) or n > maximum then return nil end
  return n
end
local function send(message, channel, target)
  if not scope or Virtuous:GuildScope() ~= scope or combat() then return false end
  return Virtuous:TryGuildAddonSend(PREFIX, message, channel or "WHISPER", target)
end
local function closeSession(delay)
  currentSession, waitingOffer = nil, nil
  nextDiscovery = math.min(nextDiscovery, now() + (delay or 30) + math.random() * 15)
end
local function queue(s, message)
  if #s.control >= MAX_QUEUE then return false end
  for _, value in ipairs(s.control) do if value == message then return true end end
  s.control[#s.control + 1] = message
  return true
end
local function session(id, sender, address, initiator)
  return { id = id, peer = sender, address = address, initiator = initiator, source = index,
    control = {}, streams = {}, wanted = {}, bucketHashes = {}, bucketCount = 0,
    completed = {}, completedOrder = {}, nextBucket = 1, last = now(), started = now(), ready = false, finishAt = 0 }
end
local function handshake(s)
  return "A|" .. s.id .. "|" .. scopeHash .. "|" .. build .. "|" .. s.source.root
end
local function announceBuckets(s)
  for first = 1, BUCKETS, 8 do
    local values = {}
    for i = first, first + 7 do values[#values + 1] = s.source.buckets[i].hash end
    queue(s, "B|" .. s.id .. "|" .. first .. "|" .. table.concat(values))
  end
  s.bucketSentAt = now()
end
local function ready(s)
  if s.ready then return end
  s.ready = true
  announceBuckets(s)
end
local function startStream(s, kind, key, payload, fingerprint)
  if s.outgoing and s.outgoing.kind == kind and s.outgoing.key == key then return end
  for _, value in ipairs(s.streams) do if value.kind == kind and value.key == key then return end end
  if #s.streams >= 4 or #payload > MAX_BYTES then return end
  serial = serial + 1
  s.streams[#s.streams + 1] = { id = tostring(serial), kind = kind, key = key,
    payload = payload, hash = fingerprint, total = math.ceil(#payload / CHUNK), part = 0, retries = 0 }
end
local function prepareIndex()
  local source = Virtuous:GetProfessionSharingRecords()
  local generation = Virtuous.GetProfessionSharingGeneration and Virtuous:GetProfessionSharingGeneration() or 0
  if index and index.source == source and index.generation == generation then return end
  if not indexing or indexing.source ~= source or indexing.generation ~= generation then
    indexing = { source = source, generation = generation, records = {}, buckets = {}, count = 0 }
    for i = 1, BUCKETS do indexing.buckets[i] = { keys = {} } end
  end
  local work = indexing
  if not work.finalize then
    for _ = 1, 25 do
      local key, record = next(source, work.cursor)
      work.cursor = key
      if not key then work.finalize = 1; break end
      work.count = work.count + 1
      if work.count > MAX_RECORDS then indexing = nil; return end
      if validKey(key) and digest(record.hash) and type(record.payload) == "string" and #record.payload <= MAX_BYTES
        and type(record.revision) == "number" and record.revision == math.floor(record.revision) then
        work.records[key] = record
        local bucket = tonumber(hash(key):sub(1, 8), 16) % BUCKETS + 1
        local keys = work.buckets[bucket].keys; keys[#keys + 1] = key
      end
    end
    return
  end
  local bucket = work.buckets[work.finalize]
  table.sort(bucket.keys)
  local rows = {}
  for _, key in ipairs(bucket.keys) do
    local record = work.records[key]
    rows[#rows + 1] = key .. "," .. string.format("%.0f", record.revision) .. "," .. record.hash .. "," .. #record.payload .. "\n"
  end
  bucket.payload = table.concat(rows); bucket.hash = hash(bucket.payload)
  work.finalize = work.finalize + 1
  if work.finalize > BUCKETS then
    local hashes = {}; for i = 1, BUCKETS do hashes[i] = work.buckets[i].hash end
    work.root = hash(table.concat(hashes)); index, indexing = work, nil
  end
end
local function manifest(s, stream, payload)
  local entries, seen, count = {}, {}, 0
  for row in payload:gmatch("([^\n]+)\n") do
    local key, revision, fingerprint, size = row:match("^([^,]+),(%d+),([%da-f]+),(%d+)$")
    assert(validKey(key) and digest(fingerprint) and not seen[key], "Invalid profession manifest")
    revision, size = number(revision, 4102444800), number(size, MAX_BYTES)
    assert(revision and size, "Invalid profession manifest version")
    assert(tonumber(hash(key):sub(1, 8), 16) % BUCKETS + 1 == tonumber(stream.key), "Wrong profession bucket")
    seen[key], count = true, count + 1
    assert(count <= 2048, "Profession manifest too large")
    entries[#entries + 1] = { key = key, revision = revision, hash = fingerprint, size = size }
    if count % 25 == 0 then coroutine.yield() end
  end
  assert(payload == "" or payload:sub(-1) == "\n", "Truncated profession manifest")
  for _, entry in ipairs(entries) do
    local own = s.source.records[entry.key]
    -- Character coverage may be complementary even when one date is older.
    if not own or own.hash ~= entry.hash then
      s.wanted[entry.key] = entry
    end
  end
  s.manifest = nil
end
local function complete(s, stream)
  local payload = table.concat(stream.parts)
  s.job = coroutine.create(function()
    assert(#payload == stream.bytes and hash(payload, true) == stream.hash, "Damaged profession transfer")
    if stream.kind == "m" then manifest(s, stream, payload)
    else
      local valid, changed = Virtuous:AcceptProfessionSharingRecord(stream.key, payload, s.address)
      assert(valid, "Invalid profession dataset")
      s.wanted[stream.key] = nil
      if changed then refreshAt = refreshAt or (now() + 1) end
    end
    s.completed[stream.id] = { key = stream.key, hash = stream.hash }
    s.completedOrder[#s.completedOrder + 1] = stream.id
    if #s.completedOrder > 8 then s.completed[table.remove(s.completedOrder, 1)] = nil end
    queue(s, "K|" .. s.id .. "|" .. stream.id)
  end)
end

function Virtuous:ResetProfessionSharing()
  scope, scopeHash, build, selfId = nil, nil, nil, nil
  index, indexing, currentSession, offer, waitingOffer, refreshAt = nil, nil, nil, nil, nil, nil
  lastDataGeneration = nil
  leases = {}
end
function Virtuous:StartProfessionSharing()
  local current = self:GuildScope()
  if not current then return end
  if current == scope then
    local identity = self:GuildPeerIdentity(UnitName("player"))
    local updated = identity and hash(identity)
    if updated and updated ~= selfId then
      -- Forever's full roster names may arrive after login's first names.
      selfId, currentSession, offer, waitingOffer = updated, nil, nil, nil
      nextDiscovery = now() + 8 + math.random() * 15
    end
    return
  end
  self:ResetProfessionSharing()
  local register = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix or RegisterAddonMessagePrefix
  if not register then return end
  if not registered then local ok, result = pcall(register, PREFIX); if not ok or result == false then return end; registered = true end
  local _, clientBuild = GetBuildInfo()
  if not tonumber(clientBuild) then return end
  scope, scopeHash, build = current, hash(current), tostring(clientBuild)
  selfId = hash(self:GuildPeerIdentity(UnitName("player")) or tostring(UnitName("player")):lower())
  nextDiscovery = now() + 8 + math.random() * 32
end

function Virtuous:ReceiveProfessionMessage(prefix, message, channel, sender)
  if prefix ~= PREFIX or type(message) ~= "string" or #message > 240 or not scope or self:GuildScope() ~= scope then return end
  local identity = self:GuildPeerIdentity(sender)
  if not identity or identity == self:GuildPeerIdentity(UnitName("player")) or hash(identity) == selfId then return end
  if channel == "GUILD" then
    local remoteScope, remoteBuild, root = message:match("^S|([%da-f]+)|(%d+)|([%da-f]+)$")
    if remoteScope then
      if remoteScope ~= scopeHash or remoteBuild ~= build or not digest(root) or not index or index.root == root
        or currentSession or waitingOffer or (leases[identity] or 0) > now() or combat() then return end
      if not offer or identity < offer.peer then offer = { peer = identity, address = sender, due = now() + 1 + math.random() * 5 } end
      return
    end
    local target
    target, root = message:match("^O|([%da-f]+)|([%da-f]+)$")
    if not digest(target) or not digest(root) or not index then return end
    if offer and hash(offer.peer) == target then leases[offer.peer] = now() + 45; offer = nil end
    if target ~= selfId or currentSession or waitingOffer or index.root == root or combat() then return end
    serial = serial + 1
    local id = hash(selfId .. tostring(time()) .. serial):sub(1, 12)
    currentSession = session(id, identity, sender, true)
    queue(currentSession, handshake(currentSession))
    return
  end
  if channel ~= "WHISPER" or combat() then return end
  local sid, remoteScope, remoteBuild, root = message:match("^A|([%da-f]+)|([%da-f]+)|(%d+)|([%da-f]+)$")
  if sid then
    if #sid ~= 12 or remoteScope ~= scopeHash or remoteBuild ~= build or not digest(root) or not index then return end
    if not currentSession then
      if not waitingOffer or waitingOffer.peer ~= identity or now() - waitingOffer.at > 20 then return end
      currentSession = session(sid, identity, sender, false); waitingOffer = nil
      queue(currentSession, handshake(currentSession))
    end
    local s = currentSession
    if s.id ~= sid or s.peer ~= identity then return end
    s.last, s.remoteRoot = now(), root
    if not s.initiator then queue(s, handshake(s)) end
    ready(s); return
  end
  local s = currentSession
  if not s or s.peer ~= identity or message:sub(3, 14) ~= s.id or message:sub(15, 15) ~= "|" then return end
  s.last = now()
  local body = message:sub(16)
  if message:sub(1, 2) == "B|" then
    local first, hashes = body:match("^(%d+)|([%da-f]+)$")
    first = number(first, BUCKETS)
    if not first or not hashes or #hashes == 0 or #hashes > 128 or #hashes % 16 ~= 0 or first + #hashes / 16 - 1 > BUCKETS then return end
    for i = 1, #hashes / 16 do
      local n, value = first + i - 1, hashes:sub((i - 1) * 16 + 1, i * 16)
      if s.bucketHashes[n] and s.bucketHashes[n] ~= value then closeSession(); return end
      if not s.bucketHashes[n] then s.bucketHashes[n], s.bucketCount = value, s.bucketCount + 1 end
    end
    if s.bucketCount == BUCKETS then
      if hash(table.concat(s.bucketHashes)) ~= s.remoteRoot then closeSession(); return end
      queue(s, "J|" .. s.id .. "|" .. s.remoteRoot)
    end
  elseif message:sub(1, 2) == "J|" then
    if body == s.source.root then s.indexAck = true end
  elseif message:sub(1, 2) == "M|" then
    local bucket = number(body, BUCKETS)
    if bucket then local value = s.source.buckets[bucket]; startStream(s, "m", body, value.payload, value.hash) end
  elseif message:sub(1, 2) == "R|" then
    local key, wanted = body:match("^([^|]+)|([%da-f]+)$")
    if not validKey(key) or not digest(wanted) then return end
    local record = s.source.records[key]
    if record and record.hash == wanted then startStream(s, "d", key, record.payload, record.hash)
    else queue(s, "E|" .. s.id .. "|" .. key) end
  elseif message:sub(1, 2) == "H|" then
    local id, kind, key, fingerprint, total, bytes = body:match("^(%d+)|([md])|([^|]+)|([%da-f]+)|(%d+)|(%d+)$")
    total, bytes = number(total, math.ceil(MAX_BYTES / CHUNK)), number(bytes, MAX_BYTES, 0)
    if not id or #id > 12 or not total or not bytes or not digest(fingerprint) or total ~= math.max(1, math.ceil(bytes / CHUNK)) or s.job then return end
    if s.completed[id] and s.completed[id].key == key and s.completed[id].hash == fingerprint then queue(s, "K|" .. s.id .. "|" .. id); return end
    if s.incoming then return end
    if kind == "m" then
      local bucket = number(key, BUCKETS)
      if not bucket or s.manifest ~= bucket or s.bucketHashes[bucket] ~= fingerprint then return end
    elseif not s.wanted[key] or s.wanted[key].hash ~= fingerprint or s.wanted[key].size ~= bytes then return end
    s.incoming = { id = id, kind = kind, key = key, hash = fingerprint, total = total, bytes = bytes, parts = {}, count = 0, last = now(), asked = 0 }
    if bytes == 0 then local stream = s.incoming; s.incoming = nil; complete(s, stream) end
  elseif message:sub(1, 2) == "D|" then
    local id, part, data = body:match("^(%d+)|(%d+)|(.*)$")
    part = number(part, math.ceil(MAX_BYTES / CHUNK))
    if not id or not part or not data then return end
    local stream = s.incoming
    if not stream then
      if s.completed[id] then queue(s, "K|" .. s.id .. "|" .. id)
      elseif not s.job and now() - (s.headerAsked or -100) > 3 then queue(s, "N|" .. s.id .. "|" .. id .. "|0"); s.headerAsked = now() end
      return
    end
    if stream.id ~= id or part > stream.total or #data ~= (part < stream.total and CHUNK or stream.bytes - (stream.total - 1) * CHUNK) then return end
    if stream.parts[part] then if stream.parts[part] ~= data then closeSession(); end; return end
    stream.parts[part], stream.count, stream.last = data, stream.count + 1, now()
    if stream.count == stream.total then s.incoming = nil; complete(s, stream) end
  elseif message:sub(1, 2) == "K|" then
    if s.outgoing and s.outgoing.id == body then s.outgoing = nil end
  elseif message:sub(1, 2) == "N|" then
    local id, parts = body:match("^(%d+)|([%d,]+)$")
    local stream = s.outgoing
    if not stream or stream.id ~= id or #parts > 100 then return end
    if parts == "0" then
      if stream.retries >= 2 then closeSession(); return end
      stream.part, stream.retries = 0, stream.retries + 1
    else
      local values = {}; for part in parts:gmatch("%d+") do local n = number(part, stream.total); if not n or #values >= 16 then return end; values[#values + 1] = n end
      stream.retry = values
    end
  elseif message:sub(1, 2) == "E|" then s.wanted[body] = nil
  elseif message:sub(1, 2) == "F|" then s.peerFinished = true end
end

local function workSession(s)
  if not Virtuous:GuildPeerIdentity(s.address) or now() - s.last > 60 or now() - s.started > 900 then closeSession(); return end
  if s.job then
    local ok = coroutine.resume(s.job)
    if not ok then closeSession(); return end
    if coroutine.status(s.job) == "dead" then s.job = nil end
  end
  if #s.control > 0 then if send(s.control[1], "WHISPER", s.address) then table.remove(s.control, 1); s.last = now() end; return end
  if not s.ready then
    if now() - (s.helloAt or -100) > 5 then queue(s, handshake(s)); s.helloAt = now() end
    return
  end
  if not s.indexAck and now() - s.bucketSentAt > 15 then announceBuckets(s); return end
  if s.incoming and now() - s.incoming.last > 3 and now() - s.incoming.asked > 3 then
    local stream, missing = s.incoming, {}
    for i = 1, stream.total do if not stream.parts[i] then missing[#missing + 1] = i; if #missing == 16 then break end end end
    queue(s, "N|" .. s.id .. "|" .. stream.id .. "|" .. table.concat(missing, ",")); stream.asked = now()
  end
  if not s.outgoing and #s.streams > 0 then s.outgoing = table.remove(s.streams, 1) end
  local stream = s.outgoing
  if stream then
    local part, retry = stream.part, stream.retry and #stream.retry > 0
    if retry then part = stream.retry[1] end
    local message
    if part == 0 then message = "H|" .. s.id .. "|" .. stream.id .. "|" .. stream.kind .. "|" .. stream.key .. "|" .. stream.hash .. "|" .. math.max(1, stream.total) .. "|" .. #stream.payload
    elseif part <= stream.total then message = "D|" .. s.id .. "|" .. stream.id .. "|" .. part .. "|" .. stream.payload:sub((part - 1) * CHUNK + 1, part * CHUNK) end
    if message then
      if send(message, "WHISPER", s.address) then
        if retry then table.remove(stream.retry, 1) else stream.part = stream.part + 1 end
        stream.sent, s.last = now(), now()
      end
      return
    elseif now() - (stream.sent or now()) > 10 then
      if stream.retries >= 2 then closeSession(); return end
      stream.part, stream.retries = 0, stream.retries + 1
    end
  end
  local wanted, waiting = 0, false
  for key, entry in pairs(s.wanted) do
    wanted = wanted + 1
    if not s.incoming and not s.job and now() - (entry.at or -100) > 10 then
      queue(s, "R|" .. s.id .. "|" .. key .. "|" .. entry.hash); entry.at = now(); waiting = true; break
    end
  end
  if waiting then return end
  if s.bucketCount == BUCKETS and not s.manifest and wanted < 16 and not s.incoming and not s.job then
    while s.nextBucket <= BUCKETS and s.bucketHashes[s.nextBucket] == s.source.buckets[s.nextBucket].hash do s.nextBucket = s.nextBucket + 1 end
    if s.nextBucket <= BUCKETS then
      s.manifest = s.nextBucket; s.nextBucket = s.nextBucket + 1; s.manifestAt = now()
      queue(s, "M|" .. s.id .. "|" .. s.manifest)
    end
  elseif s.manifest and now() - s.manifestAt > 15 and not s.incoming and not s.job then
    queue(s, "M|" .. s.id .. "|" .. s.manifest); s.manifestAt = now()
  end
  if s.bucketCount == BUCKETS and s.nextBucket > BUCKETS and not s.manifest and wanted == 0 and not s.outgoing and #s.streams == 0 and not s.incoming and not s.job then
    if s.peerFinished and s.finished then closeSession(15)
    elseif now() >= s.finishAt then queue(s, "F|" .. s.id .. "|"); s.finished, s.finishAt = true, now() + 5 end
  end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:SetScript("OnEvent", function(_, _, ...) Virtuous:ReceiveProfessionMessage(...) end)
frame:SetScript("OnUpdate", function(_, delta)
  elapsed = elapsed + delta
  if elapsed < 0.05 then return end
  elapsed = 0
  if not scope then return end
  if Virtuous:GuildScope() ~= scope then Virtuous:UpdateGuildAccess(); return end
  if combat() then
    if currentSession then currentSession.last = now(); currentSession.started = now() end
    return
  end
  if Virtuous:PrepareProfessionSharingStep(25) then prepareIndex() end
  local generation = Virtuous.GetProfessionSharingGeneration and Virtuous:GetProfessionSharingGeneration()
  if generation ~= lastDataGeneration then
    lastDataGeneration = generation
    refreshAt = refreshAt or (now() + 1)
  end
  if refreshAt and now() >= refreshAt then refreshAt = nil; if Virtuous.Refresh then Virtuous:Refresh() end end
  if currentSession then workSession(currentSession); return end
  if waitingOffer then if now() - waitingOffer.at > 20 then waitingOffer = nil end; return end
  for peer, deadline in pairs(leases) do if deadline <= now() then leases[peer] = nil end end
  if not index then return end
  if offer and now() >= offer.due then
    if Virtuous:GuildPeerIdentity(offer.address) and send("O|" .. hash(offer.peer) .. "|" .. index.root, "GUILD") then
      waitingOffer = { peer = offer.peer, address = offer.address, at = now() }; offer = nil
    end
    return
  end
  if now() >= nextDiscovery then
    if send("S|" .. scopeHash .. "|" .. build .. "|" .. index.root, "GUILD") then nextDiscovery = now() + 180 + math.random() * 60 end
  end
end)
