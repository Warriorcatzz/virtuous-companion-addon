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
        -- Lua string lengths are UTF-8 bytes, including the /2 command.
        if type(text) ~= "string" or #text == 0 or #text > 255 or text:find("[%c|]") then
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
