-- A cached card or an old role-selector caller cannot choose the signup spec.
local addon = {}
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
assert(loadfile("Core.lua"))("VirtuousCompanion", addon)
VirtuousAddonDB = { outbox = {} }
local visible, sent = true, {}
function addon:CanViewRaid() return visible end
function addon:CanRelayEvent() return true end
function addon:QueueEvent(kind, payload) sent[#sent + 1] = { kind = kind, payload = payload }; return true end
local raid = { id = "feral-main", signupCharacterId = "website-main", signupClassName = "Druid", signupSpec = "Feral Combat" }
assert(addon:QueueRaidSignup(raid, "signup", "Tank"), "A Feral Main no longer needs a local role choice")
assert(sent[1].payload.characterId == "website-main" and sent[1].payload.raidRole == "", "Old caller choices never override website profile resolution")
assert(addon:QueueRaidSignup({ id = "shared-main", guildShared = true }, "signup", "Melee"))
assert(sent[2].payload.characterId == nil and sent[2].payload.raidRole == "", "A relay submits the Main request without impersonating a character or spec")
visible = false
assert(not addon:QueueRaidSignup(raid, "signup") and not addon:QueueRaidSignup(raid, "withdraw"), "Membership is rechecked when either action is clicked")
assert(#sent == 2)
print("Raid signup: website profile wins, Feral choice removed, and stale ineligible cards cannot queue actions")
