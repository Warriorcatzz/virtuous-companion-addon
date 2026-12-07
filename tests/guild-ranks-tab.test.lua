-- Run from virtuous-addon with a Lua 5.1 interpreter.
SlashCmdList = {}
local Virtuous = {}
assert(loadfile("UI.lua"))("VirtuousCompanion", Virtuous)

local function getUpvalue(fn, wanted)
  for index = 1, 100 do
    local name, value = debug.getupvalue(fn, index)
    if not name then break end
    if name == wanted then return value end
  end
  error("Missing upvalue: " .. wanted)
end

local function setUpvalue(fn, wanted, value)
  for index = 1, 100 do
    local name = debug.getupvalue(fn, index)
    if not name then break end
    if name == wanted then debug.setupvalue(fn, index, value); return end
  end
  error("Missing upvalue: " .. wanted)
end

local function region(top)
  local self = { shown = true, top = top, anchors = {} }
  function self:Hide() self.shown = false end
  function self:Show() self.shown = true end
  function self:SetShown(value) self.shown = value end
  function self:IsShown() return self.shown end
  function self:SetText(value) self.text = value end
  function self:SetTextColor() end
  function self:SetEnabled(value) self.enabled = value end
  function self:SetChecked(value) self.checked = value end
  function self:SetAttribute(name, value) self[name] = value end
  function self:ClearAllPoints() self.anchors = {} end
  function self:SetPoint(...) table.insert(self.anchors, { ... }) end
  function self:GetTop() return self.top end
  function self:GetHeight() return 36 end
  return self
end

local page = region()
page.rows = {}
for index = 1, 5 do
  local row = region()
  for _, name in ipairs({ "action", "name", "current", "expected" }) do row[name] = region() end
  page.rows[index] = row
end
for _, name in ipairs({ "summary", "empty", "warning", "pageText", "previous", "next", "header" }) do page[name] = region() end
local host = {}
local window = { pages = { officer = page, tickets = region(), raids = region(), professions = region() }, tabs = { companion = region(), officer = region() } }
function window:GetParent() return host end
function window:IsShown() return true end
local refreshOfficer = getUpvalue(Virtuous.Refresh, "refreshOfficer")
local refreshVisibility = getUpvalue(Virtuous.Refresh, "refreshTabVisibility")
local refreshSideTabs = getUpvalue(refreshVisibility, "refreshSideTabVisibility")
setUpvalue(refreshOfficer, "window", window)
VirtuousAddonDB = { officerTools = { authorized = true, entries = {} } }

-- Raid cards describe the current player's signup rather than the whole
-- roster. Deliberately omit a roster text region so rendering cannot retain
-- a hidden dependency on displaying other members.
local refreshRaids = getUpvalue(Virtuous.Refresh, "refreshRaids")
local raidPage = window.pages.raids
raidPage.empty = region()
local raidRow = region()
for _, name in ipairs({ "title", "team", "meta", "character", "status", "action" }) do raidRow[name] = region() end
raidRow.withdraw = region()
raidPage.rows = { raidRow }
local raid = {
  id = "raid-1", title = "Thursday raid", teamName = "Blue",
  startsAt = "2026-12-10T20:00:00Z", signupCharacterId = "main-1", signupCharacterName = "Yourmain",
  signupClassName = "Druid", signupSpec = "Feral Combat",
  mySignup = { status = "available" },
  signups = { { characterName = "Othermember One" }, { characterName = "Othermember Two" } },
}
VirtuousAddonDB.raids = { raid }
local function noPublicRoster()
  assert(raidRow.meta.text == "2026-12-10 20:00", "Raid timing must not include a public signup count")
  for _, name in ipairs({ "title", "team", "meta", "character", "status", "action" }) do
    local text = tostring(raidRow[name].text or "")
    assert(not text:find("Othermember", 1, true), "Raid cards must not list another member's signup")
    assert(not text:find("2 signed", 1, true) and not text:find("2 signup", 1, true), "Raid cards must not show the total signup count")
  end
end
refreshRaids()
assert(raidRow:IsShown() and raidRow.status.text == "Signed up")
assert(raidRow.action.text == "Withdraw" and raidRow.action.enabled)
noPublicRoster()
raid.mySignup = nil
refreshRaids()
assert(raidRow.status.text == "Not signed up")
assert(raidRow.action.text == "Sign up" and raidRow.action.enabled)
noPublicRoster()
raid.guildShared = true
-- A shared snapshot cannot establish a personal signup, even if stale or
-- malformed data happens to include a personal-looking field.
raid.mySignup = { status = "available" }
refreshRaids()
assert(not raidRow.action.enabled, "Guild-shared cards must remain read-only")
assert(raidRow.status.text == "Your status unavailable", "Shared data must not claim the player's signup state")
noPublicRoster()

