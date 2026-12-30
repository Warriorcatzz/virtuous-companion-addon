local addonName, Virtuous = ...
_G.Virtuous = Virtuous

local PROTOCOL = 1
local MAX_OUTBOX = 100

local function realmKey(value)
  return tostring(value or ""):lower():gsub("[%s%-]", "")
end

-- SavedVariables are account-wide; access always follows the character that
-- is actually logged in, never a linked main or a cached desktop permission.
function Virtuous:IsGuildMember()
  if IsInGuild and not IsInGuild() then return false end
  local name = GetGuildInfo and GetGuildInfo("player")
  if not name or name == "" then
    -- Forever can populate the current guild club before legacy unit info.
    local clubId = C_Club and C_Club.GetGuildClubId and C_Club.GetGuildClubId()
    local info = clubId and C_Club.GetClubInfo and C_Club.GetClubInfo(clubId)
    name = info and info.name
  end
  return type(name) == "string" and name:lower() == "virtuous"
end

function Virtuous:GuildScope()
  if not self:IsGuildMember() then return nil end
  local clubId = C_Club and C_Club.GetGuildClubId and C_Club.GetGuildClubId()
  if clubId then return "virtuous@club-" .. tostring(clubId) end
  local guildRealm
  if GetGuildInfo then local _, _, _, realm = GetGuildInfo("player"); guildRealm = realm end
  local realm = guildRealm and guildRealm ~= "" and guildRealm or (GetRealmName and GetRealmName())
  if not realm or realm == "" then realm = GetNormalizedRealmName and GetNormalizedRealmName() end
  if realm and realm ~= "" then return "virtuous@" .. realmKey(realm) end
  -- Missing display realm data must not disable a known guild character.
  -- Player GUIDs retain the server identity even when the realm APIs are blank.
  local guid = UnitGUID and UnitGUID("player")
  local serverId = guid and guid:match("^Player%-(%d+)%-")
  if serverId then return "virtuous@server-" .. serverId end
  return nil
end

function Virtuous:GuildIdentity()
  if not self:IsGuildMember() then return nil end
  local identity = { realms = {} }
  local clubId = C_Club and C_Club.GetGuildClubId and C_Club.GetGuildClubId()
  if clubId then identity.club = tostring(clubId) end
  local guid = UnitGUID and UnitGUID("player")
  identity.server = guid and guid:match("^Player%-(%d+)%-")
  local function addRealm(value)
    local name = realmKey(value)
    if name ~= "" then identity.realms[name] = true end
  end
  if GetGuildInfo then local _, _, _, realm = GetGuildInfo("player"); addRealm(realm) end
  addRealm(GetRealmName and GetRealmName())
  addRealm(GetNormalizedRealmName and GetNormalizedRealmName())
  return identity
end

local function cachedGuildIdentity(scope, remembered)
  if type(scope) ~= "string" then return nil end
  local identity = { realms = {} }
  if type(remembered) == "table" then
    if type(remembered.club) == "string" then identity.club = remembered.club end
    if type(remembered.server) == "string" then identity.server = remembered.server end
    if type(remembered.realms) == "table" then
      for realm, known in pairs(remembered.realms) do if type(realm) == "string" and known then identity.realms[realm] = true end end
    end
  end
  local club, server = scope:match("^virtuous@club%-(.+)$"), scope:match("^virtuous@server%-(%d+)$")
  if club then
    if identity.club and identity.club ~= club then return nil end
    identity.club = club
  elseif server then
    if identity.server and identity.server ~= server then return nil end
    identity.server = server
  else
    local realm = scope:match("^virtuous@(.+)$")
    if not realm then return nil end
    identity.realms[realm] = true
  end
  return identity
end

local function sameGuildIdentity(saved, current)
  if not saved or not current then return false end
  -- Live identifiers may arrive late or disappear briefly. They may never
  -- bridge two known servers or two different guild clubs.
  if saved.club and current.club and saved.club ~= current.club then return false end
  if saved.server and current.server and saved.server ~= current.server then return false end
  if saved.club and saved.club == current.club then return true end
  if saved.server and saved.server == current.server then return true end
  for realm in pairs(saved.realms) do if current.realms[realm] then return true end end
  return false
end

function Virtuous:DesktopGuildScopeMatches()
  return self:GuildScopeMatches(VirtuousAddonDB.desktopGuildScope, VirtuousAddonDB.desktopGuildIdentity)
end

