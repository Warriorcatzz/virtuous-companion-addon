local _, Virtuous = ...

-- Guild discovery elects one partner; bulk data is whispered only to that
-- live guild member. There is no unsolicited guild-wide recipe broadcast.
local PREFIX, CHUNK, BUCKETS = "VIRTUOUS_P1", 180, 64
local MAX_BYTES, MAX_QUEUE, MAX_RECORDS = 131072, 32, 40000
local MAX_BATCH = 25
local scope, scopeHash, wireScopeHash, build, selfId, registered, canonicalDiscovery
local index, legacyIndex, indexing, currentSession, offer, waitingOffer
local nextDiscovery, elapsed, serial, refreshAt = 0, 0, 0, nil
local lastDataGeneration
local leases = {}
local function now() return GetTime() end
local function combat() return InCombatLockdown and InCombatLockdown() end
local function status()
  if type(VirtuousAddonDB) ~= "table" then return nil end
  if type(VirtuousAddonDB.professionSyncStatus) ~= "table" then VirtuousAddonDB.professionSyncStatus = {} end
  local value = VirtuousAddonDB.professionSyncStatus
  if type(value.rejected) ~= "table" then value.rejected = {} end
  return value
end
local function rejected(reason)
  local value = status()
  if value then
    value.rejected[reason] = math.min(1000000, (tonumber(value.rejected[reason]) or 0) + 1)
    value.lastRejectedAt, value.lastRejection = time(), reason
  end
end
local function received(message, channel, sender)
  local value = status()
  if value then
    value.lastReceiveAt, value.lastReceiveSender = time(), tostring(sender or ""):sub(1, 160)
    value.lastReceiveType, value.lastReceiveChannel = message:sub(1, 1), tostring(channel or ""):sub(1, 16)
  end
end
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
local function clubClaim()
  local identity = Virtuous.GuildIdentity and Virtuous:GuildIdentity()
  return identity and identity.club and hash(tostring(identity.club)) or "0"
end
local function compatibleClub(claim)
  if claim ~= "0" and not digest(claim) then return false end
  local own = clubClaim()
  return claim == "0" or own == "0" or claim == own
end
local function validKey(value) return type(value) == "string" and #value <= 80 and (value:match("^r:%d+:%d+$") or value:match("^c:[%da-f]+:%d+$")) end
local function number(value, maximum, minimum)
  if type(value) ~= "string" or #value > 12 or not value:match("^%d+$") then return nil end
  local n = tonumber(value)
  if n < (minimum or 1) or n > maximum then return nil end
  return n
end
local function send(message, channel, target)
  if not scope or Virtuous:GuildScope() ~= scope or combat() then return false end
  local sent = Virtuous:TryGuildAddonSend(PREFIX, message, channel or "WHISPER", target)
  if sent then
    local value = status()
    if value then
      value.lastSentAt, value.lastSentType = time(), message:sub(1, 1)
      value.lastSentTarget = target and tostring(target):sub(1, 160) or nil
    end
  end
  return sent
end
local function closeSession(delay)
  currentSession, waitingOffer = nil, nil
  if delay == 0 then nextDiscovery = now() + 1 + math.random() * 2
  else nextDiscovery = math.min(nextDiscovery, now() + (delay or 30) + math.random() * 15) end
