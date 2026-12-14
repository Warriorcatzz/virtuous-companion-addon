local _, Virtuous = ...
local MAX_RECIPES, MAX_CHARACTERS, MAX_PROFESSIONS = 2000, 100, 20
local open, scanning, initialized, generation, loginReady = false, false, false, 0, false
local status = "Waiting for your character's learned recipes to load."
local lastCode, scheduleScan, recipePullPending, recipePullActive, recipePullAgain
local snapshotRevision, completedBackgroundPull = 0, false
local spellEpoch, spellCacheEpoch, spellCache, activeBackgroundPull = 0, nil, {}, nil
-- Receiving metadata must not repeatedly query every already checked spell.
-- Only native spell/skill events (or an explicit refresh) invalidate results.
local function spellCacheFor(who, build)
  local identity = table.concat({ who.guid or "", build or "", tostring(spellEpoch) }, ":")
  if spellCacheEpoch ~= identity then spellCacheEpoch, spellCache = identity, {} end
  return spellCache
end
local function workBudget(background, operationLimit)
  operationLimit = operationLimit or 128
  local units, queries, started = 0, 0, debugprofilestop and debugprofilestop() or nil
  return function(query)
    if not background or not (C_Timer and C_Timer.After) then return end
    units, queries = units + 1, queries + (query and 1 or 0)
    if units >= operationLimit or queries >= 32 or (started and debugprofilestop() - started >= 1) then
      coroutine.yield()
      units, queries, started = 0, 0, debugprofilestop and debugprofilestop() or nil
    end
  end
end

local function setStatus(code, message, details)
  status, lastCode = message, code
  if VirtuousAddonDB then
    local record = { code = code, message = message, updatedAt = time(), characterGuid = UnitGUID("player") }
    for name, value in pairs(details or {}) do record[name] = value end
    VirtuousAddonDB.professionScanStatus = record
  end
  return false, message
end

local function text(value) return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "") end
local function character()
  local name, realm = UnitName("player")
  local normalizedRealm = GetNormalizedRealmName and GetNormalizedRealmName()
  if normalizedRealm and normalizedRealm ~= "" then realm = normalizedRealm end
  if not realm or realm == "" then realm = GetRealmName and GetRealmName() or "" end
  -- Forever's unified realm can leave all display-name APIs empty. Preserve
  -- the actual native server identity without inventing a realm name.
  if not realm or realm == "" then
    local server = GetRealmID and GetRealmID() or nil
    if not tonumber(server) or tonumber(server) <= 0 then server = tostring(UnitGUID("player") or ""):match("^Player%-(%d+)%-") end
    if tonumber(server) and tonumber(server) > 0 then realm = "server:" .. tostring(server) end
  end
  return { guid = UnitGUID("player"), name = name, realm = realm or "" }
end
local function windowOpen()
  if ProfessionsFrame and ProfessionsFrame.IsShown then
    if not ProfessionsFrame:IsShown() then return false end
    local page = ProfessionsFrame.CraftingPage
    return not page or not page.IsShown or page:IsShown()
  end
  return open
