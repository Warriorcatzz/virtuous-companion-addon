-- Recruitment data belongs to the synced officer snapshot. These tests exercise
-- posting without constructing or opening the recruitment UI.
local guid, guild, desktop, combat, lockdown = "Player-1-Officer", true, true, false, false
local channels, sent, macros, created, edited, deleted = {}, {}, {}, {}, {}, {}
local onMacroCreated, onMacroEdited, onMacroDeleted, sortOnCreate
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
  assert(perCharacter == false, "Recruitment must create one shared General macro")
  assert(icon == 134400, "The shared macro must use the question-mark icon")
  assert(accountMacros < Constants.MacroConsts.MAX_ACCOUNT_MACROS, "No General macro slots remain")
  accountMacros = accountMacros + 1
  local macro = { name = name, icon = icon, body = body }
  macros[accountMacros] = macro
  if sortOnCreate then
    local general = {}
    for index = 1, accountMacros do general[index] = macros[index] end
    table.sort(general, function(a, b) return a.name < b.name end)
    for index, value in ipairs(general) do macros[index] = value end
  end
  local index
  for current = 1, accountMacros do if macros[current] == macro then index = current end end
  created[#created + 1] = { name = name, icon = icon, body = body, perCharacter = perCharacter, index = index }
  if onMacroCreated then onMacroCreated() end
  return index
end
local function owned(macro)
  return macro and macro.name == "VRecruit" and type(macro.body) == "string"
    and macro.body:gsub("[\r\n]+$", "") == dispatcher
end
function EditMacro(index, name, icon, body)
  assert(not combat, "Macro editing must never run during combat lockdown")
  local macro = macros[index]
  assert(index <= Constants.MacroConsts.MAX_ACCOUNT_MACROS and owned(macro), "Only a known shared dispatcher can have its icon repaired")
  assert((name == nil or name == "VRecruit") and icon == 134400 and (body == nil or body == dispatcher))
  macro.name, macro.icon, macro.body = name or macro.name, icon, body or macro.body
  edited[#edited + 1] = { index = index, name = name, icon = icon, body = body }
  if onMacroEdited then onMacroEdited() end
  return index
end
function DeleteMacro(index)
  assert(not combat, "Macro deletion must never run during combat lockdown")
  assert(owned(macros[index]), "User-created or edited macros must never be deleted")
  local verifiedShared = false
  for current = 1, accountMacros do
    if current ~= index and owned(macros[current]) and macros[current].icon == 134400 then verifiedShared = true end
  end
  assert(verifiedShared, "A verified shared macro must exist before deleting any old copy")
  deleted[#deleted + 1] = { index = index, macro = macros[index] }
  local general = index <= Constants.MacroConsts.MAX_ACCOUNT_MACROS
  local finish = general and accountMacros or Constants.MacroConsts.MAX_ACCOUNT_MACROS + characterMacros
  for current = index, finish - 1 do macros[current] = macros[current + 1] end
  macros[finish] = nil
  if general then accountMacros = accountMacros - 1 else characterMacros = characterMacros - 1 end
  if onMacroDeleted then onMacroDeleted() end
end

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
  sent, macros, created, edited, deleted = {}, {}, {}, {}, {}, {}
  onMacroCreated, onMacroEdited, onMacroDeleted, sortOnCreate = nil, nil, nil, false
  accountMacros, characterMacros = 0, 0
  VirtuousAddonDB.recruitmentPreferences = nil
  Virtuous.recruitmentMacroFailure, Virtuous.recruitmentMacroCreating = nil, nil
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

-- General and character macros have independent storage and capacities. Only
-- an exact managed name plus dispatcher body permits repair or migration.
local function managed(icon, body)
  return { name = "VRecruit", icon = icon or 134400, body = body or dispatcher }
end
local function user(name)
  return { name = name or "User", icon = 1, body = "/say My own macro" }
end
local function seed(general, character)
  macros, accountMacros, characterMacros = {}, #general, #character
  for index, macro in ipairs(general) do macros[index] = macro end
  for index, macro in ipairs(character) do macros[120 + index] = macro end
end
local function invariant()
  local count, sharedIndex = 0
  for index = 1, accountMacros do
    if owned(macros[index]) then
      count, sharedIndex = count + 1, index
      assert(macros[index].icon == 134400, "The shared dispatcher must have the question-mark icon")
    end
  end
  assert(count == 1, "Exactly one managed General macro must remain")
  for index = 121, 120 + characterMacros do assert(not owned(macros[index]), "Legacy character copies must be migrated") end
  assert(#sent == 0, "Macro maintenance must never send chat")
  return sharedIndex
end

-- Automatic creation works before the UI is opened, and status is read-only.
reset()
local pendingStatus = Virtuous:RecruitmentMacroStatus()
assert(type(pendingStatus) == "string" and #pendingStatus > 0)
assert(#created == 0 and #edited == 0 and #deleted == 0 and #sent == 0)
local index, reason = Virtuous:MaintainRecruitmentMacro()
assert(index and index == invariant(), tostring(reason))
assert(index <= 120 and created[1].perCharacter == false and created[1].icon == 134400)
assert(Virtuous:RecruitmentPreferences().teamId == "blue")
assert(macros[index].body == dispatcher and #dispatcher <= 255)
for _ = 1, 3 do assert(Virtuous:MaintainRecruitmentMacro() == index) end
assert(#created == 1 and #edited == 0 and #deleted == 0)
assert(Virtuous:RecruitmentMacroStatus() == "VRecruit is ready in /macro (General Macros). Drag it to your action bar.")
assert(#created == 1 and #edited == 0 and #deleted == 0 and #sent == 0)
snapshot("/2 Changed recruitment")
channels[1].id = 5
assert(Virtuous:MaintainRecruitmentMacro() == index and #created == 1)
posted("Changed recruitment", "CHANNEL", 5)
assert(macros[index].body == dispatcher, "New data follows the stable dispatcher without editing its body")

-- Reuse an existing shared dispatcher; trailing newlines are valid ownership.
reset()
seed({ managed(134400, dispatcher .. "\r\n") }, {})
assert(Virtuous:MaintainRecruitmentMacro() == 1)
assert(invariant() == 1 and #created == 0 and #edited == 0 and #deleted == 0)
reset()
seed({ managed(1) }, {})
assert(Virtuous:MaintainRecruitmentMacro() == 1)
assert(invariant() == 1 and #edited == 1 and #created == 0)
for _ = 1, 3 do assert(Virtuous:MaintainRecruitmentMacro() == 1) end
assert(#edited == 1, "Icon repair must be idempotent and avoid UPDATE_MACROS edit loops")
reset()
local renamed = { name = "My renamed macro", icon = 1, body = dispatcher }
seed({ renamed }, {})
assert(Virtuous:MaintainRecruitmentMacro() == 2)
assert(invariant() == 2 and macros[1] == renamed and renamed.icon == 1)

-- Full character slots do not block the shared macro. Full General slots do,
-- and a legacy character macro must survive until migration can succeed.
reset()
local character = {}
for current = 1, 30 do character[current] = user("Character" .. current) end
seed({}, character)
assert(Virtuous:MaintainRecruitmentMacro() == 1)
assert(invariant() == 1 and characterMacros == 30 and #deleted == 0)
reset()
local general = {}
for current = 1, 120 do general[current] = user("Account" .. current) end
local legacy = managed(1)
seed(general, { legacy })
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
assert(Virtuous:RecruitmentMacroStatus():lower():find("full", 1, true))
assert(#created == 0 and #edited == 0 and #deleted == 0 and macros[121] == legacy)
macros[120], accountMacros = nil, 119
assert(Virtuous:MaintainRecruitmentMacro() == 120)
assert(invariant() == 120 and #created == 1 and #deleted == 1 and characterMacros == 0)

-- Create and verify the shared copy before deleting the legacy character copy.
reset()
legacy = managed(1)
local keepCharacter = user("Character keep")
seed({ user("Account keep") }, { legacy, keepCharacter })
assert(Virtuous:MaintainRecruitmentMacro() == 2)
assert(invariant() == 2 and #created == 1 and #deleted == 1)
assert(deleted[1].macro == legacy and deleted[1].index == 121)
assert(macros[121] == keepCharacter and characterMacros == 1)

-- Every redundant owned copy is removed high-to-low so index compaction cannot
-- delete a user macro or accidentally skip a later legacy copy.
reset()
local keepAccountA, keepAccountB = user("Alpha"), user("Omega")
keepCharacter = user("Character keep")
seed({ keepAccountA, managed(1), keepAccountB, managed() }, { managed(1), keepCharacter, managed(1) })
assert(Virtuous:MaintainRecruitmentMacro() == 2)
assert(invariant() == 2 and #created == 0 and #edited == 1 and #deleted == 3)
assert(deleted[1].index == 123 and deleted[2].index == 121 and deleted[3].index == 4)
assert(accountMacros == 3 and macros[1] == keepAccountA and macros[3] == keepAccountB)
assert(characterMacros == 1 and macros[121] == keepCharacter)
assert(Virtuous:MaintainRecruitmentMacro() == 2 and #edited == 1 and #deleted == 3)

-- Capacity does not prevent deduplication when a shared copy already exists.
reset()
general = {}
for current = 1, 120 do general[current] = user("Account" .. current) end
general[60] = managed(1)
seed(general, { managed(1) })
assert(Virtuous:MaintainRecruitmentMacro() == 60)
assert(invariant() == 60 and #created == 0 and accountMacros == 120 and #deleted == 1)

-- A creation failure or failed verification must preserve the only legacy copy.
reset()
legacy = managed(1)
seed({}, { legacy })
local realCreateMacro = CreateMacro
CreateMacro = function() return nil end
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
assert(macros[121] == legacy and #deleted == 0 and accountMacros == 0)
CreateMacro = function() error("fixture macro API failure") end
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
assert(macros[121] == legacy and #deleted == 0)
assert(not Virtuous:RecruitmentMacroStatus():find("fixture macro API failure", 1, true))
CreateMacro = realCreateMacro
assert(Virtuous:MaintainRecruitmentMacro() == 1)
assert(invariant() == 1 and #created == 1 and #deleted == 1)
reset()
legacy = managed(1)
seed({}, { legacy })
onMacroCreated = function()
  macros[created[1].index].body = "/say Changed while CreateMacro was returning"
end
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
assert(macros[121] == legacy and #deleted == 0, "An unverified shared replacement must not remove the legacy macro")
assert(macros[1].body == "/say Changed while CreateMacro was returning")

-- The returned creation index may move when WoW sorts the General macro list.
reset()
keepAccountA, keepAccountB = user("ZZZ"), user("AAA")
keepCharacter = user("Character keep")
seed({ keepAccountA, keepAccountB }, { managed(1), keepCharacter })
sortOnCreate = true
assert(Virtuous:MaintainRecruitmentMacro() == 2)
assert(invariant() == 2 and macros[1] == keepAccountB and macros[3] == keepAccountA)
assert(macros[121] == keepCharacter and #created == 1 and #deleted == 1)

-- A same-name different-body macro anywhere is a conflict, including one that
-- appears after an owned copy. All copies and icons remain untouched.
for _, conflictInCharacter in ipairs({ false, true }) do
  reset()
  local conflict = user("VRecruit")
  local firstOwned, oldCharacter = managed(1), managed(1)
  if conflictInCharacter then seed({ firstOwned }, { oldCharacter, conflict })
  else seed({ firstOwned, conflict }, { oldCharacter }) end
  unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
  assert(#created == 0 and #edited == 0 and #deleted == 0)
  assert(macros[1] == firstOwned and firstOwned.icon == 1 and macros[121] == oldCharacter)
  assert(conflict.body == "/say My own macro" and Virtuous:RecruitmentMacroStatus():find("VRecruit", 1, true))
end

-- Create/Edit/Delete can synchronously reenter through UPDATE_MACROS. The
-- maintenance guard covers the entire repair/migration transaction.
reset()
local createReentries = 0
onMacroCreated = function()
  createReentries = createReentries + 1
  assert(createReentries == 1)
  Virtuous:MaintainRecruitmentMacro()
end
assert(Virtuous:MaintainRecruitmentMacro() == 1)
assert(invariant() == 1 and createReentries == 1 and #created == 1)
onMacroCreated = nil
macros[1], accountMacros = nil, 0
assert(Virtuous:MaintainRecruitmentMacro() == 1 and #created == 2)
assert(invariant() == 1)
reset()
seed({ managed(1) }, { managed(1), managed(1) })
local editReentries, deleteReentries = 0, 0
onMacroEdited = function() editReentries = editReentries + 1; Virtuous:MaintainRecruitmentMacro() end
onMacroDeleted = function() deleteReentries = deleteReentries + 1; Virtuous:MaintainRecruitmentMacro() end
assert(Virtuous:MaintainRecruitmentMacro() == 1)
assert(invariant() == 1 and editReentries == 1 and deleteReentries == 2)
assert(#edited == 1 and #deleted == 2 and #created == 0)

-- Each alt removes its own old character copy on login while reusing the one
-- shared dispatcher. Destination and team preferences remain per character.
guid = "Player-1-AnotherOfficer"
macros[121], characterMacros = managed(1), 1
assert(Virtuous:MaintainRecruitmentMacro() == 1)
assert(invariant() == 1 and #created == 0 and characterMacros == 0)

-- Combat postpones every macro mutation and a later regen retry recovers.
reset()
legacy = managed(1)
seed({ managed(1) }, { legacy })
combat = true
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
assert(#created == 0 and #edited == 0 and #deleted == 0 and macros[121] == legacy)
assert(Virtuous:RecruitmentMacroStatus():lower():find("combat", 1, true))
combat = false
assert(Virtuous:MaintainRecruitmentMacro() == 1)
assert(invariant() == 1 and #edited == 1 and #deleted == 1)
reset()
combat = true
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
assert(#created == 0 and #edited == 0 and #deleted == 0)
combat = false
assert(Virtuous:MaintainRecruitmentMacro() == 1 and invariant() == 1)

-- Selection maintains the shared macro automatically without posting. A
-- temporarily missing General channel affects posting, not macro creation.
reset()
assert(Virtuous:SelectRecruitment("red", 1))
assert(#created == 1 and created[1].perCharacter == false and invariant() == 1)
assert(Virtuous:SetRecruitmentDestination({ kind = "chat", chatType = "GUILD" }))
assert(Virtuous:SelectRecruitment("blue", 2))
snapshot(nil, "/2 The latest synced recruitment text")
assert(Virtuous:MaintainRecruitmentMacro() == 1 and #created == 1 and #edited == 0)
posted("The latest synced recruitment text", "GUILD", nil)
reset()
channels = { { id = 1, name = "Trade", zoneId = 2 } }
assert(Virtuous:MaintainRecruitmentMacro() == 1 and invariant() == 1)
unavailable(function() return Virtuous:PostRecruitment() end)
channels[#channels + 1] = { id = 7, name = "General", zoneId = 1 }
assert(Virtuous:MaintainRecruitmentMacro() == 1 and #created == 1)
posted("Blue needs Healers. Tue/Thu 20:00-23:00 ST.", "CHANNEL", 7)

-- Invalid snapshots or missing authorization never create, edit or migrate a
-- macro. Losing access makes an existing shared dispatcher stop posting.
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
  assert(#created == 0 and #edited == 0 and #deleted == 0 and #sent == 0)
end
reset()
assert(Virtuous:MaintainRecruitmentMacro() == 1)
VirtuousAddonDB.officerTools.authorized = false
unavailable(function() return Virtuous:MaintainRecruitmentMacro() end)
unavailable(function() return Virtuous:PostRecruitment() end)
assert(#created == 1 and macros[1].body == dispatcher and #deleted == 0)

print("Recruitment posting: dynamic General, authorization, UTF-8 bounds, one shared question-mark macro, safe migration, reentry and independent scope capacities passed")