function Virtuous:GuildScopeMatches(scope, identity)
  local current = self:GuildIdentity()
  return current ~= nil and sameGuildIdentity(cachedGuildIdentity(scope, identity), current)
end

function Virtuous:HasProfessionDirectory()
  if self:HasDesktopData() and self:GuildScopeMatches(VirtuousAddonDB.professionDirectoryGuildScope, VirtuousAddonDB.professionDirectoryGuildIdentity) then return true end
  return self.HasSharedProfessionDirectory and self:HasSharedProfessionDirectory() or false
end

function Virtuous:RebindDesktopGuildScope()
  if not VirtuousAddonDB.lastSyncAt then return end
  local current, scope = self:GuildIdentity(), self:GuildScope()
  if not current or not scope then return end
  local oldScope = VirtuousAddonDB.desktopGuildScope
  local saved = oldScope and cachedGuildIdentity(oldScope, VirtuousAddonDB.desktopGuildIdentity)
  -- The pre-sharing cache has no scope; migrate it only on a live guild member.
  if oldScope and not sameGuildIdentity(saved, current) then return end
  if saved then
    current.club, current.server = current.club or saved.club, current.server or saved.server
    for realm in pairs(saved.realms) do current.realms[realm] = true end
  end
  VirtuousAddonDB.desktopGuildScope = scope
  -- This metadata is private and is not included in the guild-sharing schema.
  VirtuousAddonDB.desktopGuildIdentity = current
end

function Virtuous:HasDesktopData()
  return VirtuousAddonDB.lastSyncAt ~= nil and self:DesktopGuildScopeMatches()
end

local function now()
  return time and time() or 0
end

local function trimmed(value)
  return strtrim(tostring(value or ""))
end

local function playerIdentity()
  local name, realm = UnitName("player")
  if GetNormalizedRealmName then realm = GetNormalizedRealmName() or realm end
  return {
    guid = UnitGUID("player"),
    name = name,
    realm = realm or "",
    faction = UnitFactionGroup and UnitFactionGroup("player") or nil,
  }
end

local function makeId()
  VirtuousAddonDB.sequence = (VirtuousAddonDB.sequence or 0) + 1
  local guid = (UnitGUID("player") or "unknown"):gsub("[^%w%-]", "")
  return table.concat({ guid, tostring(now()), tostring(VirtuousAddonDB.sequence) }, ":")
end

function Virtuous:InitializeDatabase()
  if type(VirtuousAddonDB) ~= "table" then VirtuousAddonDB = {} end
  VirtuousAddonDB.protocol = PROTOCOL
  VirtuousAddonDB.outbox = type(VirtuousAddonDB.outbox) == "table" and VirtuousAddonDB.outbox or {}
  VirtuousAddonDB.tickets = type(VirtuousAddonDB.tickets) == "table" and VirtuousAddonDB.tickets or {}
  VirtuousAddonDB.raids = type(VirtuousAddonDB.raids) == "table" and VirtuousAddonDB.raids or {}
  VirtuousAddonDB.characters = type(VirtuousAddonDB.characters) == "table" and VirtuousAddonDB.characters or {}
  VirtuousAddonDB.discordRoster = type(VirtuousAddonDB.discordRoster) == "table" and VirtuousAddonDB.discordRoster or {}
  VirtuousAddonDB.professionDirectory = type(VirtuousAddonDB.professionDirectory) == "table" and VirtuousAddonDB.professionDirectory or {}
  VirtuousAddonDB.professionScans = type(VirtuousAddonDB.professionScans) == "table" and VirtuousAddonDB.professionScans or {}
  VirtuousAddonDB.officerTools = type(VirtuousAddonDB.officerTools) == "table" and VirtuousAddonDB.officerTools or { authorized = false, entries = {} }
  VirtuousAddonDB.notices = type(VirtuousAddonDB.notices) == "table" and VirtuousAddonDB.notices or {}
  VirtuousAddonDB.sequence = tonumber(VirtuousAddonDB.sequence) or 0
  VirtuousAddonDB.character = playerIdentity()
  if self.InitializeProfessions then self:InitializeProfessions() end
end

function Virtuous:CurrentCharacter()
  if not self:IsGuildMember() then return nil end
  local player = UnitName("player")
  if not player then return nil end
  for _, character in ipairs(VirtuousAddonDB.characters or {}) do
    if tostring(character.wowName or character.name or ""):lower() == tostring(player):lower() then return character end
  end
  return nil
end