end
local function count(values) local n = 0; for _ in pairs(values) do n = n + 1 end; return n end
local function fingerprint(value, checkpoint)
  local a, b = 1, 0
  for index = 1, #value do
    if checkpoint and index % 128 == 0 then checkpoint() end
    a = (a + value:byte(index)) % 65521; b = (b + a) % 65521
  end
  return string.format("%08x%08x", b * 65536 + a, #value)
end
local function scanBuild()
  if not GetBuildInfo then return nil end
  local version, build = GetBuildInfo()
  return version and build and tostring(version) .. "." .. tostring(build) or nil
end
local function sameNativeKnowledge(previous, who, profession, recipes, removed, checkpoint)
  if not previous or previous.complete ~= true or previous.removed ~= (removed or nil) or not previous.character or not previous.profession or type(previous.recipes) ~= "table" then return false end
  if previous.build ~= scanBuild() or previous.character.guid ~= who.guid or previous.character.name ~= who.name or previous.character.realm ~= who.realm
    or previous.profession.id ~= profession.id or previous.profession.rank ~= profession.rank or previous.profession.maxRank ~= profession.maxRank or #previous.recipes ~= #recipes then return false end
  local known = {}
  for _, recipe in ipairs(previous.recipes) do if checkpoint then checkpoint() end; known[recipe.id] = true end
  for _, recipe in ipairs(recipes) do if checkpoint then checkpoint() end; if not known[recipe.id] then return false end; known[recipe.id] = nil end
  return next(known) == nil
end
local function storeSnapshot(profession, recipes, removed, coverage, checkpoint)
  local who = character()
  if not who.guid or not who.name then return false end
  -- Positive observations learned from peer candidates stay separate from
  -- authenticated desktop uploads. A peer list cannot establish coverage.
  local positiveOnly = coverage and coverage.positiveOnly == true
  local scans = positiveOnly and VirtuousAddonDB.professionPeerScans or VirtuousAddonDB.professionScans
  if not scans[who.guid] and count(scans) >= MAX_CHARACTERS then return setStatus("storage_full", "Profession storage is full; existing scans were kept.") end
  local mine = scans[who.guid] or {}
  local id = tostring(profession.id)
  if not mine[id] and count(mine) >= MAX_PROFESSIONS then return false end
  local build = scanBuild()
  local content = { who.guid, who.name, who.realm, id, profession.name, tostring(profession.rank), tostring(profession.maxRank), removed and "removed" or "learned", build or "" }
  local other = ((positiveOnly and VirtuousAddonDB.professionScans or VirtuousAddonDB.professionPeerScans)[who.guid] or {})[id]
  local native = positiveOnly and other
  local newerOther = (tonumber(other and other.scannedAt) or 0) > (tonumber(mine[id] and mine[id].scannedAt) or 0)
  if positiveOnly then content[#content + 1] = "positive:" .. tostring(native and (native.scanId or native.scannedAt) or "") end
  for _, recipe in ipairs(recipes) do
    if checkpoint then checkpoint() end
    content[#content + 1] = table.concat({ tostring(recipe.id), recipe.name, tostring(recipe.itemId or ""), recipe.itemName or "" }, "\031")
  end
  local knowledgeHash = fingerprint(table.concat(content, "\030"), checkpoint)
  -- An unchanged spell query need not downgrade a previously complete native
  -- scan or churn its upload identity. Changes remain explicitly partial.
  if coverage and not newerOther and sameNativeKnowledge(mine[id], who, profession, recipes, removed, checkpoint) then return true end
  content[#content + 1] = coverage and ("catalogue:" .. coverage.version) or "complete"
  if coverage then for _, recipeId in ipairs(coverage.checkedRecipeIds) do if checkpoint then checkpoint() end; content[#content + 1] = tostring(recipeId) end end
  local hash = fingerprint(table.concat(content, "\030"), checkpoint)
  if mine[id] and mine[id].fingerprint == hash and not newerOther then return true end
  -- Several recipe/unlearn events can share one wall-clock second. Preserve
  -- their order, including relearning an identical earlier recipe set.
  local scannedAt = math.max(time(), (tonumber(mine[id] and mine[id].scannedAt) or 0) + 1, (tonumber(other and other.scannedAt) or 0) + 1)
  mine[id] = { scanId = "prof:" .. who.guid .. ":" .. id .. ":" .. hash .. ":" .. tostring(scannedAt), scannedAt = scannedAt, complete = coverage == nil, removed = removed or nil, build = build,
    catalogueVersion = coverage and coverage.version or nil, checkedRecipeIds = coverage and coverage.checkedRecipeIds or nil, positiveOnly = positiveOnly or nil,
    checkedRecipes = coverage and coverage.checkedRecipes or nil,
    character = who, profession = profession, recipes = recipes, fingerprint = hash, knowledgeFingerprint = knowledgeHash }
  scans[who.guid] = mine
  snapshotRevision = snapshotRevision + 1
  if Virtuous.ProfessionSharingChanged then Virtuous:ProfessionSharingChanged() end
  return true
end

-- Skill observations do not depend on recipe coverage. In particular, a new
-- client build may invalidate a recipe catalogue while GetProfessionInfo still
-- supplies the character's actual current rank. Keep those clocks independent.
local function skillObservation(who, profession, previous, removed)
  local content = table.concat({ who.guid, who.name or "", who.realm or "", tostring(profession.id),
    profession.name, tostring(profession.rank), tostring(profession.maxRank), removed and "removed" or "learned" }, "\031")
  local prefix = "skill:" .. fingerprint(content) .. ":"
  local previousAt = tonumber(previous and previous.observedAt) or 0
  if previousAt > 0 and type(previous.observationId) == "string" and previous.observationId:sub(1, #prefix) == prefix then return previous end
  -- Older clients used recipe timestamps for skill metadata too. Preserve
  -- ordering against those migration sources without changing recipe dates.
  local native = VirtuousAddonDB.professionScans and VirtuousAddonDB.professionScans[who.guid]
  local positive = VirtuousAddonDB.professionPeerScans and VirtuousAddonDB.professionPeerScans[who.guid]
  local nativeAt = tonumber(native and native[tostring(profession.id)] and native[tostring(profession.id)].scannedAt) or 0
  local positiveAt = tonumber(positive and positive[tostring(profession.id)] and positive[tostring(profession.id)].scannedAt) or 0
  local observedAt = math.max(time(), previousAt + 1, nativeAt + 1, positiveAt + 1)
  return { id = profession.id, name = profession.name, rank = profession.rank, maxRank = profession.maxRank,
    removed = removed or nil, observedAt = observedAt, observationId = prefix .. tostring(observedAt) }
end
local function activeProfessions(professions)
  local active = {}
  for _, profession in ipairs(professions or {}) do
    if not profession.removed and (tonumber(profession.rank) or 0) > 0 then active[#active + 1] = profession end
  end
  return active
end

function Virtuous:CaptureProfessionList(allowEmpty)
  if not VirtuousAddonDB or not GetProfessions or not GetProfessionInfo then return nil end
  if self.IsGuildMember and not self:IsGuildMember() then return nil end
  local who, list = character(), {}
  if not who.guid then return nil end
  for _, index in pairs({ GetProfessions() }) do
    local name, _, rank, maxRank, _, _, skillLine = GetProfessionInfo(index)
    if type(skillLine) == "number" and skillLine > 0 and text(name) ~= "" and type(rank) == "number" and rank > 0
      and type(maxRank) == "number" and maxRank >= rank then
      list[#list + 1] = { id = skillLine, name = name, rank = rank, maxRank = maxRank }
    end
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  local profiles = VirtuousAddonDB.professionProfiles
  -- The native skill list can be empty during login/data-source changes. Only
  -- an explicit unlearn event may clear a previously populated profile.
  local previous = profiles[who.guid]
  if #list == 0 and not allowEmpty and previous then return activeProfessions(previous.professions), false end
  local observations = {}
  -- Missing native rows are loading/absence, never proof that a skill was
  -- unlearned. Retain the last observation until an explicit abandon event.
  for _, profession in ipairs(previous and previous.professions or {}) do observations[profession.id] = profession end
  for index, profession in ipairs(list) do
    list[index] = skillObservation(who, profession, observations[profession.id])
    observations[profession.id] = list[index]
  end
  local stored = {}
  for _, profession in pairs(observations) do stored[#stored + 1] = profession end
  table.sort(stored, function(a, b) return a.id < b.id end)
  if previous or count(profiles) < MAX_CHARACTERS then profiles[who.guid] = { character = who, professions = stored } end
  return list, true
end

function Virtuous:GetCharacterProfessions()
  if not VirtuousAddonDB or (self.IsGuildMember and not self:IsGuildMember()) then return {} end
  self:InitializeProfessions()
  local who, result = character(), {}
  local mine = who.guid and VirtuousAddonDB.professionScans[who.guid] or {}
  local peerMine = who.guid and VirtuousAddonDB.professionPeerScans[who.guid] or {}
  local profile = who.guid and VirtuousAddonDB.professionProfiles[who.guid]
  local professions = self:CaptureProfessionList() or activeProfessions(profile and profile.professions)
  for _, profession in ipairs(professions) do
    local row = { id = profession.id, name = profession.name, rank = profession.rank, maxRank = profession.maxRank, knownRecipeCount = 0 }
    local scan, peer = mine[tostring(profession.id)], peerMine[tostring(profession.id)]
    local known, checked = {}, {}
    local nativeAt = tonumber(scan and scan.scannedAt) or 0
    if scan then
      if not scan.removed then for _, recipe in ipairs(scan.recipes or {}) do if recipe.id then known[recipe.id] = true end end end
      if scan.complete == false then for _, id in ipairs(scan.checkedRecipeIds or {}) do checked[id] = true end end
      row.lastScannedAt = scan.scannedAt
    end
    if peer and peer.positiveOnly == true and peer.character and peer.character.guid == who.guid and peer.profession and peer.profession.id == profession.id then
      local peerAt = tonumber(peer.scannedAt) or 0
      for _, recipe in ipairs(peer.recipes or {}) do
        -- A complete native result covers every recipe. A partial result
        -- covers its checked IDs; unchecked older positives remain useful.
        if recipe.id and (peerAt > nativeAt or not scan or (scan.complete ~= true and not checked[recipe.id])) then known[recipe.id] = true end
      end
      if peerAt > nativeAt then row.lastScannedAt = peer.scannedAt end
    end
    row.knownRecipeCount = count(known)
    result[#result + 1] = row
  end
  table.sort(result, function(a, b) return a.name:lower() < b.name:lower() end)
  return result
end

local function completeRecipeIDs(api)
  if type(api.GetAllRecipeIDs) == "function" then
    local ids = api.GetAllRecipeIDs()
    return ids, type(ids) ~= "table" and "loading" or nil
  end
  -- Forever builds the visible category tree after GetFilteredRecipeIDs, so
  -- collapsed headers do not hide IDs. Restrictive filters do hide them: do
  -- not replace a complete saved profession with that partial view.
  for _, name in ipairs({ "GetOnlyShowMakeableRecipes", "GetOnlyShowSkillUpRecipes", "GetOnlyShowFirstCraftRecipes", "AreAnyInventorySlotsFiltered", "AnyRecipeCategoriesFiltered" }) do
    if not api[name] or api[name]() then return nil end
  end
  if not api.GetShowLearned or not api.GetShowLearned() or not api.GetRecipeItemNameFilter or text(api.GetRecipeItemNameFilter()) ~= "" then return nil end
  if not Professions or not Professions.AreAllSourcesUnfiltered then return nil, "sources_unavailable" end
  -- The shared helper can reference optional Pet Journal APIs which Camelot
  -- does not expose in its profession menu. An unavailable helper cannot
  -- establish completeness, but must not crash or erase the previous scan.
  local sourcesReady, allSources = pcall(Professions.AreAllSourcesUnfiltered)
  if not sourcesReady then return nil, "sources_unavailable" end
  if not allSources then return nil end
  local search = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.RecipeList and ProfessionsFrame.CraftingPage.RecipeList.SearchBox
  if not search or not search.GetText or text(search:GetText()) ~= "" then return nil end
  local ids = api.GetFilteredRecipeIDs and api.GetFilteredRecipeIDs()
  return ids, type(ids) ~= "table" and "loading" or nil
end

function Virtuous:ScanProfessions()
  if not VirtuousAddonDB then return false, status end
  self:InitializeProfessions()
  if scanning then return false, status end
  if self.IsGuildMember and not self:IsGuildMember() then return setStatus("not_member", "Only Virtuous guild characters can record professions.") end
  local api = C_TradeSkillUI
  if not windowOpen() then return setStatus("closed", "Open a profession window and wait for its recipes to load.") end
  if not api or not api.IsTradeSkillReady or not api.IsTradeSkillReady() then return setStatus("not_ready", "Waiting for your profession recipes to finish loading.") end
  if api.IsDataSourceChanging and api.IsDataSourceChanging() then return setStatus("data_changing", "Waiting for the selected profession to finish loading.") end
  for _, name in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting" }) do
    if not api[name] then return setStatus("missing_api", "This client cannot confirm your own profession recipes (" .. name .. ").", { guard = name }) end
    if api[name]() then return setStatus("foreign_source", "Only your own profession recipes can be recorded.", { guard = name }) end
  end
  scanning = true
  local ok, saved = pcall(function()
    local info = api.GetBaseProfessionInfo and api.GetBaseProfessionInfo()
    if not info or not api.GetRecipeInfo then return setStatus("loading", "Waiting for your learned profession information.") end
    local profession
    for _, known in ipairs(self:CaptureProfessionList() or {}) do
      if known.id == info.professionID or known.name == info.professionName then profession = known; break end
    end
    if not profession then return setStatus("loading", "Waiting for your learned profession information.", { professionId = info.professionID }) end
    local ids, unavailable = completeRecipeIDs(api)
    if type(ids) ~= "table" then
      if unavailable == "loading" then return setStatus("loading", "Waiting for profession recipes; the previous scan is kept.", { professionId = profession.id }) end
      if unavailable == "sources_unavailable" then return setStatus("filters_unavailable", "This client cannot verify source filters; the previous complete scan is kept.", { professionId = profession.id }) end
      return setStatus("filtered", "Clear profession search and filters to record the complete recipe list.", { professionId = profession.id })
    end
    if #ids == 0 then return setStatus("loading", "Waiting for profession recipes; the previous scan is kept.", { professionId = profession.id }) end
    local recipes, seen = {}, {}
    for _, id in ipairs(ids) do
      if type(id) ~= "number" or id <= 0 then return setStatus("loading", "Recipe identifiers are still loading; the previous scan is kept.") end
      local recipe = api.GetRecipeInfo(id)
      if not recipe or type(recipe.learned) ~= "boolean" then return setStatus("loading", "Recipes are still loading; the previous scan is kept.", { professionId = profession.id, recipeId = id }) end
      local inProfession = true
      if api.IsRecipeInBaseSkillLine then inProfession = api.IsRecipeInBaseSkillLine(id)
      elseif api.IsRecipeInSkillLine then inProfession = api.IsRecipeInSkillLine(id, profession.id) end
      if recipe.learned and inProfession and not seen[id] then
        if text(recipe.name) == "" then return setStatus("loading", "Recipe names are still loading; the previous scan is kept.") end
        seen[id] = true
        local row = { id = id, name = recipe.name }
        local schematic = api.GetRecipeSchematic and api.GetRecipeSchematic(id, false)
        if schematic and type(schematic.outputItemID) == "number" and schematic.outputItemID > 0 then
          row.itemId = schematic.outputItemID
          row.itemName = GetItemInfo and GetItemInfo(row.itemId) or nil
        end
        recipes[#recipes + 1] = row
        if #recipes > MAX_RECIPES then return setStatus("too_large", "This profession exceeds the scan limit; the previous complete scan is kept.") end
      end
    end
    table.sort(recipes, function(a, b) return a.id < b.id end)
    if #recipes == 0 then return setStatus("loading", "No learned recipes were returned; the previous scan is kept.", { professionId = profession.id, recipeCount = #ids }) end
    if not storeSnapshot(profession, recipes) then return false end
    setStatus("success", string.format("Recorded %d learned %s recipes. Reload to synchronise.", #recipes, profession.name), { professionId = profession.id, recipeCount = #recipes })
    return true
  end)
  scanning = false
  if not ok then return setStatus("loading", "Profession data is not ready; the previous complete scan is kept.") end
  return saved, status
end

-- Candidate lists supply spell IDs, never another character's knowledge.
-- A complete local catalogue can cover false queries after readiness is
-- established. Shared candidates can establish only actual true queries.
function Virtuous:PullKnownProfessionRecipes(background)
  if not VirtuousAddonDB then return false, status end
  self:InitializeProfessions()
  if self.IsGuildMember and not self:IsGuildMember() then return setStatus("not_member", "Only Virtuous guild characters can record professions.") end
  local api, bank = C_SpellBook, Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
  if (not loginReady and not (IsLoggedIn and IsLoggedIn())) or (IsLoggedIn and not IsLoggedIn()) then return setStatus("spells_not_ready", "Waiting for your character's learned spells to load.") end
  if not api or type(api.IsSpellKnown) ~= "function" or bank == nil then
    return setStatus("spell_api_unavailable", "This client cannot read learned recipe spells automatically.")
  end
  local metadata, directory = VirtuousAddonDB.professionCatalogue, VirtuousAddonDB.professionDirectory
  local version, build
  if GetBuildInfo then version, build = GetBuildInfo() end
  local currentBuild = version and build and tostring(version) .. "." .. tostring(build)
  local scoped = (not self.HasDesktopData or self:HasDesktopData()) and (not self.GuildScopeMatches or self:GuildScopeMatches(VirtuousAddonDB.professionDirectoryGuildScope, VirtuousAddonDB.professionDirectoryGuildIdentity))
  local completeCatalogue = scoped and type(metadata) == "table" and type(metadata.version) == "string" and #metadata.version <= 100 and metadata.version:match("^[%w%.%_:%-]+$")
    and metadata.coverage == "client-records" and type(metadata.recipeCount) == "number" and metadata.recipeCount >= 1 and metadata.recipeCount <= 20000 and metadata.recipeCount % 1 == 0
    and currentBuild ~= nil and metadata.build == currentBuild and type(directory) == "table"
  -- Native detection needs candidate IDs, not the expensive UI/crafter view.
  local shared
  if self.GetSharedProfessionRecipeCandidates then shared = self:GetSharedProfessionRecipeCandidates()
  elseif self.VisibleProfessionDirectory then shared = self:VisibleProfessionDirectory() end
  if self.HasProfessionDirectory and not self:HasProfessionDirectory() then shared, completeCatalogue = nil, false end
  -- Cached recipe IDs remain useful after a client patch: only actual native
  -- true results are recorded. Old build metadata never licenses deletion.
  local cachedCandidates = scoped and type(directory) == "table" and (not self.HasProfessionDirectory or self:HasProfessionDirectory()) and directory or nil
  if not completeCatalogue and type(shared) ~= "table" and not cachedCandidates then
    return setStatus("catalogue_pending", "Waiting for guild recipe information.")
  end
  local professions, fresh = self:CaptureProfessionList()
  if not fresh or not professions or #professions == 0 then return setStatus("spells_not_ready", "Waiting for your learned professions to load.") end
  local checkpoint = workBudget(background)
  local cachedSpells = spellCacheFor(character(), currentBuild)
  local function run()
    local owned, candidates, covered, sentinels, distinct, total = {}, {}, {}, {}, {}, 0
    for _, profession in ipairs(professions) do
      if type(profession.rank) ~= "number" or profession.rank <= 0 or profession.rank > profession.maxRank then
        return setStatus("spells_not_ready", "Waiting for your learned professions to load.")
      end
      owned[profession.id], candidates[profession.id], covered[profession.id] = profession, {}, {}
    end
    -- Gathering professions may have no spellbook opener. An unavailable
    -- opener must not block other professions, or a confirmed true recipe.
    for _, index in pairs({ GetProfessions() }) do
      local _, _, _, _, numSpells, spellOffset, professionId = GetProfessionInfo(index)
      if owned[professionId] and type(api.GetSpellBookItemInfo) == "function" and type(numSpells) == "number" and numSpells > 0 and type(spellOffset) == "number" then
        local itemReady, item = pcall(api.GetSpellBookItemInfo, spellOffset + 1, bank)
        if itemReady and item and type(item.spellID) == "number" then
          local knownReady, known = pcall(api.IsSpellKnown, item.spellID, bank)
          if knownReady and known == true then sentinels[professionId] = true end
        end
      end
    end
    local function minimal(recipe)
      return { id = recipe.id, name = recipe.name, itemId = recipe.itemId, itemName = recipe.itemName }
    end
    local function addCandidates(rows, authoritative)
      for _, recipe in pairs(rows or {}) do
        checkpoint()
        if type(recipe.id) ~= "number" or recipe.id <= 0 or recipe.id % 1 ~= 0 or not recipe.profession or type(recipe.profession.id) ~= "number" or text(recipe.name) == "" then
          if authoritative then return false end
        else
          local identity = tostring(recipe.profession.id) .. ":" .. tostring(recipe.id)
          if authoritative and not distinct[identity] then distinct[identity], total = true, total + 1 end
          if candidates[recipe.profession.id] then
            candidates[recipe.profession.id][recipe.id] = minimal(recipe)
            if authoritative then covered[recipe.profession.id][recipe.id] = true end
          end
        end
      end
      return true
    end
    if completeCatalogue and (not addCandidates(directory, true) or total < metadata.recipeCount) then completeCatalogue = false end
    if not completeCatalogue then addCandidates(cachedCandidates, false) end
    addCandidates(shared, false)
    local who, staged, totalKnown, waiting = character(), {}, 0, false
    local mine = VirtuousAddonDB.professionScans[who.guid] or {}
    local peerMine = VirtuousAddonDB.professionPeerScans[who.guid] or {}
    for _, profession in ipairs(professions) do
      local rows, previous = candidates[profession.id], mine[tostring(profession.id)]
      -- Keep saved candidate labels queryable, even if a peer no longer has
      -- that row. Their old observations never become current by omission.
      for _, scan in pairs({ previous, peerMine[tostring(profession.id)] }) do
        if scan.character and scan.character.guid == who.guid then
          for _, recipes in ipairs({ scan.checkedRecipes or {}, scan.recipes or {} }) do
            for _, recipe in ipairs(recipes) do
              checkpoint()
              if type(recipe.id) == "number" and recipe.id > 0 and text(recipe.name) ~= "" then
                if not rows[recipe.id] then rows[recipe.id] = minimal(recipe) end
                if completeCatalogue then covered[profession.id][recipe.id] = true end
              end
            end
          end
        end
      end
      if next(rows) then
        local ids, checked, recipes, checkedRecipes, queried = {}, {}, {}, {}, true
        for id in pairs(rows) do checkpoint(); ids[#ids + 1] = id end
        table.sort(ids)
        if #ids > 4000 then return setStatus("too_large", "This profession exceeds the automatic scan limit; existing recipes are kept.") end
        local knowledge = {}
        for _, id in ipairs(ids) do
          checkpoint()
          local queryReady, learned = true, nil
          if background then learned = cachedSpells[id] end
          if type(learned) ~= "boolean" then
            checkpoint(true)
            queryReady, learned = pcall(api.IsSpellKnown, id, bank)
            cachedSpells[id] = queryReady and type(learned) == "boolean" and learned or nil
            -- Preserve cached false separately: it is a valid native result.
            if queryReady and learned == false then cachedSpells[id] = false end
          end
          if not queryReady or type(learned) ~= "boolean" then queried, waiting = false, true
          elseif learned then knowledge[id], recipes[#recipes + 1] = true, rows[id] end
        end
        if #recipes > MAX_RECIPES then return setStatus("too_large", "This profession exceeds the automatic scan limit; existing recipes are kept.") end
        local authoritative = completeCatalogue and sentinels[profession.id] and queried
        for _, id in ipairs(ids) do
          checkpoint()
          if knowledge[id] or (authoritative and covered[profession.id][id]) then checked[#checked + 1], checkedRecipes[#checkedRecipes + 1] = id, rows[id] end
        end
        if authoritative or #recipes > 0 then
          staged[#staged + 1] = { profession = profession, recipes = recipes, coverage = { version = authoritative and metadata.version or ("peer-positive:" .. (currentBuild or "unknown")), positiveOnly = not authoritative,
            checkedRecipeIds = checked, checkedRecipes = checkedRecipes } }
        elseif not sentinels[profession.id] then waiting = true end
        totalKnown = totalKnown + #recipes
      end
    end
    if #staged == 0 then return setStatus(waiting and "spells_not_ready" or "catalogue_pending", "Waiting for learned guild recipe information; existing recipes are kept.") end
    for _, entry in ipairs(staged) do if not storeSnapshot(entry.profession, entry.recipes, false, entry.coverage, checkpoint) then return false end end
    setStatus("spell_success", string.format("Pulled %d learned recipes across %d professions.", totalKnown, #staged), { recipeCount = totalKnown, professionCount = #staged, catalogueVersion = completeCatalogue and metadata.version or nil })
    return true
  end
  -- Lua 5.1 cannot yield through pcall. A background coroutine is protected by
  -- its resume boundary; direct calls retain their synchronous pcall guard.
  if background then return run(), status end
  local ok, saved = pcall(run)
  if not ok then return setStatus("spells_not_ready", "Recipe spell information is not ready; existing recipes are kept.") end
  return saved, status
end

function Virtuous:RefreshProfessionRecipes()
  -- An explicit refresh supersedes a partly completed background observation.
  generation, spellEpoch = generation + 1, spellEpoch + 1
  if windowOpen() then
    local saved, reason = self:ScanProfessions()
    if saved then return saved, reason end
  end
  return self:PullKnownProfessionRecipes()
end

function Virtuous:ProfessionUnlearned(skillLine)
  if not VirtuousAddonDB or (self.IsGuildMember and not self:IsGuildMember()) then return end
  local who = character()
  local previous = who.guid and VirtuousAddonDB.professionScans[who.guid] and VirtuousAddonDB.professionScans[who.guid][tostring(skillLine)]
  if not previous then previous = who.guid and VirtuousAddonDB.professionPeerScans[who.guid] and VirtuousAddonDB.professionPeerScans[who.guid][tostring(skillLine)] end
  if previous then storeSnapshot({ id = previous.profession.id, name = previous.profession.name, rank = 0, maxRank = 0 }, {}, true) end
  self:CaptureProfessionList(true)
  local profile = who.guid and VirtuousAddonDB.professionProfiles[who.guid]
  if profile then
    local found
    for index, profession in ipairs(profile.professions) do
      if profession.id == skillLine then
        profile.professions[index] = skillObservation(who, { id = skillLine, name = profession.name, rank = 0, maxRank = 0 }, profession, true)
        found = true; break
      end
    end
    if not found and previous then
      profile.professions[#profile.professions + 1] = skillObservation(who, { id = skillLine, name = previous.profession.name, rank = 0, maxRank = 0 }, nil, true)
      table.sort(profile.professions, function(a, b) return a.id < b.id end)
    end
  end
  setStatus("unlearned", "Unlearned profession recorded. Reload to synchronise.", { professionId = skillLine })
end

function Virtuous:InitializeProfessions()
  if not VirtuousAddonDB then return end
  for _, name in ipairs({ "professionScans", "professionPeerScans", "professionProfiles", "professionDirectory" }) do if type(VirtuousAddonDB[name]) ~= "table" then VirtuousAddonDB[name] = {} end end
  if not initialized then
    initialized = true
    if EventRegistry and EventRegistry.RegisterCallback then EventRegistry:RegisterCallback("Professions.SkillAbandoned", function(_, skillLine) self:ProfessionUnlearned(skillLine) end, self) end
  end
  self:CaptureProfessionList()
end

function Virtuous:ProfessionStatus()
  local saved = VirtuousAddonDB and VirtuousAddonDB.professionScanStatus
  if saved and saved.characterGuid == UnitGUID("player") and saved.message then return saved.message end
  return status
end
local categoryLabels = { armor = "Armor", weapon = "Weapons", consumable = "Consumables", enchant = "Enchants", materials = "Materials", bags = "Bags", other = "Other" }
local function key(recipe) return tostring(recipe.profession and recipe.profession.id or "") .. ":" .. tostring(recipe.id or "") end
local function providerKey(crafter)
  return tostring(crafter.characterId or crafter.character_id or table.concat({ crafter.characterName or "", crafter.realm or "", crafter.discordName or "" }, "\031")):lower()
end
local function providerLess(left, right)
  local a, b = text(left.characterName):lower(), text(right.characterName):lower()
  if a ~= b then return a < b end
  return providerKey(left) < providerKey(right)
end
local emptyCatalogue = { rows = {}, indexed = {}, values = { professions = {}, categories = {}, armorTypes = {}, slots = {} } }
local cachedCatalogue, pendingCatalogue
local function nameLess(left, right)
  if left._sortName ~= right._sortName then return left._sortName < right._sortName end
  return left._key < right._key
end
local function normalizedName(value) return text(value):gsub("%s+", " "):lower() end
local function localRecipes(self)
  local who = character()
  local mine = VirtuousAddonDB and VirtuousAddonDB.professionScans and VirtuousAddonDB.professionScans[who.guid]
  local peerMine = VirtuousAddonDB and VirtuousAddonDB.professionPeerScans and VirtuousAddonDB.professionPeerScans[who.guid]
  if type(mine) ~= "table" and type(peerMine) ~= "table" then return { signature = who.guid or "", scans = {} } end
  self:InitializeProfessions()
  local known = {}
  for _, profession in ipairs(self:CaptureProfessionList() or {}) do known[tostring(profession.id)] = profession end
  local registered, matches = nil, {}
  local desktop = not self.HasDesktopData or self:HasDesktopData()
  if desktop then
    local wanted = normalizedName(who.name)
    for _, entry in ipairs(VirtuousAddonDB.characters or {}) do
      for _, alias in pairs({ entry.name, entry.wowName, entry.firstName, entry.first_name }) do
        if normalizedName(alias) == wanted then matches[#matches + 1] = entry; break end
      end
    end
    if #matches == 0 then
      for _, entry in ipairs(VirtuousAddonDB.characters or {}) do
        if normalizedName(entry.name or entry.wowName):match("^%S+") == wanted then matches[#matches + 1] = entry end
      end
    end
    if #matches == 1 then registered = matches[1] end
  end
  local name = registered and (registered.name or registered.wowName) or who.name
  local discordName = desktop and self.DiscordNameForCharacter and self:DiscordNameForCharacter(name) or nil
  if text(discordName) == "" then discordName = nil end
  local signature = { who.guid or "", who.realm, name or "", discordName or "", tostring(registered and registered.id or "") }
  local scans = {}
  local function addScans(source, positive)
  for id, scan in pairs(source or {}) do
    local partial = scan.complete == false and type(scan.catalogueVersion) == "string" and type(scan.checkedRecipeIds) == "table"
    if (scan.complete == true or partial) and scan.character and scan.character.guid == who.guid and scan.profession and tostring(scan.profession.id) == tostring(id)
      and type(scan.recipes) == "table" and #scan.recipes <= MAX_RECIPES and (scan.removed or known[tostring(id)]) then
      local profession = known[tostring(id)] or scan.profession
      scans[#scans + 1] = { scan = scan, profession = profession, checkedIds = partial and scan.checkedRecipeIds or {}, positive = positive }
      signature[#signature + 1] = table.concat({ positive and "positive" or "native", tostring(id), tostring(scan.scanId or scan.fingerprint or scan.scannedAt or ""), tostring(scan.removed or false), tostring(profession.rank), tostring(profession.maxRank) }, ":")
    end
  end
  end
  addScans(mine, false)
  addScans(peerMine, true)
  table.sort(scans, function(a, b)
    local left, right = tonumber(a.scan.scannedAt) or 0, tonumber(b.scan.scannedAt) or 0
    if left ~= right then return left < right end
    -- Complete native scans and explicit negatives win equal-time conflicts.
    if a.positive ~= b.positive then return a.positive end
    return a.profession.id < b.profession.id
  end)
  table.sort(signature)
  return {
    signature = table.concat(signature, "\031"), scans = scans, character = who, name = name,
    discordName = discordName, characterId = registered and (registered.id or registered.characterId),
  }
end
-- Bottom-up mergesort can yield between comparisons; table.sort cannot.
local function budgetSort(rows, less, background, checkpoint)
  if not background then table.sort(rows, less); return end
  local size, width, scratch = #rows, 1, {}
  while width < size do
    for start = 1, size, width * 2 do
      local left, middle = start, math.min(start + width, size + 1)
      local right, finish = middle, math.min(start + width * 2 - 1, size)
      for target = start, finish do
        checkpoint()
        if left < middle and (right > finish or not less(rows[right], rows[left])) then scratch[target], left = rows[left], left + 1
        else scratch[target], right = rows[right], right + 1 end
      end
    end
    for index = 1, size do checkpoint(); rows[index] = scratch[index] end
    width = width * 2
  end
end
local browserFields = { "name", "itemName", "itemId", "category", "armorType", "slot", "requiredSkill", "description", "itemClassId", "itemSubclassId", "inventoryType", "quality" }
local function bundledBrowser(self)
  local bundle = self.GetBundledProfessionCatalogue and self:GetBundledProfessionCatalogue()
  local browser = bundle and bundle.browser
  if type(browser) == "table" and type(browser.rows) == "table" and type(browser.indexed) == "table" and type(browser.values) == "table" then return bundle, browser end
end
-- Most updates change only a few crafters. Reuse the shipped, pre-indexed and
-- name-sorted recipe rows, and allocate overlays only for rows with providers.
local function overlayBundledCatalogue(self, directory, own, background, scope, browser)
  local checkpoint, overlays = workBudget(background, 512), {}
  local function mutable(id)
    if overlays[id] then return overlays[id] end
    local source = browser.indexed[id]
    if not source then return nil end
    local row = {}
    for field, value in pairs(source) do if field ~= "crafters" then row[field] = value end end
    row.crafters = {}
    overlays[id] = row
    return row
  end
  local providers = {}
  for _, source in ipairs(directory) do
    checkpoint()
    local id = source._key or key(source)
    local base = browser.indexed[id]
    if not base then return nil end
    if source ~= base then
      if not source.profession or source.profession.name ~= base.profession.name then return nil end
      for _, field in ipairs(browserFields) do
        -- Empty optional strings and nil have the same browser behavior.
        local left, right = source[field], base[field]
        if left == "" then left = nil end
        if right == "" then right = nil end
        if left ~= right then return nil end
      end
    end
    if #(source.crafters or {}) > 0 then
      local row = mutable(id)
      local seen = providers[id] or {}; providers[id] = seen
      for _, crafter in ipairs(source.crafters) do
        checkpoint()
        local identity = providerKey(crafter)
        if not seen[identity] then seen[identity] = true; row.crafters[#row.crafters + 1] = crafter end
      end
    end
  end
  for _, entry in ipairs(own.scans) do
    local scan, profession, checked = entry.scan, entry.profession, {}
    for _, id in ipairs(entry.checkedIds) do checkpoint(); checked[tostring(id)] = true end
    for _, row in pairs(overlays) do
      checkpoint()
      if tostring(row.profession.id) == tostring(profession.id) then
        local retained = {}
        for _, crafter in ipairs(row.crafters) do
          checkpoint()
          local current = (own.characterId and tostring(crafter.characterId or crafter.character_id) == tostring(own.characterId))
            or crafter.characterGuid == own.character.guid or normalizedName(crafter.characterName) == normalizedName(own.name)
            or (normalizedName(crafter.characterName) == normalizedName(own.character.name) and text(crafter.realm) == own.character.realm)
          if not current or (scan.complete ~= true and not checked[tostring(row.id)]) then retained[#retained + 1] = crafter end
        end
        row.crafters = retained
      end
    end
    if not scan.removed then
      local seen = {}
      for _, learned in ipairs(scan.recipes) do
        checkpoint()
        local id = tostring(profession.id) .. ":" .. tostring(learned.id)
        if learned.id and text(learned.name) ~= "" and not seen[id] then
          seen[id] = true
          local row = mutable(id)
          if not row then return nil end
          row.crafters[#row.crafters + 1] = {
            characterId = own.characterId, characterGuid = own.character.guid, characterName = own.name, realm = own.character.realm,
            discordName = own.discordName, rank = profession.rank, maxRank = profession.maxRank, scannedAt = scan.scannedAt, isCurrentCharacter = true,
          }
        end
      end
    end
  end
  for id, row in pairs(overlays) do
    checkpoint()
    budgetSort(row.crafters, providerLess, background, checkpoint)
    local search = { browser.indexed[id]._search }
    for _, crafter in ipairs(row.crafters) do checkpoint(); search[#search + 1] = crafter.characterName or ""; search[#search + 1] = crafter.discordName or "" end
    row._search = table.concat(search, " "):lower()
  end
  return { source = directory, localSignature = own.signature, rows = browser.rows, indexed = setmetatable(overlays, { __index = browser.indexed }),
    overlays = overlays, values = browser.values, scope = scope }
end
local function buildCatalogue(self, directory, own, background, scope)
  local _, browser = bundledBrowser(self)
  if browser then
    local overlay = overlayBundledCatalogue(self, directory, own, background, scope, browser)
    if overlay then return overlay end
  end
  local checkpoint = workBudget(background, 512)
  local result, indexed, providers = {}, {}, {}
  for _, source in ipairs(directory) do
    checkpoint()
    if source.id and source.profession and source.profession.id and text(source.name) ~= "" then
      local id = key(source)
      local recipe = indexed[id]
      if not recipe then
        recipe = { crafters = {} }
        for field, value in pairs(source) do if field ~= "crafters" then recipe[field] = value end end
        recipe.category = categoryLabels[recipe.category] and recipe.category or "other"
        indexed[id], providers[id], result[#result + 1] = recipe, {}, recipe
      else
        for field, value in pairs(source) do if field ~= "crafters" and (recipe[field] == nil or recipe[field] == "") then recipe[field] = value end end
        if recipe.category == "other" and categoryLabels[source.category] then recipe.category = source.category end
      end
      for _, crafter in ipairs(source.crafters or {}) do
        checkpoint()
        local provider = providerKey(crafter)
        if not providers[id][provider] then providers[id][provider] = true; recipe.crafters[#recipe.crafters + 1] = crafter end
      end
    end
  end
  -- A complete native scan is immediately authoritative for this character.
  -- Replace only this character's providers in that profession; never mutate
  -- the downloaded directory or borrow another saved character's knowledge.
  for _, entry in ipairs(own.scans) do
    local scan, profession, checked = entry.scan, entry.profession, {}
    for _, id in ipairs(entry.checkedIds) do checkpoint(); checked[tostring(id)] = true end
    for _, recipe in ipairs(result) do
      checkpoint()
      if tostring(recipe.profession.id) == tostring(profession.id) then
        local retained = {}
        for _, crafter in ipairs(recipe.crafters) do
          checkpoint()
          local current = (own.characterId and tostring(crafter.characterId or crafter.character_id) == tostring(own.characterId))
            or crafter.characterGuid == own.character.guid or normalizedName(crafter.characterName) == normalizedName(own.name)
            or (normalizedName(crafter.characterName) == normalizedName(own.character.name) and text(crafter.realm) == own.character.realm)
          if not current or (scan.complete ~= true and not checked[tostring(recipe.id)]) then retained[#retained + 1] = crafter end
        end
        recipe.crafters = retained
      end
    end
    if not scan.removed then
      local seen = {}
      for _, learned in ipairs(scan.recipes) do
        checkpoint()
        local id = tostring(profession.id) .. ":" .. tostring(learned.id)
        if learned.id and text(learned.name) ~= "" and not seen[id] then
          seen[id] = true
          local recipe = indexed[id]
          if not recipe then
            recipe = { id = learned.id, name = learned.name, itemId = learned.itemId, itemName = learned.itemName, profession = { id = profession.id, name = profession.name }, category = "other", crafters = {} }
            indexed[id], result[#result + 1] = recipe, recipe
          end
          recipe.crafters[#recipe.crafters + 1] = {
            characterId = own.characterId, characterGuid = own.character.guid, characterName = own.name, realm = own.character.realm,
            discordName = own.discordName, rank = profession.rank, maxRank = profession.maxRank, scannedAt = scan.scannedAt, isCurrentCharacter = true,
          }
        end
      end
    end
  end
  local values = { professions = {}, categories = {}, armorTypes = {}, slots = {} }
  for _, recipe in ipairs(result) do
    checkpoint()
    budgetSort(recipe.crafters, providerLess, background, checkpoint)
    recipe._key = key(recipe)
    recipe._sortName = text(recipe.itemName ~= "" and recipe.itemName or recipe.name):lower()
    recipe._sortProfession = text(recipe.profession.name):lower()
    recipe._professionId = tostring(recipe.profession.id):lower()
    recipe._category = recipe.category:lower()
    recipe._armorType = text(recipe.armorType):lower()
    recipe._slot = text(recipe.slot):lower()
    recipe._skill = tonumber(recipe.requiredSkill) or math.huge
    local search = { recipe.name or "", recipe.itemName or "", tostring(recipe.id), tostring(recipe.itemId or ""), recipe.profession.name or "", recipe.category, categoryLabels[recipe.category] or "", recipe.armorType or "", recipe.slot or "", recipe.description or "" }
    for _, crafter in ipairs(recipe.crafters) do checkpoint(); search[#search + 1] = crafter.characterName or ""; search[#search + 1] = crafter.discordName or "" end
    recipe._search = table.concat(search, " "):lower()
    values.professions[tostring(recipe.profession.id)] = recipe.profession.name or tostring(recipe.profession.id)
    values.categories[recipe.category] = categoryLabels[recipe.category] or recipe.category
    if recipe._armorType ~= "" then values.armorTypes[recipe.armorType] = recipe.armorType end
    if recipe._slot ~= "" then values.slots[recipe.slot] = recipe.slot end
  end
  budgetSort(result, nameLess, background, checkpoint)
  return { source = directory, localSignature = own.signature, rows = result, indexed = indexed, values = values, scope = scope }
end
local function catalogueScope(self)
  return table.concat({ tostring(UnitGUID("player") or ""), tostring(scanBuild() or ""),
    tostring(self.GuildScope and self:GuildScope() or ""), tostring(self.ProfessionSharingWireScope and self:ProfessionSharingWireScope() or "") }, ":")
end
local function catalogue(self, background)
  -- Authorization is checked before looking at a warmed cache. A previous
  -- completed projection may be displayed only within the same guild scope.
  if self.IsGuildMember and not self:IsGuildMember() then pendingCatalogue = nil; return emptyCatalogue end
  if self.HasProfessionDirectory and not self:HasProfessionDirectory() then pendingCatalogue = nil; return emptyCatalogue end
  local scope = catalogueScope(self)
  if cachedCatalogue and cachedCatalogue.scope ~= scope then cachedCatalogue = nil end
  if pendingCatalogue and pendingCatalogue.scope ~= scope then pendingCatalogue = nil end
  local bundle, browser = bundledBrowser(self)
  local directory = self.VisibleProfessionDirectory and self:VisibleProfessionDirectory(background) or (VirtuousAddonDB and VirtuousAddonDB.professionDirectory) or (bundle and bundle.recipes)
  if type(directory) ~= "table" then return emptyCatalogue end
  local own = localRecipes(self)
  if not cachedCatalogue and browser then
    -- Public metadata is ready at file load; no copy, indexing, search-string
    -- preparation or sorting belongs in the first visible frame.
    cachedCatalogue = { source = bundle.recipes, localSignature = #own.scans == 0 and own.signature or false,
      rows = browser.rows, indexed = browser.indexed, values = browser.values, scope = scope }
  end
  if cachedCatalogue and cachedCatalogue.source == directory and cachedCatalogue.localSignature == own.signature then return cachedCatalogue end
  if not background or not (C_Timer and C_Timer.After) then
    pendingCatalogue = nil
    cachedCatalogue = buildCatalogue(self, directory, own, false, scope)
    return cachedCatalogue
  end
  -- Finish one immutable view before preparing the latest one. Continuously
  -- arriving guild records must not cancel every build before it can finish.
  if pendingCatalogue then return cachedCatalogue or emptyCatalogue end
  local current = { scope = scope }
  pendingCatalogue = current
  local task = coroutine.create(function() return buildCatalogue(self, directory, own, true, scope) end)
  local function step()
    if pendingCatalogue ~= current then return end
    if (self.IsGuildMember and not self:IsGuildMember()) or (self.HasProfessionDirectory and not self:HasProfessionDirectory()) or catalogueScope(self) ~= scope then
      pendingCatalogue, cachedCatalogue = nil, nil
      return
    end
    if InCombatLockdown and InCombatLockdown() then C_Timer.After(1, step); return end
    local ok, result = coroutine.resume(task)
    if not ok then pendingCatalogue = nil; return end
    if coroutine.status(task) == "dead" then
      pendingCatalogue, cachedCatalogue = nil, result
      if self.Refresh then self:Refresh() end
    else C_Timer.After(0.01, step) end
  end
  C_Timer.After(0, step)
  return cachedCatalogue or emptyCatalogue
end
function Virtuous:SearchProfessionDirectory(query, filters)
  if type(filters) ~= "table" then filters = { professionId = filters } end
  local result, needle = {}, text(query):lower()
  local function filter(value)
    if value == nil or value == "" or value == "all" then return nil end
    return tostring(value):lower()
  end
  local professionId, category, armorType, slot = filter(filters.professionId), filter(filters.category), filter(filters.armorType), filter(filters.slot)
  local availability = filters.availability or "all"
  local current = catalogue(self, filters.background)
  if needle == "" and not professionId and not category and not armorType and not slot and (availability == "all" or availability == "")
    and (not filters.sort or filters.sort == "name") and (not current.overlays or not next(current.overlays)) then return current.rows end
  for _, source in ipairs(current.rows) do
    local recipe = current.overlays and current.overlays[source._key] or source
    local known = #recipe.crafters > 0
    local available = availability == "all" or availability == "" or (availability == "known" and known) or (availability == "unknown" and not known)
    if (not professionId or recipe._professionId == professionId) and (not category or recipe._category == category)
      and (not armorType or recipe._armorType == armorType) and (not slot or recipe._slot == slot) and available then
      if needle == "" or recipe._search:find(needle, 1, true) then result[#result + 1] = recipe end
    end
  end
  -- Filtering the cached name-ordered catalogue already preserves name order.
  if filters.sort == "profession" or filters.sort == "availability" or filters.sort == "skill" then
    table.sort(result, function(left, right)
      if filters.sort == "profession" then
        if left._sortProfession ~= right._sortProfession then return left._sortProfession < right._sortProfession end
      elseif filters.sort == "availability" then
        if #left.crafters ~= #right.crafters then return #left.crafters > #right.crafters end
      elseif filters.sort == "skill" then
        if left._skill ~= right._skill then return left._skill < right._skill end
      end
      return nameLess(left, right)
    end)
  end
  return result
end
local standardProfessions = {
  [171] = "Alchemy", [164] = "Blacksmithing", [185] = "Cooking", [333] = "Enchanting",
  [202] = "Engineering", [129] = "First Aid", [356] = "Fishing", [182] = "Herbalism",
  [165] = "Leatherworking", [186] = "Mining", [393] = "Skinning", [197] = "Tailoring",
}
function Virtuous:GetProfessionFilterOptions(background)
  local cached, professions = catalogue(self, background), self:GetCharacterProfessions()
  local signature = {}
  for _, profession in ipairs(professions) do signature[#signature + 1] = tostring(profession.id) .. ":" .. profession.name end
  signature = table.concat(signature, "\031")
  if cached.options and cached.profileSignature == signature then return cached.options end
  local options = { professions = {}, categories = {}, armorTypes = {}, slots = {},
    availability = { { value = "all", label = "All recipes" }, { value = "known", label = "With guild crafters" }, { value = "unknown", label = "No guild crafter yet" } },
    sort = { { value = "name", label = "Name" }, { value = "profession", label = "Profession" }, { value = "availability", label = "Most crafters" }, { value = "skill", label = "Required skill" } } }
  local values = { professions = {}, categories = cached.values.categories, armorTypes = cached.values.armorTypes, slots = cached.values.slots }
  -- The browser covers every profession, including before its first background
  -- catalogue finishes. Character ownership only affects native detection.
  for value, label in pairs(standardProfessions) do values.professions[tostring(value)] = label end
  for value, label in pairs(cached.values.professions) do values.professions[value] = label end
  for _, profession in ipairs(professions) do values.professions[tostring(profession.id)] = profession.name end
  local all = { professions = "All professions", categories = "All categories", armorTypes = "All armor types", slots = "All slots" }
  for name, entries in pairs(values) do
    for value, label in pairs(entries) do options[name][#options[name] + 1] = { value = value, label = label } end
    table.sort(options[name], function(a, b) if a.label == b.label then return a.value < b.value end; return a.label < b.label end)
    table.insert(options[name], 1, { value = "all", label = all[name] })
  end
  cached.options, cached.profileSignature = options, signature
  return options
end
function Virtuous:IsProfessionCatalogueLoading()
  return pendingCatalogue ~= nil or (self.IsProfessionDirectoryLoading and self:IsProfessionDirectoryLoading()) or false
end
function Virtuous:GetProfessionCrafters(recipe, professionId, background)
  local id = type(recipe) == "table" and key(recipe) or tostring(professionId or "") .. ":" .. tostring(recipe)
  local entry = catalogue(self, background).indexed[id]
  return entry and entry.crafters or {}
end

local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_GUILD_UPDATE", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED", "SKILL_LINES_CHANGED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_NAME_UPDATE", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGING", "TRADE_SKILL_DATA_SOURCE_CHANGED", "NEW_RECIPE_LEARNED" }) do events:RegisterEvent(event) end
local function backgroundPull(expected, finished)
  if activeBackgroundPull then activeBackgroundPull.finished(false, true) end
  local current = { finished = finished, scope = catalogueScope(Virtuous) }
  activeBackgroundPull = current
  local task = coroutine.create(function() return Virtuous:PullKnownProfessionRecipes(true) end)
  local function complete(saved, cancelled)
    if activeBackgroundPull == current then activeBackgroundPull = nil end
    finished(saved, cancelled)
  end
  local function step()
    if activeBackgroundPull ~= current then return end
    if expected ~= generation or catalogueScope(Virtuous) ~= current.scope then complete(false, true); return end
    -- Keep native queries and metadata processing out of combat as well as
    -- the wire transfer. Resume the same bounded task afterward.
    if InCombatLockdown and InCombatLockdown() then C_Timer.After(1, step); return end
    local ok, saved = coroutine.resume(task)
    if not ok then
      setStatus("spells_not_ready", "Recipe spell information is not ready; existing recipes are kept.")
      complete(false)
    elseif coroutine.status(task) == "dead" then complete(saved)
    else C_Timer.After(0.05, step) end
  end
  step()
end
scheduleScan = function(expected, attempt, forcePull, sharedPull)
  local function scan()
    if expected ~= generation then
      if sharedPull then recipePullPending = false; if recipePullAgain then recipePullAgain = false; Virtuous:ScheduleProfessionRecipePull() end end
      return
    end
    local before = snapshotRevision
    local function finished(_, cancelled)
      if not cancelled and (snapshotRevision ~= before or not completedBackgroundPull) then
        completedBackgroundPull = true
        if Virtuous.Refresh then Virtuous:Refresh() end
      end
      if sharedPull then
        recipePullPending, recipePullActive = false, false
        if recipePullAgain then recipePullAgain = false; Virtuous:ScheduleProfessionRecipePull() end
      elseif not cancelled and (lastCode == "not_ready" or lastCode == "data_changing" or lastCode == "loading" or lastCode == "spells_not_ready") and attempt < 8 and C_Timer and C_Timer.After then
        -- Readiness retries belong to native events, not every incoming
        -- metadata row. A later batch naturally supplies another opportunity.
        scheduleScan(expected, attempt + 1, forcePull)
      end
    end
    if sharedPull then recipePullActive = true end
    if not forcePull and windowOpen() then Virtuous:ScanProfessions(); finished()
    elseif C_Timer and C_Timer.After then backgroundPull(expected, finished)
    else Virtuous:PullKnownProfessionRecipes(); finished() end
  end
  if C_Timer and C_Timer.After then C_Timer.After(attempt == 1 and 0.25 or 0.5, scan) else scan() end
end
function Virtuous:ScheduleProfessionRecipePull()
  if recipePullPending then
    if recipePullActive then recipePullAgain = true end
    return
  end
  recipePullPending = true
  local function pull() scheduleScan(generation, 1, true, true) end
  if C_Timer and C_Timer.After then C_Timer.After(0.5, pull) else pull() end
end
events:SetScript("OnEvent", function(_, event)
  Virtuous:InitializeProfessions()
  if event == "PLAYER_LOGIN" then loginReady = true end
  if event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_GUILD_UPDATE" or event == "SPELLS_CHANGED" or event == "SKILL_LINES_CHANGED" or event == "NEW_RECIPE_LEARNED" or event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_CLOSE" then
    spellEpoch = spellEpoch + 1
  end
  if event == "TRADE_SKILL_CLOSE" then
    open = false
    generation = generation + 1
    scheduleScan(generation, 1, true)
    return
  end
  if event == "TRADE_SKILL_SHOW" then open = true end
  generation = generation + 1
  scheduleScan(generation, 1)
end)
