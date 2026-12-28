local _, Virtuous = ...
local window
local anchorTabs
local guildFrameRoot
local companionHost
local hostNativeState
local nativeContentState
local companionHostWasShown
local hostReplaced = false
local activePage = "tickets"
local lastMemberPage = "tickets"
local ticketMode = "materials"
local ticketView = "overview"
local selectedTicket = nil

local COLORS = {
  background = { 0.025, 0.023, 0.019, 1 },
  panel = { 0.055, 0.052, 0.044, 1 },
  gold = { 1, 0.82, 0.2, 1 },
  muted = { 0.72, 0.69, 0.62, 1 },
  green = { 0.38, 0.78, 0.42, 1 },
  border = { 0.43, 0.36, 0.22, 1 },
}

local INSET_BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 9,
  insets = { left = 2, right = 2, top = 2, bottom = 2 },
}

local function applyInset(frame, background)
  frame:SetBackdrop(INSET_BACKDROP)
  frame:SetBackdropColor(unpack(background or COLORS.panel))
  frame:SetBackdropBorderColor(unpack(COLORS.border))
end

local TAB_DATA = {
  companion = { label = "Tickets, raid signups and professions", icon = "Interface\\Icons\\Achievement_GuildPerk_EverybodysFriend" },
  officer = { label = "Guild ranks", icon = "Interface\\Icons\\INV_Misc_GroupLooking" },
  recruitment = { label = "Recruitment", icon = "Interface\\Icons\\INV_Misc_Note_01" },
}

local function isOfficerPage(name)
  return name == "officer" or name == "recruitment"
end

local NATIVE_TAB_KEYS = { "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPreferredPlaySettingsTab" }

local RANK_INDEX = { Officer = 2, ["Loot Council"] = 3, Raider = 4, Trial = 5, Social = 6, Alt = 7 }

