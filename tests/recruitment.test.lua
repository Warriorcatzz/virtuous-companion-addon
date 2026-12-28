SlashCmdList = {}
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
local function region()
  local frame = { shown = true, text = "", enabled = true }
  function frame:Show() self.shown = true end
  function frame:Hide() self.shown = false end
  function frame:IsShown() return self.shown end
  function frame:SetShown(value) self.shown = value end
  function frame:SetText(value) self.text = value end
  function frame:GetText() return self.text end
  function frame:SetEnabled(value) self.enabled = value end
  function frame:SetChecked(value) self.checked = value end
  function frame:ClearFocus() self.focused = false end
  return frame
end
local page = region()
for _, key in ipairs({ "text", "copy", "teamName", "teamCounter", "teamPrevious", "teamNext", "count", "macroCounter", "macroPrevious", "macroNext", "message" }) do page[key] = region() end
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
function Virtuous:Refresh() refreshVisibility(); refresh() end

showPage("recruitment")
assert(window.tabs.recruitment.checked and not window.tabs.companion.checked and not window.tabs.officer.checked)
assert(not window.memberNavigation:IsShown())
assert(page.teamId == "blue" and page.text:GetText() == VirtuousAddonDB.officerTools.recruitment.teams[1].macros[1])
assert(page.count:GetText() == #page.text:GetText() .. " / 255 bytes including /2")
local stepTeam = upvalue(Virtuous.CreateWindow, "stepRecruitmentTeam")
stepTeam(1)
assert(page.teamId == "red" and page.text:GetText() == "")
stepTeam(-1)
assert(page.teamId == "blue" and page.macroIndex == 1)
page.macroIndex = 2
refresh()
assert(page.text:GetText():find("needs DPS", 1, true) and page.macroPrevious.enabled and not page.macroNext.enabled)

-- Removing a team resets the view, clears selected text and does not retain its macro.
page.text.focused = true
table.remove(VirtuousAddonDB.officerTools.recruitment.teams, 1)
refresh()
assert(page.teamId == "red" and page.macroIndex == 1 and page.text:GetText() == "")
assert(not page.text.focused and not page.copy.enabled)
assert(page.message:GetText() == "Recruitment is closed for this team.")

-- Revocation while open hides the tab, selects a member page and releases focus.
page.text:SetText("OLD PRIVATE TEXT")
page.text.focused = true
VirtuousAddonDB.officerTools = { authorized = false, entries = {} }
Virtuous:Refresh()
assert(not window.tabs.recruitment:IsShown() and window.pages.tickets:IsShown())
assert(page.text:GetText() == "" and not page.text.focused)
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
  { id = "valid", name = "Current", macros = { string.rep("a", 255) } },
  { id = "oversized", name = "Invalid", macros = { string.rep("a", 256) } },
  { id = "utf8", name = "Invalid", macros = { string.rep("é", 128) } },
  { id = "control", name = "Invalid", macros = { "/2 Valid\n/run test" } },
  { id = "pipe", name = "Invalid", macros = { "/2 |invalid" } },
}
local teams = Virtuous:RecruitmentTeams()
assert(#teams[1].macros[1] == 255)
for index = 2, #teams do assert(#teams[index].macros == 0 and teams[index].unavailableReason) end
VirtuousAddonDB.officerTools.recruitment = { teams = {}, unavailableReason = "Sync failed. Try again." }
showPage("recruitment")
assert(page.text:GetText() == "" and page.message:GetText() == "Sync failed. Try again.")
VirtuousAddonDB.officerTools.recruitment = nil
local empty, reason = Virtuous:RecruitmentTeams()
assert(#empty == 0 and reason:find("sync", 1, true))
print("Recruitment: officer-only navigation, revocation, snapshot replacement, exact text and UTF-8 byte limit passed")