function Virtuous:QueueEvent(eventType, payload)
  if not self:IsGuildMember() then return false, "Virtuous Companion is only available on characters in the Virtuous guild." end
  if not self:HasDesktopData() and not (self.CanRelayEvent and self:CanRelayEvent(eventType)) then return false, "Connect your own desktop Companion to submit tickets or signup changes. Guild-shared information is read-only." end
  if #VirtuousAddonDB.outbox >= MAX_OUTBOX then return false, "The local queue is full. Use /reload so Virtuous Companion can upload it, then reload again after sync." end
  local event = {
    id = makeId(),
    type = eventType,
    createdAt = now(),
    character = playerIdentity(),
    payload = payload,
    sequence = VirtuousAddonDB.sequence,
    guildScope = self:GuildScope(),
    guildIdentity = self:GuildIdentity(),
  }
  table.insert(VirtuousAddonDB.outbox, event)
  VirtuousAddonDB.lastQueuedAt = now()
  self:Notify("Action queued.")
  if self.Refresh then self:Refresh() end
  return true, event.id
end

function Virtuous:QueueMaterialTicket(materials, purpose, bis, notes)
  materials, purpose, bis, notes = trimmed(materials), trimmed(purpose), trimmed(bis), trimmed(notes)
  if materials == "" then return false, "List the items and quantities you need." end
  if purpose == "" then return false, "Tell the guild bank what the materials are for." end
  if #materials > 1000 or #purpose > 1000 or #bis > 1000 or #notes > 1000 then return false, "Each field must be 1,000 characters or fewer." end
  local character = self:CurrentCharacter()
  if not character and not (self.CanRelayEvent and self:CanRelayEvent("ticket.material.create")) then return false, "Synchronise once and link this character on virtuous.dk first." end
  return self:QueueEvent("ticket.material.create", {
    characterId = character and character.id or nil,
    materials = materials,
    purpose = purpose,
    bis = bis,
    notes = notes,
  })
end

function Virtuous:QueueAbsenceTicket(firstDate, lastDate, reason)
  firstDate, lastDate, reason = trimmed(firstDate), trimmed(lastDate), trimmed(reason)
  if not firstDate:match("^%d%d%d%d%-%d%d%-%d%d$") or not lastDate:match("^%d%d%d%d%-%d%d%-%d%d$") then return false, "Use YYYY-MM-DD for both dates." end
  if lastDate < firstDate then return false, "The end date must be on or after the start date." end
  if reason == "" then return false, "Add a reason for the absence." end
  if #reason > 1000 then return false, "The reason must be 1,000 characters or fewer." end
  return self:QueueEvent("ticket.absence.create", { firstDate = firstDate, lastDate = lastDate, reason = reason })
end

function Virtuous:QueueTicketReply(ticket, message)
  message = trimmed(message)
  if type(ticket) ~= "table" or not ticket.id or (ticket.kind ~= "material" and ticket.kind ~= "absence") then return false, "That ticket is not available." end
  if message == "" then return false, "Write a reply first." end
  if #message > 1000 then return false, "The reply must be 1,000 characters or fewer." end
  return self:QueueEvent("ticket.reply", { ticketKind = ticket.kind, ticketId = tostring(ticket.id), message = message })
end

function Virtuous:QueueRaidSignup(raid, action)
  if type(raid) ~= "table" or not raid.id then return false, "That raid is not available." end
  if self.CanViewRaid and not self:CanViewRaid(raid) then return false, "That raid is not available for your teams." end
  if raid.guildShared and not (self.CanRelayEvent and self:CanRelayEvent("raid.signup")) then return false, "This is a guild-shared raid overview. Connect your own desktop Companion to sign up." end
  for _, event in ipairs(VirtuousAddonDB.outbox or {}) do
    if type(event) == "table" and event.type == "raid.signup" and event.payload and tostring(event.payload.eventId) == tostring(raid.id) then
      return false, "A signup change for this raid is already waiting to synchronise."
    end
  end
  if action == "withdraw" then return self:QueueEvent("raid.signup", { eventId = raid.id, action = "withdraw" }) end
  if not raid.signupCharacterId and not raid.guildShared then return false, "No Main character is assigned to this raid team in the database." end
  return self:QueueEvent("raid.signup", {
    eventId = raid.id,
    action = "signup",
    characterId = raid.signupCharacterId,
    -- Retain the A1 field for older relay witnesses. The server resolves the
    -- current Main and its specialization from the website profile.
    raidRole = "",
  })
end

