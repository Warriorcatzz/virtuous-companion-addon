-- Hidden guild panels must never trigger catalogue rendering. Visible panels
-- request the cooperative background APIs rather than synchronous rebuilds.
SlashCmdList = {}
VirtuousAddonDB = {}
local addon = {}
assert(loadfile("UI.lua"))("VirtuousCompanion", addon)

local function upvalue(callback, wanted, replacement)
  for index = 1, 100 do
    local name, value = debug.getupvalue(callback, index)
    if not name then break end
    if name == wanted then
      if replacement ~= nil then debug.setupvalue(callback, index, replacement) end
      return value
    end
  end
  error("Missing production upvalue: " .. wanted)
end
local function frame()
  return setmetatable({}, { __index = function(_, name)
    if name == "GetText" then return function() return "" end end
    return function() end
  end })
end
local page = { rows = {}, filterControls = {}, filters = { background = true }, visibleRows = 5,
  own = frame(), credit = frame(), help = frame(), search = frame(), browse = frame(),
  detail = frame(), pageText = frame(), previous = frame(), next = frame(), summary = frame() }
page.IsShown = function() return true end
page.search.placeholder = frame()
local shown, visible, searches, options, crafters = true, false, 0, 0, 0
local window = { pages = { professions = page }, IsShown = function() return shown end, IsVisible = function() return visible end }
upvalue(addon.Refresh, "window", window)
local refresh = upvalue(addon.Refresh, "refreshProfessions")
addon.GetCharacterProfessions = function() return {} end
addon.GetProfessionFilterOptions = function(_, background)
  assert(background == true, "Filter rendering must use a bounded background catalogue")
  options = options + 1
  return {}
end
addon.SearchProfessionDirectory = function(_, _, filters)
  assert(filters.background == true, "Visible recipe searches must use a bounded background catalogue")
  searches = searches + 1
  return {}
end
addon.GetProfessionCrafters = function(_, _, _, background)
  assert(background == true, "Recipe details must use the last completed background catalogue")
  crafters = crafters + 1
  return {}
end
refresh()
assert(searches == 0 and options == 0, "A hidden parent must not rebuild a shown child page")
visible, shown = true, false
refresh()
assert(searches == 0 and options == 0, "A hidden addon window must not rebuild its catalogue")
shown = true
refresh()
assert(searches == 1 and options == 1)
page.selectedRecipe = { id = 1, name = "Test recipe", profession = { id = 202, name = "Engineering" } }
page.detail = { rows = {}, visibleRows = 5, title = frame(), meta = frame(), empty = frame(),
  pageText = frame(), previous = frame(), next = frame(), SetShown = function() end }
refresh()
assert(crafters == 1)
print("Profession UI: hidden pages skip rendering; visible browse and details use cooperative catalogues")
