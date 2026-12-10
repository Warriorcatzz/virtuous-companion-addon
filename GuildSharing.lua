local _, Virtuous = ...

-- Only guild-visible display data belongs in this protocol. In particular,
-- never serialize the account database, tickets, characters or officerTools.
local PREFIX = "VIRTUOUS_G1"
local CHUNK = 180
local MAX_BYTES = 131072
local MAX_CHUNKS = math.ceil(MAX_BYTES / CHUNK)
local MAX_TEAMS, MAX_RAIDS, MAX_SIGNUPS, MAX_DIRECTORY = 30, 60, 100, 2500
local incoming, outgoing, requests, roster = {}, nil, {}, {}
local rosterByGUID, rosterMembers = {}, {}
local unreachablePeers, whisperAttempts = {}, {}
local lastPeerRefreshAt = -1000
local offers, requested, transferQueue, announcements = {}, {}, {}, {}
local activeScope, responseAt, requestAt, accessRequestAt, characterRequestAt, elapsed, sequence = nil, nil, nil, nil, nil, 0, 0
local registered = false
local lastBroadcast = -1000
local lastAddonSend = -1000
local recordCache, contentCache, accessCache = {}, setmetatable({}, { __mode = "k" }), nil
local rosterGeneration = 0

local function clock() return GetTime() end
local function key(value) return tostring(value or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ") end
local function realmKey(value) return key(value):gsub("[%s%-]", "") end

local function revision(value)
  if type(value) ~= "string" then return nil end
  local stamp = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T")
  if stamp then
    local y, m, d, h, minute, s = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
    if not y then return nil end
    value = y .. m .. d .. h .. minute .. s
  end
  if not value:match("^%d%d%d%d%d%d%d%d%d%d%d%d%d%d$") then return nil end
  local oldest = date("!%Y%m%d%H%M%S", time() - 7 * 86400)
  local newest = date("!%Y%m%d%H%M%S", time() + 300)
  if value < oldest or value > newest then return nil end
  return value
end

local function text(value, limit, required)
  assert(type(value) == "string" and #value <= limit and not value:find("%c"), "Invalid guild text")
  assert(not required or value ~= "", "Missing guild text")
  return value
end

local function sortedKeys(values)
  local result = {}
  for name in pairs(values or {}) do result[#result + 1] = name end
  table.sort(result)
  return result
end

local function fingerprint(value)
  local a, b, rolling = 1, 0, 5381
  for index = 1, #value do
    local byte = value:byte(index)
    a = (a + byte) % 65521; b = (b + a) % 65521
    rolling = (rolling * 33 + byte) % 4294967296
  end
  return string.format("%08x%08x", b * 65536 + a, rolling)
end

-- Fixed-schema netstrings, not Lua source or a general table serializer.
local function encode(snapshot, forHash)
  local fields = {}
  local function put(value) value = tostring(value); fields[#fields + 1] = #value .. ":" .. value end
  put(text(snapshot.scope, 100, true))
  local directory = snapshot.directory
  local stamp = directory and assert(revision(directory.revision)) or "0"
  put(forHash and "0" or stamp)
  local rows = directory and directory.rows or {}
  assert(#rows <= MAX_DIRECTORY)
  put(#rows)
  for _, row in ipairs(rows) do put(text(row.wowName, 100, true)); put(text(row.discordName, 200, true)) end
  local teams = sortedKeys(snapshot.teams)
  assert(#teams <= MAX_TEAMS)
  put(#teams)
  for _, name in ipairs(teams) do
    local team = snapshot.teams[name]
    put(text(name, 100, true)); stamp = assert(revision(team.revision)); put(forHash and "0" or stamp)
    assert(#team.raids <= MAX_RAIDS); put(#team.raids)
    for _, raid in ipairs(team.raids) do
      put(text(tostring(raid.id), 80, true)); put(text(raid.title, 200, true)); put(text(raid.startsAt, 40, true))
      assert(#raid.signups <= MAX_SIGNUPS); put(#raid.signups)
      for _, signup in ipairs(raid.signups) do put(text(signup.characterName, 100, true)) end
    end
  end
  local result = table.concat(fields)
  assert(#result <= MAX_BYTES, "Guild snapshot is too large")
  return result
end

local function decode(payload)
  local cursor = 1
  local function get(limit)
    local first, last, count = payload:find("^(%d+):", cursor)
    assert(first and last - first <= 6, "Invalid guild field")
    count = tonumber(count)
    assert(count and count <= limit and last + count <= #payload, "Invalid guild length")
    cursor = last + count + 1
    return payload:sub(last + 1, last + count)
  end
  local function count(limit)
    local value = get(5)
    assert(value:match("^%d+$"), "Invalid guild count")
    value = tonumber(value); assert(value <= limit); return value
  end
  local snapshot = { scope = text(get(100), 100, true), teams = {} }
  local stamp = get(14)
  assert(stamp == "0" or revision(stamp), "Invalid guild revision")
  local rows = {}
  for index = 1, count(MAX_DIRECTORY) do rows[index] = { wowName = text(get(100), 100, true), discordName = text(get(200), 200, true) } end
  assert(stamp ~= "0" or #rows == 0)
  if stamp ~= "0" then snapshot.directory = { revision = stamp, rows = rows } end
  for _ = 1, count(MAX_TEAMS) do
    local name = text(get(100), 100, true)
    assert(not snapshot.teams[name], "Duplicate guild team")
    local team = { revision = assert(revision(get(14))), raids = {} }
    local ids = {}
    for index = 1, count(MAX_RAIDS) do
      local raid = { id = text(get(80), 80, true), title = text(get(200), 200, true), startsAt = text(get(40), 40, true), signups = {} }
      assert(not ids[raid.id], "Duplicate raid"); ids[raid.id] = true
      for signup = 1, count(MAX_SIGNUPS) do raid.signups[signup] = { characterName = text(get(100), 100, true) } end
      team.raids[index] = raid
    end
    snapshot.teams[name] = team
  end
  assert(cursor == #payload + 1, "Unexpected guild fields")
  return snapshot
end

-- Access is an additive dataset. Older G1 clients reject the short "a"
-- dataset identifier before requesting it; their raid/directory codec stays
-- unchanged. Only public character aliases and exact event IDs cross here.
local function encodeAccess(snapshot, forHash)
  local access, fields, bytes = snapshot.access, {}, 0
  local function put(value)
    value = tostring(value)
    local field = #value .. ":" .. value
    bytes = bytes + #field
    assert(bytes <= MAX_BYTES, "Raid access snapshot is too large")
    fields[#fields + 1] = field
  end
  put(text(snapshot.scope, 100, true))
  local stamp = assert(revision(access.revision), "Invalid raid access revision")
  put(forHash and "0" or stamp)
  assert(type(access.rows) == "table" and #access.rows <= MAX_DIRECTORY)
  local rows, seen, events, eventSet, sets, setKeys = {}, {}, {}, {}, {}, {}
  for _, row in ipairs(access.rows) do
    local name = text(row.wowName, 100, true)
    local sortKey = key(name)
    assert(not seen[sortKey], "Duplicate raid access alias")
    seen[sortKey] = true
    assert(type(row.raidIds) == "table" and #row.raidIds <= MAX_RAIDS)
    local ids, unique = {}, {}
    for _, id in ipairs(row.raidIds) do
      id = text(tostring(id), 80, true)
      assert(not unique[id], "Duplicate raid access event")
      unique[id], ids[#ids + 1] = true, id
      if not eventSet[id] then eventSet[id], events[#events + 1] = true, id end
    end
    table.sort(ids)
    local signature = table.concat(ids, "\031")
    if not sets[signature] then sets[signature], setKeys[#setKeys + 1] = ids, signature end
    rows[#rows + 1] = { wowName = name, signature = signature, sortKey = sortKey }
  end
  assert(#events <= MAX_TEAMS * MAX_RAIDS)
  table.sort(events); put(#events)
  local eventPositions = {}
  for index, id in ipairs(events) do eventPositions[id] = index; put(id) end
  table.sort(setKeys); put(#setKeys)
  local setPositions = {}
  for index, signature in ipairs(setKeys) do
    setPositions[signature] = index
    local ids = sets[signature]; put(#ids)
    for _, id in ipairs(ids) do put(eventPositions[id]) end
  end
  table.sort(rows, function(a, b) return a.sortKey < b.sortKey end)
  put(#rows)
  for _, row in ipairs(rows) do put(row.wowName); put(setPositions[row.signature]) end
  return table.concat(fields)
end

local function decodeAccess(payload)
  assert(type(payload) == "string" and #payload <= MAX_BYTES, "Raid access snapshot is too large")
  local cursor = 1
  local function get(limit)
    local first, last, length = payload:find("^(%d+):", cursor)
    assert(first and last - first <= 6, "Invalid raid access field")
    length = tonumber(length)
    assert(length and length <= limit and last + length <= #payload, "Invalid raid access length")
    cursor = last + length + 1
    return payload:sub(last + 1, last + length)
  end
  local function count(limit)
    local value = get(5)
    assert(value:match("^%d+$") and tonumber(value) <= limit, "Invalid raid access count")
    return tonumber(value)
  end
  local data = { scope = text(get(100), 100, true), access = { revision = assert(revision(get(14))), rows = {} }, teams = {} }
  local events, sets, seenEvents = {}, {}, {}
  for index = 1, count(MAX_TEAMS * MAX_RAIDS) do
    local id = text(get(80), 80, true)
    assert(not seenEvents[id], "Duplicate raid access event")
    events[index], seenEvents[id] = id, true
  end
  for index = 1, count(MAX_DIRECTORY) do
    local ids, seen = {}, {}
    for event = 1, count(MAX_RAIDS) do
      local position = count(#events)
      assert(position > 0 and not seen[position], "Invalid raid access event reference")
      ids[event], seen[position] = events[position], true
    end
    sets[index] = ids
  end
  local aliases = {}
  for index = 1, count(MAX_DIRECTORY) do
    local row = { wowName = text(get(100), 100, true) }
    local alias = key(row.wowName)
    assert(not aliases[alias], "Duplicate raid access alias")
    aliases[alias] = true
    local position = count(#sets)
    assert(position > 0, "Invalid raid access set reference")
    row.raidIds = sets[position]
    data.access.rows[index] = row
  end
  assert(cursor == #payload + 1, "Unexpected raid access fields")
  return data
end

local function accessHashPayload(payload)
  -- The wire/hash access forms differ only in the revision field. Reuse an
  -- already encoded immutable payload instead of sorting the full map twice.
  local _, finish, length = payload:find("^(%d+):")
  local cursor = finish + tonumber(length) + 1
  local first
  first, finish, length = payload:find("^(%d+):", cursor)
  return payload:sub(1, first - 1) .. "1:0" .. payload:sub(finish + tonumber(length) + 1)
end

-- Optional character-owner links use a separate dataset. Legacy clients keep
-- their two-field Discord directory and ignore the new dataset identifier.
local function encodeCharacterLinks(snapshot, forHash)
  local links, rows = snapshot.characterLinks, {}
  for _, row in ipairs(links.rows) do
    rows[#rows + 1] = { wowName = row.wowName, discordName = text(row.ownerCharacter, 100, true) }
  end
  return encode({ scope = snapshot.scope, teams = {}, directory = { revision = links.revision, rows = rows } }, forHash)
end
local function decodeCharacterLinks(payload)
  local decoded = decode(payload)
  assert(decoded.directory and not next(decoded.teams), "Invalid character links")
  local rows = {}
  for _, row in ipairs(decoded.directory.rows) do
    rows[#rows + 1] = { wowName = row.wowName, ownerCharacter = text(row.discordName, 100, true) }
  end
  return { scope = decoded.scope, teams = {}, characterLinks = { revision = decoded.directory.revision, rows = rows } }
end

local function newer(current, candidate, scope, name)
  if current == candidate then return false end
  if not current or candidate.revision > current.revision then return true end
  if candidate.revision ~= current.revision then return false end
  -- Syncs can finish in the same second. Resolve ties deterministically so
  -- peers converge instead of repeatedly exchanging equally dated records.
  local function content(value)
    local cached = contentCache[value]
    if cached and cached.scope == scope and cached.name == name and cached.revision == value.revision then return cached.hash end
    local hash
    if name == "@characters" then hash = fingerprint(encodeCharacterLinks({ scope = scope, characterLinks = value }, true))
    elseif name == "@access" then hash = fingerprint(encodeAccess({ scope = scope, access = value }, true))
    elseif value.rows then hash = fingerprint(encode({ scope = scope, directory = value, teams = {} }, true))
    else hash = fingerprint(encode({ scope = scope, teams = { [name] = value } }, true)) end
    contentCache[value] = { scope = scope, name = name, revision = value.revision, hash = hash }
    return hash
  end
  return content(candidate) > content(current)
end

local function merge(target, source)
  if not source or source.scope ~= target.scope then return end
  if source.directory and revision(source.directory.revision) and newer(target.directory, source.directory, target.scope) then target.directory = source.directory end
  if source.access and revision(source.access.revision) and newer(target.access, source.access, target.scope, "@access") then target.access = source.access end
  if source.characterLinks and revision(source.characterLinks.revision) and newer(target.characterLinks, source.characterLinks, target.scope, "@characters") then target.characterLinks = source.characterLinks end
  for name, team in pairs(source.teams or {}) do
    if revision(team.revision) and newer(target.teams[name], team, target.scope, name) then target.teams[name] = team end
  end
end

function Virtuous:GetGuildSharedData()
  local scope = self:GuildScope()
  local shared = VirtuousAddonDB.guildShared
  if not scope or not shared or shared.scope ~= scope then return nil end
  if shared.directory and not revision(shared.directory.revision) then shared.directory = nil end
  if shared.access and not revision(shared.access.revision) then shared.access = nil end
  if shared.characterLinks and not revision(shared.characterLinks.revision) then shared.characterLinks = nil end
  for name, team in pairs(shared.teams or {}) do if not revision(team.revision) then shared.teams[name] = nil end end
  if not shared.directory and not shared.access and not shared.characterLinks and not next(shared.teams or {}) then return nil end
  return shared
end

local function snapshot()
  local result = { scope = Virtuous:GuildScope(), teams = {} }
  merge(result, Virtuous:GetGuildSharedData())
  merge(result, VirtuousAddonDB.desktopPublic)
  return result
end

local function encodedSnapshot()
  if not Virtuous:IsGuildMember() then return nil end
  local data = snapshot()
  if not data.directory and not next(data.teams) then return nil end
  local ok, payload = pcall(encode, data)
  if ok then return payload, fingerprint(payload) end
end

function Virtuous:RecordDesktopGuildData()
  local scope, stamp = self:GuildScope(), revision(VirtuousAddonDB.lastSyncAt)
  if not scope or not stamp then return end
  local previous = VirtuousAddonDB.desktopPublic
  local public = { scope = scope, teams = {}, directory = { revision = stamp, rows = {} }, characterLinks = { revision = stamp, rows = {} } }
  -- Keep empty snapshots for previously seen teams so a cancelled last raid
  -- is removed from peers as well. Different teams retain separate revisions.
  if previous and previous.scope == scope then
    for name in pairs(previous.teams or {}) do public.teams[name] = { revision = stamp, raids = {} } end
  end
  for _, row in ipairs(VirtuousAddonDB.discordRoster or {}) do
    public.directory.rows[#public.directory.rows + 1] = { wowName = row.wowName, discordName = row.discordName }
    if type(row.ownerCharacter) == "string" and row.ownerCharacter ~= "" then
      public.characterLinks.rows[#public.characterLinks.rows + 1] = { wowName = row.wowName, ownerCharacter = row.ownerCharacter }
    end
  end
  local guildRaids = type(VirtuousAddonDB.guildRaids) == "table" and VirtuousAddonDB.guildRaids or VirtuousAddonDB.raids or {}
  for _, raid in ipairs(guildRaids) do
    local name = raid.teamName or raid.team
    if type(name) == "string" and name ~= "" then
      local team = public.teams[name] or { revision = stamp, raids = {} }
      public.teams[name] = team
      local shared = { id = raid.id, title = raid.title or "Raid", startsAt = raid.startsAt or "", signups = {} }
      for _, signup in ipairs(raid.signups or {}) do
        if type(signup.characterName) == "string" and signup.characterName ~= "" then shared.signups[#shared.signups + 1] = { characterName = signup.characterName } end
      end
      team.raids[#team.raids + 1] = shared
    end
  end
  local access = VirtuousAddonDB.raidAccess
  local accessStamp = type(access) == "table" and revision(access.revision)
  if accessStamp then
    local valid = pcall(encodeAccess, { scope = scope, access = access })
    if valid then public.access = { revision = accessStamp, rows = access.rows } end
  end
  local ok = pcall(encode, public)
  if ok and pcall(encodeCharacterLinks, public) then
    VirtuousAddonDB.desktopPublic = public
    if activeScope == scope then responseAt = clock() + 1 + math.random() * 4 end
  end
end

local function currentRaidAccess()
  if not Virtuous:IsGuildMember() then return nil end
  local data = snapshot().access
  if not data or not revision(data.revision) then return nil end
  local guid = UnitGUID and UnitGUID("player")
  local verifiedName = guid and Virtuous.GuildPeerNameByGUID and Virtuous:GuildPeerNameByGUID(guid)
  local identity = Virtuous:GuildPeerIdentity(verifiedName or UnitName("player"))
  if not identity then return nil end
  local cached = accessCache
  local scope = Virtuous:GuildScope()
  if cached and cached.source == data and cached.revision == data.revision and cached.scope == scope
    and cached.rosterGeneration == rosterGeneration and cached.identity == identity and cached.guid == guid then
    return cached.allowed ~= false and cached.allowed or nil
  end
  local allowed, signature
  for _, row in ipairs(data.rows or {}) do
    if Virtuous:GuildPeerIdentity(row.wowName) == identity then
      local ids, selected = {}, {}
      for _, id in ipairs(row.raidIds) do selected[tostring(id)] = true; ids[#ids + 1] = tostring(id) end
      table.sort(ids)
      local candidate = table.concat(ids, "\031")
      -- Full and short aliases must agree. An ambiguous/conflicting mapping
      -- never turns into a union of unrelated members' permissions.
      if signature and candidate ~= signature then allowed = nil; break end
      allowed, signature = selected, candidate
    end
  end
  accessCache = { source = data, revision = data.revision, scope = scope, rosterGeneration = rosterGeneration,
    identity = identity, guid = guid, allowed = allowed or false }
  return allowed
end

function Virtuous:IsRaidAccessReady()
  return self:IsGuildMember() and (self:HasDesktopData() or currentRaidAccess() ~= nil)
end

function Virtuous:RaidEmptyMessage()
  if not self:IsRaidAccessReady() then return "Waiting for your raid team information." end
  return "No upcoming raids for your teams."
end

function Virtuous:CanViewRaid(raid)
  if not self:IsGuildMember() then return false end
  local id = type(raid) == "table" and raid.id or raid
  if id == nil then return false end
  id = tostring(id)
  if self:HasDesktopData() then
    for _, personal in ipairs(VirtuousAddonDB.raids or {}) do if tostring(personal.id) == id then return true end end
    return false
  end
  local access = currentRaidAccess()
  return access and access[id] == true or false
end

function Virtuous:VisibleRaids()
  if not self:IsGuildMember() then return {} end
  if self:HasDesktopData() then return VirtuousAddonDB.raids or {} end
  local access = currentRaidAccess()
  if not access then return {} end
  local result, seen = {}, {}
  for name, team in pairs(snapshot().teams) do
    for _, raid in ipairs(team.raids) do
      if access[tostring(raid.id)] and not seen[raid.id] then
        local signups = {}
        for _, signup in ipairs(raid.signups) do signups[#signups + 1] = { characterName = signup.characterName:gsub("|", "||") } end
        result[#result + 1] = { id = raid.id, title = raid.title:gsub("|", "||"), teamName = name:gsub("|", "||"), startsAt = raid.startsAt, signups = signups, guildShared = true }
        seen[raid.id] = true
      end
    end
  end
  table.sort(result, function(a, b) if a.startsAt == b.startsAt then return a.id < b.id end; return a.startsAt < b.startsAt end)
  return result
end

function Virtuous:VisibleDiscordRoster()
  if not self:IsGuildMember() then return {} end
  local directory = snapshot().directory
  return directory and directory.rows or (self:HasDesktopData() and VirtuousAddonDB.discordRoster) or {}
end

local emptyCharacterLinks = {}
function Virtuous:VisibleCharacterLinks()
  if not self:IsGuildMember() then return emptyCharacterLinks end
  local links = snapshot().characterLinks
  return links and links.rows or emptyCharacterLinks
end

function Virtuous:RefreshGuildPeers()
  rosterGeneration, accessCache = rosterGeneration + 1, nil
  local previousMembers = rosterMembers
  roster, rosterByGUID, rosterMembers = {}, {}, {}
  if not self:IsGuildMember() then return end
  local function add(alias, identity)
    if roster[alias] == nil then roster[alias] = identity elseif roster[alias] ~= identity then roster[alias] = false end
  end
  local total = GetNumGuildMembers and tonumber((GetNumGuildMembers())) or 0
  for index = 1, total do
    local info = { GetGuildRosterInfo(index) }
    local name, guid = info[1], info[17]
    if name then
      local displayName = name:match("^[^-]+")
      local identity = key(displayName)
      add(key(name), identity)
      add(identity, identity)
      add(identity:match("^%S+"), identity)
      local member = rosterMembers[identity]
      if not member then member = { identity = identity, name = displayName }; rosterMembers[identity] = member end
      member.whisperName, member.presenceKnown = name, type(info[9]) == "boolean"
      member.online = member.online or info[9] == true
      if type(guid) == "string" and guid ~= "" then
        if member.guid == nil then member.guid = guid elseif member.guid ~= guid then member.guid = false end
        local known = rosterByGUID[guid]
        if known == nil then rosterByGUID[guid] = member elseif known == false or known.identity ~= identity then rosterByGUID[guid] = false end
      end
    end
  end
  for identity in pairs(unreachablePeers) do
    local previous, current = previousMembers[identity], rosterMembers[identity]
    -- Repeated stale-online roster updates are not evidence of recovery.
    if previous and current and previous.online == false and current.online then unreachablePeers[identity] = nil end
  end
end

local function guildSender(sender)
  local exact = roster[key(sender)]
  if exact then return exact end
  local name, realm = tostring(sender or ""):match("^([^-]+)%-(.+)$")
  local normalized = realmKey(GetNormalizedRealmName and GetNormalizedRealmName())
  local displayed = realmKey(GetRealmName and GetRealmName())
  if realm and (normalized ~= "" or displayed ~= "") and realmKey(realm) ~= normalized and realmKey(realm) ~= displayed then return nil end
  return roster[key(name or sender)] or nil
end

function Virtuous:GuildPeerIdentity(sender)
  if not self:IsGuildMember() then return nil end
  return guildSender(sender)
end

-- Membership includes offline crafters. Only transport requires reachability.
function Virtuous:GuildPeerOnline(sender)
  if not self:IsGuildMember() then return false end
  local identity = guildSender(sender)
  local member = identity and rosterMembers[identity]
  return member ~= nil and member.online == true and not unreachablePeers[identity]
end

local function unavailablePeer(identity, attempt, target, reason)
  if not identity or not attempt or unreachablePeers[identity] then return end
  unreachablePeers[identity], whisperAttempts[identity] = true, nil
  local diagnostic = VirtuousAddonDB.guildWhisperStatus or {}
  VirtuousAddonDB.guildWhisperStatus = diagnostic
  diagnostic.unavailableCount = math.min(1000000, (tonumber(diagnostic.unavailableCount) or 0) + 1)
  diagnostic.lastUnavailableAt, diagnostic.lastUnavailableTarget = time(), target:sub(1, 160)
  diagnostic.lastUnavailableProtocol, diagnostic.lastUnavailableType = attempt.prefix, attempt.kind
  diagnostic.lastUnavailableReason = reason
  if clock() - lastPeerRefreshAt >= 5 then
    lastPeerRefreshAt = clock()
    if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
  end
end

function Virtuous:GuildWhisperUnavailable(message)
  -- Secret chat strings retain their type but cannot be inspected by addons.
  -- Unreadable messages provide no evidence that a particular peer is offline.
  if issecretvalue and issecretvalue(message) then return end
  local template = ERR_CHAT_PLAYER_NOT_FOUND_S
  if type(message) ~= "string" or type(template) ~= "string" then return end
  local first, last = template:find("%s", 1, true)
  if not first then return end
  local prefix, suffix = template:sub(1, first - 1), template:sub(last + 1)
  if message:sub(1, #prefix) ~= prefix or (#suffix > 0 and message:sub(-#suffix) ~= suffix) then return end
  local target = message:sub(#prefix + 1, #message - #suffix)
  local identity = guildSender(target)
  local attempt = identity and whisperAttempts[identity]
  if not attempt or clock() - attempt.at > 5 then return end
  unavailablePeer(identity, attempt, target, "player_not_found")
end

-- GUIDs come exclusively from the live native guild roster. Desktop character
-- links and Discord display names are never membership evidence.
function Virtuous:GuildPeerNameByGUID(guid)
  if not self:IsGuildMember() or type(guid) ~= "string" then return nil end
  local member = rosterByGUID[guid]
  return member and member.name or nil
end

function Virtuous:GuildCharacterIdentity(name, guid)
  if not self:IsGuildMember() then return nil, nil, "not_guild" end
  if type(guid) == "string" and guid ~= "" then
    local member = rosterByGUID[guid]
    if member then return member.identity, member.name end
  end
  local identity = guildSender(name)
  if not identity then
    local alias = key(tostring(name or ""):match("^[^-]+"))
    return nil, nil, roster[alias] == false and "ambiguous_name" or "unknown_member"
  end
  local member = rosterMembers[identity]
  if member and member.guid == false then return nil, nil, "ambiguous_name" end
  if type(guid) == "string" and guid ~= "" and member and member.guid ~= nil then
    return nil, nil, "guid_mismatch"
  end
  return identity, member and member.name or tostring(name or ""):match("^[^-]+")
end

function Virtuous:GuildCharacterPresence(name, guid)
  local identity = self:GuildCharacterIdentity(name, guid)
  local member = identity and rosterMembers[identity]
  if not member or not member.presenceKnown then return nil end
  local player = UnitGUID and UnitGUID("player")
  return { identity = identity, name = member.name, whisperTarget = member.whisperName,
    online = member.online == true, isCurrentCharacter = player ~= nil and member.guid == player }
end

-- All public protocols share one budget, including discovery and retries.
function Virtuous:TryGuildAddonSend(prefix, message, channel, target)
  if not self:IsGuildMember() or #prefix + #message > 255 or clock() - lastAddonSend < 0.25 - 0.00001 then return false end
  if channel ~= "GUILD" and (channel ~= "WHISPER" or not self:GuildPeerOnline(target)) then return false end
  local fn = C_ChatInfo and C_ChatInfo.SendAddonMessage or SendAddonMessage
  if not fn then return false end
  local identity, attempt
  if channel == "WHISPER" then
    identity = guildSender(target)
    attempt = { at = clock(), prefix = prefix, kind = message:sub(1, 1) }
    -- The native sender can raise a system error before returning.
    whisperAttempts[identity] = attempt
  end
  local ok, result = pcall(fn, prefix, message, channel, target)
  -- Failed attempts also consume a slot: never spin on Blizzard throttling.
  lastAddonSend = clock()
  local offline = Enum and Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.TargetOffline
  if identity and ok and offline ~= nil and result == offline then
    unavailablePeer(identity, attempt, target, "target_offline")
  end
  return ok and (result == nil or result == true or result == 0) and not (identity and unreachablePeers[identity])
end

local function records()
  local data, result = snapshot(), {}
  local function add(id, value, part)
    local cached = recordCache[id]
    if cached and cached.scope == data.scope and cached.source == value and cached.revision == value.revision then
      result[id] = cached.record; return
    end
    local encoder = id == "a" and encodeAccess or id == "c" and encodeCharacterLinks or encode
    local payload = encoder(part)
    local hash = fingerprint(id == "a" and accessHashPayload(payload) or encoder(part, true))
    local record = { id = id, revision = value.revision, hash = hash, payload = payload, data = part }
    recordCache[id] = { scope = data.scope, source = value, revision = value.revision, record = record }
    result[id] = record
  end
  if data.directory then add("d", data.directory, { scope = data.scope, teams = {}, directory = data.directory }) end
  for name, team in pairs(data.teams) do add("t" .. fingerprint(name), team, { scope = data.scope, teams = { [name] = team } }) end
  if data.access then
    local part = { scope = data.scope, teams = {}, access = data.access }
    add("a", data.access, part)
  end
  if data.characterLinks then add("c", data.characterLinks, { scope = data.scope, teams = {}, characterLinks = data.characterLinks }) end
  for id in pairs(recordCache) do if not result[id] then recordCache[id] = nil end end
  return result
end

local function safeRecords()
  local ok, result = pcall(records)
  return ok and result or {}
end

local function metadataNewer(candidate, current)
  return not current or candidate.revision > current.revision or (candidate.revision == current.revision and candidate.hash > current.hash)
end

local function accept(data, sender)
  local combined = snapshot()
  merge(combined, data)
  local ok = pcall(encode, combined)
  if not ok then return false end
  if combined.access and not pcall(encodeAccess, combined) then return false end
  if combined.characterLinks and not pcall(encodeCharacterLinks, combined) then return false end
  combined.receivedFrom = sender:gsub("|", "||")
  VirtuousAddonDB.guildShared = combined
  Virtuous:RebuildDiscordRoster()
  if Virtuous.Refresh then Virtuous:Refresh() end
  return true
end

local function send(message)
  if not Virtuous:IsGuildMember() or Virtuous:GuildScope() ~= activeScope then return false end
  -- Modern clients return Enum.SendAddonMessageResult.Success (0); older
  -- clients return nil. Keep the same chunk queued if Blizzard throttles it.
  return Virtuous:TryGuildAddonSend(PREFIX, message, "GUILD")
end

function Virtuous:ResetGuildSharing()
  recordCache, contentCache, accessCache = {}, setmetatable({}, { __mode = "k" }), nil
  incoming, outgoing, requests, roster = {}, nil, {}, {}
  rosterByGUID, rosterMembers = {}, {}
  unreachablePeers, whisperAttempts = {}, {}
  offers, requested, transferQueue, announcements = {}, {}, {}, {}
  activeScope, responseAt, requestAt, accessRequestAt, characterRequestAt = nil, nil, nil, nil, nil
end

function Virtuous:StartGuildSharing()
  local scope = self:GuildScope()
  if not scope then return end
  self:RefreshGuildPeers()
  if activeScope == scope then return end
  local fn = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix or RegisterAddonMessagePrefix
  if not fn then return end
  if not registered then
    local ok, result = pcall(fn, PREFIX)
    if not ok or result == false then return end
    registered = true
  end
  activeScope = scope
  if not VirtuousAddonDB.desktopPublic and self:HasDesktopData() then self:RecordDesktopGuildData() end
  requestAt = clock() + 2 + math.random() * 3
  accessRequestAt = clock() + 4 + math.random() * 3
  characterRequestAt = clock() + 6 + math.random() * 3
  responseAt = clock() + 1 + math.random() * 4
  if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
end

function Virtuous:ReceiveGuildMessage(prefix, message, channel, sender)
  if prefix ~= PREFIX or channel ~= "GUILD" or type(message) ~= "string" or #message > 240 then return end
  if not self:IsGuildMember() or self:GuildScope() ~= activeScope then return end
  local identity = guildSender(sender)
  if not identity then return end
  local player = UnitName("player")
  if identity == guildSender(player) then return end
  local accessHash = message:match("^[AC]:([%da-f]+)$")
  if accessHash then
    local dataset = message:sub(1, 1) == "C" and "c" or "a"
    local requestKey = dataset .. ":" .. identity
    if #accessHash ~= 16 or (requests[requestKey] and clock() - requests[requestKey] < 30) then return end
    requests[requestKey] = clock()
    local access = safeRecords()[dataset]
    if access and access.hash ~= accessHash and not responseAt then responseAt = math.max(clock() + 1 + math.random() * 4, lastBroadcast + 30) end
    return
  end
  local known = message:match("^Q:([%da-f]+)$")
  if known then
    if #known ~= 16 or (requests[identity] and clock() - requests[identity] < 30) then return end
    requests[identity] = clock()
    local payload, hash = encodedSnapshot()
    if payload and hash ~= known and not responseAt then responseAt = math.max(clock() + 1 + math.random() * 4, lastBroadcast + 30) end
    return
  end
  local dataset, stamp, hash = message:match("^V:([dt%da-f]+):(%d+):([%da-f]+)$")
  if dataset then
    if (#dataset ~= 17 and dataset ~= "d" and dataset ~= "a" and dataset ~= "c") or not revision(stamp) or #hash ~= 16 then return end
    local own = safeRecords()[dataset]
    local candidate = { revision = stamp, hash = hash, sender = identity, due = clock() + 3 }
    if not metadataNewer(candidate, own) then return end
    if own and own.hash == hash then
      -- Identical content needs only a version bump, never another transfer.
      local part = own.data
      if part.characterLinks then part = { scope = part.scope, teams = {}, characterLinks = { revision = stamp, rows = part.characterLinks.rows } }
      elseif part.access then part = { scope = part.scope, teams = {}, access = { revision = stamp, rows = part.access.rows } }
      elseif part.directory then part = { scope = part.scope, teams = {}, directory = { revision = stamp, rows = part.directory.rows } }
      else
        local name, team = next(part.teams)
        part = { scope = part.scope, teams = { [name] = { revision = stamp, raids = team.raids } } }
      end
      accept(part, identity)
      offers[dataset], requested[dataset] = nil, nil
    elseif metadataNewer(candidate, offers[dataset]) then
      local count = 0; for _ in pairs(offers) do count = count + 1 end
      if offers[dataset] or count < MAX_TEAMS + 3 then offers[dataset] = candidate end
    end
    return
  end
  local target
  target, dataset, stamp, hash = message:match("^R:([%da-f]+):([dt%da-f]+):(%d+):([%da-f]+)$")
  if target then
    if target ~= fingerprint(guildSender(player) or key(player)) then return end
    local own = safeRecords()[dataset]
    if not own or own.revision ~= stamp or own.hash ~= hash then return end
    if outgoing and outgoing.dataset == dataset and outgoing.hash == hash then return end
    for _, queued in ipairs(transferQueue) do if queued.dataset == dataset and queued.hash == hash then return end end
    if #transferQueue >= 2 then return end
    sequence = sequence + 1
    transferQueue[#transferQueue + 1] = { id = tostring(time()) .. "-" .. sequence, dataset = dataset, revision = stamp, hash = hash, payload = own.payload, total = math.ceil(#own.payload / CHUNK), part = 0 }
    return
  end
  local id, total
  id, dataset, stamp, hash, total = message:match("^H:([%d%-]+):([dt%da-f]+):(%d+):([%da-f]+):(%d+)$")
  if id then
    total = tonumber(total)
    if #id > 32 or #hash ~= 16 or (#dataset ~= 17 and dataset ~= "d" and dataset ~= "a" and dataset ~= "c") or not revision(stamp) or not total or total < 1 or total > MAX_CHUNKS then return end
    if not metadataNewer({ revision = stamp, hash = hash }, safeRecords()[dataset]) then return end
    if incoming[identity] then return end
    local count = 0; for _ in pairs(incoming) do count = count + 1 end
    if count >= 2 then return end
    incoming[identity] = { id = id, dataset = dataset, revision = stamp, hash = hash, total = total, parts = {}, count = 0, bytes = 0, started = clock() }
    return
  end
  local part, body
  id, part, total, body = message:match("^D:([%d%-]+):(%d+):(%d+):(.*)$")
  if not id then return end
  part, total = tonumber(part), tonumber(total)
  local stream = incoming[identity]
  if not stream or stream.id ~= id or stream.total ~= total or part < 1 or part > total or #body > CHUNK then return end
  if stream.parts[part] then
    if stream.parts[part] ~= body then incoming[identity] = nil end
    return
  end
  stream.parts[part], stream.count, stream.bytes = body, stream.count + 1, stream.bytes + #body
  if stream.bytes > MAX_BYTES then incoming[identity] = nil; return end
  if stream.count ~= stream.total then return end
  incoming[identity] = nil
  local payload = table.concat(stream.parts)
  local ok, data = pcall(stream.dataset == "a" and decodeAccess or stream.dataset == "c" and decodeCharacterLinks or decode, payload)
  if not ok or data.scope ~= activeScope then return end
  local teamName, team = next(data.teams)
  local value = data.characterLinks or data.access or data.directory or team
  if not value or ((data.characterLinks or data.access or data.directory) and teamName) or (teamName and next(data.teams, teamName)) then return end
  if stream.dataset ~= (data.characterLinks and "c" or data.access and "a" or data.directory and "d" or "t" .. fingerprint(teamName)) or value.revision ~= stream.revision then return end
  if fingerprint(data.characterLinks and encodeCharacterLinks(data, true) or data.access and encodeAccess(data, true) or encode(data, true)) ~= stream.hash then return end
  if accept(data, identity) then
    requested[stream.dataset], offers[stream.dataset] = nil, nil
  end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:RegisterEvent("CHAT_MSG_SYSTEM")
frame:SetScript("OnEvent", function(_, event, ...)
  if event == "CHAT_MSG_SYSTEM" then Virtuous:GuildWhisperUnavailable(...); return end
  local prefix, message, channel, sender = ...
  if channel == "WHISPER" and (prefix == PREFIX or prefix == "VIRTUOUS_P1" or prefix == "VIRTUOUS_A1") then
    local identity = Virtuous:GuildPeerIdentity(sender)
    if identity and rosterMembers[identity] then
      -- A native incoming whisper is fresh liveness evidence even when the
      -- roster's online flag has not caught up yet. Never hide chat errors.
      rosterMembers[identity].online, unreachablePeers[identity], whisperAttempts[identity] = true, nil, nil
    end
  end
  Virtuous:ReceiveGuildMessage(prefix, message, channel, sender)
end)
frame:SetScript("OnUpdate", function(_, delta)
  elapsed = elapsed + delta
  if elapsed < 0.25 then return end
  elapsed = 0
  if not activeScope then return end
  if not Virtuous:IsGuildMember() or Virtuous:GuildScope() ~= activeScope then Virtuous:UpdateGuildAccess(); return end
  local current = clock()
  for sender, stream in pairs(incoming) do if current - stream.started > 240 or not roster[sender] then incoming[sender] = nil end end
  if requestAt and current >= requestAt then
    local _, hash = encodedSnapshot()
    if send("Q:" .. (hash or "0000000000000000")) then requestAt = current + (hash and 300 or 30) else requestAt = current + 5 end
    return
  end
  if accessRequestAt and current >= accessRequestAt then
    local access = safeRecords().a
    if send("A:" .. (access and access.hash or "0000000000000000")) then accessRequestAt = current + (access and 300 or 30)
    else accessRequestAt = current + 5 end
    return
  end
  if characterRequestAt and current >= characterRequestAt then
    local links = safeRecords().c
    if send("C:" .. (links and links.hash or "0000000000000000")) then characterRequestAt = current + (links and 300 or 30)
    else characterRequestAt = current + 5 end
    return
  end
  if responseAt and current >= responseAt then
    responseAt = nil
    announcements = {}
    local available = safeRecords()
    for _, dataset in ipairs(sortedKeys(available)) do
      local record = available[dataset]
      announcements[#announcements + 1] = "V:" .. dataset .. ":" .. record.revision .. ":" .. record.hash
    end
    lastBroadcast = current
  end
  local waiting = 0
  for dataset, offer in pairs(requested) do
    if current - offer.started > 240 then requested[dataset] = nil
    else
      waiting = waiting + 1
      if current >= offer.retryAt then
        if send("R:" .. fingerprint(offer.sender) .. ":" .. dataset .. ":" .. offer.revision .. ":" .. offer.hash) then offer.retryAt = current + 15 end
        return
      end
    end
  end
  if waiting < 2 then
    for dataset, offer in pairs(offers) do
      if not requested[dataset] and current >= offer.due then
        offers[dataset] = nil
        if metadataNewer(offer, safeRecords()[dataset]) and roster[offer.sender] then
          offer.started, offer.retryAt = current, current
          requested[dataset] = offer
          return
        end
      end
    end
  end
  if #announcements > 0 then if send(announcements[1]) then table.remove(announcements, 1) end; return end
  if not outgoing and #transferQueue > 0 then outgoing = table.remove(transferQueue, 1) end
  if not outgoing then return end
  local transfer = outgoing
  local message
  if transfer.part == 0 then message = "H:" .. transfer.id .. ":" .. transfer.dataset .. ":" .. transfer.revision .. ":" .. transfer.hash .. ":" .. transfer.total
  else message = "D:" .. transfer.id .. ":" .. transfer.part .. ":" .. transfer.total .. ":" .. transfer.payload:sub((transfer.part - 1) * CHUNK + 1, transfer.part * CHUNK) end
  if send(message) then
    transfer.part = transfer.part + 1
    if transfer.part > transfer.total then outgoing = nil end
  end
end)
