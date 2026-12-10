-- A guild member may be offline, or disconnect before the roster catches up.
-- Neither case may drive background "player not found" retries.
local tick, sent, requests = 0, {}, 0
local sendResult, sendCallback = 0, nil
local visibleMembers = 3
local members = { { name = "Alice", online = true }, { name = "Drint Swiftone", online = true }, { name = "Offline Crafter", online = false } }
local env = setmetatable({}, { __index = _G })
env._G, env.VirtuousAddonDB = env, {}
env.time, env.date, env.GetTime = os.time, os.date, function() return tick end
env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
env.GetNumGuildMembers = function() return visibleMembers end
env.GetNormalizedRealmName, env.GetRealmName = function() return "EasternPlaguelands" end, function() return "Eastern Plaguelands" end
env.GetGuildRosterInfo = function(index)
  return members[index].name, "Raider", 4, 60, "Mage", "", "", "", members[index].online, nil, nil, nil, nil, nil, nil, nil, "Player-6941-" .. index
end
env.C_GuildInfo = { GuildRoster = function() requests = requests + 1 end }
env.Enum = { SendAddonMessageResult = { Success = 0, TargetOffline = 12, AddonMessageThrottle = 3 } }
env.C_ChatInfo = { SendAddonMessage = function(prefix, message, channel, target)
  sent[#sent + 1] = { prefix, message, channel, target }
  if sendCallback then sendCallback() end
  return sendResult
end }
env.ChatFrame_AddMessageEventFilter = function() error("Reachability must not hide chat messages") end
local frame
env.CreateFrame = function()
  frame = { events = {}, scripts = {} }
  function frame:RegisterEvent(event) self.events[event] = true end
  function frame:SetScript(event, callback) self.scripts[event] = callback end
  return frame
end
local addon = {}
function addon:IsGuildMember() return true end
setfenv(assert(loadfile("GuildSharing.lua")), env)("VirtuousCompanion", addon)
addon:RefreshGuildPeers()
assert(addon:GuildPeerIdentity("Offline Crafter") and addon:GuildPeerNameByGUID("Player-6941-3") == "Offline Crafter", "Offline members remain valid crafters")
for _, prefix in ipairs({ "VIRTUOUS_G1", "VIRTUOUS_P1", "VIRTUOUS_A1" }) do
  assert(not addon:TryGuildAddonSend(prefix, "D|data", "WHISPER", "Offline Crafter"), "No protocol may whisper a known offline member")
end
assert(#sent == 0)
assert(addon:TryGuildAddonSend("VIRTUOUS_P1", "D|chunk", "WHISPER", "Drint Swiftone"))
-- WoW secret strings still report type "string", but cannot be inspected.
-- The proxy makes an accidental method lookup or conversion fail in Lua 5.1.
local secretMessage = setmetatable({}, {
  __index = function() error("Cannot index a secret system message") end,
  __tostring = function() error("Cannot convert a secret system message") end,
})
env.type = function(value) return rawequal(value, secretMessage) and "string" or type(value) end
env.issecretvalue = function(value) return rawequal(value, secretMessage) end
for _ = 1, 135 do frame.scripts.OnEvent(frame, "CHAT_MSG_SYSTEM", secretMessage) end
assert(addon:GuildPeerOnline("Drint Swiftone") and addon:GuildPeerIdentity("Drint Swiftone"), "Secret messages cannot change reachability or membership")
assert(requests == 0 and env.VirtuousAddonDB.guildWhisperStatus == nil, "Secret messages cannot trigger refreshes or write diagnostics")

tick = 0.3
frame.scripts.OnEvent(frame, "CHAT_MSG_SYSTEM", "No player named 'Drint Swiftone' is currently playing.")
assert(not addon:GuildPeerOnline("Drint Swiftone") and addon:GuildPeerIdentity("Drint Swiftone"), "A native send failure changes reachability, not guild membership")
assert(requests == 1 and env.VirtuousAddonDB.guildWhisperStatus.lastUnavailableProtocol == "VIRTUOUS_P1")
assert(env.VirtuousAddonDB.guildWhisperStatus.lastUnavailableTarget == "Drint Swiftone" and env.VirtuousAddonDB.guildWhisperStatus.lastUnavailableType == "D")
env.type, env.issecretvalue = nil, nil -- Older clients lack the secret-value API.
for _ = 1, 50 do
  tick = tick + 0.3
  addon:RefreshGuildPeers()
  for _, prefix in ipairs({ "VIRTUOUS_P1", "VIRTUOUS_A1" }) do
    assert(not addon:TryGuildAddonSend(prefix, "D|retry", "WHISPER", "Drint Swiftone"))
  end
end
assert(#sent == 1, "A stale-online roster cannot restart failed chunk or action retries")
visibleMembers = 0; addon:RefreshGuildPeers()
visibleMembers = #members; addon:RefreshGuildPeers()
assert(not addon:GuildPeerOnline("Drint Swiftone"), "An incomplete roster snapshot cannot unblock a failed peer")
assert(addon:TryGuildAddonSend("VIRTUOUS_P1", "S|discovery", "GUILD"), "An unreachable peer does not stop guild discovery")

members[2].online = false; addon:RefreshGuildPeers()
members[2].online = true; addon:RefreshGuildPeers()
tick = tick + 0.3
assert(addon:TryGuildAddonSend("VIRTUOUS_A1", "H|header", "WHISPER", "Drint Swiftone"), "A real offline-to-online transition permits a new exchange")
env.ERR_CHAT_PLAYER_NOT_FOUND_S = "Keine Spielfigur namens <%s>."
frame.scripts.OnEvent(frame, "CHAT_MSG_SYSTEM", "Keine Spielfigur namens <Drint Swiftone>.")
assert(not addon:GuildPeerOnline("Drint Swiftone"), "Native error matching uses the localized template")
frame.scripts.OnEvent(frame, "CHAT_MSG_ADDON", "UNRELATED", "hello", "WHISPER", "Drint Swiftone")
assert(not addon:GuildPeerOnline("Drint Swiftone"))
frame.scripts.OnEvent(frame, "CHAT_MSG_ADDON", "VIRTUOUS_P1", "hello", "GUILD", "Drint Swiftone")
assert(not addon:GuildPeerOnline("Drint Swiftone"), "Guild broadcasts do not prove a failed whisper address works")
frame.scripts.OnEvent(frame, "CHAT_MSG_ADDON", "VIRTUOUS_A1", "hello", "WHISPER", "Drint Swiftone")
assert(addon:GuildPeerOnline("Drint Swiftone"), "A native incoming addon whisper restores reachability")
tick = tick + 0.3
assert(addon:TryGuildAddonSend("VIRTUOUS_P1", "D|chunk", "WHISPER", "Drint Swiftone-EasternPlaguelands"))
frame.scripts.OnEvent(frame, "CHAT_MSG_SYSTEM", "Keine Spielfigur namens <Drint Swiftone>.")
assert(not addon:GuildPeerOnline("Drint Swiftone"), "Qualified send targets and unqualified native errors resolve to the same member")
frame.scripts.OnEvent(frame, "CHAT_MSG_ADDON", "VIRTUOUS_P1", "reply", "WHISPER", "Drint Swiftone-EasternPlaguelands")
tick = tick + 0.3
assert(addon:TryGuildAddonSend("VIRTUOUS_P1", "D|chunk", "WHISPER", "Drint Swiftone"))
frame.scripts.OnEvent(frame, "CHAT_MSG_ADDON", "VIRTUOUS_P1", "reply", "WHISPER", "Drint Swiftone")
frame.scripts.OnEvent(frame, "CHAT_MSG_SYSTEM", "Keine Spielfigur namens <Drint Swiftone>.")
assert(addon:GuildPeerOnline("Drint Swiftone"), "A delayed failure cannot undo newer incoming liveness evidence")

local unavailable = env.VirtuousAddonDB.guildWhisperStatus.unavailableCount
tick = tick + 6
frame.scripts.OnEvent(frame, "CHAT_MSG_SYSTEM", "Keine Spielfigur namens <Drint Swiftone>.")
assert(addon:GuildPeerOnline("Drint Swiftone") and env.VirtuousAddonDB.guildWhisperStatus.unavailableCount == unavailable, "Unrelated manual whisper errors are not attributed to an old addon send")
assert(frame.events.CHAT_MSG_SYSTEM and not frame.scripts.OnMessage, "System messages are observed without filtering chat")

local function restorePeer()
  sendResult, sendCallback = 0, nil
  frame.scripts.OnEvent(frame, "CHAT_MSG_ADDON", "VIRTUOUS_P1", "reply", "WHISPER", "Drint Swiftone")
  tick = tick + 0.3
end

restorePeer()
sendResult = env.Enum.SendAddonMessageResult.TargetOffline
local count = #sent
assert(not addon:TryGuildAddonSend("VIRTUOUS_P1", "D|offline", "WHISPER", "Drint Swiftone"))
assert(not addon:GuildPeerOnline("Drint Swiftone"), "An explicit TargetOffline return must block retries even without a system event")
for _ = 1, 20 do
  tick = tick + 0.3; addon:RefreshGuildPeers()
  assert(not addon:TryGuildAddonSend("VIRTUOUS_A1", "H|retry", "WHISPER", "Drint Swiftone"))
end
assert(#sent == count + 1, "Direct offline failures must not produce repeated API calls")
assert(env.VirtuousAddonDB.guildWhisperStatus.lastUnavailableReason == "target_offline")

restorePeer()
sendCallback = function()
  frame.scripts.OnEvent(frame, "CHAT_MSG_SYSTEM", "Keine Spielfigur namens <Drint Swiftone>.")
end
assert(not addon:TryGuildAddonSend("VIRTUOUS_P1", "D|immediate", "WHISPER", "Drint Swiftone"), "An error raised during the native call must fail the send")
assert(not addon:GuildPeerOnline("Drint Swiftone"), "Attempt attribution must exist before calling the native sender")
assert(env.VirtuousAddonDB.guildWhisperStatus.lastUnavailableReason == "player_not_found")

restorePeer()
sendResult = env.Enum.SendAddonMessageResult.TargetOffline
sendCallback = function()
  frame.scripts.OnEvent(frame, "CHAT_MSG_SYSTEM", "Keine Spielfigur namens <Drint Swiftone>.")
end
local failures = env.VirtuousAddonDB.guildWhisperStatus.unavailableCount
assert(not addon:TryGuildAddonSend("VIRTUOUS_A1", "H|offline", "WHISPER", "Drint Swiftone"))
assert(env.VirtuousAddonDB.guildWhisperStatus.unavailableCount == failures + 1, "The return value and synchronous event describe one failed attempt")

restorePeer()
sendResult = env.Enum.SendAddonMessageResult.AddonMessageThrottle
assert(not addon:TryGuildAddonSend("VIRTUOUS_P1", "D|held", "WHISPER", "Drint Swiftone"))
assert(addon:GuildPeerOnline("Drint Swiftone"), "Throttling is not evidence that a player went offline")
restorePeer()
sendResult = nil
assert(addon:TryGuildAddonSend("VIRTUOUS_P1", "D|legacy", "WHISPER", "Drint Swiftone"), "Older nil-return clients remain supported")
print("Guild whispers: offline members retain crafts; localized player-not-found failures stop all protocol retries until real recovery")
