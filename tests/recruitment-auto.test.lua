-- Exercise real Core and Bridge event hooks without loading UI.lua or
-- constructing the Companion window. Macro maintenance must be background work.
local frame = { registered = {} }
function frame:RegisterEvent(event) self.registered[event] = true end
function frame:SetScript(name, callback) assert(name == "OnEvent"); self.onEvent = callback end
function CreateFrame(kind) assert(kind == "Frame"); return frame end

local Virtuous = {}
assert(loadfile("Core.lua"))("VirtuousCompanion", Virtuous)
VirtuousAddonDB = { outbox = {}, tickets = {}, raids = {} }
local scope = "virtuous@officer-test"
local imported, maintained = false, 0
function Virtuous:IsGuildMember() return true end
function Virtuous:GuildScope() return scope end
function Virtuous:GuildIdentity() return { realms = { ["officer-test"] = true } } end
function Virtuous:RebindDesktopGuildScope() end
function Virtuous:HasDesktopData() return true end
function Virtuous:ConsumeDesktopInbox() imported = true end
function Virtuous:MaintainRecruitmentMacro()
  assert(imported, "Guild access must import the current sync before maintaining recruitment")
  maintained = maintained + 1
end
assert(Virtuous.CreateWindow == nil and Virtuous.Refresh == nil)
Virtuous:UpdateGuildAccess()
assert(maintained == 1, "Login/guild initialization must maintain macros without UI functions")

for _, event in ipairs({ "UPDATE_MACROS", "PLAYER_REGEN_ENABLED", "CHANNEL_UI_UPDATE" }) do
  assert(frame.registered[event], "Missing recruitment maintenance event: " .. event)
  local before = maintained
  frame.onEvent(frame, event)
  assert(maintained == before + 1, event .. " must maintain macros even when the window was never created")
end
local before = maintained
frame.onEvent(frame, "PLAYER_ENTERING_WORLD")
assert(maintained == before + 1, "Entering the world must maintain the character macro")

-- The actual inbox consumer replaces permissions and guild scope first, then
-- maintains the macro. This also covers a new authoritative revocation snapshot.
assert(loadfile("Bridge.lua"))("VirtuousCompanion", Virtuous)
function Virtuous:Notify() end
local authorizations = {}
function Virtuous:MaintainRecruitmentMacro()
  assert(VirtuousAddonDB.desktopGuildScope == scope)
  assert(type(VirtuousAddonDB.officerTools) == "table")
  authorizations[#authorizations + 1] = VirtuousAddonDB.officerTools.authorized
end
for index, authorized in ipairs({ true, false }) do
  VirtuousDesktopInbox = {
    protocol = 1,
    generatedAt = "2026-12-28T17:00:0" .. index .. "Z",
    officerTools = { authorized = authorized, entries = {}, recruitment = { teams = {} } },
  }
  Virtuous:ConsumeDesktopInbox()
  assert(authorizations[index] == authorized, "Maintenance must observe the newly synced authorization")
  assert(VirtuousDesktopInbox == nil)
end
assert(#authorizations == 2 and Virtuous.CreateWindow == nil and Virtuous.Refresh == nil)

print("Recruitment automatic hooks: login/guild, channel, macro, combat and inbox events run independently of UI")