end
local function queue(s, message)
  if #s.control >= MAX_QUEUE then return false end
  for _, value in ipairs(s.control) do if value == message then return true end end
  s.control[#s.control + 1] = message
  return true
end
local function session(id, sender, address, initiator, negotiatedScope, canonical)
  local source = canonical and index or legacyIndex
  return { id = id, peer = sender, address = address, initiator = initiator, source = source,
    wireScope = negotiatedScope or scopeHash, canonical = canonical,
    localRevision = source.localRevision,
    control = {}, streams = {}, wanted = {}, bucketHashes = {}, bucketCount = 0,
    completed = {}, completedOrder = {}, nextBucket = 1, last = now(), started = now(), ready = false, finishAt = 0 }
end
local function handshake(s)
  return "A|" .. s.id .. "|" .. s.wireScope .. "|" .. build .. "|" .. s.source.root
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
  -- Kept separate from A so older P1 clients still understand the handshake.
  -- They ignore this optional capability and continue requesting one record.
  queue(s, "C|" .. s.id .. "|b")
  announceBuckets(s)
end
local function field(value) return #value .. ":" .. value end
local function legacyRecord(record, incremental)
  -- The second envelope field is the guild scope. Legacy peers require its
  -- exact old spelling; canonical sessions use the stable server spelling.
  local payload = record.payload
  local first, finish, length = payload:find("^(%d+):")
  if not first then return record end
  local cursor = finish + tonumber(length) + 1
  first, finish, length = payload:find("^(%d+):", cursor)
  if not first or finish + tonumber(length) > #payload then return record end
  if payload:sub(finish + 1, finish + tonumber(length)) == scope then return record end
  payload = payload:sub(1, first - 1) .. field(scope) .. payload:sub(finish + tonumber(length) + 1)
  if #payload > MAX_BYTES then return record end
  return { payload = payload, hash = hash(payload, incremental), revision = record.revision }
end
local function batchSize(entry) return #tostring(#entry.key) + 1 + #entry.key + #tostring(entry.size) + 1 + entry.size end
local function delta(previous, value)
  local prefix, suffix, length = 0, 0, math.min(#previous, #value)
  while prefix < length and previous:byte(prefix + 1) == value:byte(prefix + 1) do
    prefix = prefix + 1
    if prefix % 4096 == 0 then coroutine.yield() end
  end
  while suffix < length - prefix and previous:byte(#previous - suffix) == value:byte(#value - suffix) do
    suffix = suffix + 1
    if suffix % 4096 == 0 then coroutine.yield() end
  end
  return field(tostring(prefix)) .. field(tostring(suffix)) .. field(value:sub(prefix + 1, #value - suffix))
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
  if not indexing then
    local localRevision = Virtuous.GetProfessionSharingLocalRevision and Virtuous:GetProfessionSharingLocalRevision()
    indexing = { source = source, generation = generation, localRevision = localRevision, records = {}, buckets = {}, count = 0,
      legacy = { source = source, generation = generation, localRevision = localRevision, records = {}, buckets = {} } }
    for i = 1, BUCKETS do
      indexing.buckets[i] = { keys = {} }
      indexing.legacy.buckets[i] = { keys = indexing.buckets[i].keys }
    end
    local work = indexing
    work.job = coroutine.create(function()
      -- Finish a coherent snapshot even while incoming records advance the
      -- live generation. Restarting on every recipe can prevent an index
      -- from ever becoming available during a large transfer.
      for key, record in pairs(work.source) do
        work.count = work.count + 1
        assert(work.count <= MAX_RECORDS, "Profession index too large")
        if validKey(key) and digest(record.hash) and type(record.payload) == "string" and #record.payload <= MAX_BYTES
          and type(record.revision) == "number" and record.revision == math.floor(record.revision) then
          work.records[key] = record
          work.legacy.records[key] = legacyRecord(record, true)
          local bucket = tonumber(hash(key):sub(1, 8), 16) % BUCKETS + 1
          local keys = work.buckets[bucket].keys; keys[#keys + 1] = key
        end
        coroutine.yield()
      end
      for i = 1, BUCKETS do
        local bucket, legacyBucket = work.buckets[i], work.legacy.buckets[i]
        table.sort(bucket.keys)
        local rows, legacyRows = {}, {}
        for n, key in ipairs(bucket.keys) do
          local record, legacy = work.records[key], work.legacy.records[key]
          rows[#rows + 1] = key .. "," .. string.format("%.0f", record.revision) .. "," .. record.hash .. "," .. #record.payload .. "\n"
          legacyRows[#legacyRows + 1] = key .. "," .. string.format("%.0f", legacy.revision) .. "," .. legacy.hash .. "," .. #legacy.payload .. "\n"
          if n % 25 == 0 then coroutine.yield() end
        end
        bucket.payload = table.concat(rows); bucket.hash = hash(bucket.payload, true)
        legacyBucket.payload = table.concat(legacyRows); legacyBucket.hash = hash(legacyBucket.payload, true)
        coroutine.yield()
      end
      local hashes = {}; for i = 1, BUCKETS do hashes[i] = work.buckets[i].hash end
      work.root = hash(table.concat(hashes))
      hashes = {}; for i = 1, BUCKETS do hashes[i] = work.legacy.buckets[i].hash end
      work.legacy.root = hash(table.concat(hashes))
    end)
  end
  local work = indexing
  local started = debugprofilestop and debugprofilestop()
  for _ = 1, 25 do
    local ok = coroutine.resume(work.job)
    if not ok then rejected("index"); indexing = nil; return end
    if coroutine.status(work.job) == "dead" then
      legacyIndex, work.legacy, work.job = work.legacy, nil, nil
      index, indexing = work, nil
      return
    end
    if started and debugprofilestop() - started >= 1 then return end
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
    entries[#entries + 1] = { key = key, revision = revision, hash = fingerprint, size = size, bucket = tonumber(stream.key), ordinal = count }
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
local function batch(s, stream, payload)
  local requested = s.batch
  assert(requested and tostring(requested.bucket) == stream.key and #payload <= requested.bytes + 2048, "Unrequested profession batch")
  local cursor, entries, seen = 1, {}, {}
  local function take(maximum)
    local finish = payload:find(":", cursor, true)
    assert(finish and finish - cursor <= 6, "Invalid profession batch field")
    local length = number(payload:sub(cursor, finish - 1), maximum, 0)
    assert(length and finish + length <= #payload, "Truncated profession batch field")
    local value = payload:sub(finish + 1, finish + length)
    cursor = finish + length + 1
    return value
  end
  assert(take(1) == "1", "Unknown profession batch encoding")
  local previous = ""
  while cursor <= #payload do
    local key = take(80)
    local prefix, suffix = number(take(6), #previous, 0), number(take(6), #previous, 0)
    assert(prefix and suffix and prefix + suffix <= #previous, "Invalid profession batch delta")
    local middle = take(MAX_BYTES)
    local entry = requested.entries[key]
    assert(entry and not seen[key] and key:match("^r:") and prefix + #middle + suffix == entry.size, "Invalid profession batch record")
    local value = previous:sub(1, prefix) .. middle .. previous:sub(#previous - suffix + 1)
    assert(hash(value, true) == entry.hash, "Damaged profession batch record")
    seen[key] = true
    entries[#entries + 1] = { key = key, payload = value }
    previous = value
    assert(#entries <= MAX_BATCH, "Profession batch too large")
    coroutine.yield()
  end
  assert(#entries == requested.count, "Incomplete profession batch")
  -- Validate all framing and fingerprints before making any record visible.
  for _, entry in ipairs(entries) do
    local valid, changed = Virtuous:AcceptProfessionSharingRecord(entry.key, entry.payload, s.address)
    assert(valid, "Invalid profession dataset")
    s.wanted[entry.key] = nil
    if changed then
      refreshAt = refreshAt or (now() + 3)
      if Virtuous.ScheduleProfessionRecipePull then Virtuous:ScheduleProfessionRecipePull() end
    end
    coroutine.yield()
  end
  s.batch = nil
end
local function complete(s, stream)
  local payload = table.concat(stream.parts)
  s.job = coroutine.create(function()
    assert(#payload == stream.bytes and hash(payload, true) == stream.hash, "Damaged profession transfer")
    if stream.kind == "m" then manifest(s, stream, payload)
    elseif stream.kind == "b" then batch(s, stream, payload)
    else
      local valid, changed = Virtuous:AcceptProfessionSharingRecord(stream.key, payload, s.address)
      assert(valid, "Invalid profession dataset")
      s.wanted[stream.key] = nil
      if changed then
        refreshAt = refreshAt or (now() + 3)
        if Virtuous.ScheduleProfessionRecipePull then Virtuous:ScheduleProfessionRecipePull() end
      end
    end
    s.completed[stream.id] = { key = stream.key, hash = stream.hash }
    s.completedOrder[#s.completedOrder + 1] = stream.id
    if #s.completedOrder > 8 then s.completed[table.remove(s.completedOrder, 1)] = nil end
    queue(s, "K|" .. s.id .. "|" .. stream.id)
  end)
end

function Virtuous:ResetProfessionSharing()
  scope, scopeHash, wireScopeHash, build, selfId, canonicalDiscovery = nil, nil, nil, nil, nil, nil
  index, legacyIndex, indexing, currentSession, offer, waitingOffer, refreshAt = nil, nil, nil, nil, nil, nil, nil
  lastDataGeneration = nil
  leases = {}
end
function Virtuous:ProfessionSharingStatus()
  local value = status() or {}
  value.phase = currentSession and (currentSession.ready and "exchange" or "handshake")
    or (waitingOffer and "waiting" or (indexing and "indexing" or (scope and "idle" or "unavailable")))
  value.peer = currentSession and currentSession.address or (waitingOffer and waitingOffer.address)
  value.indexGeneration = index and index.generation or nil
  value.dataGeneration = Virtuous.GetProfessionSharingGeneration and Virtuous:GetProfessionSharingGeneration()
  return value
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
  local wireScope = self.ProfessionSharingWireScope and self:ProfessionSharingWireScope() or current
  scope, scopeHash, wireScopeHash, build = current, hash(current), hash(wireScope), tostring(clientBuild)
  selfId = hash(self:GuildPeerIdentity(UnitName("player")) or tostring(UnitName("player")):lower())
  nextDiscovery = now() + 8 + math.random() * 32
end

function Virtuous:ReceiveProfessionMessage(prefix, message, channel, sender)
  if prefix ~= PREFIX or type(message) ~= "string" then return end
  received(message, channel, sender)
  if #message > 240 then rejected("frame"); return end
  if not scope or self:GuildScope() ~= scope then rejected("scope"); return end
  local identity = self:GuildPeerIdentity(sender)
  if not identity then rejected("identity"); return end
  if identity == self:GuildPeerIdentity(UnitName("player")) or hash(identity) == selfId then return end
  local diagnostic = status()
  if diagnostic then diagnostic.lastPeerReceiveAt, diagnostic.lastPeerSender, diagnostic.lastPeerType = time(), tostring(sender):sub(1, 160), message:sub(1, 1) end
  if channel == "GUILD" then
    local remoteScope, remoteBuild, root = message:match("^S|([%da-f]+)|(%d+)|([%da-f]+)$")
    local expectedScope = scopeHash
    local canonical = not remoteScope
    if not remoteScope then
      local claim
      remoteScope, remoteBuild, root, claim = message:match("^T|([%da-f]+)|(%d+)|([%da-f]+)|([%da-f]+)$")
      if not remoteScope then remoteScope, remoteBuild, root = message:match("^T|([%da-f]+)|(%d+)|([%da-f]+)$"); claim = "0" end
      if remoteScope and not compatibleClub(claim) then rejected("scope"); return end
      expectedScope = wireScopeHash
    end
    if remoteScope then
      local source = canonical and index or legacyIndex
      if remoteScope ~= expectedScope then rejected("scope"); return end
      if remoteBuild ~= build then rejected("build"); return end
      if not digest(root) then rejected("frame"); return end
      if not source or source.root == root or currentSession or waitingOffer or (leases[identity] or 0) > now() or combat() then return end
      if not offer or identity < offer.peer then offer = { peer = identity, address = sender, wireScope = remoteScope, canonical = canonical, due = now() + 1 + math.random() * 5 } end
      return
    end
    local target, negotiatedScope, canonicalOffer
    target, root = message:match("^O|([%da-f]+)|([%da-f]+)$")
    if target then negotiatedScope = scopeHash
    else
      canonicalOffer = true
      local claim
      target, root, negotiatedScope, claim = message:match("^O|([%da-f]+)|([%da-f]+)|([%da-f]+)|([%da-f]+)$")
      if not target then target, root, negotiatedScope = message:match("^O|([%da-f]+)|([%da-f]+)|([%da-f]+)$"); claim = "0" end
      if negotiatedScope ~= wireScopeHash or not compatibleClub(claim) then rejected("scope"); return end
    end
    local source = canonicalOffer and index or legacyIndex
    if not digest(target) or not digest(root) or not source then return end
    if offer and hash(offer.peer) == target then leases[offer.peer] = now() + 45; offer = nil end
    if target ~= selfId or currentSession or source.root == root or combat() then return end
    if waitingOffer then
      -- Two peers may broadcast their offers in the same frame. Elect one
      -- initiator instead of both waiting for a handshake that never comes.
      -- Older peers cannot break this tie, so start a handshake here and
      -- resolve simultaneous handshakes below when both peers are updated.
      if waitingOffer.peer ~= identity then return end
      waitingOffer = nil
    end
    serial = serial + 1
    local id = hash(selfId .. tostring(time()) .. serial):sub(1, 12)
    currentSession = session(id, identity, sender, true, negotiatedScope, canonicalOffer)
    offer = nil
    queue(currentSession, handshake(currentSession))
    return
  end
  if channel ~= "WHISPER" or combat() then return end
  local sid, remoteScope, remoteBuild, root = message:match("^A|([%da-f]+)|([%da-f]+)|(%d+)|([%da-f]+)$")
  if sid then
    if #sid ~= 12 or not digest(root) then rejected("frame"); return end
    if remoteScope ~= scopeHash and remoteScope ~= wireScopeHash then rejected("scope"); return end
    if remoteBuild ~= build then rejected("build"); return end
    if not index then return end
    if not currentSession then
      if not waitingOffer or waitingOffer.peer ~= identity or waitingOffer.wireScope ~= remoteScope or now() - waitingOffer.at > 20 then rejected("handshake"); return end
      currentSession = session(sid, identity, sender, false, remoteScope, waitingOffer.canonical); waitingOffer = nil
      queue(currentSession, handshake(currentSession))
    elseif currentSession.peer == identity and currentSession.id ~= sid and currentSession.initiator and not currentSession.ready then
      -- Both updated peers may initiate after reciprocal offers. Keep the
      -- lower identity's session; an older waiting peer simply accepts our
      -- first A and needs no protocol update to participate.
      if selfId < hash(identity) then return end
      local canonical = remoteScope == wireScopeHash and (wireScopeHash ~= scopeHash or currentSession.canonical)
      currentSession = session(sid, identity, sender, false, remoteScope, canonical)
      queue(currentSession, handshake(currentSession))
    end
    local s = currentSession
    if s.id ~= sid or s.peer ~= identity or s.wireScope ~= remoteScope then rejected("handshake"); return end
    s.last, s.remoteRoot = now(), root
    if not s.initiator then queue(s, handshake(s)) end
    ready(s); return
  end
  local s = currentSession
  if not s or s.peer ~= identity or message:sub(3, 14) ~= s.id or message:sub(15, 15) ~= "|" then return end
  s.last = now()
  local body = message:sub(16)
  if message:sub(1, 2) == "C|" then
    if body == "b" and not s.batchCapable then
      s.batchCapable = true
      queue(s, "C|" .. s.id .. "|b")
    end
  elseif message:sub(1, 2) == "B|" then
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
  elseif message:sub(1, 2) == "Q|" then
    -- A valid batch request is itself proof of capability if its C was lost.
    if not s.batchCapable then s.batchCapable = true; queue(s, "C|" .. s.id .. "|b") end
    local bucket, positions = body:match("^(%d+)|([%d,]+)$")
    bucket = number(bucket, BUCKETS)
    if not bucket or not positions or #positions > MAX_BATCH * 5 then return end
    if s.buildJob then return end
    local records, seen, bytes, count = {}, {}, 0, 0
    for position in positions:gmatch("[^,]+") do
      local ordinal = number(position, 2048)
      local key = ordinal and s.source.buckets[bucket].keys[ordinal]
      if not key or not key:match("^r:") or seen[key] then return end
      local record = s.source.records[key]
      local size = batchSize({ key = key, size = #record.payload })
      bytes, count, seen[key] = bytes + size, count + 1, true
      if bytes > MAX_BYTES or count > MAX_BATCH then return end
      records[#records + 1] = { key = key, payload = record.payload }
    end
    if count == 0 or positions:sub(1, 1) == "," or positions:sub(-1) == "," or positions:find(",,", 1, true) then return end
    s.buildJob = coroutine.create(function()
      local pieces, previous = { field("1") }, ""
      for _, record in ipairs(records) do
        pieces[#pieces + 1] = field(record.key) .. delta(previous, record.payload)
        previous = record.payload
        coroutine.yield()
      end
      local payload = table.concat(pieces)
      startStream(s, "b", tostring(bucket), payload, hash(payload, true))
    end)
  elseif message:sub(1, 2) == "H|" then
    local id, kind, key, fingerprint, total, bytes = body:match("^(%d+)|([mdb])|([^|]+)|([%da-f]+)|(%d+)|(%d+)$")
    total, bytes = number(total, math.ceil(MAX_BYTES / CHUNK)), number(bytes, MAX_BYTES, 0)
    if not id or #id > 12 or not total or not bytes or not digest(fingerprint) or total ~= math.max(1, math.ceil(bytes / CHUNK)) or s.job then return end
    if s.completed[id] and s.completed[id].key == key and s.completed[id].hash == fingerprint then queue(s, "K|" .. s.id .. "|" .. id); return end
    if s.incoming then return end
    if kind == "m" then
      local bucket = number(key, BUCKETS)
      if not bucket or s.manifest ~= bucket or s.bucketHashes[bucket] ~= fingerprint then return end
    elseif kind == "b" then
      if not s.batchCapable or not s.batch or tostring(s.batch.bucket) ~= key or bytes > s.batch.bytes + 2048 then return end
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
  elseif message:sub(1, 2) == "U|" then
    if s.batchCapable and body == "" then closeSession(0) end
  elseif message:sub(1, 2) == "F|" then s.peerFinished = true end
end

local function workSession(s)
  if not Virtuous:GuildPeerOnline(s.address) or now() - s.last > 60 or now() - s.started > 900 then closeSession(); return end
  if s.job then
    local ok = coroutine.resume(s.job)
    if not ok then rejected("record"); closeSession(); return end
    if coroutine.status(s.job) == "dead" then s.job = nil end
  end
  if s.buildJob then
    local ok = coroutine.resume(s.buildJob)
    if not ok then rejected("record"); closeSession(); return end
    if coroutine.status(s.buildJob) == "dead" then s.buildJob = nil end
  end
  local localRevision = Virtuous.GetProfessionSharingLocalRevision and Virtuous:GetProfessionSharingLocalRevision()
  local generation = Virtuous.GetProfessionSharingGeneration and Virtuous:GetProfessionSharingGeneration()
  if s.batchCapable and localRevision and localRevision ~= s.localRevision and index and index.generation == generation
    and not s.renewing and not s.incoming and not s.outgoing and not s.job and not s.buildJob and #s.streams == 0 then
    -- A new observation by this character should return to peers promptly,
    -- even while a large catalogue snapshot is still being transferred.
    s.renewing = true
    queue(s, "U|" .. s.id .. "|")
  end
  if #s.control > 0 then
    if send(s.control[1], "WHISPER", s.address) then
      local renewing = s.control[1]:sub(1, 2) == "U|"
      table.remove(s.control, 1); s.last = now()
      if renewing then closeSession(0) end
    end
    return
  end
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
  local wanted, character, recipe = 0, nil, nil
  for key, entry in pairs(s.wanted) do
    wanted = wanted + 1
    if now() - (entry.at or -100) > 10 then
      if key:match("^c:") then
        if not character or key < character.key then character = entry end
      elseif not recipe or key < recipe.key then recipe = entry end
    end
  end
  -- Current character datasets take priority over metadata. A small initial
  -- metadata batch also gives fresh addon-only clients recipe candidates.
  local canRequest = not s.incoming and not s.job and not s.batch
  local entry = character or recipe
  if canRequest and entry then
    if s.batchCapable and entry.key:match("^r:") then
      local entries, positions, bytes, count = {}, {}, 0, 0
      local candidates = {}
      for key, candidate in pairs(s.wanted) do
        if key:match("^r:") and candidate.bucket == entry.bucket then candidates[#candidates + 1] = candidate end
      end
      table.sort(candidates, function(left, right) return left.ordinal < right.ordinal end)
      for _, candidate in ipairs(candidates) do
        local size = batchSize(candidate)
        if count < MAX_BATCH and bytes + size <= MAX_BYTES - 2048 then
          entries[candidate.key] = candidate
          positions[#positions + 1] = candidate.ordinal
          bytes, count = bytes + size, count + 1
        end
      end
      if count > 0 then
        s.batch = { bucket = entry.bucket, entries = entries, count = count, bytes = bytes,
          request = "Q|" .. s.id .. "|" .. entry.bucket .. "|" .. table.concat(positions, ","), at = now() }
        queue(s, s.batch.request)
        return
      end
    end
    -- One unusually large metadata record can still use the legacy path.
    queue(s, "R|" .. s.id .. "|" .. entry.key .. "|" .. entry.hash); entry.at = now()
    return
  end
  if s.batch and not s.incoming and not s.job and now() - s.batch.at > 10 then
    queue(s, s.batch.request); s.batch.at = now(); return
  end
  if s.bucketCount == BUCKETS and not s.manifest and (wanted < 16 or s.batchCapable) and canRequest then
    while s.nextBucket <= BUCKETS and s.bucketHashes[s.nextBucket] == s.source.buckets[s.nextBucket].hash do s.nextBucket = s.nextBucket + 1 end
    if s.nextBucket <= BUCKETS then
      s.manifest = s.nextBucket; s.nextBucket = s.nextBucket + 1; s.manifestAt = now()
      queue(s, "M|" .. s.id .. "|" .. s.manifest)
    end
  elseif s.manifest and now() - s.manifestAt > 15 and not s.incoming and not s.job and not s.batch then
    queue(s, "M|" .. s.id .. "|" .. s.manifest); s.manifestAt = now()
  end
  if s.bucketCount == BUCKETS and s.nextBucket > BUCKETS and not s.manifest and wanted == 0 and not s.outgoing and #s.streams == 0 and not s.incoming and not s.job and not s.buildJob and not s.batch then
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
    refreshAt = refreshAt or (now() + 3)
  end
  if refreshAt and now() >= refreshAt then
    refreshAt = nil
    if Virtuous.ProfessionSharingRefreshNeeded then Virtuous:ProfessionSharingRefreshNeeded()
    elseif Virtuous.Refresh then Virtuous:Refresh() end
  end
  if currentSession then workSession(currentSession); return end
  if waitingOffer then if not Virtuous:GuildPeerOnline(waitingOffer.address) or now() - waitingOffer.at > 20 then waitingOffer = nil end; return end
  for peer, deadline in pairs(leases) do if deadline <= now() then leases[peer] = nil end end
  if not index then return end
  if offer and now() >= offer.due then
    if not Virtuous:GuildPeerOnline(offer.address) then offer = nil; return end
    local suffix = offer.canonical and ("|" .. offer.wireScope .. "|" .. clubClaim()) or ""
    local source = offer.canonical and index or legacyIndex
    if send("O|" .. hash(offer.peer) .. "|" .. source.root .. suffix, "GUILD") then
      waitingOffer = { peer = offer.peer, address = offer.address, wireScope = offer.wireScope, canonical = offer.canonical, at = now() }; offer = nil
    end
    return
  end
  if canonicalDiscovery then
    if send("T|" .. wireScopeHash .. "|" .. build .. "|" .. index.root .. "|" .. clubClaim(), "GUILD") then canonicalDiscovery = nil end
    return
  end
  if now() >= nextDiscovery then
    if send("S|" .. scopeHash .. "|" .. build .. "|" .. legacyIndex.root, "GUILD") then
      nextDiscovery = now() + 180 + math.random() * 60
      -- A peer's late guild/realm metadata can use a different legacy scope
      -- even when ours is already canonical. Advertise both P1 variants.
      canonicalDiscovery = true
    end
  end
end)
