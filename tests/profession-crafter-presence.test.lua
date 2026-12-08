-- Presence uses the live guild roster; alternate characters use explicit
-- server ownership links, never an equal Discord display name.
local epoch, tick = os.time(), 0
local members = {
  { name = "Alice Player", guid = "Player-6941-0000A11C", online = true },
  { name = "Crafter Full", guid = "Player-6941-0000CAFE", online = false },
  { name = "Zulu Alt", guid = "Player-6941-00000001", online = true },
  { name = "Able Alt", guid = "Player-6941-00000002", online = true },
  { name = "Other Owner", guid = "Player-6941-00000003", online = true },
}
local env = setmetatable({}, { __index = _G })
env._G = env
env.time, env.date, env.GetTime = function() return epoch + tick end, os.date, function() return tick end
env.strtrim = function(value) return value:gsub("^%s+", ""):gsub("%s+$", "") end
env.UnitName, env.UnitGUID = function() return "Alice", "Realm" end, function() return members[1].guid end
env.IsInGuild = function() return true end
env.GetGuildInfo = function() return "Virtuous", "Raider", 4, "Realm" end
env.GetRealmName, env.GetNormalizedRealmName = function() return "Realm" end, function() return "Realm" end
env.GetNumGuildMembers = function() return #members end
env.GetGuildRosterInfo = function(index)
  local member = members[index]
  return member.name .. "-Realm", "Raider", 4, 60, "Mage", "", "", "", member.online, nil, nil, nil, nil, nil, nil, nil, member.guid
end
env.CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
env.C_ChatInfo = { SendAddonMessage = function() return 0 end }
env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
local whispers = {}
env.ChatFrameUtil = { SendTell = function(target) whispers[#whispers + 1] = target end }
local function stamp() return os.date("!%Y-%m-%dT%H:%M:%SZ", epoch + tick) end
env.VirtuousAddonDB = { lastSyncAt = stamp(), desktopGuildScope = "virtuous@realm", discordRoster = {
  { wowName = "Crafter Full", discordName = "Same Display", ownerCharacter = "Crafter Full" },
  { wowName = "Zulu Alt", discordName = "Same Display", ownerCharacter = "Crafter Full" },
  { wowName = "Able Alt", discordName = "Same Display", ownerCharacter = "Crafter Full" },
  { wowName = "Other Owner", discordName = "Same Display", ownerCharacter = "Other Owner" },
} }
local addon = {}
for _, file in ipairs({ "Core.lua", "GuildSharing.lua", "DiscordRoster.lua" }) do setfenv(assert(loadfile(file)), env)("VirtuousCompanion", addon) end
addon:InitializeDatabase(); addon:RebindDesktopGuildScope(); addon:RecordDesktopGuildData(); addon:RebuildDiscordRoster(); addon:RefreshGuildPeers()
local crafter = { characterName = "Crafter", characterGuid = members[2].guid }
local presence = addon:GetCrafterPresence(crafter)
assert(presence.state == "alt" and presence.characterName == "Able Alt", "An offline crafter resolves a deterministic online linked alt through its native GUID")
assert(addon:OpenCrafterWhisper(crafter) and whispers[1] == "Able Alt-Realm", "A row opens the native whisper composer using the exact roster address")
members[4].online = false
assert(addon:OpenCrafterWhisper(crafter) and whispers[2] == "Zulu Alt-Realm", "Click rechecks presence instead of using the previously rendered target")
members[3].online = false; addon:RefreshGuildPeers()
assert(addon:GetCrafterPresence(crafter).state == "offline" and not addon:OpenCrafterWhisper(crafter), "An unrelated online account with the same Discord name is never a fallback")
assert(#whispers == 2)
members[2].online = true; members[3].online = true; addon:RefreshGuildPeers()
assert(addon:GetCrafterPresence(crafter).state == "online" and addon:OpenCrafterWhisper(crafter) and whispers[3] == "Crafter Full-Realm", "The original online crafter has priority over an online alt")
assert(addon:TryGuildAddonSend("VIRTUOUS_P1", "D|data", "WHISPER", "Crafter Full-Realm"))
addon:GuildWhisperUnavailable("No player named 'Crafter Full' is currently playing.")
assert(not addon:GuildPeerOnline("Crafter Full") and addon:GetCrafterPresence(crafter).state == "online", "Sync reachability blocks do not change native presence or manual whisper availability")
assert(addon:GetCrafterPresence({ characterName = "Unknown" }).state == "unknown")
assert(addon:GetCrafterPresence({ characterName = "Crafter Full", characterGuid = "Player-6941-BAD" }).state == "unknown", "A mismatched GUID cannot redirect the row to another owner")
assert(not addon:OpenCrafterWhisper({ characterName = "Alice Player", characterGuid = members[1].guid }), "Your own character is not a whisper target")

members[2].online = false; addon:RefreshGuildPeers()
tick = 1
env.VirtuousAddonDB.discordRoster = { { wowName = "Crafter Full", discordName = "Same Display" }, { wowName = "Zulu Alt", discordName = "Same Display" } }
env.VirtuousAddonDB.lastSyncAt = stamp(); addon:RecordDesktopGuildData(); addon:RebuildDiscordRoster()
assert(addon:GetCrafterPresence(crafter).state == "offline", "A newer directory without owner links clears old alt associations")
env.VirtuousAddonDB.discordRoster = {
  { wowName = "Crafter Full", discordName = "Same Display", ownerCharacter = "Crafter Full" },
  { wowName = "Crafter Full", discordName = "Same Display", ownerCharacter = "Other Owner" },
  { wowName = "Zulu Alt", discordName = "Same Display", ownerCharacter = "Crafter Full" },
}
tick = 2; env.VirtuousAddonDB.lastSyncAt = stamp(); addon:RecordDesktopGuildData(); addon:RebuildDiscordRoster()
assert(addon:GetCrafterPresence(crafter).state == "offline", "Conflicting owner claims cannot route a whisper")
tick = 8 * 86400
assert(#addon:VisibleCharacterLinks() == 0 and addon:GetCrafterPresence(crafter).state == "offline", "Expired owner links cannot keep routing alts")
print("Crafter presence: native online state, authoritative alts, duplicate Discord names, current click targets, expiry, conflicts and whisper composition passed")
