-- Background sync must not initialize Blizzard's demand-loaded guild UI.
SlashCmdList = {}
VirtuousAddonDB = { outbox = {}, tickets = {}, raids = {} }
local events
CreateFrame = function()
  local frame = {}
  function frame:RegisterEvent() end
  function frame:SetScript(name, callback) self[name] = callback end
  events = frame
  return frame
end
local Virtuous = {}
assert(loadfile("Core.lua"))("VirtuousCompanion", Virtuous)
assert(loadfile("UI.lua"))("VirtuousCompanion", Virtuous)
function Virtuous:IsGuildMember() return true end
function Virtuous:GuildScope() return "virtuous@test" end
function Virtuous:RebindDesktopGuildScope() end
function Virtuous:HasDesktopData() return false end
function Virtuous:Refresh() end
local loads = 0
C_AddOns = { LoadAddOn = function(name)
  assert(name == "Blizzard_Communities")
  loads = loads + 1
end }
Virtuous:UpdateGuildAccess()
assert(loads == 0, "Login/guild sync must leave Blizzard's guild UI demand-loaded")
assert(not Virtuous:CreateWindow() and loads == 0, "Background retries must not force UI loading")
assert(not Virtuous:CreateWindow(true) and loads == 1, "Only an explicit UI action may use the fallback loader")

local createWindow = Virtuous.CreateWindow
local creates = 0
function Virtuous:CreateWindow() creates = creates + 1; return true end
events.OnEvent(events, "ADDON_LOADED", "Unrelated_Addon")
assert(creates == 0)
events.OnEvent(events, "ADDON_LOADED", "Blizzard_Communities")
assert(creates == 1, "Normal Blizzard UI loading must install the Companion tabs")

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
local root = { shown = true }
function root:IsShown() return self.shown end
local host = { shown = false }
function host:IsShown() return self.shown end
local panel = {}
function panel:GetParent() return host end
upvalue(createWindow, "window", panel)
upvalue(createWindow, "guildFrameRoot", root)
local displayed, toggles = 0, 0
upvalue(Virtuous.Toggle, "showPage", function() displayed = displayed + 1 end)
CommunitiesFrame = root
ToggleGuildFrame = function()
  toggles = toggles + 1
  CommunitiesFrame = root
  root.shown = not root.shown
end
function Virtuous:CreateWindow(explicit)
  assert(explicit == true, "The slash command is an explicit UI action")
  return true
end
Virtuous:Toggle()
assert(toggles == 0 and root.shown, "/vt must keep an open guild window open when Benefits is hidden")
assert(displayed == 1)
root.shown = false
Virtuous:Toggle()
assert(toggles == 1 and root.shown, "/vt must open the actual guild root when closed")
CommunitiesFrame = nil
root.shown = false
Virtuous:Toggle()
assert(toggles == 2 and root.shown, "Initial /vt must use native loading without toggling the new window closed")
assert(displayed == 3)
print("Communities lifecycle: demand loading, native addon-load callback and root-window navigation passed")
