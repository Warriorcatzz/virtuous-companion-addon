-- Exercise both cooperative catalogue layers through the production visible
-- professions page, its real coalescing watcher, timers, and transport OnUpdate.
-- Cached desktop recipes must display even before peer transport starts.
local epoch, clock, guild = 1796680800, 0, "virtuous@server-6941"
local frames, named, timers, summaries = {}, {}, {}, {}
SlashCmdList = {}
UnitName = function() return "Alice", "Realm" end
UnitGUID = function() return "Player-6941-Alice" end
GetNormalizedRealmName = function() return "Realm" end
GetRealmName = function() return "Realm" end
GetRealmID = function() return 6941 end
GetBuildInfo = function() return "1.60.1", "71309" end
GetTime = function() return clock end
time = function() return epoch + math.floor(clock) end
date = os.date
InCombatLockdown = function() return false end
GetNumGuildMembers = function() return 1 end
GetGuildRosterInfo = function() return "Alice" end
GetProfessions = function() return 1, 2, 3, 4 end
local owned = { { id = 202, name = "Engineering" }, { id = 186, name = "Mining" }, { id = 185, name = "Cooking" }, { id = 129, name = "First Aid" } }
GetProfessionInfo = function(index) return owned[index].name, nil, 40, 75, 0, 0, owned[index].id end
C_Timer = { After = function(delay, callback) timers[#timers + 1] = { at = clock + delay, callback = callback } end }
C_ChatInfo = { RegisterAddonMessagePrefix = function() return true end }
local function region(name, parent)
  local self = { name = name, parent = parent, shown = true, checked = false, scripts = {}, hooks = {}, text = "", enabled = true }
  function self:Show() self.shown = true end
  function self:Hide() self.shown = false end
  function self:SetShown(value) self.shown = value end
  function self:IsShown() return self.shown end
  function self:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
  function self:SetChecked(value) self.checked = value end
  function self:SetEnabled(value) self.enabled = value end
  function self:SetText(value) self.text = value end
  function self:GetText() return self.text end
  function self:SetTextColor() end
  function self:SetPoint() end
  function self:ClearAllPoints() end
  function self:GetTop() return self.top or 400 end
  function self:GetHeight() return 36 end
  function self:GetFrameLevel() return 10 end
  function self:GetFrameStrata() return "MEDIUM" end
  function self:SetFrameLevel() end
  function self:SetFrameStrata() end
  function self:SetAllPoints() end
  function self:EnableMouse() end
  function self:GetParent() return self.parent end
  function self:GetChildren() return unpack(self.children or {}) end
  function self:GetRegions() return unpack(self.regions or {}) end
  function self:RegisterEvent() end
  function self:SetScript(event, handler) self.scripts[event] = handler end
  function self:HookScript(event, handler) self.hooks[event] = handler end
  if name then named[name] = self end
  if parent then parent.children = parent.children or {}; table.insert(parent.children, self) end
  return self
end
CreateFrame = function(_, name, parent)
  local frame = region(name, parent)
  frames[#frames + 1] = frame
  return frame
end
local directory, known = {}, {}
local all = { { id = 164, name = "Blacksmithing" }, { id = 197, name = "Tailoring" }, { id = 333, name = "Enchanting" }, { id = 171, name = "Alchemy" }, { id = 165, name = "Leatherworking" }, owned[1], owned[3] }
for index = 1, 2494 do
  local profession = index <= 19 and owned[1] or all[(index % #all) + 1]
  local row = { id = 10000 + index, name = string.format("Recipe %04d", index), profession = profession, crafters = {} }
  directory[index] = row
  if index <= 19 then known[index] = { id = row.id, name = row.name } end
end
VirtuousAddonDB = {
  professionDirectoryGuildScope = guild, professionDirectorySyncedAt = epoch - 10,
  professionCatalogue = { version = "fixture2494", build = "1.60.1.71309", coverage = "client-records", recipeCount = 2494, updatedAt = epoch - 10 },
  professionDirectory = directory,
  professionScans = { [UnitGUID()] = { ["202"] = { complete = true, build = "1.60.1.71309", scannedAt = epoch - 5, scanId = "own19",
    character = { guid = UnitGUID(), name = "Alice", realm = "Realm" }, profession = owned[1], recipes = known } } },
}
local addon = {
  IsGuildMember = function() return true end, HasDesktopData = function() return true end,
  GuildScope = function() return guild end, GuildIdentity = function() return { server = "6941", realms = {} } end,
  GuildScopeMatches = function(_, scope) return scope == guild end, GuildPeerIdentity = function(_, name) return name end,
  HasProfessionDirectory = function() return true end, TryGuildAddonSend = function() return true end,
  SyncSummary = function() return "" end, PendingCount = function() return 0 end,
}
for _, filename in ipairs({ "ProfessionSharingData.lua", "ProfessionSharing.lua", "Professions.lua", "UI.lua" }) do
  assert(loadfile(filename))("VirtuousCompanion", addon)
end
local function upvalue(callback, wanted, replacement)
  for index = 1, 100 do
    local name, value = debug.getupvalue(callback, index)
    if not name then break end
    if name == wanted then if replacement ~= nil then debug.setupvalue(callback, index, replacement) end; return value end
  end
  error("Missing production upvalue: " .. wanted)
end
CommunitiesFrame = region("CommunitiesFrame")
CommunitiesFrame.GuildBenefitsFrame = region(nil, CommunitiesFrame)
for index, key in ipairs({ "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPreferredPlaySettingsTab" }) do
  CommunitiesFrame[key] = region(nil, CommunitiesFrame)
  CommunitiesFrame[key].top = 400 - (index - 1) * 44
end
function CommunitiesFrame:UpdateCommunitiesTabs() end
hooksecurefunc = function() error("catalogue flow native hooks installed") end
local ok, failure = pcall(function() addon:CreateWindow() end)
assert(not ok and tostring(failure):find("catalogue flow native hooks installed", 1, true), tostring(failure))
local window = assert(named.VirtuousCompanionGuildPanel)
local watcher = assert(window.tabVisibilityWatcher.scripts.OnUpdate)
local page = region(nil, window)
page.filters = { professionId = "all", category = "all", armorType = "all", slot = "all", availability = "all", sort = "name", background = true }
page.filterControls, page.rows, page.visibleRows = {}, {}, 5
for _, key in ipairs({ "search", "pageText", "previous", "next", "summary", "help", "own", "credit", "browse", "detail", "empty" }) do page[key] = region(nil, page) end
local summarySet = page.summary.SetText
function page.summary:SetText(value) summaries[value] = true; summarySet(self, value) end
for index = 1, 5 do
  local row = region(nil, page)
  row.recipe, row.profession, row.availability = region(), region(), region()
  page.rows[index] = row
end
window.pages, window.status = { professions = page }, region()
upvalue(addon.Refresh, "activePage", "professions")
for _, unrelated in ipairs({ "refreshTabVisibility", "refreshTicketOverview", "refreshTicketDetail", "refreshRaids", "refreshOfficer" }) do
  upvalue(addon.Refresh, unrelated, function() end)
end
local function pump(seconds)
  for _ = 1, math.ceil(seconds * 20) do
    clock = clock + 0.05
    local due, pending = {}, {}
    for _, timer in ipairs(timers) do
      if timer.at <= clock then due[#due + 1] = timer else pending[#pending + 1] = timer end
    end
    timers = pending
    for _, timer in ipairs(due) do timer.callback() end
    for _, frame in ipairs(frames) do if frame.scripts.OnUpdate then frame.scripts.OnUpdate(frame, 0.05) end end
  end
end
addon:Refresh()
assert(page.summary.text == "Loading crafts...", "A cold page shows its pending catalogue rather than a misleading partial count")
local initialOptions, initialIncluded = addon:GetProfessionFilterOptions(true), {}
for _, option in ipairs(initialOptions.professions) do initialIncluded[option.value] = true end
assert(#initialOptions.professions == 13 and initialIncluded["164"] and initialIncluded["197"] and initialIncluded["333"], "All twelve professions are selectable before the first background projection finishes")
pump(120)
assert(not summaries["19 crafts"], "A partial local-only catalogue is never reported as a complete nineteen-craft catalogue")
assert(page.summary.text == "2494 crafts", "The real visible UI must advance from 19 own recipes to 2494 cached recipes without manual refresh or active peer transport")
local options, included = addon:GetProfessionFilterOptions(true), {}
for _, option in ipairs(options.professions) do included[option.value] = true end
assert(included["164"] and included["197"] and included["333"], "A completed catalogue offers professions beyond the player's four skills")
-- A later desktop bridge replacement must follow the same projection?watcher
-- ?derived build?visible UI handoff while the real transport OnUpdate runs.
addon:StartProfessionSharing()
local updated = {}
for index, row in ipairs(directory) do updated[index] = row end
updated[#updated + 1] = { id = 999999, name = "New Desktop Recipe", profession = all[2], crafters = {} }
VirtuousAddonDB.professionDirectory = updated
addon:ProfessionSharingChanged()
addon:Refresh()
pump(120)
assert(page.summary.text == "2495 crafts", "A later desktop catalogue replaces the rendered view automatically")
assert(#addon:SearchProfessionDirectory("New Desktop Recipe", { background = true }) == 1)
print("Profession UI catalogue flow: real timers, transport/data workers, both catalogue layers, coalesced watcher, 2494 cached recipes without transport, and late bridge replacement passed")
