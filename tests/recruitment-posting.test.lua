-- Recruitment data belongs to the synced officer snapshot. These tests exercise
-- posting without constructing or opening the recruitment UI.
local guid, guild, desktop, combat, lockdown = "Player-1-Officer", true, true, false, false
local channels, sent, macros, created = {}, {}, {}, {}
local onMacroCreated
local accountMacros, characterMacros = 0, 0
local dispatcher = "/run if Virtuous then Virtuous:PostRecruitment() end"

Constants = { MacroConsts = { MAX_ACCOUNT_MACROS = 120, MAX_CHARACTER_MACROS = 30 } }
MAX_ACCOUNT_MACROS, MAX_CHARACTER_MACROS = nil, nil
function UnitGUID(unit) assert(unit == "player"); return guid end
function InCombatLockdown() return combat end
function GetNumMacros() return accountMacros, characterMacros end
function GetMacroInfo(index)
  if type(index) == "string" then
    for _, macro in pairs(macros) do
      if macro.name == index then return macro.name, macro.icon, macro.body end
    end
    return nil
  end
  local macro = macros[index]
  if macro then return macro.name, macro.icon, macro.body end
end
function CreateMacro(name, icon, body, perCharacter)
  assert(not combat, "Macro creation must never run during combat lockdown")
  assert(perCharacter == true, "Recruitment macros must be character-specific")
  assert(characterMacros < Constants.MacroConsts.MAX_CHARACTER_MACROS, "No character macro slots remain")
  characterMacros = characterMacros + 1
  local index = Constants.MacroConsts.MAX_ACCOUNT_MACROS + characterMacros
  macros[index] = { name = name, icon = icon, body = body }
  created[#created + 1] = { name = name, body = body, perCharacter = perCharacter, index = index }
  if onMacroCreated then onMacroCreated() end
  return index
end
function EditMacro() error("A stable recruitment dispatcher must not overwrite existing macros") end
function DeleteMacro() error("Recruitment must not delete user macros") end

local function findChannel(identifier)
  for _, channel in ipairs(channels) do
    if tostring(channel.id) == tostring(identifier) or channel.name:lower() == tostring(identifier):lower() then
      return channel
    end
  end
end
function GetChannelList()
  local list = {}
  for _, channel in ipairs(channels) do
    list[#list + 1], list[#list + 2], list[#list + 3] = channel.id, channel.name, channel.disabled == true
  end
  return unpack(list)
end
function GetChannelName(identifier)
  local channel = findChannel(identifier)
  if channel then return channel.id, channel.name, 0, false end
  return 0, nil
end
C_ChatInfo = {
  GetGeneralChannelLocalID = function()
    for _, channel in ipairs(channels) do if channel.zoneId == 1 then return channel.id end end
  end,
  GetGeneralChannelID = function() return 1 end,
  GetChannelInfoFromIdentifier = function(identifier)
    local channel = findChannel(identifier)
    if channel then
      return { localID = channel.id, name = channel.name, zoneChannelID = channel.zoneId or 0,
        channelType = channel.zoneId and 1 or 3, instanceID = 0 }
    end
  end,
  InChatMessagingLockdown = function() return lockdown end,
  SendChatMessage = function(message, chatType, language, target)
    sent[#sent + 1] = { message = message, chatType = chatType, language = language, target = target, modern = true }
  end,
}
function SendChatMessage(message, chatType, language, target)
  sent[#sent + 1] = { message = message, chatType = chatType, language = language, target = target, legacy = true }
end

VirtuousAddonDB = {}
local Virtuous = { IsGuildMember = function() return guild end, HasDesktopData = function() return desktop end }
assert(loadfile("Recruitment.lua"))("VirtuousCompanion", Virtuous)

local function snapshot(first, second)
  VirtuousAddonDB.officerTools = { authorized = true, recruitment = { teams = {
    { id = "blue", name = "Team Blue", macros = {
      first or "/2 Blue needs Healers. Tue/Thu 20:00-23:00 ST.",
      second or "/2 Blue needs DPS. Tue/Thu 20:00-23:00 ST.",
    } },
    { id = "red", name = "Team Red", macros = { "/2 Red needs Tanks. Wed/Sun 20:00-23:00 ST." } },
  } } }
end
local function reset()
  guid, guild, desktop, combat, lockdown = "Player-1-Officer", true, true, false, false
  channels = {
    { id = 6, name = "Allgemein - Dornogal", zoneId = 1 },
    { id = 2, name = "Handel - Stadt", zoneId = 2 },
    { id = 9, name = "GuildRecruit" },
  }
  sent, macros, created = {}, {}, {}
  onMacroCreated = nil
  accountMacros, characterMacros = 0, 0
  VirtuousAddonDB.recruitmentPreferences = nil
  snapshot()
end
local function unavailable(fn)
  local before = #sent
  local value, reason = fn()
  assert((not value or value == "") and type(reason) == "string" and #reason > 0, "Unavailable recruitment needs a reason")
  assert(#sent == before, "Unavailable recruitment must never post")
end
local function posted(message, chatType, target)
  local before = #sent
  local success, reason = Virtuous:PostRecruitment()
  assert(success, tostring(reason))
  assert(#sent == before + 1, "One macro press must send exactly one selected message")
  local last = sent[#sent]
  assert(last.message == message and last.chatType == chatType)
  assert(tostring(last.target) == tostring(target), "Post must use the destination's current local channel number")
  return last
end
local function destination(kind, field, value)
  for _, option in ipairs(Virtuous:RecruitmentDestinations()) do
    if option.kind == kind and (not field or option[field] == value) then return option end
  end
  error("Missing recruitment destination: " .. kind .. " " .. tostring(value))
end

-- General is identified by the game API rather than its English name or number.
reset()
assert(Virtuous:RecruitmentPreferences().destination.kind == "general")
assert(Virtuous:RecruitmentDestinations()[1].kind == "general")
Virtuous:SelectRecruitment("blue", 1)
assert(Virtuous:RecruitmentMacroText() == "/6 Blue needs Healers. Tue/Thu 20:00-23:00 ST.")
assert(#sent == 0, "Reading preferences, destinations and preview must never post")
posted("Blue needs Healers. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 6)
channels[1].id, channels[2].id = 3, 6
assert(Virtuous:RecruitmentMacroText() == "/3 Blue needs Healers. Tue/Thu 20:00-23:00 ST.")
posted("Blue needs Healers. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 3)

-- Both standard and custom channel preferences survive renumbering. Standard
-- channels also retain identity when their zone-local display name changes.
Virtuous:SetRecruitmentDestination(destination("zone", "zoneId", 2))
posted("Blue needs Healers. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 6)
channels[2].id, channels[2].name = 8, "Handel - Andere Stadt"
posted("Blue needs Healers. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 8)
Virtuous:SetRecruitmentDestination(destination("channel", "name", "GuildRecruit"))
channels[3].id = 4
posted("Blue needs Healers. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 4)
table.remove(channels, 3)
unavailable(function() return Virtuous:RecruitmentMacroText() end)
unavailable(function() return Virtuous:PostRecruitment() end)
assert(Virtuous:RecruitmentPreferences().destination.kind == "channel", "Missing target must not change the saved destination")

-- Missing or disabled General never falls through to another numbered channel.
Virtuous:SetRecruitmentDestination({ kind = "general" })
channels[1].disabled = true
unavailable(function() return Virtuous:PostRecruitment() end)
table.remove(channels, 1)
unavailable(function() return Virtuous:PostRecruitment() end)

-- A macro reads the current synced snapshot even if no UI has been opened.
reset()
Virtuous:SelectRecruitment("blue", 2)
assert(#sent == 0)
posted("Blue needs DPS. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 6)
snapshot(nil, "/2 Blue now needs Mages. Tue/Thu 20:00-23:00 ST.")
assert(#sent == 1, "Replacing a synced snapshot must never post in the background")
posted("Blue now needs Mages. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 6)
table.remove(VirtuousAddonDB.officerTools.recruitment.teams, 1)
unavailable(function() return Virtuous:PostRecruitment() end)
assert(Virtuous:RecruitmentPreferences().teamId == "blue", "Removed teams must not silently switch to another team")
snapshot()
VirtuousAddonDB.officerTools.authorized = false
unavailable(function() return Virtuous:PostRecruitment() end)
snapshot()
desktop = false
unavailable(function() return Virtuous:PostRecruitment() end)
desktop, guild = true, false
unavailable(function() return Virtuous:PostRecruitment() end)

-- Character GUIDs isolate saved target and team selection, including relogging.
reset()
Virtuous:SelectRecruitment("blue", 2)
Virtuous:SetRecruitmentDestination({ kind = "chat", chatType = "GUILD" })
local officerPreferences = Virtuous:RecruitmentPreferences()
guid = "Player-1-OtherOfficer"
assert(Virtuous:RecruitmentPreferences() ~= officerPreferences)
assert(Virtuous:RecruitmentPreferences().destination.kind == "general")
Virtuous:SelectRecruitment("red", 1)
posted("Red needs Tanks. Wed/Sun 20:00-23:00 ST.", "CHANNEL", 6)
guid = "Player-1-Officer"
assert(Virtuous:RecruitmentPreferences() == officerPreferences)
assert(Virtuous:RecruitmentMacroText() == "/g Blue needs DPS. Tue/Thu 20:00-23:00 ST.")
posted("Blue needs DPS. Tue/Thu 20:00-23:00 ST.", "GUILD", nil)
Virtuous:SetRecruitmentDestination(destination("chat", "chatType", "OFFICER"))
posted("Blue needs DPS. Tue/Thu 20:00-23:00 ST.", "OFFICER", nil)
Virtuous:SetRecruitmentDestination(destination("chat", "chatType", "SAY"))
posted("Blue needs DPS. Tue/Thu 20:00-23:00 ST.", "SAY", nil)
lockdown = true
unavailable(function() return Virtuous:PostRecruitment() end)
lockdown = false
local modernSender = C_ChatInfo.SendChatMessage
C_ChatInfo.SendChatMessage = nil
assert(posted("Blue needs DPS. Tue/Thu 20:00-23:00 ST.", "SAY", nil).legacy)
C_ChatInfo.SendChatMessage = modernSender

-- The final rendered command, including a changed destination prefix, must fit
-- 255 UTF-8 bytes. Reject malformed content instead of truncating or executing it.
reset()
local utf8Message = string.rep(string.char(195, 169), 126)
snapshot("/2 " .. utf8Message)
Virtuous:SelectRecruitment("blue", 1)
assert(#Virtuous:RecruitmentMacroText() == 255)
posted(utf8Message, "CHANNEL", 6)
channels[1].id = 10
unavailable(function() return Virtuous:RecruitmentMacroText() end)
unavailable(function() return Virtuous:PostRecruitment() end)
channels[1].id = 6
for _, bad in ipairs({ "/2 " .. utf8Message .. "x", "/2 Safe\n/run bad()", "/2 Safe\rInjected", "/2 |bad", "/run bad()", "/2 " }) do
  snapshot(bad)
  unavailable(function() return Virtuous:PostRecruitment() end)
end

-- Creating and reusing a stable character macro must not send chat or modify a
-- similarly named user macro. Account-wide macros are not reusable ownership.
reset()
Virtuous:SelectRecruitment("blue", 1)
local macroIndex, reason = Virtuous:CreateRecruitmentMacro()
assert(macroIndex and macros[macroIndex].name == "VRecruit", tostring(reason))
assert(macros[macroIndex].body == dispatcher and #dispatcher <= 255)
assert(#created == 1 and #sent == 0)
assert(Virtuous:CreateRecruitmentMacro() == macroIndex and #created == 1)
snapshot("/2 Changed recruitment")
channels[1].id = 5
assert(Virtuous:CreateRecruitmentMacro() == macroIndex and #created == 1)
posted("Changed recruitment", "CHANNEL", 5)
assert(macros[macroIndex].body == dispatcher, "Updates should flow through the dispatcher without rewriting the macro")

reset()
characterMacros = 1
macros[121] = { name = "VRecruit", body = "/say My own macro", icon = 1 }
unavailable(function() return Virtuous:CreateRecruitmentMacro() end)
assert(macros[121].body == "/say My own macro" and #created == 0)
reset()
accountMacros = 1
macros[1] = { name = "VRecruit", body = dispatcher, icon = 1 }
local index = Virtuous:CreateRecruitmentMacro()
assert(index ~= 1 and macros[1].body == dispatcher, "An account-wide macro cannot be claimed as the character macro")
if index then assert(index > Constants.MacroConsts.MAX_ACCOUNT_MACROS) end

reset()
characterMacros = Constants.MacroConsts.MAX_CHARACTER_MACROS
for index = 1, characterMacros do macros[120 + index] = { name = "User" .. index, body = "/say user", icon = 1 } end
unavailable(function() return Virtuous:CreateRecruitmentMacro() end)
assert(#created == 0)
reset()
accountMacros = Constants.MacroConsts.MAX_ACCOUNT_MACROS
for index = 1, accountMacros do macros[index] = { name = "Account" .. index, body = "/say user", icon = 1 } end
assert(Virtuous:CreateRecruitmentMacro(), "Full account slots must not hide free character slots")
reset()
combat = true
unavailable(function() return Virtuous:CreateRecruitmentMacro() end)
assert(#created == 0)
combat = false
assert(Virtuous:CreateRecruitmentMacro(), "Creating after combat must recover normally")

-- The managed macro exists without opening a window or clicking a create
-- button. A default team is selected from the authoritative synced snapshot.
reset()
local pendingStatus = Virtuous:RecruitmentMacroStatus()
assert(type(pendingStatus) == "string" and #pendingStatus > 0)
assert(#created == 0 and #sent == 0, "Status reads must not create the initial macro")
local autoIndex, autoReason = Virtuous:MaintainRecruitmentMacro()
assert(autoIndex and macros[autoIndex].name == "VRecruit", tostring(autoReason))
assert(Virtuous:RecruitmentPreferences().teamId == "blue")
assert(macros[autoIndex].body == dispatcher and #created == 1 and #sent == 0)
for _ = 1, 3 do assert(Virtuous:MaintainRecruitmentMacro() == autoIndex) end
assert(#created == 1, "Repeated background refreshes must reuse the character macro")
local readyStatus = Virtuous:RecruitmentMacroStatus()
assert(type(readyStatus) == "string" and readyStatus:find("VRecruit", 1, true))
assert(#created == 1 and #sent == 0, "Reading macro status must have no macro or chat side effects")

-- Selecting a team or destination also maintains the macro automatically.
reset()
assert(Virtuous:SelectRecruitment("red", 1))
assert(#created == 1 and created[1].body == dispatcher)
assert(Virtuous:SetRecruitmentDestination({ kind = "chat", chatType = "GUILD" }))
assert(#created == 1 and #sent == 0)
assert(Virtuous:SelectRecruitment("blue", 2))
snapshot(nil, "/2 The latest synced recruitment text")
assert(Virtuous:MaintainRecruitmentMacro() == created[1].index)
assert(#created == 1 and macros[created[1].index].body == dispatcher)
posted("The latest synced recruitment text", "GUILD", nil)
reset()
assert(Virtuous:SetRecruitmentDestination({ kind = "chat", chatType = "SAY" }))
assert(#created == 1, "Choosing a destination must maintain the macro before any UI opens")

-- CreateMacro may synchronously trigger UPDATE_MACROS before returning. The
-- background maintenance path must not recurse into a second creation.
reset()
local reentries = 0
onMacroCreated = function()
  reentries = reentries + 1
  assert(reentries == 1, "Macro maintenance must guard synchronous update reentry")
  Virtuous:MaintainRecruitmentMacro()
end
assert(Virtuous:MaintainRecruitmentMacro())
assert(reentries == 1 and #created == 1 and #sent == 0)
onMacroCreated = nil
macros[created[1].index], characterMacros = nil, 0
assert(Virtuous:MaintainRecruitmentMacro())
assert(#created == 2, "Deleting the managed macro must allow automatic recreation")
assert(macros[created[2].index].body == dispatcher)
reset()
local realCreateMacro = CreateMacro
CreateMacro = function() error("fixture macro API failure") end
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
assert(not Virtuous:RecruitmentMacroStatus():find("fixture macro API failure", 1, true))
CreateMacro = realCreateMacro
assert(Virtuous:MaintainRecruitmentMacro() and #created == 1,
  "A macro API failure must release the reentry guard so a later event can recover")

-- The dispatcher can wait for General to be joined; creation must not depend
-- on a currently resolved channel number or advertise to another channel.
reset()
channels = { { id = 1, name = "Trade", zoneId = 2 } }
assert(Virtuous:MaintainRecruitmentMacro())
assert(#created == 1 and #sent == 0)
unavailable(function() return Virtuous:PostRecruitment() end)
channels[#channels + 1] = { id = 7, name = "General", zoneId = 1 }
assert(Virtuous:MaintainRecruitmentMacro() == created[1].index and #created == 1)
posted("Blue needs Healers. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 7)

-- Combat postpones creation until the regen event retries it. Capacity and
-- user-name collisions report a reason while preserving all existing macros.
reset()
combat = true
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
local combatStatus = Virtuous:RecruitmentMacroStatus()
assert(type(combatStatus) == "string" and combatStatus:lower():find("combat", 1, true))
assert(#created == 0)
combat = false
assert(Virtuous:MaintainRecruitmentMacro() and #created == 1)
reset()
characterMacros = Constants.MacroConsts.MAX_CHARACTER_MACROS
for index = 1, characterMacros do macros[120 + index] = { name = "User" .. index, body = "/say user", icon = 1 } end
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
local fullStatus = Virtuous:RecruitmentMacroStatus()
assert(type(fullStatus) == "string" and fullStatus:lower():find("full", 1, true))
assert(#created == 0 and macros[121].body == "/say user")
macros[150], characterMacros = nil, characterMacros - 1
assert(Virtuous:MaintainRecruitmentMacro() and #created == 1)
reset()
characterMacros = 1
macros[121] = { name = "VRecruit", body = "/say My own macro", icon = 1 }
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
local conflictStatus = Virtuous:RecruitmentMacroStatus()
assert(type(conflictStatus) == "string" and #conflictStatus > 0)
assert(#created == 0 and macros[121].body == "/say My own macro")

-- Invalid snapshots and missing current authorization never create macros.
-- Losing access also makes a previously created dispatcher stop posting.
for _, deny in ipairs({
  function() snapshot("/run bad()") end,
  function() VirtuousAddonDB.officerTools.authorized = false end,
  function() desktop = false end,
  function() guild = false end,
  function() VirtuousAddonDB.officerTools.recruitment = nil end,
}) do
  reset()
  deny()
  unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
  assert(#created == 0, "Unavailable recruitment must not create an automatic macro")
end
reset()
assert(Virtuous:MaintainRecruitmentMacro())
VirtuousAddonDB.officerTools.authorized = false
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
unavailable(function() return Virtuous:PostRecruitment() end)
assert(#created == 1 and macros[created[1].index].body == dispatcher)

print("Recruitment posting: dynamic General, authorization, UTF-8 bounds, automatic character macro lifecycle and safe ownership passed")
