local _, Virtuous = ...

-- Peer knowledge is a separate, read-only guild cache. It never becomes an
-- authenticated desktop inbox, a local character scan or a queued action.
local MAX_BYTES, MAX_RECIPES, MAX_DATASETS, MAX_FACTS = 131072, 20000, 2000, 4000
local MAX_CACHE_BYTES, MAX_CACHE_FACTS = 8 * 1024 * 1024, 200000
local categories = { armor = true, weapon = true, consumable = true, enchant = true, materials = true, bags = true, other = true }
local recipeFields = { "name", "itemName", "category", "armorType", "slot", "description" }
local numberFields = { "itemId", "itemClassId", "itemSubclassId", "inventoryType", "quality", "requiredSkill" }
local metadataFields = { "name", "itemName", "category", "armorType", "slot", "description", "itemId", "itemClassId", "itemSubclassId", "inventoryType", "quality", "requiredSkill", "professionName" }
local records, generation, localRevision, dirty, job = {}, 0, 0, true, nil
local acceptedDuringBuild = {}
local rememberedScope, rememberedBuild, rememberedStore, sourceDirectory, sourceScans, sourcePeerScans, sourceSync
local recipeCount, characterCount, guildAliases, guildAliasSignature = 0, 0, nil, nil
local cacheBytes, cacheFacts, byteCosts, factCosts, budgetReady, capacityReached = 0, 0, {}, {}, false, false
local visible, visibleGeneration, visibleSource
local visibleWanted, visibleVersion, projectionJob, projectionRequested = 0, -1, nil, false
local startProjection, projectionTurn
local empty = {}
local bundled = Virtuous.GetBundledProfessionCatalogue and Virtuous:GetBundledProfessionCatalogue()
local bundledRecipes = bundled and bundled.recipes or empty
local bundledCandidates = bundled and bundled.candidates or empty
local seededStore
-- Allocate this public candidate index once when the addon loads. Incoming
-- observations update only their own key; native queries never copy the seed.
local candidateRecipes, candidateOverrides, candidateGeneration = {}, {}, 0
for key, recipe in pairs(bundledCandidates) do candidateRecipes[key] = recipe end

local function sameMetadata(left, right)
  if not left or not right or not left.profession or not right.profession or left.profession.id ~= right.profession.id or left.id ~= right.id then return false end
  for _, field in ipairs(metadataFields) do
    local a = field == "professionName" and left.profession.name or left[field]
    local b = field == "professionName" and right.profession.name or right[field]
    if (a or "") ~= (b or "") then return false end
  end
  return true
end
local function updateCandidate(key, value)
  local seed = bundledCandidates[key]
  if seed and sameMetadata(value, seed) then value = seed end
  if candidateRecipes[key] ~= value then candidateRecipes[key], candidateGeneration = value, candidateGeneration + 1 end
  candidateOverrides[key] = value ~= seed and true or nil
end

local function yieldWork()
  if coroutine.running() then coroutine.yield() end
end
-- Lua 5.1 cannot yield across pcall. A small protected child coroutine keeps
-- schema failures contained while forwarding work-budget yields to the caller.
local function protected(callback, ...)
  local worker, arguments = coroutine.create(callback), { ... }
  while true do
    local ok, a, b, c = coroutine.resume(worker, unpack(arguments))
    arguments = empty
    if not ok then return false, a end
    if coroutine.status(worker) == "dead" then return true, a, b, c end
    yieldWork()
  end
end

local function integer(value, low, high)
  return type(value) == "number" and value == math.floor(value) and value >= (low or 0) and value <= (high or 2147483647)
end
local function clean(value, maximum, required)
  if type(value) ~= "string" or #value > maximum or value:find("%c") or (required and value == "") then return nil end
  return value
