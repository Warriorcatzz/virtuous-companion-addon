-- A button hidden during mouse-down loses its pending click, even if re-shown.
-- Exercise the installed hooks rather than invoking native OnClick directly.
SlashCmdList = {}
VirtuousAddonDB = { officerTools = { authorized = true } }
local Virtuous = {}
function Virtuous:HasDesktopData() return false end
assert(loadfile("UI.lua"))("VirtuousCompanion", Virtuous)

local frames = {}
local function region(name, parent)
  local self = { name = name, parent = parent, shown = true, checked = false, scripts = {}, hooks = {}, clicks = 0 }
  function self:Show() self.shown = true end
  function self:Hide() self.shown = false; self.pressed = false end
  function self:SetShown(value) if value then self:Show() else self:Hide() end end
  function self:IsShown() return self.shown end
  function self:SetChecked(value) self.checked = value end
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
  function self:GetChildren() return unpack(self.children or {}) end
  function self:GetRegions() return unpack(self.regions or {}) end
  function self:SetScript(event, handler) self.scripts[event] = handler end
  function self:HookScript(event, handler)
    self.hooks[event] = self.hooks[event] or {}
    table.insert(self.hooks[event], handler)
  end
  function self:RunScript(event)
    if self.scripts[event] then self.scripts[event](self) end
    for _, hook in ipairs(self.hooks[event] or {}) do hook(self) end
  end
  function self:MouseDown()
    assert(self:IsShown(), "Cannot press a hidden tab")
    self.pressed = true
    self:RunScript("OnMouseDown")
  end
  function self:MouseUp()
    if not self.pressed or not self:IsShown() then return end
    self.pressed = false
    self.clicks = self.clicks + 1
    self:RunScript("OnClick")
  end
  if name then frames[name] = self end
  if parent then parent.children = parent.children or {}; table.insert(parent.children, self) end
  return self
end

CreateFrame = function(_, name, parent) return region(name, parent) end
COMMUNITIES_FRAME_DISPLAY_MODES = { CHAT = {}, ROSTER = {}, GUILD_BENEFITS = {}, GUILD_INFO = {}, GUILD_PREFERRED_PLAY_SETTINGS = {} }
CommunitiesFrameMixin = {}
local fixtureRoot = os.getenv("VIRTUOUS_WOW_UI_FIXTURES") or "../.tools"
local file = assert(io.open(fixtureRoot .. "/wow-forever-CommunitiesFrame.lua"))
local fixture = file:read("*a"); file:close()
assert(loadstring(assert(fixture:match("(function CommunitiesFrameMixin:UpdateCommunitiesTabs%(%)\n.-\nend)"))))()
SetUIPanelAttribute = function() end
UpdateUIPanelPositions = function() end
Enum = { ClubType = { Guild = 1 } }
C_Club = { GetClubInfo = function() return { clubType = Enum.ClubType.Guild } end }
C_GuildInfo = { GetPreferredPlaySettingsFeatures = function() return true, true end }
GetNumGuildPerks = function() return 1 end

local guild = region("CommunitiesFrame")
CommunitiesFrame = guild
guild.GuildBenefitsFrame = region(nil, guild)
guild.GuildBenefitsFrame:Hide()
guild.VoiceChatHeadset = region(nil, guild)
local tabModes = {
  { "ChatTab", "CHAT" }, { "RosterTab", "ROSTER" }, { "GuildBenefitsTab", "GUILD_BENEFITS" },
  { "GuildInfoTab", "GUILD_INFO" }, { "GuildPreferredPlaySettingsTab", "GUILD_PREFERRED_PLAY_SETTINGS" },
}
guild.displayMode = COMMUNITIES_FRAME_DISPLAY_MODES.CHAT
function guild:GetDisplayMode() return self.displayMode end
function guild:GetSelectedClubId() return 1 end
function guild:IsShowingApplicantList() return false end
function guild:HideOrShowNotificationOverlay() end
local afterUpdate
function guild:UpdateCommunitiesTabs()
  CommunitiesFrameMixin.UpdateCommunitiesTabs(self)
  if afterUpdate then afterUpdate() end
end
for index, entry in ipairs(tabModes) do
  local key, mode = entry[1], COMMUNITIES_FRAME_DISPLAY_MODES[entry[2]]
  local tab = region(nil, guild); tab.top = 400 - (index - 1) * 44
  guild[key] = tab
  tab:SetScript("OnClick", function()
    -- Blizzard returns early when its previous tab is selected again.
    if guild.displayMode == mode then return end
    guild.displayMode = mode
    guild:UpdateCommunitiesTabs()
  end)
end

-- The tab hooks are installed before page construction; stop there so the
-- regression uses production handlers without mocking unrelated ticket forms.
hooksecurefunc = function(frame, method, callback)
  assert(frame == guild and method == "UpdateCommunitiesTabs")
  afterUpdate = callback
  error("native tab hooks installed")
