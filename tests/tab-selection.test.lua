-- Exercise tab transitions against Forever's actual native tab updater.
SlashCmdList = {}
VirtuousAddonDB = { officerTools = { authorized = true } }
local Virtuous = {}
assert(loadfile("UI.lua"))("VirtuousCompanion", Virtuous)
local function upvalue(fn, wanted, replacement)
  for index = 1, 100 do
    local name, value = debug.getupvalue(fn, index)
    if not name then break end
    if name == wanted then
      if replacement ~= nil then debug.setupvalue(fn, index, replacement) end
      return value
    end
  end
  error("Missing upvalue: " .. wanted)
end

local function region()
  local self = { shown = true, checked = false }
  function self:Show() self.shown = true end
  function self:Hide() self.shown = false end
  function self:IsShown() return self.shown end
  function self:SetShown(value) self.shown = value end
  function self:SetChecked(value) self.checked = value end
  function self:SetPoint() end
  function self:ClearAllPoints() end
  function self:GetTop() return 400 end
  function self:GetHeight() return 36 end
  return self
end

local fixtureRoot = os.getenv("VIRTUOUS_WOW_UI_FIXTURES") or "../.tools"
local fixture = assert(io.open(fixtureRoot .. "/wow-forever-CommunitiesFrame.lua")):read("*a")
local nativeSource = assert(fixture:match("(function CommunitiesFrameMixin:UpdateCommunitiesTabs%(%)\n.-\nend)"))
CommunitiesFrameMixin = {}
assert(loadstring(nativeSource))()
COMMUNITIES_FRAME_DISPLAY_MODES = { CHAT = {}, ROSTER = {}, GUILD_BENEFITS = {}, GUILD_INFO = {}, GUILD_PREFERRED_PLAY_SETTINGS = {} }
SetUIPanelAttribute = function() end
UpdateUIPanelPositions = function() end

local guild = region()
local tabNames = { "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPreferredPlaySettingsTab" }
for _, name in ipairs(tabNames) do guild[name] = region() end
guild.displayMode = COMMUNITIES_FRAME_DISPLAY_MODES.ROSTER
function guild:GetDisplayMode() return self.displayMode end
function guild:GetSelectedClubId() return nil end
function guild:IsShowingApplicantList() return false end
local window = region()
window.tabs = { companion = region(), officer = region() }
window.pages = { tickets = region(), raids = region(), professions = region(), officer = region() }
window.nativeTabAnchor = guild.GuildInfoTab
local showPage = upvalue(Virtuous.Toggle, "showPage")
local setTabState = upvalue(showPage, "setTabState")
local hideCompanion = upvalue(Virtuous.CreateWindow, "hideCompanion")
local afterUpdate = upvalue(Virtuous.CreateWindow, "refreshCommunitiesTabs")
upvalue(showPage, "window", window)
upvalue(setTabState, "guildFrameRoot", guild)
upvalue(showPage, "showTicketView", function() Virtuous:Refresh() end)
function Virtuous:Refresh() end
function guild:UpdateCommunitiesTabs()
  CommunitiesFrameMixin.UpdateCommunitiesTabs(self)
  afterUpdate()
end
window:Hide()
guild:UpdateCommunitiesTabs()
assert(guild.RosterTab.checked)

local function onlyCompanion(name)
  local side = name == "officer" and "officer" or "companion"
  assert(window.tabs[side].checked)
  for other, tab in pairs(window.tabs) do assert(tab.checked == (other == side)) end
  for _, native in ipairs(tabNames) do assert(not guild[native].checked, native .. " retained a stale native selection") end
  assert(guild.displayMode == COMMUNITIES_FRAME_DISPLAY_MODES.ROSTER, "Companion must preserve Blizzard's navigation state")
end
for _, name in ipairs({ "tickets", "raids", "professions", "officer" }) do
  showPage(name)
  onlyCompanion(name)
  guild:UpdateCommunitiesTabs() -- Asynchronous roster/club refresh.
  onlyCompanion(name)
end

hideCompanion() -- Returning to the same native page may not call SetDisplayMode.
assert(guild.RosterTab.checked and not guild.ChatTab.checked)
for _, tab in pairs(window.tabs) do assert(not tab.checked) end

showPage("raids")
hideCompanion() -- Native OnMouseDown hook runs before Blizzard's click handler.
guild.displayMode = COMMUNITIES_FRAME_DISPLAY_MODES.CHAT
guild:UpdateCommunitiesTabs()
hideCompanion() -- Existing OnClick hook runs after Blizzard's click handler.
assert(guild.ChatTab.checked and not guild.RosterTab.checked)
for _, tab in pairs(window.tabs) do assert(not tab.checked) end

-- Optional native tabs must not prevent later native tabs being unchecked.
guild.GuildBenefitsTab = nil
guild.GuildInfoTab.checked = true
showPage("officer")
assert(not guild.GuildInfoTab.checked)
print("Tab selection: exclusive Companion highlights, native refreshes and return navigation passed")