end
local function normalized(value)
  return tostring(value or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
end
local function realmKey(value) return normalized(value):gsub("[%s%-]", "") end
local function fingerprint(value)
  local a, b, rolling = 1, 0, 5381
  for index = 1, #value do
    local byte = value:byte(index)
    a = (a + byte) % 65521; b = (b + a) % 65521
    rolling = (rolling * 33 + byte) % 4294967296
    if index % 4096 == 0 then yieldWork() end
  end
  return string.format("%08x%08x", b * 65536 + a, rolling)
end
local function currentBuild()
  local version, build
  if GetBuildInfo then version, build = GetBuildInfo() end
  if not clean(version, 80, true) or not clean(tostring(build or ""), 30, true) then return nil end
  return version .. "." .. tostring(build)
end
local function validTime(value, allowZero)
  return integer(value, allowZero and 0 or 946684800, time() + 300) and (value == 0 and allowZero or value >= 946684800)
end
-- Convert UTC ISO timestamps without depending on the player's local timezone.
local function epoch(value)
  if validTime(value) then return value end
  if type(value) ~= "string" then return nil end
  local y, m, d, h, minute, s = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
  y, m, d, h, minute, s = tonumber(y), tonumber(m), tonumber(d), tonumber(h), tonumber(minute), tonumber(s)
  if not y or m < 1 or m > 12 or d < 1 or d > 31 or h > 23 or minute > 59 or s > 59 then return nil end
  local adjusted = y - (m <= 2 and 1 or 0)
  local era = math.floor(adjusted / 400)
  local year = adjusted - era * 400
  local month = m + (m > 2 and -3 or 9)
  local days = era * 146097 + year * 365 + math.floor(year / 4) - math.floor(year / 100) + math.floor((153 * month + 2) / 5) + d - 1 - 719468
  local result = days * 86400 + h * 3600 + minute * 60 + s
  return validTime(result) and result or nil
end
local function keys(values)
  local result = {}
  for name in pairs(values or {}) do result[#result + 1] = name end
  table.sort(result)
  return result
end
local function size(values) local total = 0; for _ in pairs(values or {}) do total = total + 1 end; return total end
local function clone(values)
  local result = {}; for name, value in pairs(values or {}) do result[name] = value end; return result
end
local function guildStore()
  if not VirtuousAddonDB or not Virtuous:IsGuildMember() then return nil end
  local scope, build = Virtuous:GuildScope(), currentBuild()
  if not scope or not build then return nil end
  local shared = VirtuousAddonDB.professionShared
  local matches = type(shared) == "table" and shared.build == build and
    ((Virtuous.GuildScopeMatches and Virtuous:GuildScopeMatches(shared.scope, shared.identity)) or
      (not Virtuous.GuildScopeMatches and shared.scope == scope))
  if not matches then
    shared = { scope = scope, build = build, identity = Virtuous.GuildIdentity and Virtuous:GuildIdentity(), recipes = {}, characters = {} }
    VirtuousAddonDB.professionShared = shared
  end
  shared.scope = scope
  if type(shared.recipes) ~= "table" then shared.recipes = {} end
  if type(shared.characters) ~= "table" then shared.characters = {} end
  if rememberedScope ~= scope or rememberedBuild ~= build or rememberedStore ~= shared then
    rememberedScope, rememberedBuild, rememberedStore = scope, build, shared
    -- Count persisted records in the incremental budget pass, not in a native
    -- spell-query getter or the first frame after login.
    recipeCount, characterCount = 0, 0
    cacheBytes, cacheFacts, byteCosts, factCosts = 0, 0, {}, {}
    budgetReady = not next(shared.recipes) and not next(shared.characters)
    capacityReached = false
    guildAliases, guildAliasSignature = nil, nil
    records, job, dirty = {}, nil, true
    acceptedDuringBuild = {}
    visible, visibleGeneration, sourceDirectory, sourceScans, sourcePeerScans, sourceSync = nil, nil, nil, nil, nil, nil
    visibleWanted, visibleVersion, projectionJob, projectionRequested = 0, -1, nil, false
    for key in pairs(candidateOverrides) do candidateRecipes[key] = bundledCandidates[key] end
    candidateOverrides, candidateGeneration = {}, candidateGeneration + 1
    seededStore = nil
    generation = generation + 1
  end
  return shared
end
local function scopedDesktop()
  -- An older catalogue still supplies recipe IDs to query against the live
  -- client's spell book. Only a build-matched complete local catalogue may
  -- authorize negative automatic observations (enforced by Professions.lua).
  return Virtuous.HasDesktopData and Virtuous:HasDesktopData() and Virtuous.GuildScopeMatches and
    Virtuous:GuildScopeMatches(VirtuousAddonDB.professionDirectoryGuildScope, VirtuousAddonDB.professionDirectoryGuildIdentity)
end

-- Display realm and club metadata can arrive at different times on two guild
-- clients. The native player server is stable before either of those APIs.
-- Keep the actual source scope in each record so a known conflicting club is
-- still rejected when records are decoded.
function Virtuous:ProfessionSharingWireScope()
  local identity = self.GuildIdentity and self:GuildIdentity()
  if identity and identity.server then return "virtuous@server-" .. identity.server end
  return self:GuildScope()
end
local function readGuildAliases()
    local aliases = {}
    local nativeIdentities = {}
    local function add(alias, name)
      if alias == "" then return end
      if aliases[alias] == nil then aliases[alias] = name
      elseif aliases[alias] ~= name then aliases[alias] = false end
    end
    local total = GetNumGuildMembers and tonumber((GetNumGuildMembers())) or 0
    for index = 1, total do
      local info = GetGuildRosterInfo and { GetGuildRosterInfo(index) } or empty
      local name, guid = info[1], info[17]
      name = type(name) == "string" and name:match("^[^-]+") or nil
      if name then add(normalized(name), name); add(normalized(name):match("^%S+"), name) end
      if name and type(guid) == "string" and guid ~= "" then nativeIdentities[#nativeIdentities + 1] = normalized(name) .. "\031" .. guid end
    end
    local signature = {}
    for _, alias in ipairs(keys(aliases)) do signature[#signature + 1] = alias .. "\031" .. tostring(aliases[alias]) end
    table.sort(nativeIdentities)
    for _, identity in ipairs(nativeIdentities) do signature[#signature + 1] = "guid:" .. identity end
    return aliases, table.concat(signature, "\030")
end
local function canonicalName(value, guid)
  if guid and Virtuous.GuildPeerNameByGUID then
    local verified = Virtuous:GuildPeerNameByGUID(guid)
    if verified then return verified end
  end
  if not guildAliases then
    guildAliases, guildAliasSignature = readGuildAliases()
  end
  local name = normalized(value)
  return guildAliases[name] or guildAliases[name:match("^%S+")] or value
end
local function canonicalRealm(value)
  local realm = realmKey(value)
  local identity = Virtuous.GuildIdentity and Virtuous:GuildIdentity()
  if identity and identity.server then
    if realm == "server:" .. identity.server then return realm end
    for known in pairs(identity.realms or {}) do if realm == realmKey(known) then return "server:" .. identity.server end end
  end
  return realm
end
local function characterRealm(realm, guid)
  local server = type(guid) == "string" and guid:match("^Player%-(%d+)%-")
  local identity = Virtuous.GuildIdentity and Virtuous:GuildIdentity()
  if server and identity and server == identity.server then return "server:" .. server end
  return canonicalRealm(realm)
end
local function characterKey(name, realm, professionId, wireValue)
  return "c:" .. fingerprint(normalized(name) .. "\031" .. (wireValue and realmKey(realm) or canonicalRealm(realm))) .. ":" .. tostring(professionId)
end
local function recipeKey(professionId, recipeId) return "r:" .. tostring(professionId) .. ":" .. tostring(recipeId) end
local function copyRecipe(source, updatedAt, sourceRank)
  if type(source) ~= "table" or not integer(source.id, 1) or type(source.profession) ~= "table" or not integer(source.profession.id, 1)
    or not clean(source.name, 200, true) or not clean(source.profession.name, 100, true) or not validTime(updatedAt) then return nil end
  local result = { id = source.id, profession = { id = source.profession.id, name = source.profession.name }, updatedAt = updatedAt, fieldTimes = {}, fieldRanks = {} }
  for _, field in ipairs(recipeFields) do
    if source[field] ~= nil then
      local value = clean(source[field], field == "description" and 2000 or (field == "name" or field == "itemName") and 200 or 80)
      if not value then return nil end
      result[field] = value
    end
  end
  result.category = categories[result.category] and result.category or "other"
  for _, field in ipairs(numberFields) do
    if source[field] ~= nil then
      if not integer(source[field], field == "itemId" and 1 or 0, field == "quality" and 7 or 2147483647) then return nil end
      result[field] = source[field]
    end
  end
  for _, field in ipairs(metadataFields) do
    local value = field == "professionName" and source.profession.name or source[field]
    if value ~= nil and value ~= "" then
      local at = type(source.fieldTimes) == "table" and source.fieldTimes[field] or updatedAt
      local rank = type(source.fieldRanks) == "table" and source.fieldRanks[field] or sourceRank or 1
      if field == "category" and value == "other" and at == 0 and rank == 0 then
        -- A missing category is displayed as Other without claiming evidence.
      else
        if not validTime(at) or not integer(rank, 1, 2) then return nil end
        result.fieldTimes[field], result.fieldRanks[field] = at, rank
      end
    end
  end
  return result
end
local function writer()
  local values, length, fields = {}, 0, 0
  local function put(value)
    value = tostring(value or "")
    local field = #value .. ":" .. value
    length = length + #field
    assert(length <= MAX_BYTES, "Profession record is too large")
    values[#values + 1] = field
    fields = fields + 1
    if fields % 75 == 0 then yieldWork() end
  end
  return put, function() return table.concat(values) end
end
local function encode(shared, kind, value)
  local put, finish = writer()
  -- The same facts must have the same digest on clients whose late guild
  -- metadata currently exposes different display-realm/club aliases.
  put(1); put(Virtuous:ProfessionSharingWireScope() or shared.scope); put(shared.build); put(kind)
  if kind == "r" then
    put(value.profession.id); put(value.id); put(value.updatedAt); put(value.profession.name)
    for _, field in ipairs(recipeFields) do put(value[field]) end
    for _, field in ipairs(numberFields) do put(value[field]) end
    for _, field in ipairs(metadataFields) do put((value.fieldTimes or {})[field] or 0); put((value.fieldRanks or {})[field] or 0) end
  else
    put(value.name); put(value.realm); put(value.guid); put(value.discordName)
    put(value.profession.id); put(value.profession.name); put(value.profession.rank); put(value.profession.maxRank); put(value.metaAt)
    put(value.completeAt or 0); put(value.removed and 1 or 0)
    local baseline = keys(value.baseKnown)
    put(#baseline); for _, id in ipairs(baseline) do put(id) end
    local facts = keys(value.facts)
    put(#facts)
    for _, id in ipairs(facts) do local fact = value.facts[id]; put(id); put(fact.at); put(fact.known and 1 or 0) end
  end
  return finish()
end
local function reader(payload)
  assert(type(payload) == "string" and #payload <= MAX_BYTES)
  local cursor, fields = 1, 0
  local function get(limit)
    local first, last, length = payload:find("^(%d+):", cursor)
    assert(first and last - first <= 6, "Invalid profession field")
    length = tonumber(length)
    assert(length and length <= limit and last + length <= #payload, "Invalid profession length")
    cursor = last + length + 1
    fields = fields + 1
    if fields % 75 == 0 then yieldWork() end
    return payload:sub(last + 1, last + length)
  end
  local function number(low, high)
    local value = get(12)
    assert(value:match("^%d+$"), "Invalid profession number")
    value = tonumber(value); assert(integer(value, low, high)); return value
  end
  return get, number, function() assert(cursor == #payload + 1, "Unexpected profession fields") end
end
local function decode(shared, key, payload, sender)
  local get, number, finish = reader(payload)
  assert(number(1, 1) == 1, "Profession schema mismatch")
  local remoteScope = get(100)
  local compatible = remoteScope == shared.scope or
    (Virtuous.GuildScopeMatches and Virtuous:GuildScopeMatches(remoteScope))
  if not compatible and Virtuous.GuildIdentity and Virtuous.GuildPeerIdentity and Virtuous:GuildPeerIdentity(sender) then
    local identity = Virtuous:GuildIdentity()
    local remoteClub = remoteScope:match("^virtuous@club%-(.+)$")
    -- The current guild channel already verified this sender. A newly logged
    -- client may not have its guild club yet; do not mistake that unknown for
    -- a known different club. Once both are known, mismatches stay rejected.
    compatible = identity and remoteClub and not identity.club
  end
  assert(compatible and get(120) == shared.build, "Profession scope/build mismatch")
  local kind, result = get(1), nil
  if kind == "r" then
    local professionId, id, updatedAt = number(1), number(1), number(946684800, time() + 300)
    local row = { id = id, updatedAt = updatedAt, profession = { id = professionId, name = get(100) } }
    for _, field in ipairs(recipeFields) do
      local value = get(field == "description" and 2000 or (field == "name" or field == "itemName") and 200 or 80)
      if value ~= "" then row[field] = value end
    end
    for _, field in ipairs(numberFields) do
      local value = get(12)
      if value ~= "" then assert(value:match("^%d+$")); row[field] = tonumber(value) end
    end
    row.fieldTimes, row.fieldRanks = {}, {}
    for _, field in ipairs(metadataFields) do
      local at, rank = number(0, time() + 300), number(0, 2)
      assert((at == 0 and rank == 0) or (validTime(at) and rank > 0))
      row.fieldTimes[field], row.fieldRanks[field] = at, rank
    end
    result = assert(copyRecipe(row, updatedAt), "Invalid profession recipe")
    assert(key == recipeKey(professionId, id), "Profession key mismatch")
  elseif kind == "c" then
    local name, realm, guid, discordName = get(160), get(100), get(80), get(200)
    assert(clean(name, 160, true) and clean(realm, 100, true) and clean(guid, 80) and clean(discordName, 200))
    local professionId, professionName = number(1), get(100)
    local rank, maxRank, metaAt = number(0, 10000), number(0, 10000), number(946684800, time() + 300)
    assert(rank <= maxRank and clean(professionName, 100, true))
    local completeAt, removed = number(0, time() + 300), number(0, 1) == 1
    assert(validTime(completeAt, true) and (not removed or completeAt > 0))
    result = { name = name, realm = realm, guid = guid ~= "" and guid or nil, discordName = discordName ~= "" and discordName or nil,
      profession = { id = professionId, name = professionName, rank = rank, maxRank = maxRank }, metaAt = metaAt,
      completeAt = completeAt, removed = removed, baseKnown = {}, facts = {} }
    for _ = 1, number(0, MAX_FACTS) do local id = number(1); assert(not result.baseKnown[id]); result.baseKnown[id] = true end
    assert(completeAt > 0 or not next(result.baseKnown))
    assert(not removed or not next(result.baseKnown))
    for _ = 1, number(0, MAX_FACTS) do
      local id, at, known = number(1), number(946684800, time() + 300), number(0, 1) == 1
      assert(not result.facts[id] and at > completeAt, "Non-canonical profession observation")
      result.facts[id] = { at = at, known = known }
    end
    assert(size(result.baseKnown) + size(result.facts) <= MAX_FACTS)
    -- Validate exactly the sender's normalized wire identity first. The local
    -- client may know a display-realm alias that the source has not loaded;
    -- contextual canonicalization happens only after the record is validated.
    assert(key == characterKey(name, realm, professionId, true), "Profession character mismatch")
  else error("Unknown profession record") end
  finish()
  return kind, result
end
local function revision(value)
  if not value.facts then return value.updatedAt end
  local latest = math.max(value.metaAt or 0, value.completeAt or 0)
  local count = 0
  for _, fact in pairs(value.facts or {}) do
    latest = math.max(latest, fact.at); count = count + 1
    if count % 25 == 0 then yieldWork() end
  end
  return latest
end
local function factCount(value)
  return value.facts and size(value.baseKnown) + size(value.facts) or 0
end
local function fitsBudget(key, payload, facts)
  return cacheBytes - (byteCosts[key] or 0) + #payload <= MAX_CACHE_BYTES and cacheFacts - (factCosts[key] or 0) + facts <= MAX_CACHE_FACTS
end
local function applyBudget(key, payload, facts)
  cacheBytes = cacheBytes - (byteCosts[key] or 0) + #payload
  cacheFacts = cacheFacts - (factCosts[key] or 0) + facts
  byteCosts[key], factCosts[key] = #payload, facts
end
local function metadataSignature(value)
  return table.concat({ value.name or "", value.realm or "", value.guid or "", value.discordName or "", value.profession.name or "",
    tostring(value.profession.rank), tostring(value.profession.maxRank) }, "\031")
end
local function mergeCharacter(current, candidate)
  if not current then candidate.updatedAt = revision(candidate); return candidate end
  local selected = candidate.metaAt > current.metaAt or (candidate.metaAt == current.metaAt and metadataSignature(candidate) > metadataSignature(current))
  local result = clone(selected and candidate or current)
  -- Recipe observations do not revoke an independently known Discord display
  -- name or native GUID merely because a later source omitted those fields.
  result.discordName = result.discordName or (selected and current or candidate).discordName
  result.guid = result.guid or (selected and current or candidate).guid
  result.profession = clone(result.profession)
  result.completeAt = math.max(current.completeAt or 0, candidate.completeAt or 0)
  result.baseKnown, result.facts = {}, {}
  if (current.completeAt or 0) == result.completeAt and (candidate.completeAt or 0) == result.completeAt and result.completeAt > 0 then
    -- Equal-time complete snapshots disagreeing on a recipe resolve towards
    -- absence. Intersection is commutative, associative and relay-safe.
    result.removed = current.removed or candidate.removed or false
    if not result.removed then
      local processed = 0
      for id in pairs(current.baseKnown or {}) do
        if candidate.baseKnown[id] then result.baseKnown[id] = true end
        processed = processed + 1; if processed % 25 == 0 then yieldWork() end
      end
    end
  else
    local latest = (candidate.completeAt or 0) > (current.completeAt or 0) and candidate or current
    result.removed = latest.removed or false
    result.baseKnown = clone(latest.baseKnown)
  end
  for _, source in ipairs({ current.facts or {}, candidate.facts or {} }) do
    local processed = 0
    for id, fact in pairs(source) do
      if fact.at > result.completeAt then
        local previous = result.facts[id]
        if not previous or fact.at > previous.at or (fact.at == previous.at and not fact.known) then result.facts[id] = { at = fact.at, known = fact.known } end
      elseif fact.at == result.completeAt and not fact.known then result.baseKnown[id] = nil end
      processed = processed + 1; if processed % 25 == 0 then yieldWork() end
    end
  end
  if size(result.baseKnown) + size(result.facts) > MAX_FACTS then return nil end
  result.updatedAt = revision(result)
  return result
end
local function recipeValue(value, field)
  if field == "professionName" then return value.profession.name end
  return value[field]
end
local function fieldObservation(value, field)
  if value.fieldTimes then return value.fieldTimes[field] or 0, (value.fieldRanks or {})[field] or 0 end
  return value.updatedAt, 1
end
local function mergeRecipeValues(current, candidate)
  if not current then return candidate end
  local result = { id = current.id, profession = { id = current.profession.id }, fieldTimes = {}, fieldRanks = {}, updatedAt = 0 }
  for _, field in ipairs(metadataFields) do
    local old, new = recipeValue(current, field), recipeValue(candidate, field)
    local oldAt, oldRank = fieldObservation(current, field)
    local newAt, newRank = fieldObservation(candidate, field)
    local chosen = current
    local oldMissing, newMissing = old == nil or old == "" or (field == "category" and old == "other"), new == nil or new == "" or (field == "category" and new == "other")
    if oldMissing and not newMissing then chosen = candidate
    elseif not newMissing and (newRank > oldRank or (newRank == oldRank and (newAt > oldAt or (newAt == oldAt and tostring(new) > tostring(old))))) then chosen = candidate
    elseif oldMissing and newMissing and (newRank > oldRank or (newRank == oldRank and newAt > oldAt)) then chosen = candidate end
    local value = recipeValue(chosen, field)
    if field == "professionName" then result.profession.name = value else result[field] = value end
    if value ~= nil and value ~= "" then
      local at, rank = fieldObservation(chosen, field)
      if at > 0 then
        result.fieldTimes[field], result.fieldRanks[field] = at, rank
        result.updatedAt = math.max(result.updatedAt, at)
      end
    end
  end
  result.category = result.category or "other"
  return result
end
local function mergeRecipe(shared, key, candidate)
  local previous = shared.recipes[key]
  if not previous and recipeCount >= MAX_RECIPES then capacityReached = true; return false end
  local combined = mergeRecipeValues(previous, candidate)
  local payload = encode(shared, "r", combined)
  if previous and encode(shared, "r", previous) == payload then return false end
  if not fitsBudget(key, payload, 0) then capacityReached = true; return false end
  if not previous then recipeCount = recipeCount + 1 end
  shared.recipes[key] = combined
  updateCandidate(key, combined)
  applyBudget(key, payload, 0)
  return true
end
local function mergeData(shared, kind, key, candidate)
  if kind == "r" then return mergeRecipe(shared, key, candidate) end
  local previous = shared.characters[key]
  if not previous and characterCount >= MAX_DATASETS then capacityReached = true; return false end
  local combined = mergeCharacter(previous, candidate)
  if not combined then return false end
  local payload, facts = encode(shared, "c", combined), factCount(combined)
  if previous and encode(shared, "c", previous) == payload then return false end
  if not fitsBudget(key, payload, facts) then capacityReached = true; return false end
  if not previous then characterCount = characterCount + 1 end
  shared.characters[key] = combined
  applyBudget(key, payload, facts)
  return true
end
local function record(shared, kind, key, value)
  local payload = encode(shared, kind, value)
  return { key = key, revision = revision(value), hash = fingerprint(payload), payload = payload }
end
local function dirtyVisible()
  -- Keep the last complete projection while its replacement is built. Neither
  -- incoming chunks nor a native scan may repeatedly restart that replacement.
  visibleGeneration, visibleWanted = nil, visibleWanted + 1
end

function Virtuous:ProfessionSharingChanged()
  localRevision = localRevision + 1
  dirty = true
  dirtyVisible()
end

function Virtuous:ProfessionSharingRosterChanged()
  local aliases, signature = readGuildAliases()
  if signature == guildAliasSignature then return false end
  guildAliases, guildAliasSignature = aliases, signature
  -- A delayed full guild name can change a formerly unresolved native alias.
  -- Migrate those identities incrementally before publishing another index.
  dirty = true
  dirtyVisible()
  return true
end

function Virtuous:GetProfessionSharingRecords()
  if not guildStore() then return empty end
  return records
end
-- Native spell queries need candidate IDs, not the expensive provider/display
-- projection. Callers must treat this map and its recipe rows as read-only.
function Virtuous:GetSharedProfessionRecipeCandidates()
  local shared = guildStore()
  if not shared then return empty, candidateGeneration end
  return bundled and candidateRecipes or shared.recipes, bundled and candidateGeneration or generation
end
function Virtuous:GetProfessionSharingGeneration() return generation end
function Virtuous:GetProfessionSharingLocalRevision() return localRevision end
function Virtuous:ProfessionSharingDataStatus()
  return { bytes = cacheBytes, observations = cacheFacts, capacityReached = capacityReached, ready = budgetReady,
    maximumBytes = MAX_CACHE_BYTES, maximumObservations = MAX_CACHE_FACTS }
end

function Virtuous:AcceptProfessionSharingRecord(key, payload, sender)
  local shared = guildStore()
  if not shared or not budgetReady or not clean(key, 80, true) or not clean(tostring(sender or ""), 160) then return false end
  local ok, kind, candidate = protected(decode, shared, key, payload, sender)
  if not ok then return false end
  if kind == "c" then
    if self.GuildCharacterIdentity then
      local identity, _, reason = self:GuildCharacterIdentity(candidate.name, candidate.guid)
      if not identity and reason == "guid_mismatch" then return false end
    end
    candidate.name, candidate.realm = canonicalName(candidate.name, candidate.guid), characterRealm(candidate.realm, candidate.guid)
    key = characterKey(candidate.name, candidate.realm, candidate.profession.id)
  end
  for _ = 1, 3 do
    local previous = kind == "r" and shared.recipes[key] or shared.characters[key]
    local valid, combined = protected(function()
      if kind == "r" then
        if not previous and recipeCount >= MAX_RECIPES then capacityReached = true; return nil end
        return mergeRecipeValues(previous, candidate)
      end
      if not previous and characterCount >= MAX_DATASETS then capacityReached = true; return nil end
      return mergeCharacter(previous, candidate)
    end)
    if not valid or not combined then return false end
    local encoded, envelope = protected(record, shared, kind, key, combined)
    if not encoded then return false end
    local facts = factCount(combined)
    -- Local scans/preparation can advance while validation yields. Never
    -- commit a calculation made against an older state or a previous guild.
    if guildStore() ~= shared then return false end
    local actual = kind == "r" and shared.recipes[key] or shared.characters[key]
    if actual == previous then
      if not fitsBudget(key, envelope.payload, facts) then capacityReached = true; return false end
      local existing = records[key]
      local changed = not existing or existing.payload ~= envelope.payload
      if changed then
        -- Keep the original observation times; receiving/relaying is not
        -- evidence that a character was scanned again. In-place replacement
        -- plus a generation avoids copying a 20,000-recipe map per record.
        if kind == "r" then
          if not previous then recipeCount = recipeCount + 1 end
          shared.recipes[key] = combined
          updateCandidate(key, combined)
        else
          if not previous then characterCount = characterCount + 1 end
          shared.characters[key] = combined
        end
        records[key], generation = envelope, generation + 1
        applyBudget(key, envelope.payload, facts)
        acceptedDuringBuild[key] = true
        shared.receivedFrom = tostring(sender or ""):gsub("|", "||")
        dirtyVisible()
        if kind == "r" and self.ScheduleProfessionRecipePull then self:ScheduleProfessionRecipePull() end
        if self.ProfessionSharingRefreshNeeded then self:ProfessionSharingRefreshNeeded() end
      end
      return true, changed
    end
    yieldWork()
  end
  return false
end

local function displayNameForScan(who)
  if not scopedDesktop() then return who.name end
  local found
  for _, entry in ipairs(VirtuousAddonDB.characters or {}) do
    for _, alias in pairs({ entry.name, entry.wowName, entry.firstName, entry.first_name }) do
      if normalized(alias) == normalized(who.name) then
        if found and found ~= entry then return who.name end
        found = entry; break
      end
    end
  end
  return found and (found.name or found.wowName) or who.name
end
local function newCharacter(name, realm, guid, discordName, profession, at)
  if not clean(name, 160, true) or not clean(realm, 100, true) or not clean(guid or "", 80) or not clean(discordName or "", 200)
    or type(profession) ~= "table" or not integer(profession.id, 1) or not clean(profession.name, 100, true)
    or not integer(profession.rank or 0, 0, 10000) or not integer(profession.maxRank or 0, 0, 10000)
    or (profession.rank or 0) > (profession.maxRank or 0) or not validTime(at) then return nil end
  return { name = canonicalName(name, guid), realm = characterRealm(realm, guid), guid = guid, discordName = discordName,
    profession = { id = profession.id, name = profession.name, rank = profession.rank or 0, maxRank = profession.maxRank or 0 },
    metaAt = at, completeAt = 0, removed = false, baseKnown = {}, facts = {} }
end
local function prepare(shared)
  if not budgetReady then
    local bytes, facts, sizes, counts, recipes, characters = 0, 0, {}, {}, 0, 0
    for _, kind in ipairs({ "r", "c" }) do
      for key, value in pairs(kind == "r" and shared.recipes or shared.characters) do
        if kind == "r" then recipes = recipes + 1 else characters = characters + 1 end
        if kind == "r" then updateCandidate(key, value) end
        local ok, payload = protected(encode, shared, kind, value)
        if ok then
          local observations = factCount(value)
          bytes, facts = bytes + #payload, facts + observations
          sizes[key], counts[key] = #payload, observations
        end
        coroutine.yield()
      end
    end
    cacheBytes, cacheFacts, byteCosts, factCosts, budgetReady = bytes, facts, sizes, counts, true
    recipeCount, characterCount = recipes, characters
    capacityReached = bytes > MAX_CACHE_BYTES or facts > MAX_CACHE_FACTS
  end
  -- The pinned public seed is present on every updated client. Fixed source
  -- dates and rank make its wire hashes identical, so existing buckets skip
  -- it between peers while older clients can still bootstrap missing rows.
  if seededStore ~= shared then
    for _, source in ipairs(bundledRecipes) do
      local row = copyRecipe(source, bundled.updatedEpoch, 2)
      if row then mergeData(shared, "r", recipeKey(row.profession.id, row.id), row) end
      coroutine.yield()
    end
    seededStore = shared
  end
  -- Full names and realm aliases may become available after login. Merge the
  -- old identity before removing its key so its watermark cannot be orphaned.
  local characterKeys = {}
  for oldKey in pairs(shared.characters) do characterKeys[#characterKeys + 1] = oldKey; coroutine.yield() end
  for _, oldKey in ipairs(characterKeys) do
    local previous = shared.characters[oldKey]
    local rejectedGUID
    if previous and Virtuous.GuildCharacterIdentity then
      local identity, _, reason = Virtuous:GuildCharacterIdentity(previous.name, previous.guid)
      rejectedGUID = not identity and reason == "guid_mismatch"
    end
    if previous and not rejectedGUID then
    local name, realm = canonicalName(previous.name, previous.guid), characterRealm(previous.realm, previous.guid)
    local newKey = characterKey(name, realm, previous.profession.id)
    if newKey ~= oldKey then
      local moved = clone(previous); moved.name, moved.realm = name, realm
      local combined = mergeCharacter(shared.characters[newKey], moved)
      if combined then
        local ok, envelope = protected(record, shared, "c", newKey, combined)
        local observations = factCount(combined)
        if ok and cacheBytes - (byteCosts[oldKey] or 0) - (byteCosts[newKey] or 0) + #envelope.payload <= MAX_CACHE_BYTES and
          cacheFacts - (factCosts[oldKey] or 0) - (factCosts[newKey] or 0) + observations <= MAX_CACHE_FACTS then
          if not shared.characters[newKey] then characterCount = characterCount + 1 end
          cacheBytes, cacheFacts = cacheBytes - (byteCosts[oldKey] or 0), cacheFacts - (factCosts[oldKey] or 0)
          byteCosts[oldKey], factCosts[oldKey] = nil, nil
          shared.characters[oldKey], records[oldKey] = nil, nil
          characterCount = characterCount - 1
          shared.characters[newKey], records[newKey] = combined, envelope
          applyBudget(newKey, envelope.payload, observations)
          generation = generation + 1
        end
      end
    end
    end
    coroutine.yield()
  end
  local metadataAt = epoch((VirtuousAddonDB.professionCatalogue or {}).updatedAt) or epoch(VirtuousAddonDB.professionDirectorySyncedAt) or epoch(VirtuousAddonDB.lastSyncAt)
  local desktopCharacters = {}
  if scopedDesktop() then
    for _, source in ipairs(VirtuousAddonDB.professionDirectory or {}) do
      local row = metadataAt and copyRecipe(source, metadataAt, 2)
      if row then
        local key = recipeKey(row.profession.id, row.id)
        mergeData(shared, "r", key, row)
        for _, crafter in ipairs(source.crafters or {}) do
          local at = epoch(crafter.scannedAt)
          local character = at and newCharacter(crafter.characterName, crafter.realm, nil, crafter.discordName,
            { id = row.profession.id, name = row.profession.name, rank = crafter.rank, maxRank = crafter.maxRank }, at)
          if character then
            local characterId = characterKey(character.name, character.realm, row.profession.id)
            local existing = desktopCharacters[characterId]
            if not existing then desktopCharacters[characterId] = character; existing = character
            elseif at > existing.metaAt then
              existing.metaAt, existing.profession = at, character.profession
              existing.discordName = character.discordName or existing.discordName
            end
            local previous = existing.facts[row.id]
            if not previous or at > previous.at then existing.facts[row.id] = { at = at, known = true } end
          end
          coroutine.yield()
        end
      end
      coroutine.yield()
    end
  end
  for characterId, character in pairs(desktopCharacters) do
    if size(character.facts) <= MAX_FACTS then mergeData(shared, "c", characterId, character) end
    coroutine.yield()
  end
  -- SavedVariables are account-wide. Only the current live guild character's
  -- scans can establish new negative observations or unlearn tombstones.
  local guid = UnitGUID and UnitGUID("player")
  local mine = guid and (VirtuousAddonDB.professionScans or {})[guid] or {}
  local peerMine = guid and (VirtuousAddonDB.professionPeerScans or {})[guid] or {}
  local function addScan(scan, positiveOnly)
    local who, profession, at = scan.character, scan.profession, epoch(scan.scannedAt)
    local partial = scan.complete == false and type(scan.checkedRecipeIds) == "table" and type(scan.catalogueVersion) == "string"
    local character = who and who.guid == guid and (not scan.build or scan.build == shared.build) and (scan.complete == true or partial) and at and
      newCharacter(displayNameForScan(who), who.realm, who.guid,
        Virtuous.DiscordNameForCharacter and Virtuous:DiscordNameForCharacter(displayNameForScan(who)) or nil, profession, at)
    if character and type(scan.recipes) == "table" and #scan.recipes <= 2000 then
      local positives = {}
      for _, recipe in ipairs(scan.recipes) do
        if integer(recipe.id, 1) then
          positives[recipe.id] = true
          local source = clone(recipe); source.profession = profession
          local row = copyRecipe(source, at)
          if row then mergeData(shared, "r", recipeKey(profession.id, recipe.id), row) end
        end
        coroutine.yield()
      end
      if positiveOnly then
        -- Peer catalogue candidates establish only explicit native positives.
        -- They do not prove that the local recipe list was complete, and an
        -- existing newer native removal remains authoritative in mergeData.
        for id in pairs(positives) do character.facts[id] = { at = at, known = true } end
      elseif scan.complete == true then
        character.completeAt, character.removed = at, scan.removed == true
        if not character.removed then character.baseKnown = positives end
      elseif #scan.checkedRecipeIds <= MAX_FACTS then
        for _, id in ipairs(scan.checkedRecipeIds) do
          if integer(id, 1) then character.facts[id] = { at = at, known = positives[id] == true } end
          coroutine.yield()
        end
        for id in pairs(positives) do character.facts[id] = { at = at, known = true } end
      else character = nil end
      if character then mergeData(shared, "c", characterKey(character.name, character.realm, profession.id), character) end
    end
    coroutine.yield()
  end
  for _, scan in pairs(mine or {}) do addScan(scan, false) end
  for _, scan in pairs(peerMine or {}) do
    if scan.positiveOnly == true then addScan(scan, true) end
  end
  local replacement = {}
  acceptedDuringBuild = {}
  for key, value in pairs(shared.recipes) do
    local ok, envelope = protected(record, shared, "r", key, value)
    if ok then replacement[key] = envelope end
    coroutine.yield()
  end
  for key, value in pairs(shared.characters) do
    local ok, envelope = protected(record, shared, "c", key, value)
    if ok then replacement[key] = envelope end
    coroutine.yield()
  end
  -- Incoming records can complete while the serializer yields. Revisit only
  -- those changed keys, rather than recopying the entire cached directory.
  while next(acceptedDuringBuild) do
    local changed = acceptedDuringBuild; acceptedDuringBuild = {}
    for key in pairs(changed) do
      local kind = key:sub(1, 1)
      local value = kind == "r" and shared.recipes[key] or shared.characters[key]
      if value then
        local ok, envelope = protected(record, shared, kind, key, value)
        if ok then replacement[key] = envelope end
      end
      coroutine.yield()
    end
  end
  records, generation = replacement, generation + 1
  dirtyVisible()
end

function Virtuous:PrepareProfessionSharingStep(limit)
  local shared = guildStore()
  if not shared then return true end
  if sourceDirectory ~= VirtuousAddonDB.professionDirectory or sourceScans ~= VirtuousAddonDB.professionScans or
    sourcePeerScans ~= VirtuousAddonDB.professionPeerScans or sourceSync ~= VirtuousAddonDB.lastSyncAt then
    sourceDirectory, sourceScans, sourcePeerScans, sourceSync = VirtuousAddonDB.professionDirectory, VirtuousAddonDB.professionScans, VirtuousAddonDB.professionPeerScans, VirtuousAddonDB.lastSyncAt
    dirty = true
  end
  if dirty and not job then dirty = false; job = coroutine.create(function() prepare(shared) end) end
  if projectionRequested and not projectionJob and startProjection then startProjection(shared) end
  local started = debugprofilestop and debugprofilestop()
  for _ = 1, math.max(1, math.min(100, tonumber(limit) or 25)) do
    -- Display work has its own timer on native clients. Network startup,
    -- throttling or a missing peer must never hold the catalogue page empty.
    -- The fallback keeps headless/older clients without timers functional.
    local projection = not (C_Timer and C_Timer.After) and projectionJob
    local worker = projectionTurn and projection or job
    if not worker then worker = projection or job end
    if not worker then break end
    local ok = coroutine.resume(worker)
    if not ok then
      if worker == job then job, dirty = nil, false else projectionJob, projectionRequested = nil, false end
      return false
    end
    if coroutine.status(worker) == "dead" then
      if worker == job then job = nil else projectionJob = nil end
    end
    projectionTurn = not projectionTurn
    if started and debugprofilestop() - started >= 1 then break end
  end
  -- A completed index snapshot can be used immediately even when another
  -- change queued a follow-up pass or the display projection is still busy.
  return job == nil
end

function Virtuous:HasSharedProfessionDirectory()
  local shared = guildStore()
  return shared ~= nil and (#bundledRecipes > 0 or next(shared.recipes) ~= nil or next(shared.characters) ~= nil)
end

function Virtuous:IsProfessionDirectoryLoading()
  if not guildStore() then return false end
  return projectionJob ~= nil or projectionRequested
end

local function projectDirectory(self, shared, desktop, incremental)
  local result, indexed, positions, providerKeys, writable = {}, {}, {}, {}, {}
  local verifiedProviders = {}
  local work = 0
  local function pace()
    if incremental then
      work = work + 1
      if work >= 10 then work = 0; coroutine.yield() end
    end
  end
  -- The immutable base is already indexed/sorted for the browser. Preserve
  -- its row references; only metadata corrections and known providers need
  -- private display rows. The derived browser can then reuse its base too.
  for _, source in ipairs(bundledRecipes) do
    local key = recipeKey(source.profession.id, source.id)
    result[#result + 1], indexed[key], positions[key], providerKeys[key] = source, source, #result + 1, {}
    pace()
  end
  local function mutableRow(key, row)
    if not writable[key] then
      row = clone(row); row.profession = clone(row.profession); row.crafters = {}
      indexed[key], result[positions[key]], writable[key] = row, row, true
    end
    return row
  end
  local metadataAt = epoch((VirtuousAddonDB.professionCatalogue or {}).updatedAt) or epoch(VirtuousAddonDB.professionDirectorySyncedAt) or epoch(VirtuousAddonDB.lastSyncAt)
  local function add(source, desktopSource)
    if type(source) ~= "table" or not source.profession or not source.id then return end
    local key = recipeKey(source.profession.id, source.id)
    local seed = bundledCandidates[key]
    local candidate = seed and sameMetadata(source, seed) and seed or
      (desktopSource and metadataAt and copyRecipe(source, metadataAt, 2) or source)
    if not candidate then return end
    local row = indexed[key]
    if row == candidate then return row, key end
    if not row then
      row = clone(candidate); row.profession = clone(candidate.profession); row.crafters = {}
      positions[key], indexed[key], providerKeys[key], result[#result + 1], writable[key] = #result + 1, row, {}, row, true
    else
      row = mutableRow(key, row)
      local combined = mergeRecipeValues(row, candidate)
      for field, value in pairs(combined) do row[field] = value end
    end
    return row, key
  end
  -- Desktop metadata remains immediately usable while incremental peer
  -- preparation runs. Provider observations below apply original scan dates.
  for _, source in ipairs(desktop) do add(source, true); pace() end
  for _, source in pairs(shared.recipes) do add(source); pace() end
  local function providerName(character)
    local known = verifiedProviders[character]
    if known ~= nil then return known ~= false and known or nil end
    local identity, name, reason
    if self.GuildCharacterIdentity then identity, name, reason = self:GuildCharacterIdentity(character.name, character.guid)
    elseif self.GuildPeerIdentity then identity = self:GuildPeerIdentity(character.name)
    else identity = normalized(character.name) end
    if identity then
      known = name or character.name
      verifiedProviders[character] = known
      return known
    end
    verifiedProviders[character] = false
    -- Fixed, bounded local diagnostics make a dropped provider distinguishable
    -- from a missing recipe transfer without logging any account/action data.
    local diagnostic = VirtuousAddonDB.professionSyncStatus
    if type(diagnostic) ~= "table" then diagnostic = {}; VirtuousAddonDB.professionSyncStatus = diagnostic end
    local allowed = { ambiguous_name = true, unknown_member = true, guid_mismatch = true, not_guild = true }
    reason = allowed[reason] and reason or "unknown_member"
    if type(diagnostic.omittedCrafterReasons) ~= "table" then diagnostic.omittedCrafterReasons = {} end
    diagnostic.omittedCrafters = math.min(1000000, (tonumber(diagnostic.omittedCrafters) or 0) + 1)
    diagnostic.omittedCrafterReasons[reason] = math.min(1000000, (tonumber(diagnostic.omittedCrafterReasons[reason]) or 0) + 1)
    diagnostic.lastOmittedName = tostring(character.name or ""):gsub("%c", ""):sub(1, 160)
    diagnostic.lastOmittedAt, diagnostic.lastOmittedReason = time(), reason
  end
  local function provider(character, recipeId, at)
    local name = providerName(character)
    if not name then return end
    local key = recipeKey(character.profession.id, recipeId)
    local row = indexed[key]
    if not row then return end
    local identity = normalized(name) .. "\031" .. canonicalRealm(character.realm)
    if providerKeys[key][identity] then return end
    providerKeys[key][identity] = true
    row = mutableRow(key, row)
    row.crafters[#row.crafters + 1] = { characterName = name, characterGuid = character.guid, realm = character.realm, discordName = character.discordName or "",
      rank = character.profession.rank, maxRank = character.profession.maxRank, scannedAt = date("!%Y-%m-%dT%H:%M:%SZ", at),
      updatedAt = date("!%Y-%m-%dT%H:%M:%SZ", character.updatedAt or at), guildShared = true }
  end
  local resolvedCharacters = {}
  for _, character in pairs(shared.characters) do
    local verifiedName = providerName(character)
    if verifiedName then
    local name, realm = canonicalName(character.name, character.guid), characterRealm(character.realm, character.guid)
    local key = characterKey(name, realm, character.profession.id)
    local value = character
    if name ~= character.name or realm ~= character.realm then value = clone(character); value.name, value.realm = name, realm end
    if resolvedCharacters[key] then value = mergeCharacter(resolvedCharacters[key], value) end
    resolvedCharacters[key] = value
    verifiedProviders[value] = verifiedName
    end
    pace()
  end
  for _, character in pairs(resolvedCharacters) do
    for id in pairs(character.baseKnown or {}) do
      local fact = character.facts[id]
      if not fact then provider(character, id, character.completeAt) end
      pace()
    end
    for id, fact in pairs(character.facts or {}) do if fact.known then provider(character, id, fact.at) end; pace() end
  end
  for _, source in ipairs(desktop) do
    local row = source.profession and indexed[recipeKey(source.profession.id, source.id)]
    if row then
      for _, crafter in ipairs(source.crafters or {}) do
        local at = epoch(crafter.scannedAt)
        local character = at and newCharacter(crafter.characterName, crafter.realm, nil, crafter.discordName,
          { id = source.profession.id, name = source.profession.name, rank = crafter.rank, maxRank = crafter.maxRank }, at)
        if character then
          local stored = resolvedCharacters[characterKey(character.name, character.realm, source.profession.id)]
          local fact = stored and stored.facts[source.id]
          local cutoff = stored and stored.completeAt or 0
          if not stored or (not fact and (at > cutoff or (at == cutoff and stored.baseKnown[source.id]))) or (fact and (at > fact.at or (at == fact.at and fact.known))) then
            provider(character, source.id, at)
          end
        end
        pace()
      end
    end
    pace()
  end
  local function less(a, b) if a.profession.id ~= b.profession.id then return a.profession.id < b.profession.id end; return a.id < b.id end
  if incremental then
    -- table.sort cannot yield through its C comparator in Lua 5.1. Merge sort
    -- keeps even a 20,000-recipe display within the same small work slices.
    local width, buffer = 1, {}
    while width < #result do
      for first = 1, #result, width * 2 do
        local left, middle = first, math.min(first + width, #result + 1)
        local right, finish = middle, math.min(first + width * 2, #result + 1)
        for at = first, finish - 1 do
          if left < middle and (right >= finish or not less(result[right], result[left])) then
            buffer[at], left = result[left], left + 1
          else buffer[at], right = result[right], right + 1 end
          pace()
        end
      end
      result, buffer, width = buffer, result, width * 2
    end
  else table.sort(result, less) end
  return result
end

startProjection = function(shared)
  local desktop = scopedDesktop() and VirtuousAddonDB.professionDirectory or empty
  if visible and visibleGeneration == generation and visibleSource == desktop and visibleVersion == visibleWanted then
    projectionRequested = false; return
  end
  local wanted, snapshotGeneration = visibleWanted, generation
  projectionJob = coroutine.create(function()
    local result = projectDirectory(Virtuous, shared, desktop, true)
    if guildStore() ~= shared or wanted < visibleVersion then return end
    visible, visibleGeneration, visibleSource, visibleVersion = result, snapshotGeneration, desktop, wanted
    projectionRequested = wanted ~= visibleWanted or snapshotGeneration ~= generation
    if Virtuous.ProfessionSharingRefreshNeeded then Virtuous:ProfessionSharingRefreshNeeded() end
  end)
  if C_Timer and C_Timer.After then
    local task = projectionJob
    local function step()
      if projectionJob ~= task then return end
      if guildStore() ~= shared or projectionJob ~= task then return end
      if InCombatLockdown and InCombatLockdown() then C_Timer.After(1, step); return end
      local started = debugprofilestop and debugprofilestop()
      for _ = 1, 25 do
        local ok = coroutine.resume(task)
        if not ok then projectionJob, projectionRequested = nil, false; return end
        if coroutine.status(task) == "dead" then
          if projectionJob == task then projectionJob = nil end
          if projectionRequested then startProjection(shared) end
          return
        end
        if started and debugprofilestop() - started >= 1 then break end
      end
      C_Timer.After(0.01, step)
    end
    C_Timer.After(0, step)
  end
end

function Virtuous:VisibleProfessionDirectory(background)
  local shared = guildStore()
  if not shared then return empty end
  local desktop = scopedDesktop() and VirtuousAddonDB.professionDirectory or empty
  if visible and visibleGeneration == generation and visibleSource == desktop and visibleVersion == visibleWanted then return visible end
  if background then
    projectionRequested = true
    if not projectionJob then startProjection(shared) end
    return visible or bundledRecipes
  end
  -- Existing synchronous callers retain their immediate-result contract.
  projectionJob, projectionRequested = nil, false
  visible = projectDirectory(self, shared, desktop, false)
  visibleGeneration, visibleSource, visibleVersion = generation, desktop, visibleWanted
  return visible
end