local function rosterKey(value)
  local name = tostring(value or ""):match("^[^-]+") or ""
  return (name:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")):lower()
end

local function firstNameKey(value)
  return rosterKey(value):match("^%S+") or ""
end

local function addUniqueAlias(aliases, key, record)
  if aliases[key] == nil then aliases[key] = record
  elseif aliases[key] ~= record then aliases[key] = false end
end

local function requestGuildRoster()
  if C_GuildInfo and C_GuildInfo.GuildRoster then
    pcall(C_GuildInfo.GuildRoster)
  elseif GuildRoster then
    pcall(GuildRoster)
  end
end

local function label(parent, text, x, y, template)
  local font = parent:CreateFontString(nil, "OVERLAY", template or "GameFontNormal")
  font:SetPoint("TOPLEFT", x, y)
  font:SetText(text)
  return font
end

local function button(parent, text, width, onClick)
  local control = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  control:SetSize(width, 24)
  control:SetText(text)
  control:SetScript("OnClick", onClick)
  return control
end

local function navigationButton(parent, text, width, onClick)
  local control = CreateFrame("Button", nil, parent)
  control:SetSize(width, 24)
  control.VirtuousNavText = control:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  control.VirtuousNavText:SetAllPoints(control)
  control.VirtuousNavText:SetText(text)
  control.VirtuousNavText:SetJustifyH("CENTER")
  control.VirtuousNavLine = control:CreateTexture(nil, "OVERLAY")
  control.VirtuousNavLine:SetColorTexture(unpack(COLORS.gold))
  control.VirtuousNavLine:SetPoint("BOTTOMLEFT", 8, 0)
  control.VirtuousNavLine:SetPoint("BOTTOMRIGHT", -8, 0)
  control.VirtuousNavLine:SetHeight(2)
  control.VirtuousNavLine:Hide()
  control:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  control:SetScript("OnClick", onClick)
  return control
end

local function input(parent, multiline, width, height)
  local box = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
  box:SetSize(width, height)
  box:SetAutoFocus(false)
  box:SetMultiLine(multiline)
  box:SetFontObject("ChatFontNormal")
  box:SetTextInsets(8, 8, 6, 6)
  applyInset(box, COLORS.background)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return box
end

local function field(parent, title, x, y, width, height, multiline, maxLetters)
  local heading = label(parent, title, x, y, "GameFontNormalSmall")
  heading:SetTextColor(unpack(COLORS.gold))
  local box = input(parent, multiline, width, height)
  box:SetPoint("TOPLEFT", x, y - 16)
  box:SetMaxLetters(maxLetters or 1000)
  return box
end

local function ticketState(ticket)
  if ticket.state then return tostring(ticket.state) end
  if ticket.active == false then return "cancelled" end
  if ticket.closed then return "closed" end
  return "open"
end

local function ticketTitle(ticket)
  if ticket.kind == "absence" then return string.format("Absent %s to %s", tostring(ticket.first_date or "?"), tostring(ticket.last_date or "?")) end
  return ticket.character_name and ("Materials - " .. ticket.character_name) or "Material request"
end

local TERMINAL_TICKET_STATES = {
  cancelled = true, canceled = true, closed = true, complete = true,
  completed = true, denied = true, rejected = true, resolved = true,
}

local function ticketIsActive(ticket)
  if ticket.active == false or ticket.closed == true then return false end
  return not TERMINAL_TICKET_STATES[tostring(ticketState(ticket)):lower()]
end

local function raidTime(value)
  return tostring(value or ""):sub(1, 16):gsub("T", " ")
end

local function memberActionsAvailable()
  return not Virtuous.HasDesktopData or Virtuous:HasDesktopData()
    or (Virtuous.CanRelayEvent and Virtuous:CanRelayEvent("ticket.material.create"))
end

local function setTabState()
  if not window then return end
  local companionShown = window:IsShown()
  for name, tab in pairs(window.tabs) do
    tab:SetChecked(companionShown and (name == "companion" and not isOfficerPage(activePage) or name == activePage))
  end
  if window.memberNavigation then
    window.memberNavigation:SetShown(not isOfficerPage(activePage))
    local desktop = not Virtuous.HasDesktopData or Virtuous:HasDesktopData()
    for name, control in pairs(window.memberButtons) do
      local selected = name == activePage
      local available = name ~= "tickets" or memberActionsAvailable()
      control:SetEnabled(not selected and available)
      if control.VirtuousNavText then control.VirtuousNavText:SetTextColor(unpack(selected and COLORS.gold or (available and { 0.88, 0.87, 0.83 } or COLORS.muted))) end
      if control.VirtuousNavLine then control.VirtuousNavLine:SetShown(selected) end
    end
  end
  -- Companion replaces the content without changing Blizzard's display mode.
  -- Its previous tab must stop looking selected while our page is active.
  if companionShown and guildFrameRoot then
    for _, name in ipairs(NATIVE_TAB_KEYS) do
      local tab = guildFrameRoot[name]
      if tab then tab:SetChecked(false) end
    end
  end
end

local function memberDetailFrames()
  local unique, result = {}, {}
  local function add(frame)
    if frame and frame.IsShown and not unique[frame] then unique[frame] = true; table.insert(result, frame) end
  end
  -- Add candidates individually: an array containing an early nil makes
  -- ipairs stop and previously prevented later client-specific frames from
  -- ever being detected.
  add(_G.GuildMemberDetailFrame)
  add(_G.CommunitiesFrameGuildMemberDetailFrame)
  add(guildFrameRoot and guildFrameRoot.GuildMemberDetailFrame)
  add(guildFrameRoot and guildFrameRoot.MemberDetailFrame)
  add(guildFrameRoot and guildFrameRoot.MemberList and guildFrameRoot.MemberList.GuildMemberDetailFrame)
  add(guildFrameRoot and guildFrameRoot.MemberList and guildFrameRoot.MemberList.MemberDetailFrame)
  return result
end

local function memberDetailShown()
  for _, frame in ipairs(memberDetailFrames()) do if frame:IsShown() then return true end end
  return false
end

local function refreshSideTabVisibility()
  if not window or not window.tabs then return end
  local hiddenByPopup = memberDetailShown()
  hiddenByPopup = hiddenByPopup or (Virtuous.IsGuildMember and not Virtuous:IsGuildMember())
  local desktop = not Virtuous.HasDesktopData or Virtuous:HasDesktopData()
  local authorized = desktop and VirtuousAddonDB.officerTools and VirtuousAddonDB.officerTools.authorized == true
  window.tabs.companion:SetShown(not hiddenByPopup)
  window.tabs.officer:SetShown(not hiddenByPopup and authorized)
  if window.tabs.recruitment then window.tabs.recruitment:SetShown(not hiddenByPopup and authorized) end
  anchorTabs(guildFrameRoot)
end

local NATIVE_CONTENT_KEYS = {
  "Chat",
  "MemberList",
  "ChatEditBox",
  "StreamDropdown",
  "CommunityMemberListDropdown",
  "GuildMemberListDropdown",
  "VoiceChatHeadset",
  "CommunitiesControlFrame",
  "GuildBenefitsFrame",
  "GuildPreferredPlaySettingsFrame",
  "GuildDetailsFrame",
  "LoadingSpinner",
  "Spinner",
}

local function restoreNativeHost()
  if not hostReplaced then return end
  for _, entry in ipairs(hostNativeState or {}) do
    if entry.shown then entry.region:Show() else entry.region:Hide() end
  end
  for _, entry in ipairs(nativeContentState or {}) do
    if entry.shown then entry.region:Show() else entry.region:Hide() end
  end
  if companionHostWasShown then companionHost:Show() else companionHost:Hide() end
  hostNativeState = nil
  nativeContentState = nil
  companionHostWasShown = nil
  hostReplaced = false
end

local function replaceNativeHost()
  if not companionHost then return end
  if not hostReplaced then
    companionHostWasShown = companionHost:IsShown()
    nativeContentState = {}
    local captured = {}
    for _, key in ipairs(NATIVE_CONTENT_KEYS) do
      local nativeFrame = guildFrameRoot and guildFrameRoot[key]
      if nativeFrame and nativeFrame ~= companionHost and nativeFrame.Hide and not captured[nativeFrame] then
        captured[nativeFrame] = true
        table.insert(nativeContentState, { region = nativeFrame, shown = nativeFrame:IsShown() })
      end
    end
    if CommunitiesFrameGuildDetailsFrame and CommunitiesFrameGuildDetailsFrame ~= companionHost and not captured[CommunitiesFrameGuildDetailsFrame] then
      table.insert(nativeContentState, { region = CommunitiesFrameGuildDetailsFrame, shown = CommunitiesFrameGuildDetailsFrame:IsShown() })
    end
    hostNativeState = {}
    for _, region in ipairs({ companionHost:GetRegions() }) do
      table.insert(hostNativeState, { region = region, shown = region:IsShown() })
      region:Hide()
    end
    for _, child in ipairs({ companionHost:GetChildren() }) do
      if child ~= window then
        table.insert(hostNativeState, { region = child, shown = child:IsShown() })
        child:Hide()
      end
    end
    hostReplaced = true
  else
    for _, entry in ipairs(hostNativeState or {}) do entry.region:Hide() end
  end
  companionHost:Show()
end

local function hideNativeGuildContent()
  if not window then return end
  local frame = guildFrameRoot
  for _, key in ipairs(NATIVE_CONTENT_KEYS) do
    local nativeFrame = frame[key]
    if nativeFrame and nativeFrame ~= companionHost and nativeFrame.Hide then nativeFrame:Hide() end
  end

  -- This frame is global on older clients instead of being exposed as a child.
  if CommunitiesFrameGuildDetailsFrame and CommunitiesFrameGuildDetailsFrame.Hide then
    CommunitiesFrameGuildDetailsFrame:Hide()
  end
end

local function suppressNativeOnShow(nativeFrame)
  if not nativeFrame or nativeFrame == window or not nativeFrame.HookScript or nativeFrame.VirtuousSuppressHook then return end
  nativeFrame.VirtuousSuppressHook = true
  nativeFrame:HookScript("OnShow", function(self)
    if window and window:IsShown() and hostReplaced then self:Hide() end
  end)
end

local function showTicketMode(mode)
  ticketMode = mode
  window.ticketSections.materials:SetShown(mode == "materials")
  window.ticketSections.absence:SetShown(mode == "absence")
  window.ticketButtons.materials:SetEnabled(mode ~= "materials")
  window.ticketButtons.absence:SetEnabled(mode ~= "absence")
  Virtuous:Refresh()
end

local function showTicketView(view)
  ticketView = (view == "form" or view == "detail") and view or "overview"
  window.ticketViews.overview:SetShown(ticketView == "overview")
  window.ticketViews.form:SetShown(ticketView == "form")
  window.ticketViews.detail:SetShown(ticketView == "detail")
  window.ticketNew:SetShown(ticketView == "overview")
  window.ticketBack:SetShown(ticketView ~= "overview")
  if ticketView == "overview" then
    window.ticketTitle:SetText("Tickets")
    window.ticketHelp:SetText("Your active requests and absence tickets.")
    Virtuous:Refresh()
  elseif ticketView == "form" then
    window.ticketTitle:SetText("New ticket")
    window.ticketHelp:SetText("Choose a material request or absence ticket.")
    showTicketMode(ticketMode)
  else
    window.ticketTitle:SetText(ticketTitle(selectedTicket or {}))
    window.ticketHelp:SetText("Status and replies from Discord, the website, and WoW.")
    Virtuous:Refresh()
  end
end

local function showPage(name)
  if Virtuous.IsGuildMember and not Virtuous:IsGuildMember() then return end
  local desktop = not Virtuous.HasDesktopData or Virtuous:HasDesktopData()
  if name == "companion" then name = lastMemberPage end
  if not window.pages[name] then name = "raids" end
  if isOfficerPage(name) and not (desktop and VirtuousAddonDB.officerTools and VirtuousAddonDB.officerTools.authorized == true) then name = lastMemberPage end
  if not memberActionsAvailable() and name == "tickets" then name = "raids" end
  activePage = name
  if not isOfficerPage(name) then lastMemberPage = name end
  for pageName, page in pairs(window.pages) do page:SetShown(pageName == name) end
  replaceNativeHost()
  window:Show()
  hideNativeGuildContent()
  setTabState()
  if name == "tickets" then
    showTicketView("overview")
  else
    if name == "officer" then requestGuildRoster() end
    Virtuous:Refresh()
  end
end

local function hideCompanion(refreshNativeTabs)
  if window then
    window:Hide()
    restoreNativeHost()
    setTabState()
    -- Clicking the previous native tab can leave SetDisplayMode unchanged,
    -- so Blizzard may skip its usual refresh. Restore its checked state here.
    if refreshNativeTabs ~= false and guildFrameRoot and guildFrameRoot.UpdateCommunitiesTabs then guildFrameRoot:UpdateCommunitiesTabs() end
  end
end

local function createTicketList(parent, kind, heading)
  local history = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  applyInset(history)
  local title = label(history, heading, 10, -10, "GameFontNormalSmall")
  title:SetTextColor(unpack(COLORS.muted))
  history.rows = {}
  history.kind = kind
  for index = 1, 4 do
    local row = CreateFrame("Button", nil, history)
    row:SetPoint("TOPLEFT", 10, -32 - ((index - 1) * 37))
    row:SetPoint("TOPRIGHT", -10, -32 - ((index - 1) * 37))
    row:SetHeight(35)
    row.title = label(row, "", 0, -1, "GameFontHighlightSmall")
    row.title:SetPoint("TOPRIGHT", 0, -1)
    row.title:SetHeight(15)
    row.title:SetJustifyH("LEFT")
    row.title:SetJustifyV("TOP")
    row.state = label(row, "", 0, -18, "GameFontNormalSmall")
    row.state:SetTextColor(unpack(COLORS.gold))
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:SetScript("OnClick", function(self)
      if self.ticket then selectedTicket = self.ticket; showTicketView("detail") end
    end)
    history.rows[index] = row
  end
  history.empty = label(history, "No requests yet.", 10, -39, "GameFontHighlightSmall")
  history.empty:SetTextColor(unpack(COLORS.muted))
  return history
end

local function refreshTicketList(history)
  for _, row in ipairs(history.rows) do row:Hide() end
  local index = 0
  for _, ticket in ipairs(VirtuousAddonDB.tickets or {}) do
    if ticket.kind == history.kind then
      index = index + 1
      if index > #history.rows then break end
      local row = history.rows[index]
      row.ticket = ticket
      row.title:SetText(ticketTitle(ticket))
      local messages = ticket.messages or {}
      local replySummary = #messages == 1 and "1 reply" or (#messages .. " replies")
      if #messages > 0 then replySummary = replySummary .. " · last: " .. tostring(messages[#messages].author_name or "member") end
      row.state:SetText(ticketState(ticket) .. "  |  " .. replySummary)
      row:Show()
    end
  end
  history.empty:SetShown(index == 0)
end

local function refreshTicketOverview()
  if not window.ticketLists then return end
  local materials, absences = 0, 0
  for _, ticket in ipairs(VirtuousAddonDB.tickets or {}) do
    if ticketIsActive(ticket) then
      if ticket.kind == "absence" then absences = absences + 1
      elseif ticket.kind == "material" then materials = materials + 1 end
    end
  end
  window.ticketCounts.materials:SetText(tostring(materials))
  window.ticketCounts.absence:SetText(tostring(absences))
  refreshTicketList(window.ticketLists.materials)
  refreshTicketList(window.ticketLists.absence)
end

local function refreshTicketDetail()
  if not window.ticketDetail or not selectedTicket then return end
  for _, current in ipairs(VirtuousAddonDB.tickets or {}) do
    if current.kind == selectedTicket.kind and tostring(current.id) == tostring(selectedTicket.id) then selectedTicket = current; break end
  end
  local detail = window.ticketDetail
  detail.status:SetText("Status: " .. ticketState(selectedTicket) .. "  |  Ticket #" .. tostring(selectedTicket.id))
  local meta = selectedTicket.kind == "absence"
    and ("Absent " .. tostring(selectedTicket.first_date or "?") .. " to " .. tostring(selectedTicket.last_date or "?"))
    or (selectedTicket.character_name and ("Character: " .. selectedTicket.character_name) or "Guild bank material request")
  detail.meta:SetText(meta)
  local messages = selectedTicket.messages or {}
  local first = math.max(1, #messages - #detail.messages + 1)
  for index, line in ipairs(detail.messages) do
    local message = messages[first + index - 1]
    if message then
      local source = message.source == "game" and "WoW" or message.source == "website" and "Website" or "Discord"
      local content = tostring(message.content or ""):gsub("[\r\n]+", " ")
      if #content > 180 then content = content:sub(1, 177) .. "..." end
      line:SetText(string.format("|cffffd100%s (%s):|r %s", tostring(message.author_name or "Member"), source, content))
      line:Show()
    else line:Hide() end
  end
  detail.empty:SetShown(#messages == 0)
  local open = ticketIsActive(selectedTicket)
  detail.reply:SetEnabled(open)
  detail.send:SetEnabled(open)
  detail.closed:SetShown(not open)
end

local function refreshRaids()
  local page = window.pages.raids
  local raids = Virtuous.VisibleRaids and Virtuous:VisibleRaids() or VirtuousAddonDB.raids or {}
  for _, row in ipairs(page.rows) do row:Hide() end
  if Virtuous.RaidEmptyMessage then page.empty:SetText(Virtuous:RaidEmptyMessage()) end
  page.empty:SetShown(#raids == 0)
  for index, raid in ipairs(raids) do
    if index > #page.rows then break end
    local row = page.rows[index]
    row.raid = raid
    if row.withdraw then row.withdraw:Hide() end
    row.title:SetText(tostring(raid.title or "Raid"))
    row.team:SetText(tostring(raid.teamName or raid.team or "Assigned team"))
    row.meta:SetText(raidTime(raid.startsAt))
    row.character:SetText(raid.guildShared and "Uses your Main for this raid team" or (raid.signupCharacterName and ("Your Main: " .. raid.signupCharacterName) or "No Main assigned for this team"))
    row.character:SetTextColor(unpack(raid.signupCharacterName and COLORS.green or COLORS.muted))
    if raid.guildShared then
      local pending
      for _, event in ipairs(VirtuousAddonDB.outbox or {}) do
        if type(event) == "table" and event.type == "raid.signup" and event.payload and tostring(event.payload.eventId) == tostring(raid.id) then pending = event; break end
      end
      local result = VirtuousAddonDB.actionRelayStatus and VirtuousAddonDB.actionRelayStatus[tostring(raid.id)]
      local sentSignup = result and result.status == "accepted" and result.action == "signup"
      row.status:SetText(pending and (pending.payload.action == "withdraw" and "Withdrawal pending" or "Signup pending")
        or (result and (result.status == "rejected" and "Change not accepted" or (sentSignup and "Signup sent" or "Withdrawal sent")) or (Virtuous.CanRelayEvent and "" or "Your status unavailable")))
      row.status:SetTextColor(unpack(COLORS.muted))
      row.action:SetText(sentSignup and "Withdraw" or "Sign up")
      row.action:SetEnabled(not pending and Virtuous.CanRelayEvent and Virtuous:CanRelayEvent("raid.signup"))
      if row.withdraw then
        row.withdraw:SetShown(not sentSignup and Virtuous.CanRelayEvent ~= nil)
        row.withdraw:SetEnabled(not pending and Virtuous.CanRelayEvent and Virtuous:CanRelayEvent("raid.signup"))
      end
    elseif raid.mySignup then
      local status = raid.mySignup.status or "available"
      row.status:SetText(status == "available" and "Signed up" or ("Signed up: " .. tostring(status)))
      row.status:SetTextColor(unpack(COLORS.green))
      row.action:SetText("Withdraw")
      row.action:SetEnabled(true)
    else
      row.status:SetText("Not signed up")
      row.status:SetTextColor(unpack(COLORS.muted))
      row.action:SetText("Sign up")
      row.action:SetEnabled(raid.signupCharacterId ~= nil)
    end
    row:Show()
  end
end

local function rankLayoutValid()
  if not GuildControlGetRankName then return true end
  for name, index in pairs(RANK_INDEX) do
    if tostring(GuildControlGetRankName(index + 1) or "") ~= name then return false end
  end
  return true
end

local function refreshOfficer()
  local page = window.pages.officer
  if not page then return end
  if Virtuous.CheckPendingGuildRankChange then Virtuous:CheckPendingGuildRankChange() end
  for _, row in ipairs(page.rows) do
    row:Hide()
    row.action.memberName = nil
    row.action.promoting = nil
    row.action.fromRankIndex = nil
    row.action.targetRankIndex = nil
    row.action.expectedRank = nil
    row.action:SetAttribute("type", nil)
    row.action:SetAttribute("macrotext", nil)
  end
  local tools = VirtuousAddonDB.officerTools or {}
  if not tools.authorized then return end
  page.header:Hide()
  page.previous:Hide()
  page.next:Hide()
  page.pageText:Hide()
  page.warning:Hide()
  page.summary:Show()
  -- Ignore the additional online/mobile counts returned by the guild API.
  local totalMembers = GetNumGuildMembers and tonumber((GetNumGuildMembers())) or 0
  if totalMembers == 0 then
    page.summary:SetText("Waiting for the live guild roster...")
    page.empty:Hide()
    requestGuildRoster()
    return
  end
  local roster, rosterAliases = {}, {}
  for index = 1, totalMembers do
    local name, rankName, rankIndex = GetGuildRosterInfo(index)
    if name then
      local member = { name = name, rankName = rankName, rankIndex = rankIndex }
      roster[rosterKey(name)] = member
      addUniqueAlias(rosterAliases, firstNameKey(name), member)
    end
  end
  local database = {}
  for _, entry in ipairs(tools.entries or {}) do
    local key = rosterKey(entry.name)
    if key ~= "" then
      local existing = database[key]
      if not existing then
        database[key] = { entry = entry, ranks = { [tostring(entry.expectedRank)] = true } }
      else
        existing.ranks[tostring(entry.expectedRank)] = true
      end
    end
  end
  local databaseAliases = {}
  for key, record in pairs(database) do addUniqueAlias(databaseAliases, firstNameKey(key), record) end
  local issues = {}
  for key, record in pairs(database) do
    local rankCount = 0
    for _ in pairs(record.ranks) do rankCount = rankCount + 1 end
    local member = roster[key]
    -- Forever displays full roleplay names. A first-name fallback is safe only
    -- when it identifies one character in both complete snapshots.
    local alias = firstNameKey(key)
    if not member and databaseAliases[alias] == record then member = rosterAliases[alias] end
    local target = RANK_INDEX[record.entry.expectedRank]
    -- Guild Master/Guild Officer ranks are independent of raid-team ranks.
    if rankCount == 1 and target and member and type(member.rankIndex) == "number" and member.rankIndex >= 2
      and member.rankName and rosterKey(member.rankName) ~= ""
      and rosterKey(member.rankName) ~= rosterKey(record.entry.expectedRank) then
      table.insert(issues, { entry = record.entry, member = member, target = target })
    end
  end
  table.sort(issues, function(left, right)
    return rosterKey(left.member.name) < rosterKey(right.member.name)
  end)
  page.summary:SetText(#issues == 1 and "1 member needs a rank change" or string.format("%d members need a rank change", #issues))
  page.summary:SetShown(#issues > 0)
  page.empty:SetShown(#issues == 0)
  page.header:SetShown(#issues > 0)
  local validLayout = rankLayoutValid()
  page.warning:SetShown(not validLayout and #issues > 0)
  if not validLayout then page.summary:Hide() end
  local canPromote = not CanGuildPromote or CanGuildPromote()
  local canDemote = not CanGuildDemote or CanGuildDemote()
  local pages = math.max(1, math.ceil(#issues / #page.rows))
  page.issuePage = math.max(0, math.min(tonumber(page.issuePage) or 0, pages - 1))
  page.pageText:SetText(string.format("%d / %d", page.issuePage + 1, pages))
  page.pageText:SetShown(#issues > #page.rows)
  page.previous:SetShown(#issues > #page.rows)
  page.next:SetShown(#issues > #page.rows)
  page.previous:SetEnabled(page.issuePage > 0)
  page.next:SetEnabled(page.issuePage < pages - 1)
  local firstIssue = (page.issuePage * #page.rows) + 1
  for index = 1, #page.rows do
    local issue = issues[firstIssue + index - 1]
    if not issue then break end
    local row = page.rows[index]
    local entry = issue.entry
    local member = issue.member
    row.name:SetText(((member.name:match("^[^-]+") or member.name):gsub("|", "||")))
    row.current:SetText(tostring(member.rankName))
    row.expected:SetText(tostring(entry.expectedRank))
    row.tooltipName = member.name
    row.tooltipReason = entry.reason
    local promoting = member.rankIndex > issue.target
    local waiting = Virtuous.GuildRankChangePending and Virtuous:GuildRankChangePending()
    local waitingForMember = waiting and Virtuous:GuildRankChangePending(member.name)
    local allowed = validLayout and not waiting and not InCombatLockdown() and (promoting and canPromote or (not promoting and canDemote))
    row.action:SetText(waitingForMember and "Waiting..." or (promoting and "Promote" or "Demote"))
    row.action:SetEnabled(allowed)
    if allowed then
      row.action.memberName = member.name
      row.action.promoting = promoting
      row.action.fromRankIndex = member.rankIndex
      row.action.targetRankIndex = issue.target
      row.action.expectedRank = entry.expectedRank
    end
    row:Show()
  end
end

local function refreshTabVisibility()
  if not window then return end
  local desktop = not Virtuous.HasDesktopData or Virtuous:HasDesktopData()
  local authorized = desktop and VirtuousAddonDB.officerTools and VirtuousAddonDB.officerTools.authorized == true
  local nextPage = activePage
  if (not memberActionsAvailable() and activePage == "tickets") or (not desktop and isOfficerPage(activePage)) then nextPage = "raids"
  elseif not authorized and isOfficerPage(activePage) then nextPage = "tickets" end
  if nextPage ~= activePage then
    activePage = nextPage
    for name, page in pairs(window.pages) do page:SetShown(name == activePage) end
    setTabState()
  end
  refreshSideTabVisibility()
end

local function displayText(value)
  return (tostring(value or ""):gsub("|", "||"))
end

local function clearRecruitment()
  local page = window and window.pages and window.pages.recruitment
  if not page or not page.text then return end
  page.macroText, page.teamId, page.macroIndex, page.actionMessage = "", nil, 1, nil
  page.text:SetText("")
  page.text:ClearFocus()
  page.copy:SetEnabled(false)
  if page.createMacro then page.createMacro:SetEnabled(false) end
  if page.destination then page.destination:SetEnabled(false) end
  if page.teamSelector then page.teamSelector:SetEnabled(false) end
  if page.content then page.content:Hide() end
  if page.empty then page.empty:Hide() end
end

local function refreshRecruitment()
  local page = window.pages.recruitment
  if not page or not page.text then return end
  if not Virtuous.CanViewRecruitment or not Virtuous:CanViewRecruitment() then clearRecruitment(); return end
  if not page:IsShown() then return end
  local teams, unavailable = Virtuous:RecruitmentTeams()
  local hasTeams = #teams > 0
  page.content:SetShown(hasTeams)
  page.empty:SetShown(not hasTeams)
  page.preview:SetShown(hasTeams)
  page.actions:SetShown(hasTeams)
  page.teamSelector:SetEnabled(hasTeams)
  page.destination:SetEnabled(hasTeams)
  if not hasTeams then
    local snapshot = VirtuousAddonDB.officerTools.recruitment
    local missing = type(snapshot) ~= "table"
    page.emptyHeading:SetText(missing and "Recruitment is waiting for sync"
      or (unavailable and "Recruitment could not be loaded" or "No active recruitment"))
    page.emptyMessage:SetText(missing and "The website has not supplied recruitment text yet. Keep the Companion running; reload after it syncs."
      or displayText(unavailable or "No active raid teams are available for recruitment. Changes appear after the Companion syncs."))
    page.macroText, page.actionMessage = "", nil
    page.text:SetText("")
    page.text:ClearFocus()
    page.copy:SetEnabled(false)
    page.createMacro:SetEnabled(false)
    return
  end
  local preferences = Virtuous:RecruitmentPreferences()
  if not page.teamId and preferences then
    page.teamId, page.macroIndex = preferences.teamId, preferences.macroIndex
  end
  local selected = page.teamId and 0 or 1
  for index, team in ipairs(teams) do if team.id == page.teamId then selected = index; break end end
  local team = teams[selected]
  if team and team.id ~= page.teamId then page.macroIndex = 1 end
  page.teamId = team and team.id or page.teamId
  page.teamSelector.label:SetText(team and displayText(team.name) or "Choose a team")
  local macros = team and team.macros or {}
  page.macroIndex = math.max(1, page.macroIndex or 1)
  if team then Virtuous:SelectRecruitment(team.id, page.macroIndex) end
  local text, reason = Virtuous:RecruitmentMacroText(page.teamId, page.macroIndex)
  if text ~= page.macroText then page.actionMessage = nil end
  page.macroText = text
  if page.text:GetText() ~= text then page.text:SetText(text); page.text:ClearFocus() end
  page.count:SetText(string.format("%d / 255 bytes", #text))
  page.macroPager:SetShown(#macros > 1 or (#macros > 0 and page.macroIndex > #macros))
  page.macroCounter:SetText(macros[page.macroIndex] and string.format("Message %d / %d", page.macroIndex, #macros)
    or (#macros > 0 and "Message removed" or "No message available"))
  page.macroPrevious:SetEnabled(page.macroIndex > 1)
  page.macroNext:SetEnabled(page.macroIndex < #macros)
  page.copy:SetEnabled(text ~= "")
  page.destination.label:SetText(displayText(Virtuous:RecruitmentDestination().label))
  page.createMacro:SetEnabled(text ~= "" and not (InCombatLockdown and InCombatLockdown()))
  page.createMacro:SetText(Virtuous:RecruitmentMacroIndex() and "Pick up macro" or "Create macro")
  page.previewPlaceholder:SetShown(text == "")
  page.previewPlaceholder:SetText(displayText(reason or team and team.unavailableReason or "Choose an available recruitment message."))
  page.message:SetText(displayText(page.actionMessage or "VRecruit uses the latest synced text. Each macro press posts once."))
end

local function chooseRecruitmentTeam(teamId)
  if not Virtuous.CanViewRecruitment or not Virtuous:CanViewRecruitment() then clearRecruitment(); return end
  if not Virtuous:SelectRecruitment(teamId, 1) then return end
  local page = window.pages.recruitment
  page.teamId, page.macroIndex = teamId, 1
  page.actionMessage = nil
  refreshRecruitment()
end

local function recruitmentSelector(parent, caption, onClick)
  local control = CreateFrame("Button", nil, parent, "BackdropTemplate")
  control:SetHeight(24)
  applyInset(control, COLORS.background)
  control:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  control.label = label(control, caption, 0, 0, "GameFontHighlightSmall")
  control.label:ClearAllPoints()
  control.label:SetPoint("LEFT", 9, 0)
  control.label:SetPoint("RIGHT", -25, 0)
  control.label:SetJustifyH("LEFT")
  control.label:SetWordWrap(false)
  local arrow = label(control, "v", 0, 0, "GameFontNormalSmall")
  arrow:ClearAllPoints()
  arrow:SetPoint("RIGHT", -8, 0)
  control:SetScript("OnClick", onClick)
  return control
end

local function recruitmentTextButton(parent, caption, width, onClick)
  local control = CreateFrame("Button", nil, parent, "BackdropTemplate")
  control:SetSize(width, 24)
  applyInset(control, COLORS.background)
  control:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  local text = label(control, caption, 0, 0, "GameFontHighlightSmall")
  text:ClearAllPoints()
  text:SetAllPoints()
  text:SetJustifyH("CENTER")
  control:SetScript("OnClick", onClick)
  return control
end

local function createRecruitmentPage(page)
  label(page, "Recruitment", 16, -7, "GameFontNormalLarge")
  local introduction = label(page, "Post the latest recruitment message with one macro press.", 16, -30, "GameFontHighlightSmall")
  introduction:SetTextColor(unpack(COLORS.muted))
  page.panel = CreateFrame("Frame", nil, page, "BackdropTemplate")
  page.panel:SetPoint("TOPLEFT", 16, -48)
  page.panel:SetPoint("TOPRIGHT", -16, -48)
  page.panel:SetHeight(246)
  applyInset(page.panel)
  page.content = CreateFrame("Frame", nil, page.panel)
  page.content:SetAllPoints()
  page.empty = CreateFrame("Frame", nil, page.panel)
  page.empty:SetAllPoints()
  page.emptyHeading = label(page.empty, "", 24, -48, "GameFontNormalLarge")
  page.emptyHeading:SetPoint("TOPRIGHT", -24, -48)
  page.emptyHeading:SetJustifyH("LEFT")
  page.emptyMessage = label(page.empty, "", 24, -80, "GameFontHighlight")
  page.emptyMessage:SetPoint("TOPRIGHT", -24, -80)
  page.emptyMessage:SetJustifyH("LEFT")
  page.emptyMessage:SetTextColor(unpack(COLORS.muted))

  page.selectors = CreateFrame("Frame", nil, page.content)
  page.selectors:SetPoint("TOPLEFT", 14, -12)
  page.selectors:SetPoint("TOPRIGHT", -14, -12)
  page.selectors:SetHeight(44)
  label(page.selectors, "Raid team", 0, 0, "GameFontNormalSmall")
  local destinationCaption = label(page.selectors, "Post to", 0, 0, "GameFontNormalSmall")
  destinationCaption:ClearAllPoints()
  destinationCaption:SetPoint("TOPLEFT", page.selectors, "TOP", 6, 0)
  page.teamSelector = recruitmentSelector(page.selectors, "Choose a team", function(control)
    if not Virtuous:CanViewRecruitment() or not MenuUtil or not MenuUtil.CreateContextMenu then return end
    MenuUtil.CreateContextMenu(control, function(_, rootDescription)
      for _, team in ipairs(Virtuous:RecruitmentTeams()) do
        rootDescription:CreateRadio(displayText(team.name), function() return page.teamId == team.id end,
          function() chooseRecruitmentTeam(team.id) end)
      end
    end)
  end)
  page.teamSelector:SetPoint("TOPLEFT", 0, -18)
  page.teamSelector:SetPoint("TOPRIGHT", page.selectors, "TOP", -6, -18)
  page.destination = recruitmentSelector(page.selectors, "General", function(control)
    if not Virtuous:CanViewRecruitment() or not MenuUtil or not MenuUtil.CreateContextMenu then return end
    MenuUtil.CreateContextMenu(control, function(_, rootDescription)
      for _, target in ipairs(Virtuous:RecruitmentDestinations()) do
        rootDescription:CreateRadio(displayText(target.label), function()
          local current = Virtuous:RecruitmentDestination()
          return target.kind == current.kind and target.id == current.id and target.chatType == current.chatType
        end, function()
          Virtuous:SetRecruitmentDestination(target)
          page.actionMessage = nil
          refreshRecruitment()
        end)
      end
    end)
  end)
  page.destination:SetPoint("TOPLEFT", page.selectors, "TOP", 6, -18)
  page.destination:SetPoint("TOPRIGHT", 0, -18)

  label(page.content, "Recruitment message", 14, -68, "GameFontNormalSmall")
  page.macroPager = CreateFrame("Frame", nil, page.content)
  page.macroPager:SetPoint("TOPRIGHT", -14, -60)
  page.macroPager:SetSize(174, 22)
  page.macroPrevious = recruitmentTextButton(page.macroPager, "<", 26, function()
    page.actionMessage = nil; page.macroIndex = math.max(1, (page.macroIndex or 1) - 1); refreshRecruitment()
  end)
  page.macroPrevious:SetPoint("LEFT", 0, 0)
  page.macroNext = recruitmentTextButton(page.macroPager, ">", 26, function()
    page.actionMessage = nil; page.macroIndex = (page.macroIndex or 1) + 1; refreshRecruitment()
  end)
  page.macroNext:SetPoint("RIGHT", 0, 0)
  page.macroCounter = label(page.macroPager, "", 0, 0, "GameFontHighlightSmall")
  page.macroCounter:ClearAllPoints()
  page.macroCounter:SetPoint("CENTER", 0, 0)
  page.preview = CreateFrame("Frame", nil, page.content, "BackdropTemplate")
  page.preview:SetPoint("TOPLEFT", 14, -90)
  page.preview:SetPoint("TOPRIGHT", -14, -90)
  page.preview:SetHeight(72)
  applyInset(page.preview, COLORS.background)
  page.text = CreateFrame("EditBox", nil, page.preview)
  page.text:SetPoint("TOPLEFT", 10, -10)
  page.text:SetPoint("BOTTOMRIGHT", -10, 10)
  page.text:SetFontObject("ChatFontNormal")
  page.text:SetMultiLine(true)
  page.text:SetAutoFocus(false)
  page.text:SetScript("OnTextChanged", function(self, userInput) if userInput then self:SetText(page.macroText or ""); self:HighlightText() end end)
  page.text:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  page.text:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  page.text:SetScript("OnHide", function(self) self:ClearFocus() end)
  page.previewPlaceholder = label(page.preview, "", 10, -12, "GameFontHighlightSmall")
  page.previewPlaceholder:SetPoint("TOPRIGHT", -10, -12)
  page.previewPlaceholder:SetJustifyH("LEFT")
  page.previewPlaceholder:SetTextColor(unpack(COLORS.muted))
  page.count = label(page.content, "", 0, 0, "GameFontHighlightSmall")
  page.count:ClearAllPoints()
  page.count:SetPoint("TOPRIGHT", -14, -170)
  page.count:SetTextColor(unpack(COLORS.muted))
  page.actions = CreateFrame("Frame", nil, page.content)
  page.actions:SetPoint("TOPLEFT", 14, -192)
  page.actions:SetPoint("TOPRIGHT", -14, -192)
  page.actions:SetHeight(24)
  page.createMacro = button(page.actions, "Create macro", 132, function()
    local index, reason = Virtuous:CreateRecruitmentMacro()
    if index and PickupMacro then
      PickupMacro(index)
      page.actionMessage = "Drag VRecruit to your action bar. It stays current after each Companion sync."
    else
      page.actionMessage = reason
    end
    refreshRecruitment()
  end)
  page.createMacro:SetPoint("TOPLEFT", 0, 0)
  page.copy = recruitmentTextButton(page.actions, "Select text", 112, function()
    if not Virtuous:CanViewRecruitment() then clearRecruitment(); return end
    if page.macroText and page.macroText ~= "" then page.text:SetFocus(); page.text:HighlightText() end
  end)
  page.copy:SetPoint("TOPLEFT", 144, 0)
  page.message = label(page.content, "", 14, -228, "GameFontHighlightSmall")
  page.message:SetPoint("TOPRIGHT", -14, -228)
  page.message:SetJustifyH("LEFT")
  page.message:SetTextColor(unpack(COLORS.muted))
  page.macroIndex = 1
end

local function refreshProfessions()
  local page = window.pages.professions
  if not page or not page.rows or not page:IsShown() or not window:IsShown()
    or (window.IsVisible and not window:IsVisible()) then return end
  local professions = Virtuous.GetCharacterProfessions and Virtuous:GetCharacterProfessions() or {}
  local own = {}
  for _, profession in ipairs(professions) do
    own[#own + 1] = displayText(profession.name) .. string.format(" %d/%d", profession.rank or 0, profession.maxRank or 0)
  end
  page.own:SetText(#own > 0 and table.concat(own, "   /   ") or "Your professions are still loading.")
  local catalogue = VirtuousAddonDB.professionCatalogue or (Virtuous.GetBundledProfessionCatalogue and Virtuous:GetBundledProfessionCatalogue())
  page.credit:SetShown(type(catalogue) == "table" and catalogue.sourceUrl ~= nil)
  page.help:SetText(Virtuous.ProfessionStatus and Virtuous:ProfessionStatus() or "Waiting for guild recipe information.")
  if page.search.placeholder then page.search.placeholder:SetShown(page.search:GetText() == "") end

  local selected = page.selectedRecipe
  page.browse:SetShown(selected == nil)
  page.detail:SetShown(selected ~= nil)
  if selected then
    local crafters = Virtuous.GetProfessionCrafters and Virtuous:GetProfessionCrafters(selected, nil, true) or selected.crafters or {}
    local capacity = page.detail.visibleRows or #page.detail.rows
    local pageSize = math.max(1, capacity)
    local pages = math.max(1, math.ceil(#crafters / pageSize))
    page.crafterPage = math.max(0, math.min(page.crafterPage or 0, pages - 1))
    page.detail.title:SetText(displayText(selected.itemName or selected.name))
    page.detail.meta:SetText(displayText((selected.profession or {}).name) .. "  /  " .. string.format("%d guild crafter%s", #crafters, #crafters == 1 and "" or "s"))
    page.detail.empty:SetShown(#crafters == 0)
    page.detail.pageText:SetText(string.format("%d / %d", page.crafterPage + 1, pages))
    page.detail.previous:SetEnabled(page.crafterPage > 0)
    page.detail.next:SetEnabled(page.crafterPage + 1 < pages)
    for index, row in ipairs(page.detail.rows) do
      local crafter = index <= capacity and crafters[page.crafterPage * pageSize + index] or nil
      row.entry = crafter
      row:SetShown(crafter ~= nil)
      if crafter then
        row.character:SetText(displayText(crafter.characterName) .. (crafter.isCurrentCharacter and " (you)" or ""))
        row.discord:SetText(displayText(crafter.discordName or "Discord name unavailable"))
        local presence = Virtuous.GetCrafterPresence and Virtuous:GetCrafterPresence(crafter) or { state = "unknown" }
        row.online:SetText(presence.state == "alt" and ("On alt: " .. displayText(presence.characterName)) or presence.state == "online" and "Online" or presence.state == "offline" and "Offline" or "Unknown")
        row.online:SetTextColor(unpack(presence.whisperTarget and COLORS.green or COLORS.muted))
      end
    end
    return
  end

  local filters = page.filters
  local options = Virtuous.GetProfessionFilterOptions and Virtuous:GetProfessionFilterOptions(true) or {}
  for key, control in pairs(page.filterControls) do
    local values = options[control.optionsKey] or {}
    local chosen
    for _, option in ipairs(values) do if option.value == filters[key] then chosen = option; break end end
    if not chosen and values[1] then chosen = values[1]; filters[key] = chosen.value end
    local caption = chosen and (chosen.value == "all" and control.emptyLabel or chosen.label) or control.emptyLabel
    caption = (control.labelPrefix or "") .. caption
    if control.label then control.label:SetText(caption) else control:SetText(caption) end
    control.caption = caption
  end
  local results = Virtuous.SearchProfessionDirectory and Virtuous:SearchProfessionDirectory(page.search:GetText(), filters) or {}
  local capacity = page.visibleRows or #page.rows
  local pageSize = math.max(1, capacity)
  local pages = math.max(1, math.ceil(#results / pageSize))
  page.resultPage = math.max(0, math.min(page.resultPage or 0, pages - 1))
  page.pageText:SetText(string.format("%d / %d", page.resultPage + 1, pages))
  page.previous:SetEnabled(page.resultPage > 0)
  page.next:SetEnabled(page.resultPage + 1 < pages)
  local loading = Virtuous.IsProfessionCatalogueLoading and Virtuous:IsProfessionCatalogueLoading()
  page.summary:SetText(loading and "Loading crafts..." or string.format("%d craft%s", #results, #results == 1 and "" or "s"))
  if page.empty then page.empty:SetShown(#results == 0 and not loading) end
  for index, row in ipairs(page.rows) do
    local recipe = index <= capacity and results[page.resultPage * pageSize + index] or nil
    row.entry = recipe
    row:SetShown(recipe ~= nil)
    if recipe then
      local count = #(recipe.crafters or {})
      local canCraft = false
      for _, crafter in ipairs(recipe.crafters or {}) do
        if crafter.isCurrentCharacter then canCraft = true; break end
      end
      row.recipe:SetText(displayText(recipe.itemName or recipe.name))
      row.profession:SetText(displayText((recipe.profession or {}).name))
      row.availability:SetText(canCraft and (count > 1 and string.format("You + %d  >", count - 1) or "You can craft  >") or (count > 0 and string.format("%d available  >", count) or "None recorded"))
      row.availability:SetTextColor(unpack(count > 0 and COLORS.green or COLORS.muted))
    end
  end
end

local PROFESSION_ROW_HEIGHT = 22
local function professionText(parent, value, template)
  local font = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
  font:SetText(value or "")
  font:SetJustifyH("LEFT")
  font:SetJustifyV("MIDDLE")
  font:SetWordWrap(false)
  font:SetHeight(14)
  return font
end

local function layoutProfessionPage(page)
  local width = math.max(0, page:GetWidth() - 32)
  local height = page:GetHeight()
  page.search:SetWidth(math.max(1, width - 152))
  local gap, usable, left = 6, math.max(0, width - 24), 0
  for _, column in ipairs({ { "professionId", 0.24 }, { "category", 0.19 }, { "armorType", 0.18 }, { "slot", 0.16 }, { "sort", 0.23 } }) do
    local control = page.filterControls[column[1]]
    local size = usable * column[2]
    control:ClearAllPoints()
    control:SetPoint("TOPLEFT", page.browse, "TOPLEFT", left, -72)
    control:SetWidth(size)
    left = left + size + gap
  end
  local craftWidth, professionWidth = width * 0.53, width * 0.25
  local function columns(row, craftKey, professionKey)
    row[craftKey]:ClearAllPoints()
    row[craftKey]:SetPoint("LEFT", row, "LEFT", 8, 0)
    row[craftKey]:SetWidth(math.max(1, craftWidth - 16))
    row[professionKey]:ClearAllPoints()
    row[professionKey]:SetPoint("LEFT", row, "LEFT", craftWidth, 0)
    row[professionKey]:SetWidth(math.max(1, professionWidth - 8))
    row.availability:SetWidth(math.max(1, width - craftWidth - professionWidth - 16))
  end
  columns(page.tableHeader, "recipe", "profession")
  for _, row in ipairs(page.rows) do columns(row, "recipe", "profession") end
  page.visibleRows = math.min(#page.rows, math.max(0, math.floor((height - 141) / PROFESSION_ROW_HEIGHT)))
  for index, row in ipairs(page.rows) do row:SetShown(index <= page.visibleRows and row.entry ~= nil) end
  page.detail.visibleRows = math.min(#page.detail.rows, math.max(0, math.floor((height - 134) / PROFESSION_ROW_HEIGHT)))
  local function crafterColumns(row)
    local characterWidth, discordWidth = width * 0.38, width * 0.27
    for _, column in ipairs({ { row.character, 8, characterWidth - 16 }, { row.discord, characterWidth + 8, discordWidth - 16 }, { row.online, characterWidth + discordWidth + 8, width - characterWidth - discordWidth - 16 } }) do
      column[1]:ClearAllPoints()
      column[1]:SetPoint("LEFT", row, "LEFT", column[2], 0)
      column[1]:SetWidth(math.max(1, column[3]))
    end
  end
  crafterColumns(page.detail.header)
  for _, row in ipairs(page.detail.rows) do crafterColumns(row) end
end

local function createProfessionPage(page)
  page:SetClipsChildren(true)
  local title = professionText(page, "Professions", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -4)
  title:SetSize(200, 19)
  page.own = professionText(page, "")
  page.own:SetPoint("TOPLEFT", 16, -25)
  page.own:SetPoint("TOPRIGHT", -16, -25)
  local ownTooltip = CreateFrame("Frame", nil, page)
  ownTooltip:SetAllPoints(page.own)
  ownTooltip:EnableMouse(true)
  ownTooltip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Your professions")
    GameTooltip:AddLine(page.own:GetText(), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  ownTooltip:SetScript("OnLeave", function() GameTooltip:Hide() end)
  page.help = professionText(page, "")
  page.help:Hide()
  page.scan = button(page, "Refresh", 96, function()
    local _, reason = false, "Your profession data is still loading."
    if Virtuous.RefreshProfessionRecipes then
      _, reason = Virtuous:RefreshProfessionRecipes()
    elseif Virtuous.PullKnownProfessionRecipes then
      _, reason = Virtuous:PullKnownProfessionRecipes()
    elseif Virtuous.ScanProfessions then
      _, reason = Virtuous:ScanProfessions()
    end
    if reason then Virtuous:Notify(reason) end
    Virtuous:Refresh()
  end)
  page.scan:SetHeight(22)
  page.scan:SetPoint("TOPRIGHT", -16, -2)
  page.scan:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Recipe updates")
    GameTooltip:AddLine(page.help:GetText(), 1, 1, 1, true)
    GameTooltip:AddLine("Learned recipes are checked automatically. Your crafts appear immediately and guild recipe information updates in the background.", 0.72, 0.69, 0.62, true)
    GameTooltip:Show()
  end)
  page.scan:SetScript("OnLeave", function() GameTooltip:Hide() end)

  page.credit = CreateFrame("Button", nil, page)
  page.credit:SetSize(150, 20)
  page.credit:SetPoint("BOTTOMLEFT", 16, 0)
  local creditText = professionText(page.credit, "Data from ForeverDB.net", "GameFontNormalSmall")
  creditText:SetAllPoints(page.credit)
  page.credit:SetScript("OnClick", function()
    local catalogue = VirtuousAddonDB.professionCatalogue or (Virtuous.GetBundledProfessionCatalogue and Virtuous:GetBundledProfessionCatalogue()) or {}
    local url = catalogue.sourceUrl or "https://foreverdb.net"
    StaticPopupDialogs.VIRTUOUS_PROFESSION_SOURCE = {
      text = "Data from ForeverDB.net\nSelect and copy the source link:", button1 = OKAY or "Okay", hasEditBox = true,
      OnShow = function(dialog)
        local box = dialog.editBox or dialog.EditBox
        if box then box:SetText(url); box:HighlightText(); box:SetFocus() end
      end,
      EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
      timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    StaticPopup_Show("VIRTUOUS_PROFESSION_SOURCE")
  end)

  page.browse = CreateFrame("Frame", nil, page)
  page.browse:SetPoint("TOPLEFT", 16, 0)
  page.browse:SetPoint("BOTTOMRIGHT", -16, 0)
  local browse = page.browse
  page.search = input(browse, false, 1, 22)
  page.search:SetPoint("TOPLEFT", 0, -44)
  page.search:SetMaxLetters(120)
  page.search:SetTextInsets(8, 8, 3, 3)
  page.search.placeholder = professionText(page.search, "Search crafts or crafters...", "GameFontDisableSmall")
  page.search.placeholder:SetPoint("LEFT", 8, 0)
  page.search.placeholder:SetPoint("RIGHT", -8, 0)
  page.filters = { professionId = "all", category = "all", armorType = "all", slot = "all", availability = "all", sort = "name", background = true }
  page.filterControls = {}
  local function filter(key, optionsKey, emptyLabel)
    local control = CreateFrame("Button", nil, browse, "BackdropTemplate")
    control:SetSize(1, 22)
    applyInset(control, COLORS.background)
    control.label = professionText(control, emptyLabel)
    control.label:SetPoint("LEFT", 8, 0)
    control.label:SetPoint("RIGHT", -22, 0)
    local arrow = professionText(control, "v", "GameFontNormalSmall")
    arrow:SetPoint("RIGHT", -7, 0)
    arrow:SetWidth(9)
    arrow:SetJustifyH("CENTER")
    control.optionsKey, control.emptyLabel = optionsKey, emptyLabel
    control.labelPrefix = key == "sort" and "Sort: " or ""
    control:SetScript("OnClick", function()
      if not MenuUtil or not MenuUtil.CreateContextMenu then return end
      MenuUtil.CreateContextMenu(control, function(_, rootDescription)
        local options = Virtuous.GetProfessionFilterOptions and Virtuous:GetProfessionFilterOptions(true) or {}
        for _, entry in ipairs(options[optionsKey] or {}) do
          local value = entry.value
          rootDescription:CreateRadio(entry.label, function() return page.filters[key] == value end, function()
            page.filters[key] = value
            page.resultPage = 0
            refreshProfessions()
          end)
        end
      end)
    end)
    control:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(control.caption or emptyLabel)
      GameTooltip:Show()
    end)
    control:SetScript("OnLeave", function() GameTooltip:Hide() end)
    page.filterControls[key] = control
  end
  filter("availability", "availability", "All recipes")
  page.filterControls.availability:SetPoint("TOPRIGHT", 0, -44)
  page.filterControls.availability:SetWidth(144)
  filter("professionId", "professions", "All professions")
  filter("category", "categories", "All types")
  filter("armorType", "armorTypes", "All armour")
  filter("slot", "slots", "All slots")
  filter("sort", "sort", "Name")

  local function header(parent, y)
    local frame = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    frame:SetPoint("TOPLEFT", 0, -y)
    frame:SetPoint("TOPRIGHT", 0, -y)
    frame:SetHeight(16)
    frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    frame:SetBackdropColor(0.13, 0.12, 0.10, 0.8)
    return frame
  end
  page.tableHeader = header(browse, 98)
  page.tableHeader.recipe = professionText(page.tableHeader, "CRAFT", "GameFontNormalSmall")
  page.tableHeader.profession = professionText(page.tableHeader, "PROFESSION", "GameFontNormalSmall")
  page.tableHeader.availability = professionText(page.tableHeader, "GUILD CRAFTERS", "GameFontNormalSmall")
  page.tableHeader.availability:SetPoint("RIGHT", -8, 0)
  page.tableHeader.availability:SetWidth(112)
  page.tableHeader.availability:SetJustifyH("RIGHT")
  browse.viewport = CreateFrame("Frame", nil, browse)
  browse.viewport:SetPoint("TOPLEFT", 0, -115)
  browse.viewport:SetPoint("BOTTOMRIGHT", 0, 26)
  browse.viewport:SetClipsChildren(true)
  page.empty = professionText(browse.viewport, "No matching crafts. Change the search or filters.")
  page.empty:SetPoint("TOPLEFT", 8, -8)
  page.empty:SetPoint("TOPRIGHT", -8, -8)
  page.rows = {}
  local function stripedRow(parent, index)
    local row = CreateFrame("Button", nil, parent, "BackdropTemplate")
    row:SetPoint("TOPLEFT", 0, -(index - 1) * PROFESSION_ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * PROFESSION_ROW_HEIGHT)
    row:SetHeight(PROFESSION_ROW_HEIGHT)
    row:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    row:SetBackdropColor(0.08, 0.075, 0.06, index % 2 == 1 and 0.75 or 0.25)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    return row
  end
  for index = 1, 12 do
    local row = stripedRow(browse.viewport, index)
    row.recipe, row.profession = professionText(row, ""), professionText(row, "")
    row.profession:SetTextColor(unpack(COLORS.muted))
    row.availability = professionText(row, "")
    row.availability:SetPoint("RIGHT", -8, 0)
    row.availability:SetWidth(112)
    row.availability:SetJustifyH("RIGHT")
    row:SetScript("OnClick", function()
      if row.entry then page.selectedRecipe = row.entry; page.crafterPage = 0; refreshProfessions() end
    end)
    row:SetScript("OnEnter", function(self)
      local recipe = row.entry
      if not recipe then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(displayText(recipe.itemName or recipe.name))
      local meta = { displayText((recipe.profession or {}).name) }
      if recipe.armorType then meta[#meta + 1] = displayText(recipe.armorType) end
      if recipe.slot then meta[#meta + 1] = displayText(recipe.slot) end
      if recipe.requiredSkill then meta[#meta + 1] = "Skill " .. tostring(recipe.requiredSkill) end
      GameTooltip:AddLine(table.concat(meta, " / "), 0.72, 0.69, 0.62, true)
      if recipe.description then GameTooltip:AddLine(displayText(recipe.description), 1, 1, 1, true) end
      GameTooltip:AddLine("Click to view guild crafters.", 1, 0.82, 0.2)
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    page.rows[index] = row
  end
  local function pager(parent, target, key)
    target.previous = button(parent, "<", 22, function() page[key] = math.max(0, (page[key] or 0) - 1); refreshProfessions() end)
    target.previous:SetHeight(20)
    target.previous:SetPoint("BOTTOMRIGHT", -104, 0)
    target.pageText = professionText(parent, "", "GameFontNormalSmall")
    target.pageText:SetPoint("BOTTOMRIGHT", -30, 3)
    target.pageText:SetWidth(68)
    target.pageText:SetJustifyH("CENTER")
    target.next = button(parent, ">", 22, function() page[key] = (page[key] or 0) + 1; refreshProfessions() end)
    target.next:SetHeight(20)
    target.next:SetPoint("BOTTOMRIGHT", 0, 0)
  end
  page.resultPage = 0
  pager(browse, page, "resultPage")
  page.summary = professionText(browse, "", "GameFontNormalSmall")
  page.summary:SetPoint("BOTTOMRIGHT", -140, 3)
  page.summary:SetWidth(100)
  page.summary:SetJustifyH("RIGHT")
  page.summary:SetTextColor(unpack(COLORS.muted))
  page.search:SetScript("OnTextChanged", function() page.resultPage = 0; refreshProfessions() end)

  local detail = CreateFrame("Frame", nil, page)
  detail:SetPoint("TOPLEFT", 16, -44)
  detail:SetPoint("BOTTOMRIGHT", -16, 0)
  page.detail = detail
  detail.back = button(detail, "< All crafts", 86, function() page.selectedRecipe = nil; refreshProfessions() end)
  detail.back:SetHeight(22)
  detail.back:SetPoint("TOPLEFT", 0, 0)
  detail.title = professionText(detail, "", "GameFontNormal")
  detail.title:SetPoint("TOPLEFT", 96, -3)
  detail.title:SetPoint("TOPRIGHT", 0, -3)
  detail.title:SetHeight(18)
  detail.meta = professionText(detail, "")
  detail.meta:SetPoint("TOPLEFT", 0, -29)
  detail.meta:SetPoint("TOPRIGHT", 0, -29)
  detail.meta:SetTextColor(unpack(COLORS.muted))
  detail.header = header(detail, 47)
  detail.header.character = professionText(detail.header, "CHARACTER", "GameFontNormalSmall")
  detail.header.character:SetPoint("LEFT", 8, 0)
  detail.header.character:SetPoint("RIGHT", detail.header, "CENTER", -8, 0)
  detail.header.discord = professionText(detail.header, "DISCORD", "GameFontNormalSmall")
  detail.header.discord:SetPoint("LEFT", detail.header, "CENTER", 8, 0)
  detail.header.discord:SetPoint("RIGHT", -8, 0)
  detail.header.online = professionText(detail.header, "ONLINE", "GameFontNormalSmall")
  detail.viewport = CreateFrame("Frame", nil, detail)
  detail.viewport:SetPoint("TOPLEFT", 0, -64)
  detail.viewport:SetPoint("BOTTOMRIGHT", 0, 26)
  detail.viewport:SetClipsChildren(true)
  detail.empty = professionText(detail.viewport, "No guild crafter has recorded this recipe yet.")
  detail.empty:SetPoint("TOPLEFT", 8, -8)
  detail.empty:SetPoint("TOPRIGHT", -8, -8)
  detail.rows = {}
  for index = 1, 12 do
    local row = stripedRow(detail.viewport, index)
    row.character, row.discord, row.online = professionText(row, ""), professionText(row, ""), professionText(row, "")
    row.character:SetPoint("LEFT", 8, 0)
    row.character:SetPoint("RIGHT", row, "CENTER", -8, 0)
    row.discord:SetPoint("LEFT", row, "CENTER", 8, 0)
    row.discord:SetPoint("RIGHT", -8, 0)
    row:RegisterForClicks("LeftButtonUp")
    row:SetScript("OnClick", function()
      if row.entry and Virtuous.OpenCrafterWhisper then Virtuous:OpenCrafterWhisper(row.entry); refreshProfessions() end
    end)
    row:SetScript("OnEnter", function(self)
      if not row.entry then return end
      local presence = Virtuous.GetCrafterPresence and Virtuous:GetCrafterPresence(row.entry) or { state = "unknown" }
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(displayText(row.entry.characterName))
      if row.entry.discordName and row.entry.discordName ~= "" then GameTooltip:AddLine("Discord: " .. displayText(row.entry.discordName), 1, 1, 1, true) end
      if presence.whisperTarget and not presence.isCurrentCharacter then
        GameTooltip:AddLine("Click to whisper " .. displayText(presence.characterName) .. ".", 0.38, 0.78, 0.42, true)
        if presence.state == "alt" then GameTooltip:AddLine("Online on a linked alternate character.", 0.72, 0.69, 0.62, true) end
      else
        GameTooltip:AddLine(presence.isCurrentCharacter and "This is your character." or presence.state == "unknown" and "Waiting for guild presence information." or "No linked character is currently online.", 0.72, 0.69, 0.62, true)
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    detail.rows[index] = row
  end
  pager(detail, detail, "crafterPage")
  page:SetScript("OnSizeChanged", function() layoutProfessionPage(page); refreshProfessions() end)
  layoutProfessionPage(page)
end

local professionRefreshAt
function Virtuous:ProfessionSharingRefreshNeeded()
  if window and GetTime then professionRefreshAt = professionRefreshAt or (GetTime() + 3) end
end

function Virtuous:Refresh()
  if not window then return end
  if self.IsGuildMember and not self:IsGuildMember() then
    clearRecruitment()
    hideCompanion()
    refreshSideTabVisibility()
    return
  end
  refreshTabVisibility()
  if activePage == "professions" and self.ProfessionStatus then
    window.status:SetText(self:ProfessionStatus())
  else
    window.status:SetText(self:SyncSummary() .. string.format("  |  %d queued locally", self:PendingCount()))
  end
  refreshTicketOverview()
  refreshTicketDetail()
  refreshRaids()
  refreshProfessions()
  if activePage == "professions" then professionRefreshAt = nil end
  refreshOfficer()
  refreshRecruitment()
end

local function visibleBlizzardTabs(frame)
  local visible = {}
  -- Optional native tabs differ between clients. Do not iterate a sparse
  -- frame array: an absent earlier tab would skip every later one.
  for _, key in ipairs(NATIVE_TAB_KEYS) do
    local tab = frame[key]
    if tab and tab:IsShown() then table.insert(visible, tab) end
  end
  return visible
end

local function lastBlizzardTab(frame)
  local visible = visibleBlizzardTabs(frame)
  return visible[#visible]
end

local function blizzardTabStep(frame)
  local visible = visibleBlizzardTabs(frame)
  local last = visible[#visible]
  local previous = visible[#visible - 1]
  if last and previous then
    local lastTop, previousTop = last:GetTop(), previous:GetTop()
    if lastTop and previousTop and previousTop > lastTop then
      return previousTop - lastTop
    end
  end
  return last and (last:GetHeight() + 4) or 42
end

anchorTabs = function(frame)
  if not window then return end
  -- Blizzard changes which native buttons report themselves as shown while it
  -- refreshes pages. Capture the original last guild tab once so Companion
  -- buttons never jump when their content is selected.
  if not window.nativeTabAnchor then window.nativeTabAnchor = lastBlizzardTab(frame) end
  local previous = window.nativeTabAnchor
  -- Custom tabs need a little more breathing room than Blizzard's tightly
  -- packed native strip, especially when the checked border is visible.
  local step = blizzardTabStep(frame)
  for _, name in ipairs({ "companion", "officer", "recruitment" }) do
    local tab = window.tabs[name]
    if tab and tab:IsShown() then
      tab:ClearAllPoints()
      -- Continue Blizzard's measured top-to-top rhythm. This stays aligned
      -- across UI scales and different CommunitiesFrame template sizes.
      if previous then tab:SetPoint("TOPLEFT", previous, "TOPLEFT", 0, -step)
      else tab:SetPoint("TOPLEFT", frame, "TOPRIGHT", 0, -36) end
      previous = tab
    end
  end
end

local function createSideTab(frame, name)
  local data = TAB_DATA[name]
  local tab = CreateFrame("CheckButton", "VirtuousCompanion" .. name .. "Tab", frame, "CommunitiesFrameTabTemplate")
  -- Match Blizzard's own side tabs. Forcing these onto DIALOG made them draw
  -- over member context panels, dropdowns, and other native popups.
  local nativeTab = lastBlizzardTab(frame)
  tab:SetFrameStrata(nativeTab and nativeTab:GetFrameStrata() or frame:GetFrameStrata())
  -- Keep a deliberately low level as a fallback for clients whose member
  -- detail frame is not exposed under the usual global names.
  tab:SetFrameLevel(frame:GetFrameLevel() + 1)
  local icon = tab.Icon or tab.icon or tab.IconTexture
  if icon then icon:SetTexture(data.icon) end
  tab:SetScript("OnClick", function() showPage(name) end)
  tab:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Virtuous Companion")
    GameTooltip:AddLine(data.label, 1, 1, 1)
    GameTooltip:Show()
  end)
  tab:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return tab
end

local function loadCommunities()
  if CommunitiesFrame then return CommunitiesFrame end
  if C_AddOns and C_AddOns.LoadAddOn then pcall(C_AddOns.LoadAddOn, "Blizzard_Communities")
  elseif LoadAddOn then pcall(LoadAddOn, "Blizzard_Communities") end
  return CommunitiesFrame
end

local function refreshCommunitiesTabs()
  anchorTabs(guildFrameRoot)
  if window and window:IsShown() then
    replaceNativeHost()
    hideNativeGuildContent()
  end
  -- Blizzard rechecks its current display-mode tab during every refresh.
  setTabState()
end

function Virtuous:CreateWindow()
  if self.IsGuildMember and not self:IsGuildMember() then return false end
  if window then return true end
  local guildFrame = loadCommunities()
  if not guildFrame then return false end
  if self.InstallDiscordRoster then self:InstallDiscordRoster(guildFrame) end

  guildFrameRoot = guildFrame
  companionHost = guildFrame.GuildBenefitsFrame
  if not companionHost then return false end

  window = CreateFrame("Frame", "VirtuousCompanionGuildPanel", companionHost)
  window:SetAllPoints(companionHost)
  window:SetFrameLevel(companionHost:GetFrameLevel() + 10)
  window:EnableMouse(true)

  -- Blizzard refreshes guild pages after a tab is selected. Prevent those
  -- delayed refreshes from putting the removed native controls back underneath
  -- the Companion content. Normal tabs release the replacement on mouse-down.
  for _, key in ipairs(NATIVE_CONTENT_KEYS) do
    if guildFrame[key] ~= companionHost then suppressNativeOnShow(guildFrame[key]) end
  end
  suppressNativeOnShow(CommunitiesFrameGuildDetailsFrame)
  for _, child in ipairs({ companionHost:GetChildren() }) do suppressNativeOnShow(child) end

  window.tabs = { companion = createSideTab(guildFrame, "companion"), officer = createSideTab(guildFrame, "officer"), recruitment = createSideTab(guildFrame, "recruitment") }
  window.tabs.officer:Hide()
  window.tabs.recruitment:Hide()
  for _, detailFrame in ipairs(memberDetailFrames()) do
    if detailFrame.HookScript and not detailFrame.VirtuousTabVisibilityHook then
      detailFrame.VirtuousTabVisibilityHook = true
      detailFrame:HookScript("OnShow", refreshSideTabVisibility)
      detailFrame:HookScript("OnHide", refreshSideTabVisibility)
    end
  end
  -- Some clients create the member-detail frame lazily, after Companion is
  -- initialized. Watch its visibility at a low frequency so those variants
  -- still hide the side tabs while the panel overlaps them.
  window.tabVisibilityWatcher = CreateFrame("Frame")
  window.tabVisibilityWatcher.elapsed = 0
  window.tabVisibilityWatcher.lastShown = false
  window.tabVisibilityWatcher:SetScript("OnUpdate", function(self, elapsed)
    self.elapsed = self.elapsed + elapsed
    if self.elapsed < 0.1 then return end
    self.elapsed = 0
    local shown = memberDetailShown()
    if shown ~= self.lastShown then self.lastShown = shown; refreshSideTabVisibility() end
    if professionRefreshAt and GetTime() >= professionRefreshAt and activePage == "professions"
      and window:IsShown() and (not window.IsVisible or window:IsVisible()) then
      professionRefreshAt = nil
      if Virtuous.ProfessionStatus then window.status:SetText(Virtuous:ProfessionStatus()) end
      refreshProfessions()
    end
  end)
  window.nativeTabAnchor = lastBlizzardTab(guildFrame)
  anchorTabs(guildFrame)
  for _, key in ipairs(NATIVE_TAB_KEYS) do
    local tab = guildFrame[key]
    if tab and tab.HookScript then
      -- Release the native panes before Blizzard handles the click, so its
      -- selected guild page becomes the sole content again.
      -- UpdateCommunitiesTabs hides and re-shows every native tab. Doing that
      -- during mouse-down cancels the pressed button's pending native click.
      tab:HookScript("OnMouseDown", function() hideCompanion(false) end)
      tab:HookScript("OnClick", function() hideCompanion() end)
    end
  end
  if guildFrame.UpdateCommunitiesTabs and hooksecurefunc then
    hooksecurefunc(guildFrame, "UpdateCommunitiesTabs", refreshCommunitiesTabs)
  end

  window.memberNavigation = CreateFrame("Frame", nil, window)
  -- Keep inherited Companion visibility, but place the controls in the grey
  -- guild header above the content host. Child frames are not clipped here.
  window.memberNavigation:SetPoint("TOPLEFT", companionHost, "TOPLEFT", 16, 31)
  window.memberNavigation:SetPoint("TOPRIGHT", companionHost, "TOPRIGHT", -16, 31)
  window.memberNavigation:SetHeight(24)
  window.memberButtons = {}
  for index, entry in ipairs({ { "tickets", "Tickets", 84 }, { "raids", "Raid signups", 116 }, { "professions", "Professions", 108 } }) do
    local name = entry[1]
    local control = navigationButton(window.memberNavigation, entry[2], entry[3], function() showPage(name) end)
    if index == 1 then control:SetPoint("LEFT", 0, 0)
    else control:SetPoint("LEFT", window.memberButtons[index == 2 and "tickets" or "raids"], "RIGHT", 12, 0) end
    window.memberButtons[name] = control
  end
  window.status = window:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  window.status:SetPoint("BOTTOMLEFT", 16, 9)
  window.status:SetTextColor(unpack(COLORS.muted))

  window.pages = {}
  for _, name in ipairs({ "tickets", "raids", "professions", "officer", "recruitment" }) do
    local page = CreateFrame("Frame", nil, window)
    page:SetPoint("TOPLEFT", 0, -3)
    page:SetPoint("BOTTOMRIGHT", 0, 23)
    page:SetFrameLevel(205)
    window.pages[name] = page
  end

  createRecruitmentPage(window.pages.recruitment)

  local officer = window.pages.officer
  label(officer, "Guild ranks", 16, -7, "GameFontNormalLarge")
  local officerHelp = label(officer, "Only rank mismatches are listed. Each click changes one rank step.", 16, -30, "GameFontHighlightSmall")
  officerHelp:SetTextColor(unpack(COLORS.muted))
  officer.summary = label(officer, "Waiting for guild roster...", 16, -55, "GameFontNormal")
  officer.summary:SetTextColor(unpack(COLORS.gold))
  officer.issuePage = 0
  officer.previous = button(officer, "Prev", 54, function() officer.issuePage = math.max(0, officer.issuePage - 1); refreshOfficer() end)
  officer.previous:SetPoint("TOPRIGHT", -126, -3)
  officer.pageText = officer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  officer.pageText:SetPoint("TOPRIGHT", -70, -10)
  officer.pageText:SetWidth(52)
  officer.pageText:SetJustifyH("CENTER")
  officer.next = button(officer, "Next", 54, function() officer.issuePage = officer.issuePage + 1; refreshOfficer() end)
  officer.next:SetPoint("TOPRIGHT", -16, -3)
  officer.warning = label(officer, "Guild rank order differs. Rank changes are disabled.", 16, -55, "GameFontHighlightSmall")
  officer.warning:SetTextColor(1, 0.35, 0.25)
  officer.warning:SetWidth(540)
  officer.empty = label(officer, "No confirmed rank mismatches.", 28, -104, "GameFontHighlight")
  officer.empty:SetTextColor(unpack(COLORS.green))
  officer.header = CreateFrame("Frame", nil, officer)
  officer.header:SetPoint("TOPLEFT", 16, -80)
  officer.header:SetPoint("TOPRIGHT", -16, -80)
  officer.header:SetHeight(15)
  for _, column in ipairs({ { "CHARACTER", 10 }, { "CURRENT", 184 }, { "EXPECTED", 301 } }) do
    local heading = label(officer.header, column[1], column[2], 0, "GameFontNormalSmall")
    heading:SetTextColor(unpack(COLORS.muted))
  end
  officer.rows = {}
  for index = 1, 5 do
    local row = CreateFrame("Frame", nil, officer, "BackdropTemplate")
    row:SetPoint("TOPLEFT", 16, -98 - ((index - 1) * 37))
    row:SetPoint("TOPRIGHT", officer, "TOPRIGHT", -16, -98 - ((index - 1) * 37))
    row:SetHeight(33)
    applyInset(row)
    row.name = label(row, "", 10, -11, "GameFontHighlightSmall")
    row.name:SetWidth(166)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.current = label(row, "", 184, -11, "GameFontHighlightSmall")
    row.current:SetTextColor(unpack(COLORS.muted))
    row.current:SetWidth(90)
    row.current:SetJustifyH("LEFT")
    local arrow = label(row, ">", 280, -11, "GameFontHighlightSmall")
    arrow:SetTextColor(unpack(COLORS.muted))
    row.expected = label(row, "", 301, -11, "GameFontNormalSmall")
    row.expected:SetTextColor(unpack(COLORS.gold))
    row.expected:SetWidth(96)
    row.expected:SetJustifyH("LEFT")
    row:EnableMouse(true)
    row:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText((tostring(self.tooltipName or ""):gsub("|", "||")))
      GameTooltip:AddLine(tostring(self.tooltipReason or "Database assignment"), 1, 0.82, 0.2)
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.action = Virtuous:CreateGuildRankActionButton(row)
    row.action:SetSize(82, 24)
    row.action:SetPoint("RIGHT", -9, 0)
    officer.rows[index] = row
  end

  local rosterEvents = CreateFrame("Frame")
  rosterEvents:RegisterEvent("GUILD_ROSTER_UPDATE")
  rosterEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
  rosterEvents:RegisterEvent("ADDON_ACTION_BLOCKED")
  rosterEvents:RegisterEvent("ADDON_ACTION_FORBIDDEN")
  rosterEvents:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then Virtuous:GuildRankActionBlocked(...)
    elseif event == "GUILD_ROSTER_UPDATE" then Virtuous:CheckPendingGuildRankChange() end
    if window and window:IsShown() then refreshOfficer() end
  end)

  local tickets = window.pages.tickets
  window.ticketTitle = label(tickets, "Tickets", 16, -7, "GameFontNormalLarge")
  window.ticketHelp = label(tickets, "Your active requests and absence tickets.", 16, -30, "GameFontHighlightSmall")
  window.ticketHelp:SetTextColor(unpack(COLORS.muted))
  window.ticketNew = button(tickets, "New ticket", 108, function() showTicketView("form") end)
  window.ticketNew:SetPoint("TOPRIGHT", -16, -3)
  window.ticketBack = button(tickets, "Back to overview", 132, function() showTicketView("overview") end)
  window.ticketBack:SetPoint("TOPRIGHT", -16, -3)

  window.ticketViews = {}
  local overview = CreateFrame("Frame", nil, tickets)
  overview:SetAllPoints()
  window.ticketViews.overview = overview

  window.ticketCounts = {}
  local materialCount = CreateFrame("Frame", nil, overview, "BackdropTemplate")
  materialCount:SetPoint("TOPLEFT", 16, -58)
  materialCount:SetPoint("TOPRIGHT", overview, "TOP", -5, -58)
  materialCount:SetHeight(58)
  applyInset(materialCount)
  local materialCountLabel = label(materialCount, "ACTIVE MATERIAL REQUESTS", 12, -10, "GameFontNormalSmall")
  materialCountLabel:SetTextColor(unpack(COLORS.muted))
  window.ticketCounts.materials = label(materialCount, "0", 12, -29, "GameFontNormalLarge")
  window.ticketCounts.materials:SetTextColor(unpack(COLORS.gold))

  local absenceCount = CreateFrame("Frame", nil, overview, "BackdropTemplate")
  absenceCount:SetPoint("TOPLEFT", overview, "TOP", 5, -58)
  absenceCount:SetPoint("TOPRIGHT", -16, -58)
  absenceCount:SetHeight(58)
  applyInset(absenceCount)
  local absenceCountLabel = label(absenceCount, "ACTIVE ABSENCE TICKETS", 12, -10, "GameFontNormalSmall")
  absenceCountLabel:SetTextColor(unpack(COLORS.muted))
  window.ticketCounts.absence = label(absenceCount, "0", 12, -29, "GameFontNormalLarge")
  window.ticketCounts.absence:SetTextColor(unpack(COLORS.gold))

  window.ticketLists = {}
  window.ticketLists.materials = createTicketList(overview, "material", "YOUR MATERIAL REQUESTS")
  window.ticketLists.materials:SetPoint("TOPLEFT", 16, -126)
  window.ticketLists.materials:SetPoint("BOTTOMRIGHT", overview, "BOTTOM", -5, 8)
  window.ticketLists.absence = createTicketList(overview, "absence", "YOUR ABSENCE TICKETS")
  window.ticketLists.absence:SetPoint("TOPLEFT", overview, "TOP", 5, -126)
  window.ticketLists.absence:SetPoint("BOTTOMRIGHT", -16, 8)

  local ticketDetail = CreateFrame("Frame", nil, tickets)
  ticketDetail:SetAllPoints()
  window.ticketViews.detail = ticketDetail
  window.ticketDetail = ticketDetail
  ticketDetail.status = label(ticketDetail, "", 16, -58, "GameFontNormal")
  ticketDetail.status:SetTextColor(unpack(COLORS.gold))
  ticketDetail.meta = label(ticketDetail, "", 16, -79, "GameFontHighlightSmall")
  ticketDetail.meta:SetTextColor(unpack(COLORS.muted))
  local conversation = CreateFrame("Frame", nil, ticketDetail, "BackdropTemplate")
  conversation:SetPoint("TOPLEFT", 16, -103)
  conversation:SetPoint("BOTTOMRIGHT", -16, 85)
  applyInset(conversation)
  ticketDetail.messages = {}
  for index = 1, 4 do
    local line = label(conversation, "", 10, -10 - ((index - 1) * 40), "GameFontHighlightSmall")
    line:SetPoint("TOPRIGHT", -10, -10 - ((index - 1) * 40))
    line:SetHeight(36)
    line:SetJustifyH("LEFT")
    line:SetJustifyV("TOP")
    line:SetWordWrap(true)
    ticketDetail.messages[index] = line
  end
  ticketDetail.empty = label(conversation, "No replies yet. New Discord and website messages appear after the next helper sync.", 10, -12, "GameFontHighlightSmall")
  ticketDetail.empty:SetTextColor(unpack(COLORS.muted))
  ticketDetail.empty:SetPoint("TOPRIGHT", -10, -12)
  ticketDetail.reply = input(ticketDetail, true, 415, 48)
  ticketDetail.reply:SetPoint("BOTTOMLEFT", 16, 28)
  ticketDetail.reply:SetMaxLetters(1000)
  ticketDetail.send = button(ticketDetail, "Queue reply", 112, function()
    local ok, reason = Virtuous:QueueTicketReply(selectedTicket, ticketDetail.reply:GetText())
    if ok then ticketDetail.reply:SetText("") else Virtuous:Notify(reason) end
  end)
  ticketDetail.send:SetPoint("BOTTOMRIGHT", -16, 40)
  ticketDetail.closed = label(ticketDetail, "This ticket is closed. Reopen it in Discord to answer.", 16, -14, "GameFontNormalSmall")
  ticketDetail.closed:SetTextColor(1, 0.35, 0.25)

  local ticketForm = CreateFrame("Frame", nil, tickets)
  ticketForm:SetAllPoints()
  window.ticketViews.form = ticketForm
  window.ticketButtons = {}
  window.ticketButtons.materials = button(ticketForm, "Materials", 100, function() showTicketMode("materials") end)
  window.ticketButtons.materials:SetPoint("TOPLEFT", 16, -52)
  window.ticketButtons.absence = button(ticketForm, "Absence", 100, function() showTicketMode("absence") end)
  window.ticketButtons.absence:SetPoint("TOPLEFT", 121, -52)
  window.ticketSections = {}

  local materials = CreateFrame("Frame", nil, ticketForm)
  materials:SetAllPoints()
  window.ticketSections.materials = materials
  materials.items = field(materials, "ITEMS AND QUANTITIES", 16, -86, 520, 32, true, 1000)
  materials.purpose = field(materials, "WHAT ARE THEY FOR?", 16, -136, 520, 32, true, 1000)
  materials.bis = field(materials, "BIS / REFERENCE (OPTIONAL)", 16, -186, 520, 24, false, 1000)
  materials.notes = field(materials, "NOTES (OPTIONAL)", 16, -226, 520, 24, false, 1000)
  local materialSubmit = button(materials, "Queue request", 126, function()
    local ok, reason = Virtuous:QueueMaterialTicket(materials.items:GetText(), materials.purpose:GetText(), materials.bis:GetText(), materials.notes:GetText())
    if ok then
      materials.items:SetText(""); materials.purpose:SetText(""); materials.bis:SetText(""); materials.notes:SetText("")
      showTicketView("overview")
    else Virtuous:Notify(reason) end
  end)
  materialSubmit:SetPoint("TOPRIGHT", -16, -266)

  local absence = CreateFrame("Frame", nil, ticketForm)
  absence:SetAllPoints()
  window.ticketSections.absence = absence
  absence.firstDate = field(absence, "FIRST DAY (YYYY-MM-DD)", 16, -92, 250, 26, false, 10)
  absence.lastDate = field(absence, "LAST DAY (YYYY-MM-DD)", 286, -92, 250, 26, false, 10)
  absence.reason = field(absence, "REASON", 16, -142, 520, 66, true, 1000)
  local absenceSubmit = button(absence, "Queue absence", 126, function()
    local ok, reason = Virtuous:QueueAbsenceTicket(absence.firstDate:GetText(), absence.lastDate:GetText(), absence.reason:GetText())
    if ok then
      absence.firstDate:SetText(""); absence.lastDate:SetText(""); absence.reason:SetText("")
      showTicketView("overview")
    else Virtuous:Notify(reason) end
  end)
  absenceSubmit:SetPoint("TOPRIGHT", -16, -232)

  local raids = window.pages.raids
  label(raids, "Raid signups", 16, -7, "GameFontNormalLarge")
  local raidHelp = label(raids, "Sign up with your Main and specialization saved on virtuous.dk.", 16, -30, "GameFontHighlightSmall")
  raidHelp:SetTextColor(unpack(COLORS.muted))
  raids.empty = label(raids, "Waiting for raid data from your desktop Companion or a guild member.", 28, -104, "GameFontHighlight")
  raids.empty:SetTextColor(unpack(COLORS.muted))
  raids.rows = {}
  for index = 1, 3 do
    local row = CreateFrame("Frame", nil, raids, "BackdropTemplate")
    row:SetPoint("TOPLEFT", 16, -54 - ((index - 1) * 82))
    row:SetPoint("TOPRIGHT", raids, "TOPRIGHT", -16, -54 - ((index - 1) * 82))
    row:SetHeight(76)
    applyInset(row)
    row.title = label(row, "", 12, -8, "GameFontHighlight")
    row.team = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.team:SetPoint("TOPRIGHT", -12, -9)
    row.team:SetTextColor(unpack(COLORS.gold))
    row.meta = label(row, "", 12, -29, "GameFontNormalSmall")
    row.meta:SetTextColor(unpack(COLORS.muted))
    row.character = label(row, "", 12, -49, "GameFontHighlightSmall")
    row.status = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.status:SetPoint("TOPRIGHT", -12, -29)
    row.status:SetTextColor(unpack(COLORS.green))
    row.action = button(row, "Sign up", 82, function()
      local action = row.raid and not row.raid.guildShared and row.raid.mySignup and "withdraw" or "signup"
      local result = row.raid and row.raid.guildShared and VirtuousAddonDB.actionRelayStatus and VirtuousAddonDB.actionRelayStatus[tostring(row.raid.id)]
      if result and result.status == "accepted" and result.action == "signup" then action = "withdraw" end
      local ok, reason = Virtuous:QueueRaidSignup(row.raid, action)
      if not ok then Virtuous:Notify(reason) end
    end)
    row.action:SetPoint("BOTTOMRIGHT", -10, 8)
    row.withdraw = button(row, "Withdraw", 82, function()
      local ok, reason = Virtuous:QueueRaidSignup(row.raid, "withdraw")
      if not ok then Virtuous:Notify(reason) end
    end)
    row.withdraw:SetPoint("RIGHT", row.action, "LEFT", -6, 0)
    row.withdraw:Hide()
    raids.rows[index] = row
  end

  createProfessionPage(window.pages.professions)

  window:Hide()
  showTicketView("overview")
  self:Refresh()
  return true
end

function Virtuous:Toggle()
  if self.IsGuildMember and not self:IsGuildMember() then self:Notify("Virtuous Companion is only available on characters in the Virtuous guild."); return end
  if not self:CreateWindow() then self:Notify("The Guild & Communities window is not available in this client."); return end
  local guildFrame = window:GetParent()
  if not guildFrame:IsShown() and ToggleGuildFrame then ToggleGuildFrame() end
  showPage(activePage)
end

SLASH_VIRTUOUS1 = "/virtuous"
SLASH_VIRTUOUS2 = "/vt"
SlashCmdList.VIRTUOUS = function() Virtuous:Toggle() end
