local _, Virtuous = ...

function Virtuous:CanViewRecruitment()
  if self.IsGuildMember and not self:IsGuildMember() then return false end
  if self.HasDesktopData and not self:HasDesktopData() then return false end
  return type(VirtuousAddonDB.officerTools) == "table" and VirtuousAddonDB.officerTools.authorized == true
end

function Virtuous:RecruitmentTeams()
  if not self:CanViewRecruitment() then return {}, "Officer access is required." end
  local snapshot = VirtuousAddonDB.officerTools.recruitment
  if type(snapshot) ~= "table" then
    return {}, "Let your Companion sync, then /reload to load recruitment text."
  end
  local teams = {}
  for _, team in ipairs(type(snapshot.teams) == "table" and snapshot.teams or {}) do
    if type(team) == "table" and type(team.id) == "string" and type(team.name) == "string" then
      local macros, invalid = {}, false
      for _, text in ipairs(type(team.macros) == "table" and team.macros or {}) do
        -- Only accept the server's plain numeric-channel macro format. Never
        -- execute synced text as a macro or Lua; the posting path sends text.
        if type(text) ~= "string" or #text > 255 or not text:match("^/%d+ %S") or text:find("[%c|]") then
          invalid = true
          break
        end
        macros[#macros + 1] = text
      end
      teams[#teams + 1] = {
        id = team.id, name = team.name, macros = invalid and {} or macros,
        unavailableReason = invalid and "The synced macro is invalid. Sync again, then /reload."
          or (type(team.unavailableReason) == "string" and team.unavailableReason or nil),
      }
    end
  end
  return teams, type(snapshot.unavailableReason) == "string" and snapshot.unavailableReason or nil
end

local MACRO_NAME = "VRecruit"
local MACRO_BODY = "/run if Virtuous then Virtuous:PostRecruitment() end"
local CHAT_TARGETS = {
  { kind = "chat", chatType = "GUILD", command = "/g", label = "Guild" },
  { kind = "chat", chatType = "OFFICER", command = "/o", label = "Officer" },
  { kind = "chat", chatType = "SAY", command = "/s", label = "Say" },
}

-- These are character UI preferences, never recruitment records or permissions.
function Virtuous:RecruitmentPreferences()
  local guid = UnitGUID and UnitGUID("player")
  if not guid then return nil end
  if type(VirtuousAddonDB.recruitmentPreferences) ~= "table" then VirtuousAddonDB.recruitmentPreferences = {} end
  local preferences = VirtuousAddonDB.recruitmentPreferences[guid]
  if type(preferences) ~= "table" then
    preferences = { destination = { kind = "general" }, macroIndex = 1 }
    VirtuousAddonDB.recruitmentPreferences[guid] = preferences
  end
  if type(preferences.destination) ~= "table" then preferences.destination = { kind = "general" } end
  return preferences
end

local function sameDestination(a, b)
  if not a or not b or a.kind ~= b.kind then return false end
  if a.kind == "general" then return true end
  if a.kind == "zone" then return a.zoneId == b.zoneId end
  if a.kind == "channel" then return type(a.name) == "string" and type(b.name) == "string" and a.name:lower() == b.name:lower() end
  return a.kind == "chat" and a.chatType == b.chatType
end

function Virtuous:RecruitmentDestinations()
  local channels = GetChannelList and { GetChannelList() } or {}
  local generalId = C_ChatInfo and C_ChatInfo.GetGeneralChannelLocalID and C_ChatInfo.GetGeneralChannelLocalID()
  local generalZoneId = C_ChatInfo and C_ChatInfo.GetGeneralChannelID and C_ChatInfo.GetGeneralChannelID()
  local general = { kind = "general", label = "General (not joined)" }
  local result = { general }
  for index = 1, #channels, 3 do
    local id, name, disabled = channels[index], channels[index + 1], channels[index + 2]
    if type(id) == "number" and id > 0 and type(name) == "string" and not name:find("[%c|]") and not disabled then
      local getInfo = C_ChatInfo and C_ChatInfo.GetChannelInfoFromIdentifier
      local info = getInfo and (getInfo(tostring(id)) or getInfo(name))
      local zoneId = info and tonumber(info.zoneChannelID)
      local isGeneral = id == generalId or (generalZoneId and zoneId == generalZoneId)
      -- Older clients lack the native General getter. Exact English-name
      -- fallback is conservative; never assume that General is channel 1.
      if not generalId and not generalZoneId and name:lower() == "general" then isGeneral = true end
      if isGeneral then
        general.id, general.label = id, string.format("General (%d. %s)", id, name)
      else
        result[#result + 1] = { kind = zoneId and zoneId > 0 and "zone" or "channel", zoneId = zoneId,
          name = name, id = id, label = string.format("%d. %s", id, name) }
      end
    end
  end
  for _, target in ipairs(CHAT_TARGETS) do result[#result + 1] = target end
  return result
end

function Virtuous:RecruitmentDestination()
  local preferences = self:RecruitmentPreferences()
  local saved = preferences and preferences.destination or { kind = "general" }
  for _, target in ipairs(self:RecruitmentDestinations()) do if sameDestination(target, saved) then return target end end
  return { kind = saved.kind, label = (type(saved.name) == "string" and saved.name or "Selected channel") .. " (not joined)" }
end

function Virtuous:SetRecruitmentDestination(destination)
  if not self:CanViewRecruitment() then return false, "Officer access is required." end
  local preferences = self:RecruitmentPreferences()
  if not preferences then return false, "Wait for your character to finish logging in." end
  for _, target in ipairs(self:RecruitmentDestinations()) do
    if sameDestination(target, destination) then
      preferences.destination = { kind = target.kind, zoneId = target.zoneId, name = target.name, chatType = target.chatType }
      if self.MaintainRecruitmentMacro then self:MaintainRecruitmentMacro() end
      return true
    end
  end
  return false, "Join that channel before selecting it."
end

function Virtuous:SelectRecruitment(teamId, macroIndex)
  if not self:CanViewRecruitment() then return false, "Officer access is required." end
  local preferences = self:RecruitmentPreferences()
  if not preferences then return false, "Wait for your character to finish logging in." end
  for _, team in ipairs(self:RecruitmentTeams()) do
    if team.id == teamId then
      preferences.teamId, preferences.macroIndex = teamId, math.max(1, math.floor(tonumber(macroIndex) or 1))
      if self.MaintainRecruitmentMacro then self:MaintainRecruitmentMacro() end
      return true
    end
  end
  return false, "That team is no longer available. Choose a team in Recruitment."
end

local function selectedRecruitmentMessage(self, teamId, macroIndex)
  local teams, unavailable = self:RecruitmentTeams()
  local preferences = self:RecruitmentPreferences()
  if not preferences then return "", "Wait for your character to finish logging in." end
  -- The initial choice can use the first authoritative team. A removed saved
  -- team must never silently become another team's advertisement.
  if not preferences.teamId and teams[1] then preferences.teamId, preferences.macroIndex = teams[1].id, 1 end
  teamId, macroIndex = teamId or preferences.teamId, macroIndex or preferences.macroIndex or 1
  local team
  for _, row in ipairs(teams) do if row.id == teamId then team = row; break end end
  if not team then return "", unavailable or "Choose an active team in Recruitment." end
  local source = team.macros[macroIndex]
  if not source then return "", team.unavailableReason or "Choose an available recruitment message." end
  return source
end

function Virtuous:RecruitmentMacroText(teamId, macroIndex)
  local source, reason = selectedRecruitmentMessage(self, teamId, macroIndex)
  if source == "" then return "", reason end
  local target = self:RecruitmentDestination()
  if not target.command and not target.id then return "", "Join the selected chat channel before posting." end
  local message = source:match("^/%d+ (.+)$")
  local text = (target.command or ("/" .. target.id)) .. " " .. message
  if #text > 255 then return "", "This message exceeds 255 bytes for this destination. Choose another destination or shorten the recruitment text on the website." end
  return text, nil, target, message
end

-- Only called by the player's macro press. Sync, channel and UI refreshes never
-- send chat. Resolve channel identity and authorization again on every press.
function Virtuous:PostRecruitment()
  local text, reason, target, message = self:RecruitmentMacroText()
  if text == "" then
    if self.Notify then self:Notify(reason) end
    return false, reason
  end
  if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
    reason = "Recruitment posting is unavailable while WoW restricts chat. Try again outside the encounter."
    if self.Notify then self:Notify(reason) end
    return false, reason
  end
  local send = C_ChatInfo and C_ChatInfo.SendChatMessage or SendChatMessage
  if not send then return false, "Chat is unavailable on this client." end
  local ok = pcall(send, message, target.chatType or "CHANNEL", nil, target.id)
  if not ok then
    reason = "WoW could not post recruitment. Try again outside the encounter."
    if self.Notify then self:Notify(reason) end
    return false, reason
  end
  return true
end

function Virtuous:RecruitmentMacroIndex()
  if not GetNumMacros or not GetMacroInfo then return nil, "WoW macros are unavailable." end
  local account, character = GetNumMacros()
  local constants = Constants and Constants.MacroConsts or {}
  local accountLimit = constants.MAX_ACCOUNT_MACROS or MAX_ACCOUNT_MACROS or 120
  for index = 1, accountLimit + character do
    if index <= account or index > accountLimit then
      local name, _, body = GetMacroInfo(index)
      if name == MACRO_NAME then
        if index > accountLimit and type(body) == "string" and body:gsub("[\r\n]+$", "") == MACRO_BODY then return index end
        return nil, "A different macro is already named VRecruit. Rename it before creating this macro."
      end
    end
  end
end

function Virtuous:CreateRecruitmentMacro()
  if not self:CanViewRecruitment() then return nil, "Officer access is required." end
  if InCombatLockdown and InCombatLockdown() then return nil, "VRecruit will be created automatically after combat." end
  -- The dispatcher can already exist when its destination is not joined.
  -- Recheck the live channel and full message limit only when it is pressed.
  local text, reason = selectedRecruitmentMessage(self)
  if text == "" then return nil, reason end
  local index, conflict = self:RecruitmentMacroIndex()
  if index or conflict then return index, conflict end
  if not CreateMacro or not GetNumMacros then return nil, "WoW macros are unavailable." end
  local _, character = GetNumMacros()
  local constants = Constants and Constants.MacroConsts or {}
  local limit = constants.MAX_CHARACTER_MACROS or MAX_CHARACTER_MACROS or 30
  if character >= limit then return nil, "Your character macro slots are full. Free a slot in /macro first." end
  index = CreateMacro(MACRO_NAME, "Interface\\Icons\\INV_Misc_Note_01", MACRO_BODY, true)
  if not index or index == 0 then return nil, "WoW could not create the recruitment macro." end
  return index
end

function Virtuous:MaintainRecruitmentMacro()
  -- CreateMacro can synchronously fire UPDATE_MACROS, which refreshes this
  -- same lifecycle. Never recurse, duplicate macros or leave the guard set.
  if self.recruitmentMacroCreating then return nil end
  self.recruitmentMacroCreating = true
  local ok, index, reason = pcall(self.CreateRecruitmentMacro, self)
  self.recruitmentMacroCreating = nil
  if not ok then index, reason = nil, "WoW could not create VRecruit. It will retry when your macros update." end
  self.recruitmentMacroFailure = reason
  return index, reason
end

function Virtuous:RecruitmentMacroStatus()
  if not self:CanViewRecruitment() then return "Officer access is required." end
  local source, reason = selectedRecruitmentMessage(self)
  if source == "" then return reason end
  local index, conflict = self:RecruitmentMacroIndex()
  if index then
    local text, unavailable = self:RecruitmentMacroText()
    if text == "" then return unavailable end
    return "VRecruit is ready in /macro (character-specific). Drag it to your action bar."
  end
  if conflict then return conflict end
  if InCombatLockdown and InCombatLockdown() then return "VRecruit will be created automatically after combat." end
  return self.recruitmentMacroFailure or "VRecruit will appear automatically in /macro (character-specific)."
end
