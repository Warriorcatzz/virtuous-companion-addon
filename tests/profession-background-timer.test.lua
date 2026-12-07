-- Display metadata must load even when the network protocol has not started.
-- In particular, do not call PrepareProfessionSharingStep in this fixture.
local now, epoch, scope, timers = 0, 1796680800, "virtuous@server-6941", {}
local units, maximum, refreshes = 0, 0, 0
local environment = setmetatable({}, { __index = _G })
environment._G = environment
environment.time, environment.date = function() return epoch end, os.date
environment.GetBuildInfo = function() return "1.60.1", "71309" end
environment.GetNumGuildMembers = function() return 1 end
environment.GetGuildRosterInfo = function() return "Alice Sunflower" end
environment.debugprofilestop = function() return units end
environment.coroutine = setmetatable({ resume = function(...)
  units = units + 0.2
  return coroutine.resume(...)
end }, { __index = coroutine })
environment.C_Timer = { After = function(delay, callback)
  timers[#timers + 1] = { at = now + delay, callback = callback }
end }
local database = { professionDirectoryGuildScope = scope, professionDirectorySyncedAt = epoch - 10, professionDirectory = {} }
environment.VirtuousAddonDB = database
for id = 1, 2494 do
  database.professionDirectory[id] = { id = id, name = "Recipe " .. id, profession = { id = id % 2 == 0 and 202 or 171,
    name = id % 2 == 0 and "Engineering" or "Alchemy" }, category = "other" }
end
local addon = {
  IsGuildMember = function() return true end,
  GuildScope = function() return scope end,
  GuildIdentity = function() return { server = "6941", realms = {} } end,
  GuildScopeMatches = function(_, value) return value == scope end,
  HasDesktopData = function() return true end,
  ProfessionSharingRefreshNeeded = function() refreshes = refreshes + 1 end,
}
setfenv(assert(loadfile("ProfessionSharingData.lua")), environment)("VirtuousCompanion", addon)
assert(not addon:IsProfessionDirectoryLoading(), "Idle display work has no loading flag")
assert(#addon:VisibleProfessionDirectory(true) == 0, "The initial getter does not block on a large display build")
assert(addon:IsProfessionDirectoryLoading(), "The page can distinguish a queued full catalogue from a final small result")
local complete
for tick = 1, 10000 do
  now = now + 0.01
  local pending = timers; timers = {}
  for _, timer in ipairs(pending) do
    if timer.at <= now then
      local started = units
      timer.callback()
      maximum = math.max(maximum, units - started)
    else timers[#timers + 1] = timer end
  end
  -- Continuous data arrivals must not restart the currently displayed build.
  if tick % 5 == 0 then addon:ProfessionSharingChanged() end
  local view = addon:VisibleProfessionDirectory(true)
  if #view == 2494 then complete = view; break end
end
assert(complete and refreshes > 0, "Timer-only display work publishes all 2,494 recipes without an active transport")
assert(maximum < 1.3, "Each display timer respects the cooperative millisecond budget")
assert(complete[1].profession.id == 171 and complete[#complete].profession.id == 202, "Background sorting completes before publishing")

scope = "virtuous@server-9999"
assert(#addon:VisibleProfessionDirectory(true) == 0, "Changing guild scope clears the old complete view immediately")
for _ = 1, 100 do
  now = now + 0.01
  local pending = timers; timers = {}
  for _, timer in ipairs(pending) do if timer.at <= now then timer.callback() else timers[#timers + 1] = timer end end
end
assert(#addon:VisibleProfessionDirectory(true) == 0, "A stale timer cannot republish the previous guild catalogue")
print("Profession display timers: full catalogue without transport, bounded work, non-starving updates, and scoped handoff passed")