-- The background action protocol enables shared raid cards without importing
-- another member's personal signup state or displaying transport machinery.
Virtuous.CanRelayEvent = function(_, kind) return kind == "raid.signup" end
VirtuousAddonDB.outbox = {}
refreshRaids()
assert(raidRow.action.enabled and raidRow.action.text == "Sign up")
assert(raidRow.withdraw:IsShown() and raidRow.withdraw.enabled, "A member can withdraw a signup made elsewhere without a personal desktop snapshot")
assert(not raidPage.feral, "Signup uses the website Main specialization without a role selector")
assert(raidRow.status.text ~= "Signed up" and not raidRow.character.text:find("desktop", 1, true))
VirtuousAddonDB.outbox = { { type = "raid.signup", payload = { eventId = "raid-1", action = "signup" } } }
refreshRaids()
assert(not raidRow.action.enabled and raidRow.status.text == "Signup pending", "Queued changes remain pending until the server responds")
assert(not raidRow.withdraw.enabled)
VirtuousAddonDB.outbox = {}
VirtuousAddonDB.actionRelayStatus = { ["raid-1"] = { status = "accepted", action = "signup" } }
refreshRaids()
assert(raidRow.action.enabled and raidRow.action.text == "Withdraw" and raidRow.status.text == "Signup sent")
assert(not raidRow.withdraw:IsShown())
noPublicRoster()
Virtuous.CanRelayEvent, VirtuousAddonDB.actionRelayStatus = nil, nil

-- The online/member counts are additional return values, not tonumber's base.
GetNumGuildMembers = function() return 0, 0, 0 end
refreshOfficer()
assert(page.summary.text == "Waiting for the live guild roster...")
local queried = 0
GetNumGuildMembers = function() return 150, 40, 0 end
GetGuildRosterInfo = function() queried = queried + 1 end
refreshOfficer()
assert(queried == 150, "Only the total member count controls roster iteration")
GetNumGuildMembers = function() return 150, 20, 0 end
queried = 0
refreshOfficer()
assert(queried == 150, "Online counts must not reinterpret the total in a different base")

-- Use the real refresh function with Forever's full roleplay names.
local roster = {
  { "Jag Ben-EasternPlaguelands", "Raider", 4 },
  { "Tiersa Clawford", "Newcomer", 8 },
  { "Theadred Lightwarden", "Raider", 4 },
  { "Notlinked Member", "Trial", 5 },
  { "Svennie Purple", "Officer", 2 },
  { "Svennie Orange", "Raider", 4 },
  { "Twin Light", "Social", 6 },
  { "Twin Dark", "Social", 6 },
  { "Warriorcatz Moonstalker", "Guild Master", 0 },
  { "Exact Member", "Raider", 4 },
}
GetNumGuildMembers = function() return #roster, 3, 0 end
GetGuildRosterInfo = function(index) return unpack(roster[index]) end
InCombatLockdown = function() return false end
local entries = {}
for _, entry in ipairs({
  { "Jag", "Raider" }, { "Tiersa", "Raider" }, { "Theadred", "Officer" },
  { "Missing", "Social" }, { "Svennie", "Alt" }, { "Svennie", "Officer" },
  { "Twin", "Raider" }, { "Warriorcatz", "Raider" }, { "Exact Member", "Trial" },
}) do table.insert(entries, { name = entry[1], expectedRank = entry[2] }) end
VirtuousAddonDB.officerTools.entries = entries
refreshOfficer()
assert(page.summary.text == "3 members need a rank change")
assert(page.rows[1].name.text == "Exact Member")
assert(page.rows[1].action.text == "Demote")
assert(page.rows[2].name.text == "Theadred Lightwarden")
assert(page.rows[2].current.text == "Raider" and page.rows[2].expected.text == "Officer")
assert(page.rows[3].name.text == "Tiersa Clawford")
assert(page.rows[3].action.memberName == "Tiersa Clawford")
assert(page.rows[3].action.fromRankIndex == 8 and page.rows[3].action.targetRankIndex == 4)
assert(page.rows[3].action.expectedRank == "Raider")
assert(not page.rows[4]:IsShown(), "Correct, missing, conflicting, ambiguous and leadership ranks are omitted")
assert(not page.next:IsShown(), "Only multiple pages receive paging controls")
Virtuous.GuildRankChangePending = function(_, name) return not name or name == "Tiersa Clawford" end
refreshOfficer()
assert(page.rows[3].action.text == "Waiting..." and not page.rows[3].action.enabled)
assert(page.rows[3].action.memberName == nil, "Pending rows cannot keep a clickable stale action")
Virtuous.GuildRankChangePending = nil
refreshOfficer()

