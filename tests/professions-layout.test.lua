-- Exercise production profession layout at the native Forever guild-page size.
-- Unlike UI smoke-test stubs, these frames resolve WoW's anchors into rectangles.
SlashCmdList = {}
VirtuousAddonDB = { professionCatalogue = { sourceUrl = "https://foreverdb.net" } }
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
  error("Missing production upvalue: " .. wanted)
end

local point = {
  TOPLEFT = { 0, 1 }, TOP = { 0.5, 1 }, TOPRIGHT = { 1, 1 },
  LEFT = { 0, 0.5 }, CENTER = { 0.5, 0.5 }, RIGHT = { 1, 0.5 },
  BOTTOMLEFT = { 0, 0 }, BOTTOM = { 0.5, 0 }, BOTTOMRIGHT = { 1, 0 },
}
local allRegions = {}
local function region(kind, parent, template)
  local self = {
    kind = kind, parent = parent, template = template, shown = true, enabled = true,
    anchors = {}, scripts = {}, children = {}, regions = {}, text = "",
    width = kind == "FontString" and 1 or 0,
    height = kind == "FontString" and (template == "GameFontNormalLarge" and 17 or 13) or 0,
  }
  allRegions[#allRegions + 1] = self
  if parent then
    local children = kind == "FontString" and parent.regions or parent.children
    children[#children + 1] = self
  end
  function self:SetPoint(anchor, relative, relativePoint, x, y)
    if type(relative) == "number" or relative == nil then
      x, y, relative, relativePoint = relative or 0, relativePoint or 0, self.parent, anchor
    elseif type(relativePoint) == "number" or relativePoint == nil then
      x, y, relativePoint = relativePoint or 0, x or 0, anchor
    end
    assert(point[anchor] and point[relativePoint], "Unsupported anchor")
    for index = #self.anchors, 1, -1 do
      if self.anchors[index].point == anchor then table.remove(self.anchors, index) end
    end
    self.anchors[#self.anchors + 1] = { point = anchor, relative = relative, relativePoint = relativePoint, x = x or 0, y = y or 0 }
  end
  function self:ClearAllPoints() self.anchors = {} end
  function self:SetAllPoints(target)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", target or self.parent, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", target or self.parent, "BOTTOMRIGHT", 0, 0)
  end
  function self:SetSize(width, height) self.width, self.height, self.explicitWidth = width, height, true end
  function self:SetWidth(width) self.width, self.explicitWidth = width, true end
  function self:SetHeight(height) self.height = height end
  function self:Rect()
    if self.rootRect then return unpack(self.rootRect) end
    assert(not self.solving, "Circular anchor dependency")
    self.solving = true
    local equations = {}
    for _, anchor in ipairs(self.anchors) do
      assert(anchor.relative, "A child anchor must have a relative frame")
      local left, bottom, width, height = anchor.relative:Rect()
      local fraction = point[anchor.relativePoint]
      equations[#equations + 1] = {
        x = left + fraction[1] * width + anchor.x,
        y = bottom + fraction[2] * height + anchor.y,
        fx = point[anchor.point][1], fy = point[anchor.point][2],
      }
    end
    local width, height = self.width, self.height
    for index = 2, #equations do
      local first, other = equations[1], equations[index]
      if first.fx ~= other.fx then width = (other.x - first.x) / (other.fx - first.fx) end
      if first.fy ~= other.fy then height = (other.y - first.y) / (other.fy - first.fy) end
    end
    local first = equations[1]
    local left, bottom = 0, 0
    if first then left, bottom = first.x - first.fx * width, first.y - first.fy * height end
    self.solving = nil
    return left, bottom, width, height
  end
  function self:GetWidth() local _, _, width = self:Rect(); return width end
  function self:GetHeight() local _, _, _, height = self:Rect(); return height end
  function self:GetLeft() return self:Rect() end
  function self:GetBottom() local _, bottom = self:Rect(); return bottom end
  function self:GetRight() local left, _, width = self:Rect(); return left + width end
  function self:GetTop() local _, bottom, _, height = self:Rect(); return bottom + height end
  function self:GetParent() return self.parent end
  function self:GetChildren() return unpack(self.children) end
  function self:GetRegions() return unpack(self.regions) end
  function self:CreateFontString(_, _, font) return region("FontString", self, font) end
  function self:CreateTexture() return region("Texture", self) end
  function self:Show() self.shown = true end
  function self:Hide() self.shown = false end
  function self:SetShown(value) self.shown = value == true end
  function self:IsShown() return self.shown end
  function self:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
  function self:SetEnabled(value) self.enabled = value end
  function self:SetScript(event, handler) self.scripts[event] = handler end
  function self:HookScript(event, handler)
    local previous = self.scripts[event]
    self.scripts[event] = function(...) if previous then previous(...) end; handler(...) end
  end
  function self:RunScript(event, ...) if self.scripts[event] then self.scripts[event](self, ...) end end
  function self:SetText(value, ...)
    assert(select("#", ...) == 0, "UI text must not receive gsub's substitution count")
    self.text = tostring(value or "")
    if self.kind == "FontString" and not self.explicitWidth and #self.anchors < 2 then self.width = math.max(1, #self.text * 6) end
  end
  function self:GetText() return self.text end
  function self:SetJustifyH(value) self.justifyH = value end
  function self:SetJustifyV(value) self.justifyV = value end
  function self:SetWordWrap(value) self.wordWrap = value end
  function self:GetStringWidth() return #self.text * 6 end
  function self:SetFontString(font) self.fontString = font end
  function self:GetFontString() return self.fontString end
  for _, name in ipairs({
    "SetTextColor", "SetFontObject", "SetTextInsets", "SetAutoFocus", "SetMultiLine", "SetMaxLetters",
    "SetBackdrop", "SetBackdropColor", "SetBackdropBorderColor", "SetHighlightTexture", "SetNormalFontObject",
    "SetHighlightFontObject", "SetDisabledFontObject", "SetFrameLevel", "SetFrameStrata", "EnableMouse",
    "RegisterForClicks", "SetTexture", "SetColorTexture", "SetAlpha", "SetClipsChildren", "ClearFocus",
  }) do self[name] = function() end end
  return self
end

CreateFrame = function(kind, _, parent, template) return region(kind, parent, template) end
local createProfessionPage = upvalue(Virtuous.CreateWindow, "createProfessionPage")
local layoutProfessionPage = upvalue(createProfessionPage, "layoutProfessionPage")
local refreshProfessions = upvalue(Virtuous.Refresh, "refreshProfessions")
local page = region("Frame")
page.rootRect = { 0, 0, 608, 253 }
upvalue(refreshProfessions, "window", { pages = { professions = page },
  IsShown = function() return true end, IsVisible = function() return true end })

local recipes, providers = {}, {}
for index = 1, 23 do providers[index] = { characterName = "Crafter " .. index, discordName = "Discord|Name " .. index, rank = 300, maxRank = 300 } end
for index = 1, 41 do
  recipes[index] = { id = index, name = "Long craft name " .. index, profession = { id = 197, name = "Tailoring" }, armorType = "Cloth", slot = "Chest", requiredSkill = 250, crafters = providers }
end
function Virtuous:GetCharacterProfessions() return { { id = 197, name = "Tailoring", rank = 300, maxRank = 300 }, { id = 333, name = "Enchanting", rank = 280, maxRank = 300 } } end
function Virtuous:SearchProfessionDirectory() return recipes end
function Virtuous:GetProfessionCrafters() return providers end
function Virtuous:GetCrafterPresence(crafter)
  return crafter.characterName == "Crafter 1" and { state = "alt", characterName = "Known Alt", whisperTarget = "Known Alt" } or { state = "offline" }
end
local clickedCrafter
function Virtuous:OpenCrafterWhisper(crafter) clickedCrafter = crafter end
function Virtuous:HasDesktopData() return true end
function Virtuous:ProfessionStatus() return "Recipes recorded. Reload to synchronise." end
function Virtuous:GetProfessionFilterOptions()
  return {
    professions = { { value = "all", label = "All professions" }, { value = "197", label = "Tailoring" } },
    categories = { { value = "all", label = "All types" } }, armorTypes = { { value = "all", label = "All armour" } },
    slots = { { value = "all", label = "All slots" } }, availability = { { value = "all", label = "All crafts" } },
    sort = { { value = "name", label = "Name A-Z" } },
  }
end
createProfessionPage(page)

local function path(node)
  for key, value in pairs(page) do if value == node and type(key) == "string" then return "page." .. key end end
  return node.kind .. ":" .. node.text
end
local function assertInside(node, bounds)
  if not node:IsVisible() then return end
  local left, bottom, width, height = node:Rect()
  local bx, by, bw, bh = bounds:Rect()
  assert(width >= 0 and height >= 0, path(node) .. " has a negative size")
  assert(left >= bx - 0.01 and left + width <= bx + bw + 0.01, string.format("%s overflows horizontally: %.1f..%.1f inside %.1f..%.1f", path(node), left, left + width, bx, bx + bw))
  assert(bottom >= by - 0.01 and bottom + height <= by + bh + 0.01, string.format("%s overflows vertically: %.1f..%.1f inside %.1f..%.1f", path(node), bottom, bottom + height, by, by + bh))
end
local function checkGeometry()
  for _, node in ipairs(allRegions) do if node ~= page then assertInside(node, page) end end
  assert(page.own.justifyH == "LEFT", "Own profession text must explicitly align left")
  for _, control in pairs(page.filterControls) do
    assert(control.label.justifyH == "LEFT", "Filter captions must explicitly align left")
    assertInside(control.label, control)
  end
  for _, row in ipairs(page.rows) do
    if row:IsVisible() then
      assert(row.recipe.justifyH == "LEFT" and row.profession.justifyH == "LEFT", "Craft labels must explicitly align left")
      assertInside(row.recipe, row); assertInside(row.profession, row); assertInside(row.availability, row)
      assertInside(row, page.browse.viewport)
    end
  end
  for _, row in ipairs(page.detail.rows) do
    if row:IsVisible() then
      assert(row.character.justifyH == "LEFT" and row.discord.justifyH == "LEFT", "Provider columns must explicitly align left")
      assertInside(row.character, row); assertInside(row.discord, row); assertInside(row.online, row)
      assert(row.character:GetRight() <= row.discord:GetLeft() and row.discord:GetRight() <= row.online:GetLeft(), "Crafter, Discord and online columns must not overlap")
      assertInside(row, page.detail.viewport)
    end
  end
end
local function visibleRows(rows)
  local count = 0
  for _, row in ipairs(rows) do if row:IsVisible() then count = count + 1 end end
  return count
end
local function resize(width, height)
  page.rootRect = { 0, 0, width, height }
  assert(page.scripts.OnSizeChanged, "Profession layout must react to the actual frame resizing")
  page:RunScript("OnSizeChanged", width, height)
  refreshProfessions()
  checkGeometry()
end

-- Native: 814x426 guild frame, list right=170, host TL=(194,363),
-- BR=(802,30), member page removes 57 above +23 below => 608x253.
resize(608, 253)
local normalRows = visibleRows(page.rows)
assert(normalRows > 0 and page.next.enabled, "The native page must retain browsable paged crafts")
page.next:RunScript("OnClick")
assert(page.resultPage == 1 and page.rows[1].entry == recipes[normalRows + 1], "Craft pagination must use the visible row capacity")
resize(600, 240)
assert(visibleRows(page.rows) <= normalRows)
resize(560, 210)
local shortRows = visibleRows(page.rows)
assert(shortRows > 0 and shortRows <= normalRows, "A shorter page retains at least one craft without overflow")
page.resultPage = 1000
resize(608, 253)
assert(page.resultPage < 1000 and not page.next.enabled, "Resize must clamp the result page to the current capacity")

page.selectedRecipe = recipes[1]
page.crafterPage = 0
resize(608, 253)
local normalCrafters = visibleRows(page.detail.rows)
assert(page.detail.header.online.text == "ONLINE" and page.detail.rows[1].online.text == "On alt: Known Alt")
assert(page.detail.rows[2].online.text == "Offline")
page.detail.rows[1]:RunScript("OnClick")
assert(clickedCrafter == providers[1], "Clicking the actual crafter row opens its presence-aware whisper action")
assert(normalCrafters > 0 and page.detail.next.enabled)
page.detail.next:RunScript("OnClick")
assert(page.crafterPage == 1 and page.detail.rows[1].character.text == "Crafter " .. (normalCrafters + 1), "Provider pagination must use visible rows")
resize(560, 210)
assert(visibleRows(page.detail.rows) > 0 and visibleRows(page.detail.rows) <= normalCrafters)
page.crafterPage = 1000
resize(608, 253)
assert(page.crafterPage < 1000 and not page.detail.next.enabled, "Resize must clamp provider pages too")

print("Profession layout: native geometry, narrow/short bounds, left alignment and responsive pagination passed")
