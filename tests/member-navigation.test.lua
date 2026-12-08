SlashCmdList = {}
VirtuousAddonDB = { officerTools = { authorized = false }, professionDirectory = {} }
local Virtuous = {}
assert(loadfile("UI.lua"))("VirtuousCompanion", Virtuous)
local function upvalue(fn, wanted, replacement)
  for index = 1, 100 do
    local name, value = debug.getupvalue(fn, index)
    if not name then break end
    if name == wanted then if replacement ~= nil then debug.setupvalue(fn, index, replacement) end; return value end
  end
  error("Missing upvalue: " .. wanted)
end
local function region()
  local self = { shown = true, text = "", enabled = true }
  function self:Show() self.shown = true end
  function self:Hide() self.shown = false end
  function self:SetShown(value) self.shown = value end
  function self:IsShown() return self.shown end
  function self:SetChecked(value) self.checked = value end
  function self:SetEnabled(value) self.enabled = value end
  function self:SetText(value) self.text = value end
  function self:GetText() return self.text end
  function self:SetTextColor() end
  return self
end
local window = region()
window.tabs = { companion = region(), officer = region() }
window.pages = { tickets = region(), raids = region(), professions = region(), officer = region() }
window.memberNavigation = region()
window.memberButtons = { tickets = region(), raids = region(), professions = region() }
local showPage = upvalue(Virtuous.Toggle, "showPage")
upvalue(showPage, "window", window)
upvalue(showPage, "replaceNativeHost", function() end)
upvalue(showPage, "hideNativeGuildContent", function() end)
upvalue(showPage, "showTicketView", function() end)
function Virtuous:Refresh() end
local desktop = true
function Virtuous:HasDesktopData() return desktop end
for _, page in ipairs({ "tickets", "raids", "professions" }) do
  showPage(page)
  assert(window.pages[page]:IsShown() and window.tabs.companion.checked)
  assert(window.memberNavigation:IsShown() and not window.memberButtons[page].enabled)
  assert(not window.tabs.officer.checked)
end
showPage("officer")
assert(window.pages.professions:IsShown(), "An unauthorized officer selection stays on the member's page")
VirtuousAddonDB.officerTools.authorized = true
showPage("officer")
assert(window.tabs.officer.checked and window.pages.officer:IsShown() and not window.memberNavigation:IsShown())
showPage("companion")
assert(window.pages.professions:IsShown(), "The member tab remembers its last internal page")
desktop = false
showPage("tickets")
assert(window.pages.raids:IsShown() and not window.memberButtons.tickets.enabled)
showPage("professions")
assert(window.pages.professions:IsShown(), "Members can inspect profession data without opening officer tools")

-- Browse recipes once per craft, including unknown crafts, then page through
-- every provider in the detail view rather than duplicating catalogue rows.
local actualRefresh = upvalue(upvalue(Virtuous.CreateWindow, "createProfessionPage"), "refreshProfessions")
local page = window.pages.professions
for _, key in ipairs({ "search", "pageText", "previous", "next", "summary", "help", "own", "credit", "browse", "detail" }) do page[key] = region() end
page.filters, page.filterControls = { category = "all", sort = "name" }, {}
for _, key in ipairs({ "title", "meta", "empty", "pageText", "previous", "next" }) do page.detail[key] = region() end
page.detail.rows = {}
for index = 1, 6 do
  local row = region()
  row.character, row.discord, row.online = region(), region(), region()
  page.detail.rows[index] = row
end
page.rows = {}
for index = 1, 4 do
  local row = region()
  for _, key in ipairs({ "recipe", "profession", "availability" }) do row[key] = region() end
  page.rows[index] = row
end
local recipe = { name = "Enchant Weapon", profession = { id = 333, name = "Enchanting" }, crafters = {} }
for index = 1, 8 do table.insert(recipe.crafters, { characterName = "Crafter" .. index, discordName = "Discord|Name" .. index, rank = 300, maxRank = 300 }) end
local unknown = { name = "Robe", profession = { id = 197, name = "Tailoring" }, armorType = "Cloth", slot = "Chest", requiredSkill = 250, crafters = {} }
function Virtuous:SearchProfessionDirectory(query, filters)
  assert(filters == page.filters)
  return query == "missing" and {} or { recipe, unknown }
end
function Virtuous:GetCharacterProfessions() return { { name = "Tailoring", rank = 300, maxRank = 300 } } end
local validScope = true
function Virtuous:GetProfessionCrafters(entry) return validScope and entry.crafters or {} end
function Virtuous:ProfessionStatus() return "Recipes recorded. Reload to synchronise." end
actualRefresh()
assert(page.rows[1].recipe.text == "Enchant Weapon")
assert(page.rows[1].availability.text == "8 available  >")
assert(page.rows[2].recipe.text == "Robe" and page.rows[2].availability.text == "None recorded")
assert(page.rows[2].profession.text == "Tailoring", "Rows show one clean profession column, without gsub counts or metadata wrapping")
assert(page.pageText.text == "1 / 1" and not page.next.enabled)
assert(page.own.text == "Tailoring 300/300")
recipe.crafters[1].isCurrentCharacter = true
actualRefresh()
assert(page.rows[1].availability.text == "You + 7  >", "The current character's knowledge is visible before a server round trip")
page.selectedRecipe = recipe; actualRefresh()
assert(page.detail:IsShown() and not page.browse:IsShown())
assert(page.detail.rows[1].character.text == "Crafter1 (you)" and page.detail.rows[1].discord.text == "Discord||Name1")
assert(page.detail.pageText.text == "1 / 2" and page.detail.next.enabled)
page.crafterPage = 1; actualRefresh()
assert(page.detail.rows[1].character.text == "Crafter7" and not page.detail.rows[3]:IsShown())
validScope = false; actualRefresh()
assert(page.detail.empty:IsShown() and not page.detail.rows[1]:IsShown(), "Open details must not retain names after the guild scope changes")
validScope = true
unknown.crafters = { { characterName = "My Character", isCurrentCharacter = true } }
page.selectedRecipe = nil; actualRefresh()
assert(page.rows[2].availability.text == "You can craft  >")
unknown.crafters = {}
page.selectedRecipe = unknown; actualRefresh()
assert(page.detail.empty:IsShown() and not page.detail.rows[1]:IsShown() and page.crafterPage == 0)
page.selectedRecipe = nil
page.search:SetText("missing"); actualRefresh()
assert(page.resultPage == 0 and not page.rows[1]:IsShown() and not page.next.enabled)
print("Member navigation: member/officer boundaries, automatic professions, catalogue rows and all guild crafters passed")