roster[2][2], roster[2][3] = "Raider", 4
refreshOfficer()
assert(page.summary.text == "2 members need a rank change")
assert(not page.rows[3]:IsShown() and page.rows[3].action.memberName == nil, "A corrected member disappears and cannot retain an old action")
roster[3][2], roster[3][3] = "Officer", 2
roster[10][2], roster[10][3] = "Trial", 5
refreshOfficer()
assert(page.empty:IsShown() and not page.header:IsShown())
assert(not page.rows[1]:IsShown(), "Unresolved database entries cannot fill an otherwise empty mismatch list")

-- Exact full names remain usable even when their first-name alias collides.
table.insert(entries, { name = "Twin Light", expectedRank = "Raider" })
refreshOfficer()
assert(page.rows[1].name.text == "Twin Light")
assert(not page.rows[2]:IsShown())
table.insert(entries, { name = "Twin Light", expectedRank = "Officer" })
refreshOfficer()
assert(page.empty:IsShown(), "A conflicting exact match never falls back to an alias")

-- Pagination is based only on confirmed mismatches and clamps after changes.
roster, entries = {}, {}
for index = 1, 7 do
  table.insert(roster, { "Member" .. index, "Trial", 5 })
  table.insert(entries, { name = "Member" .. index, expectedRank = "Raider" })
end
VirtuousAddonDB.officerTools.entries = entries
refreshOfficer()
assert(page.next:IsShown() and page.pageText.text == "1 / 2")
page.issuePage = 1
refreshOfficer()
assert(page.rows[1].name.text == "Member6" and not page.rows[3]:IsShown())
for _, member in ipairs(roster) do member[2], member[3] = "Raider", 4 end
refreshOfficer()
assert(page.issuePage == 0 and not page.next:IsShown() and page.empty:IsShown())

local guild = {}
for index, name in ipairs({ "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPreferredPlaySettingsTab" }) do
  guild[name] = region(400 - (index - 1) * 44)
end
window.nativeTabAnchor = guild.GuildPreferredPlaySettingsTab
setUpvalue(refreshSideTabs, "guildFrameRoot", guild)
refreshSideTabs()
assert(window.tabs.officer:IsShown(), "An authorized officer receives the Guild Ranks tab")
assert(window.tabs.officer.anchors[1][5] == -44, "Tabs use the guild frame's native spacing")
assert(window.tabs.officer.anchors[1][2] == window.tabs.companion)
VirtuousAddonDB.officerTools.authorized = false
refreshSideTabs()
assert(not window.tabs.officer:IsShown(), "Unprivileged members do not receive the officer tab")
-- Content refreshes cannot leave authorized tabs at their initial hidden state.
VirtuousAddonDB.officerTools.authorized = true
window.status = region()
function Virtuous:SyncSummary() return "Test sync" end
function Virtuous:PendingCount() return 0 end
setUpvalue(Virtuous.Refresh, "refreshTicketOverview", function() error("Content unavailable") end)
local ok = pcall(function() Virtuous:Refresh() end)
assert(not ok)
assert(window.tabs.officer:IsShown(), "Tab visibility updates before page content")
-- Losing access while a page is open must reveal a real fallback page and
-- transfer the selected state, rather than leaving an empty Companion pane.
VirtuousAddonDB.officerTools.authorized = false
setUpvalue(refreshVisibility, "activePage", "officer")
window.pages.tickets:Hide()
refreshVisibility()
assert(window.pages.tickets:IsShown() and not window.pages.officer:IsShown())
assert(window.tabs.companion.checked and not window.tabs.officer.checked, "Officer access changes must select the visible fallback page")
VirtuousAddonDB.officerTools.authorized = true
setUpvalue(refreshVisibility, "activePage", "officer")
function Virtuous:HasDesktopData() return false end
refreshVisibility()
assert(window.tabs.companion:IsShown() and not window.tabs.officer:IsShown(), "Addon-only members see the member tab")
assert(window.pages.raids:IsShown() and not window.pages.tickets:IsShown() and not window.pages.officer:IsShown())
assert(window.tabs.companion.checked and not window.tabs.officer.checked, "Desktop access changes must select the shared raid page")
function Virtuous:IsGuildMember() return false end
refreshSideTabs()
assert(not window.tabs.companion:IsShown() and not window.tabs.officer:IsShown(), "Non-guild characters receive no Companion tabs")
function Virtuous:Notify() end
assert(Virtuous:CreateWindow() == false, "Window creation is gated before accessing Blizzard UI")
Virtuous:Toggle()
print("Guild Ranks: roster counts, confirmed mismatches, unique aliases, pagination and tab visibility passed")
