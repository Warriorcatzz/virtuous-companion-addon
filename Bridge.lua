local _, Virtuous = ...

local function asSet(values)
  local result = {}
  if type(values) == "table" then
    for _, value in pairs(values) do result[tostring(value)] = true end
  end
  return result
end

function Virtuous:ConsumeDesktopInbox()
  if not self:IsGuildMember() then return end
  if type(VirtuousDesktopInbox) ~= "table" or VirtuousDesktopInbox.protocol ~= 1 then return end
  if VirtuousDesktopInbox.generatedAt ~= nil and VirtuousAddonDB.lastSyncAt == VirtuousDesktopInbox.generatedAt then
    VirtuousDesktopInbox = nil
    return
  end
  local acknowledged = asSet(VirtuousDesktopInbox.acknowledgedEventIds)
  local remaining = {}
  for _, event in ipairs(VirtuousAddonDB.outbox) do
    if type(event) == "table" and not acknowledged[tostring(event.id)] then table.insert(remaining, event) end
  end
  VirtuousAddonDB.outbox = remaining
  if type(VirtuousDesktopInbox.tickets) == "table" then VirtuousAddonDB.tickets = VirtuousDesktopInbox.tickets end
  if type(VirtuousDesktopInbox.raids) == "table" then VirtuousAddonDB.raids = VirtuousDesktopInbox.raids end
  -- Public raid eligibility has its own original server revision. Never turn
  -- an older desktop's missing field into guild-wide raid access.
  VirtuousAddonDB.guildRaids = type(VirtuousDesktopInbox.guildRaids) == "table" and VirtuousDesktopInbox.guildRaids or nil
  VirtuousAddonDB.raidAccess = type(VirtuousDesktopInbox.raidAccess) == "table" and VirtuousDesktopInbox.raidAccess or nil
  if type(VirtuousDesktopInbox.characters) == "table" then VirtuousAddonDB.characters = VirtuousDesktopInbox.characters end
  if type(VirtuousDesktopInbox.professionDirectory) == "table" then
    VirtuousAddonDB.professionDirectory = VirtuousDesktopInbox.professionDirectory
    VirtuousAddonDB.professionCatalogue = type(VirtuousDesktopInbox.professionCatalogue) == "table" and VirtuousDesktopInbox.professionCatalogue or nil
    VirtuousAddonDB.professionDirectorySyncedAt = VirtuousDesktopInbox.generatedAt
    VirtuousAddonDB.professionDirectoryGuildScope = self:GuildScope()
    VirtuousAddonDB.professionDirectoryGuildIdentity = self.GuildIdentity and self:GuildIdentity() or nil
    if self.ProfessionSharingChanged then self:ProfessionSharingChanged() end
  end
  -- Replace the whole directory, including an empty snapshot, to clear old links.
  VirtuousAddonDB.discordRoster = type(VirtuousDesktopInbox.discordRoster) == "table" and VirtuousDesktopInbox.discordRoster or {}
  if self.RebuildDiscordRoster then self:RebuildDiscordRoster() end
  VirtuousAddonDB.officerTools = type(VirtuousDesktopInbox.officerTools) == "table" and VirtuousDesktopInbox.officerTools or { authorized = false, entries = {} }
  if VirtuousDesktopInbox.cursor ~= nil then VirtuousAddonDB.cursor = VirtuousDesktopInbox.cursor end
  VirtuousAddonDB.lastSyncAt = VirtuousDesktopInbox.generatedAt
  VirtuousAddonDB.desktopGuildScope = self:GuildScope()
  VirtuousAddonDB.desktopGuildIdentity = self.GuildIdentity and self:GuildIdentity() or nil
  -- This lease authorizes offering a background bridge, never officer tools.
  VirtuousAddonDB.relay = nil
  local relay = VirtuousDesktopInbox.relay
  if type(relay) == "table" and relay.protocol == 1 and relay.supported == true and type(relay.expiresAt) == "number"
    and relay.expiresAt > time() and relay.expiresAt <= time() + 86400 + 300 then
    VirtuousAddonDB.relay = { protocol = 1, supported = true, expiresAt = relay.expiresAt, scope = self:GuildScope(), guildIdentity = self:GuildIdentity() }
  end
  if type(VirtuousDesktopInbox.relayReceipts) == "table" then VirtuousAddonDB.relayReceipts = VirtuousDesktopInbox.relayReceipts end
  if self.ActionRelayInboxChanged then self:ActionRelayInboxChanged() end
  if self.RecordDesktopGuildData then self:RecordDesktopGuildData() end
  VirtuousAddonDB.notices = type(VirtuousDesktopInbox.notices) == "table" and VirtuousDesktopInbox.notices or {}
  VirtuousDesktopInbox = nil
  if self.MaintainRecruitmentMacro then self:MaintainRecruitmentMacro() end
  self:Notify(string.format("Sync imported: %d ticket(s), %d raid(s), %d action(s) still pending.", #VirtuousAddonDB.tickets, #VirtuousAddonDB.raids, #VirtuousAddonDB.outbox))
  for index, notice in ipairs(VirtuousAddonDB.notices) do
    if index > 3 then break end
    self:Notify("Sync notice: " .. tostring(notice))
  end
end

function Virtuous:SyncSummary()
  if not self:IsGuildMember() then return "Only available to Virtuous guild characters" end
  if not self:HasDesktopData() then
    local shared = self.GetGuildSharedData and self:GetGuildSharedData()
    if shared then return "Guild information available" end
    return "Waiting for guild information"
  end
  local last = VirtuousAddonDB.lastSyncAt or "Never"
  return string.format("Last helper sync: %s", tostring(last))
end