function Virtuous:Notify(message)
  local prefix = "|cffa873ffVirtuous Companion:|r "
  if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(prefix .. tostring(message)) end
end

function Virtuous:PendingCount()
  if not self:IsGuildMember() then return 0 end
  return VirtuousAddonDB and #VirtuousAddonDB.outbox or 0
end

function Virtuous:UpdateGuildAccess(rosterChanged)
  if not VirtuousAddonDB then return end
  local scope = self:GuildScope()
  if not scope then
    VirtuousAddonDB.guildShared = nil
    -- Guild APIs can be unavailable during login, and SavedVariables are
    -- shared with non-guild alts. Keep profession observations on disk;
    -- guildStore gates access and validates their guild identity and build.
    VirtuousAddonDB.relay, VirtuousAddonDB.relayOutbox, VirtuousAddonDB.relayReceipts = nil, nil, nil
    VirtuousAddonDB.actionRelayAssignments = nil
    VirtuousAddonDB.actionRelayCompleted = nil
  end
  if self.activeGuildScope ~= scope then
    if self.ResetGuildSharing then self:ResetGuildSharing() end
    if self.ResetProfessionSharing then self:ResetProfessionSharing() end
    if self.ResetActionRelay then self:ResetActionRelay() end
    if VirtuousAddonDB.relay and VirtuousAddonDB.relay.scope ~= scope then
      if scope and self:GuildScopeMatches(VirtuousAddonDB.relay.scope, VirtuousAddonDB.relay.guildIdentity) then
        VirtuousAddonDB.relay.scope, VirtuousAddonDB.relay.guildIdentity = scope, self:GuildIdentity()
      else
        VirtuousAddonDB.relay, VirtuousAddonDB.relayOutbox, VirtuousAddonDB.relayReceipts = nil, nil, nil
        VirtuousAddonDB.actionRelayAssignments = nil
        VirtuousAddonDB.actionRelayCompleted = nil
      end
    end
    -- Raid snapshots follow the active guild scope.
    if VirtuousAddonDB.guildShared and VirtuousAddonDB.guildShared.scope ~= scope then VirtuousAddonDB.guildShared = nil end
    self.activeGuildScope = scope
  end
  if self:IsGuildMember() then
    self:RebindDesktopGuildScope()
    if self.ConsumeDesktopInbox then self:ConsumeDesktopInbox() end
    if self.MaintainRecruitmentMacro then self:MaintainRecruitmentMacro() end
    if self:HasDesktopData() and self.RecordDesktopGuildData
      and (not VirtuousAddonDB.desktopPublic or VirtuousAddonDB.desktopPublic.scope ~= scope) then self:RecordDesktopGuildData() end
    if self.RebuildDiscordRoster then self:RebuildDiscordRoster() end
    if self.CreateWindow then self:CreateWindow() end
    if self.StartGuildSharing then self:StartGuildSharing() end
    if rosterChanged and self.ProfessionSharingRosterChanged then self:ProfessionSharingRosterChanged() end
    if self.StartProfessionSharing then self:StartProfessionSharing() end
    if self.StartActionRelay then self:StartActionRelay() end
  end
  if self.Refresh then self:Refresh() end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("GUILD_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_GUILD_UPDATE")
events:RegisterEvent("CHANNEL_UI_UPDATE")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("UPDATE_MACROS")
events:SetScript("OnEvent", function(_, event, arg)
  if event == "ADDON_LOADED" and arg == addonName then
    Virtuous:InitializeDatabase()
  elseif event == "ADDON_LOADED" and arg == "Blizzard_Communities" and VirtuousAddonDB then
    if Virtuous.CreateWindow then Virtuous:CreateWindow() end
  elseif event == "PLAYER_LOGIN" then
    VirtuousAddonDB.character = playerIdentity()
    Virtuous:UpdateGuildAccess()
  elseif event == "PLAYER_ENTERING_WORLD" or event == "GUILD_ROSTER_UPDATE" or event == "PLAYER_GUILD_UPDATE" then
    Virtuous:UpdateGuildAccess(event == "GUILD_ROSTER_UPDATE")
  elseif (event == "CHANNEL_UI_UPDATE" or event == "PLAYER_REGEN_ENABLED" or event == "UPDATE_MACROS") and VirtuousAddonDB then
    if Virtuous.MaintainRecruitmentMacro then Virtuous:MaintainRecruitmentMacro() end
    if Virtuous.Refresh then Virtuous:Refresh() end
  end
end)