end
local ok, failure = pcall(function() Virtuous:CreateWindow() end)
assert(not ok and tostring(failure):find("native tab hooks installed", 1, true), tostring(failure))
local panel = assert(frames.VirtuousCompanionGuildPanel)
panel.pages = { tickets = region(), raids = region(), professions = region(), officer = region() }
function Virtuous:Refresh() end
panel:Hide()
guild:UpdateCommunitiesTabs()

local function clickNative(key, mode)
  local tab = guild[key]
  local before = tab.clicks
  tab:MouseDown()
  assert(tab.pressed, key .. " lost its pending click during mouse-down")
  tab:MouseUp()
  assert(tab.clicks == before + 1, key .. " did not receive its native click")
  assert(guild.displayMode == COMMUNITIES_FRAME_DISPLAY_MODES[mode], key .. " did not change the native page")
  assert(tab.checked and not panel:IsShown(), key .. " did not regain its native selection")
  assert(guild.VoiceChatHeadset:IsShown(), "Returning to a native guild page restores its voice control")
  for _, companion in pairs(panel.tabs) do assert(not companion.checked) end
end

for _ = 1, 2 do
  -- Native navigation must also work before Companion has ever been opened.
  for _, entry in ipairs(tabModes) do clickNative(entry[1], entry[2]) end
  for _, entry in ipairs(tabModes) do
    panel.tabs.companion:RunScript("OnClick")
    assert(panel:IsShown() and panel.tabs.companion.checked)
    assert(not guild.VoiceChatHeadset:IsShown(), "Companion header must hide the native voice control")
    guild.VoiceChatHeadset:Show()
    guild.VoiceChatHeadset:RunScript("OnShow")
    assert(not guild.VoiceChatHeadset:IsShown(), "A late native voice update cannot cover Companion navigation")
    clickNative(entry[1], entry[2])
    -- Return to the same native mode: its normal handler skips the refresh.
    panel.tabs.companion:RunScript("OnClick")
    clickNative(entry[1], entry[2])
  end
end

-- Some clients omit an optional tab between Roster and Guild Info. Later
-- tabs still need their own release hooks and must anchor Companion below
-- the last native tab, rather than underneath Guild Info.
local sparseVirtuous = {}
function sparseVirtuous:HasDesktopData() return false end
assert(loadfile("UI.lua"))("VirtuousCompanion", sparseVirtuous)
local sparseGuild = region("SparseCommunitiesFrame")
CommunitiesFrame = sparseGuild
sparseGuild.GuildBenefitsFrame = region(nil, sparseGuild)
sparseGuild.GuildBenefitsFrame:Hide()
sparseGuild.displayMode = COMMUNITIES_FRAME_DISPLAY_MODES.CHAT
function sparseGuild:GetDisplayMode() return self.displayMode end
function sparseGuild:UpdateCommunitiesTabs()
  for _, entry in ipairs(tabModes) do
    local tab = self[entry[1]]
    if tab then tab:SetChecked(self.displayMode == COMMUNITIES_FRAME_DISPLAY_MODES[entry[2]]) end
  end
  if self.afterUpdate then self.afterUpdate() end
end
for index, entry in ipairs(tabModes) do
  if entry[1] ~= "GuildBenefitsTab" then
    local tab = region(nil, sparseGuild); tab.top = 400 - (index - 1) * 44
    sparseGuild[entry[1]] = tab
    tab:SetScript("OnClick", function()
      sparseGuild.displayMode = COMMUNITIES_FRAME_DISPLAY_MODES[entry[2]]
      sparseGuild:UpdateCommunitiesTabs()
    end)
  end
end
hooksecurefunc = function(frame, method, callback)
  assert(frame == sparseGuild and method == "UpdateCommunitiesTabs")
  frame.afterUpdate = callback
  error("sparse native tab hooks installed")
end
local sparseOk, sparseFailure = pcall(function() sparseVirtuous:CreateWindow() end)
assert(not sparseOk and tostring(sparseFailure):find("sparse native tab hooks installed", 1, true), tostring(sparseFailure))
local sparsePanel = assert(frames.VirtuousCompanionGuildPanel)
sparsePanel.pages = { tickets = region(), raids = region(), professions = region(), officer = region() }
function sparseVirtuous:Refresh() end
assert(sparsePanel.nativeTabAnchor == sparseGuild.GuildPreferredPlaySettingsTab, "Companion must follow the last present native tab")
for _, key in ipairs({ "GuildInfoTab", "GuildPreferredPlaySettingsTab" }) do
  sparsePanel.tabs.companion:RunScript("OnClick")
  local tab = sparseGuild[key]
  tab:MouseDown()
  assert(tab.pressed, key .. " lost its pending click on a client with an absent earlier tab")
  tab:MouseUp()
  assert(not sparsePanel:IsShown() and tab.checked, key .. " must restore its native content on a client with an absent earlier tab")
end
print("Native tab clicks: mouse-down, release, Companion return and unchanged native pages passed")
