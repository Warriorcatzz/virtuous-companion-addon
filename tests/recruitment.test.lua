SlashCmdList = {}
function UnitGUID() return "Player-1-RecruitmentOfficer" end
function GetChannelList() return 1, "General", false, 2, "Trade", false end
C_ChatInfo = { GetGeneralChannelLocalID = function() return 1 end }
VirtuousAddonDB = { officerTools = { authorized = true, recruitment = { teams = {
  { id = "blue", name = "Team Blue", macros = { "/2 Blue needs Healers. Tue/Thu 20:00-23:00 ST.", "/2 Blue needs DPS. Tue/Thu 20:00-23:00 ST." } },
  { id = "red", name = "Team Red", macros = {}, unavailableReason = "Recruitment is closed for this team." },
} } } }
local guild, desktop = true, true
local Virtuous = { IsGuildMember = function() return guild end, HasDesktopData = function() return desktop end }
assert(loadfile("Recruitment.lua"))("VirtuousCompanion", Virtuous)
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
-- Build the actual component and retain its native anchors for layout checks.
local layoutFrames = {}
local function region(kind, parent, template)
  local frame = { kind = kind or "Frame", parent = parent, template = template, shown = true,
    text = "", enabled = true, anchors = {}, scripts = {}, children = {} }
  layoutFrames[#layoutFrames + 1] = frame
  frame.id = #layoutFrames
  if parent then parent.children[#parent.children + 1] = frame end
  function frame:Show() self.shown = true end
  function frame:Hide() self.shown = false end
  function frame:IsShown() return self.shown end
  function frame:SetShown(value) self.shown = value end
  function frame:SetText(value) self.text = value end
  function frame:GetText() return self.text end
  function frame:SetEnabled(value) self.enabled = value end
  function frame:SetChecked(value) self.checked = value end
  function frame:ClearFocus() self.focused = false end
  function frame:SetFocus() self.focused = true end
  function frame:HighlightText() self.highlighted = true end
  function frame:SetPoint(...) self.anchors[#self.anchors + 1] = { ... } end
  function frame:ClearAllPoints() self.anchors = {}; self.allPoints = nil end
  function frame:SetAllPoints(target) self.allPoints = target or self.parent end
  function frame:SetSize(width, height) self.width, self.height = width, height end
  function frame:SetWidth(width) self.width = width end
  function frame:SetHeight(height) self.height = height end
  function frame:SetScript(event, handler) self.scripts[event] = handler end
  function frame:SetBackdrop(value) self.backdrop = value end
  function frame:SetBackdropColor(...) self.background = { ... } end
  function frame:SetBackdropBorderColor(...) self.border = { ... } end
  function frame:SetHighlightTexture() end
  function frame:SetJustifyH(value) self.justifyH = value end
  function frame:SetWordWrap(value) self.wordWrap = value end
  function frame:SetFontObject(value) self.font = value end
  function frame:SetTextColor(...) self.color = { ... } end
  function frame:SetMultiLine(value) self.multiline = value end
  function frame:SetAutoFocus() end
  function frame:CreateFontString(_, _, font) return region("FontString", self, font) end
  function frame:Click() assert(self.enabled); self.scripts.OnClick(self) end
  return frame
end
function CreateFrame(kind, _, parent, template) return region(kind, parent, template) end
local menuOptions
MenuUtil = { CreateContextMenu = function(control, build)
  menuOptions = {}
  local description = {}
  function description:CreateRadio(caption, selected, choose)
    menuOptions[#menuOptions + 1] = { caption = caption, selected = selected, choose = choose }
  end
  build(control, description)
end }
local page = region()
page:SetSize(600, 304)
local window = region()
window.pages = { tickets = region(), raids = region(), professions = region(), officer = region(), recruitment = page }
window.tabs = { companion = region(), officer = region(), recruitment = region() }
window.memberNavigation, window.memberButtons = region(), {}
local refresh = upvalue(Virtuous.Refresh, "refreshRecruitment")
local refreshVisibility = upvalue(Virtuous.Refresh, "refreshTabVisibility")
local sideVisibility = upvalue(refreshVisibility, "refreshSideTabVisibility")
upvalue(sideVisibility, "anchorTabs", function() end)
local showPage = upvalue(Virtuous.Toggle, "showPage")
upvalue(showPage, "window", window)
upvalue(showPage, "replaceNativeHost", function() end)
upvalue(showPage, "hideNativeGuildContent", function() end)
upvalue(showPage, "showTicketView", function() end)
local buildPage = upvalue(Virtuous.CreateWindow, "createRecruitmentPage")
buildPage(page)
function Virtuous:Refresh() refreshVisibility(); refresh() end

showPage("recruitment")
assert(window.tabs.recruitment.checked and not window.tabs.companion.checked and not window.tabs.officer.checked)
assert(not window.memberNavigation:IsShown())
assert(page.teamId == "blue" and page.text:GetText() == "/1 Blue needs Healers. Tue/Thu 20:00-23:00 ST.")
assert(page.count:GetText() == #page.text:GetText() .. " / 255 bytes")
assert(page.destination.label:GetText():find("General", 1, true) and page.createMacro.enabled)
assert(page.content:IsShown() and page.preview:IsShown() and page.actions:IsShown() and not page.empty:IsShown())
assert(page.teamSelector.template == "BackdropTemplate" and page.destination.template == "BackdropTemplate")
assert(page.teamSelector.parent == page.destination.parent and page.teamSelector.height == page.destination.height)
assert(page.teamSelector.anchors[1][3] == -18 and page.destination.anchors[1][5] == -18, "Selectors must share one row")
assert(page.preview.height == 72 and page.text.multiline, "The preview provides room for four readable lines")
assert(page.createMacro.parent == page.copy.parent and page.createMacro.anchors[1][3] == page.copy.anchors[1][3])
assert(page.copy.template == "BackdropTemplate", "Only the primary action uses the red action-button style")
assert(page.panel.height + 48 <= 294, "The grouped panel must fit above the guild footer at the native page height")
assert(page.teamPrevious == nil and page.teamNext == nil and page.teamCounter == nil)
assert(page.macroPager:IsShown() and page.macroCounter:GetText() == "Message 1 / 2")
page.teamSelector:Click()
assert(#menuOptions == 2 and menuOptions[1].selected() and not menuOptions[2].selected())
menuOptions[2].choose()
assert(page.teamId == "red" and page.text:GetText() == "" and not page.macroPager:IsShown())
assert(page.previewPlaceholder:GetText() == "Recruitment is closed for this team.")
page.teamSelector:Click()
menuOptions[1].choose()
assert(page.teamId == "blue" and page.macroIndex == 1)
page.macroNext:Click()
assert(page.text:GetText():find("needs DPS", 1, true) and page.macroPrevious.enabled and not page.macroNext.enabled)
assert(Virtuous:RecruitmentPreferences().macroIndex == 2)
page.copy:Click()
assert(page.text.focused and page.text.highlighted)

-- A fresh page restores character preferences, even when the synced team
-- order changes, and destination selection updates the copyable preview.
page.teamId, page.macroIndex = nil, 1
refresh()
assert(page.teamId == "blue" and page.macroIndex == 2)
local syncedTeams = VirtuousAddonDB.officerTools.recruitment.teams
syncedTeams[1], syncedTeams[2] = syncedTeams[2], syncedTeams[1]
refresh()
assert(page.teamId == "blue" and page.macroIndex == 2 and page.teamSelector.label:GetText() == "Team Blue")
page.destination:Click()
for _, option in ipairs(menuOptions) do if option.caption == "Guild" then option.choose(); break end end
assert(page.text:GetText() == "/g Blue needs DPS. Tue/Thu 20:00-23:00 ST.")
Virtuous:SetRecruitmentDestination({ kind = "general" })
syncedTeams[1], syncedTeams[2] = syncedTeams[2], syncedTeams[1]
refresh()

-- Exercise the primary action's actual callback without touching game macros.
local createMacro, macroIndex = Virtuous.CreateRecruitmentMacro, Virtuous.RecruitmentMacroIndex
local pickedUp
function Virtuous:CreateRecruitmentMacro() return 127 end
function Virtuous:RecruitmentMacroIndex() return 127 end
function PickupMacro(index) pickedUp = index end
page.createMacro:Click()
assert(pickedUp == 127 and page.createMacro:GetText() == "Pick up macro")
assert(page.message:GetText():find("Drag VRecruit", 1, true))
Virtuous.CreateRecruitmentMacro, Virtuous.RecruitmentMacroIndex = createMacro, macroIndex
page.actionMessage = nil
refresh()

local function captureLayout()
  local capture = {}
  for index, frame in ipairs(layoutFrames) do
    local item = { id = frame.id, kind = frame.kind, template = frame.template, text = type(frame.text) == "string" and frame.text or "",
      shown = frame.shown, enabled = frame.enabled, width = frame.width, height = frame.height,
      parent = frame.parent and frame.parent.id, allPoints = frame.allPoints and frame.allPoints.id,
      justifyH = frame.justifyH, font = frame.font, color = frame.color, background = frame.background, border = frame.border, anchors = {} }
    for _, anchor in ipairs(frame.anchors) do
      local copy = {}
      for key, value in ipairs(anchor) do copy[key] = type(value) == "table" and value.id or value end
      item.anchors[#item.anchors + 1] = copy
    end
    capture[index] = item
  end
  return capture
end
-- A common one-message team has no pager at all. The fixture uses public test
-- text only; it never reads or writes a generated desktop-data addon.
local blue = VirtuousAddonDB.officerTools.recruitment.teams[1]
local originalMessages = blue.macros
blue.macros = { "/2 <Virtuous> Team Blue recruiting: Restoration Druid, Holy Paladin and Melee/Ranged DPS. Raids Tue/Thu 20:00-23:00 ST. Whisper for info." }
page.macroIndex = 1
refresh()
assert(not page.macroPager:IsShown() and page.createMacro.enabled and page.copy.enabled)
local validLayout = captureLayout()
blue.macros = originalMessages
page.macroIndex = 2
refresh()

-- A missing website field is an explicit waiting state, not an assertion that
-- the database has no teams. Keep the preview and inactive actions hidden.
local snapshot = VirtuousAddonDB.officerTools.recruitment
VirtuousAddonDB.officerTools.recruitment = nil
refresh()
assert(page.empty:IsShown() and not page.content:IsShown() and not page.preview:IsShown() and not page.actions:IsShown())
assert(page.emptyHeading:GetText() == "Recruitment is waiting for sync")
assert(page.emptyMessage:GetText() == "The website has not supplied recruitment text yet. Keep the Companion running; reload after it syncs.")
assert(page.text:GetText() == "" and not page.text.focused and not page.createMacro.enabled and not page.copy.enabled)
local waitingLayout = captureLayout()
VirtuousAddonDB.officerTools.recruitment = snapshot
refresh()
assert(page.content:IsShown() and not page.empty:IsShown() and page.teamId == "blue" and page.macroIndex == 2)
assert(page.text:GetText():find("needs DPS", 1, true))

-- If a selected part disappears, keep a visible way to choose the remaining
-- message instead of stranding the player behind a hidden single-part pager.
blue.macros = { originalMessages[1] }
refresh()
assert(page.text:GetText() == "" and page.macroPager:IsShown() and page.macroPrevious.enabled)
assert(page.macroCounter:GetText() == "Message removed")
page.macroPrevious:Click()
assert(page.macroIndex == 1 and page.text:GetText():find("needs Healers", 1, true))
assert(not page.macroPager:IsShown())
blue.macros = originalMessages
page.macroIndex = 2
refresh()

-- Removing a team stops its macro; it never silently selects another team.
page.text.focused = true
table.remove(VirtuousAddonDB.officerTools.recruitment.teams, 1)
refresh()
assert(page.teamId == "blue" and page.text:GetText() == "")
assert(not page.text.focused and not page.copy.enabled)
assert(not page.createMacro.enabled)
assert(page.teamSelector.label:GetText() == "Choose a team")
page.teamSelector:Click()
assert(#menuOptions == 1)
menuOptions[1].choose()
assert(page.teamId == "red" and page.macroIndex == 1)
assert(page.previewPlaceholder:GetText() == "Recruitment is closed for this team.")

-- Revocation while open hides the tab, selects a member page and releases focus.
page.text:SetText("OLD PRIVATE TEXT")
page.text.focused = true
VirtuousAddonDB.officerTools = { authorized = false, entries = {} }
Virtuous:Refresh()
assert(not window.tabs.recruitment:IsShown() and window.pages.tickets:IsShown())
assert(page.text:GetText() == "" and not page.text.focused)
assert(not page.destination.enabled and not page.teamSelector.enabled and not page.createMacro.enabled)
assert(not page.content:IsShown() and not page.empty:IsShown())
showPage("recruitment")
assert(not page:IsShown(), "Ordinary members cannot select recruitment")
assert(#Virtuous:RecruitmentTeams() == 0)

-- A cached officer capability is insufficient without matching guild/desktop access.
VirtuousAddonDB.officerTools = { authorized = true, recruitment = { teams = {} } }
desktop = false
assert(not Virtuous:CanViewRecruitment())
desktop, guild = true, false
assert(not Virtuous:CanViewRecruitment())
guild = true
VirtuousAddonDB.officerTools.recruitment.teams = {
  { id = "valid", name = "Current", macros = { "/2 " .. string.rep("a", 252) } },
  { id = "oversized", name = "Invalid", macros = { string.rep("a", 256) } },
  { id = "utf8", name = "Invalid", macros = { string.rep(string.char(195, 169), 128) } },
  { id = "control", name = "Invalid", macros = { "/2 Valid\n/run test" } },
  { id = "pipe", name = "Invalid", macros = { "/2 |invalid" } },
}
local teams = Virtuous:RecruitmentTeams()
assert(#teams[1].macros[1] == 255)
for index = 2, #teams do assert(#teams[index].macros == 0 and teams[index].unavailableReason) end
VirtuousAddonDB.officerTools.recruitment = { teams = {}, unavailableReason = "Sync failed. Try again." }
showPage("recruitment")
assert(page.text:GetText() == "" and page.emptyHeading:GetText() == "Recruitment could not be loaded")
assert(page.emptyMessage:GetText() == "Sync failed. Try again.")
VirtuousAddonDB.officerTools.recruitment = { teams = {} }
refresh()
assert(page.emptyHeading:GetText() == "No active recruitment")
VirtuousAddonDB.officerTools.recruitment = nil
local empty, reason = Virtuous:RecruitmentTeams()
assert(#empty == 0 and reason:find("sync", 1, true))
-- Optional standalone verification uses these snapshots of the real component.
RecruitmentLayoutFixture = { pageId = page.id, valid = validLayout, waiting = waitingLayout }
print("Recruitment: actual compact controls, team/destination callbacks, saved selection, sync waiting states, access revocation and UTF-8 limits passed")
