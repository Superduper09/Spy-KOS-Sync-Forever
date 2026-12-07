SpyStats = Spy:NewModule("SpyStats", "AceTimer-3.0")
local L = LibStub("AceLocale-3.0"):GetLocale("Spy", true)

local Spy = Spy
local Data = SpyData

local GUI = {}
local units = {
    recent = {},
    display = {},
}

local PAGE_SIZE = 34
local TAB_PLAYER = 1
local VIEW_PLAYER_HISTORY = 1
local COLOR_NORMAL = {1, 1, 1}
local COLOR_KOS = {1, 0, 0}
local COLOR_SAME_FACTION = {0, 1, 0}

GUI.ListFrameLines = {
    [VIEW_PLAYER_HISTORY] = {},
}
GUI.ListFrameFields = {
    [VIEW_PLAYER_HISTORY] = {},
}

local SORT = {
    ["SpyStatsPlayersNameSort"] = "name",
    ["SpyStatsPlayersLevelSort"] = "level",
    ["SpyStatsPlayersClassSort"] = "class",
    ["SpyStatsPlayersGuildSort"] = "guild",
    ["SpyStatsPlayersWinsSort"] = "wins",
    ["SpyStatsPlayersLosesSort"] = "loses",	
    ["SpyStatsTimeSort"] = "time",	
}

function SpyStats:OnInitialize()
    -- create lookup tables for all GUI list lines and buttons
    local views = {
        [VIEW_PLAYER_HISTORY] = "SpyStatsPlayerHistoryFrameListFrame",
    }

    for view, frame in pairs(views) do
        GUI.ListFrameLines[view] = {}
        setmetatable(GUI.ListFrameLines[view], {
            __index = function(t, k)
                local b = _G[views[view].."Line"..k]
                if b then
                    rawset(t, k, b)
                    return b
                end
            end,
        })

        for line = 1, PAGE_SIZE do
            GUI.ListFrameFields[view][line] = {}
            setmetatable(GUI.ListFrameFields[view][line], {
                __index = function(t, k)
                    local f = _G[views[view].."Line"..line..k]
                    if f then
                        rawset(t, k, f)
                        return f
                    end
                end,
            })
        end
    end

    -- set initial view
    self.sortBy = "time"	
    self.view = VIEW_PLAYER_HISTORY

    -- localization
    SpyStatsKosCheckboxText:SetText(L["KOS"])
    SpyStatsWinsLosesCheckboxText:SetText(L["Won/Lost"])
    SpyStatsReasonCheckboxText:SetText(L["Reason"])
    SpyStatsSyncButton:SetText(L["SyncKOS"])
    SpyStatsForceSyncButton:SetText(L["ForceSyncKOS"])

    table.insert(UISpecialFrames, "SpyStatsFrame")
    self:CreateWatchedTab()
end

function SpyStats:OnDisable()
    self:Hide()
end

function SpyStats:Show()
    SpyStatsFilterBox:SetText("")
    SpyStatsKosCheckbox:SetChecked(false)
    SpyStatsWinsLosesCheckbox:SetChecked(false)
    SpyStatsReasonCheckbox:SetChecked(false)
	local HonorKills, _, HighestRank = GetPVPLifetimeStats("player")
	SpyStatsHonorKillsText:SetText(L["HonorKills"]..":  "..HonorKills)
--	SpyStatsHonorKillsText:SetText(L["HonorKills"]..":  "..GetStatistic(588))
--	SpyStatsPvPDeathsText:SetText(L["PvPDeaths"]..":  "..GetStatistic(1501))
    SpyStatsFrame:Show()
    self:Recalulate()
    self:ScheduleRepeatingTimer("Refresh", 1)
end

function SpyStats:Hide()
    self:CancelAllTimers()
    SpyStatsFrame:Hide()
    self:Cleanup()
end

function SpyStats:Toggle()
    if SpyStatsFrame:IsShown() then
        self:Hide()
    else
        self:Show()
    end
end

function SpyStats:IsShown()
    return SpyStatsFrame:IsShown()
end 

function SpyStats:UpdateView()
    local tab = PanelTemplates_GetSelectedTab(SpyStatsTabFrame)

    if tab == TAB_PLAYER then
		self.view = VIEW_PLAYER_HISTORY

        SpyStatsWinsLosesCheckbox:ClearAllPoints()	
        SpyStatsWinsLosesCheckbox:SetPoint("LEFT", SpyStatsKosCheckboxText, "RIGHT", 12, -1)

        if (self.sortBy == "name") or (self.sortBy == "level") or (self.sortBy == "class") then
            self.sortBy = "time"
        end 
    end 
    self:Refresh()
end

function SpyStats:OnNewEvent(unit)
    self.newevents = true
end

function SpyStats:SetSortColumn(name)
    name = SORT[name]
    if name then
        self.sortBy = name
        self:Recalulate()
    end
end

function SpyStats:Recalulate()
    if not self:IsShown() or not self:IsEnabled() then
		return
	end

    self.newevents = false
    SpyStatsRefreshButton:UnlockHighlight()

    local tab = PanelTemplates_GetSelectedTab(SpyStatsTabFrame)

    local i = 1

    if tab == TAB_PLAYER then
        for _, unit in SpyData:GetPlayers(self.sortBy) do
            units.recent[i] = unit
            i = i + 1
        end
    end

    for j = i, #units.recent do
		units.recent[j] = nil
	end

    self:Filter()
end

function SpyStats:Filter()
    if not self:IsShown() or not self:IsEnabled() then
		return
	end

    local tab = PanelTemplates_GetSelectedTab(SpyStatsTabFrame)

    local filter = SpyStatsFilterBox:GetText() or ""
    local filterkos = SpyStatsKosCheckbox:GetChecked()
    local filterpvp = SpyStatsWinsLosesCheckbox:GetChecked()
    local filterreason = SpyStatsReasonCheckbox:GetChecked()
	
    local i = 1
    for _, unit in ipairs(units.recent) do
        local session = SpyData:GetUnitSession(unit)

        if (filter == "" or (unit.name and unit.name:sub(1, string.len(filter)):lower() == filter:lower()) or (unit.guild and unit.guild:sub(1, string.len(filter)):lower() == filter:lower())) and (not filterkos or unit.kos) and (not filterpvp or ((unit.wins and unit.wins > 0) or (unit.loses and unit.loses > 0))) and (not filterreason or unit.reason) then
			units.display[i] = unit
			i = i + 1
        end
    end

    for j = i, #units.display do
		units.display[j] = nil
	end

    self:Refresh()
end

function SpyStats:Refresh()
    if self.showWatched then
        self:RefreshWatched()
        return
    end
    if self.refreshing then
		return
	end
    self.refreshing = true

    local tab = PanelTemplates_GetSelectedTab(SpyStatsTabFrame)
	local view = SpyStats.view

    -- set offest location to current scroll position
    local Scroll = SpyStatsTabFrameTabContentFrameScrollFrame
    FauxScrollFrame_Update(Scroll, #units.display, PAGE_SIZE, 15)
    local offset = FauxScrollFrame_GetOffset(Scroll)
    Scroll:Show()

    local now = time()

    -- loop through all frame lines
    for row = 1, PAGE_SIZE do
        local line = GUI.ListFrameLines[view][row]

        -- use offset to locate where to start displaying records
        local i = row + offset

        if i <= #units.display then
            local unit = units.display[i]
            local session = SpyData:GetUnitSession(unit)

            line.unit = unit

            local age = unit.time and (now - unit.time) or 999999

            local r, g, b
            if unit.kos and (age < 60) then
                r, g, b = unpack(COLOR_KOS)
            elseif unit.faction and unit.faction == Spy.FactionName then
                r, g, b = unpack(COLOR_SAME_FACTION)
            else
                r, g, b = unpack(COLOR_NORMAL)
            end

            if tab == TAB_PLAYER then
                local name = GUI.ListFrameFields[view][row]["Name"]
                name:SetText(unit.name)
                name:SetTextColor(r, g, b)

                local level = GUI.ListFrameFields[view][row]["Level"]
                level:SetText(unit.level)
                level:SetTextColor(r, g, b)

                local class = GUI.ListFrameFields[view][row]["Class"]
				local classtext = unit.class
				if classtext and classtext ~= "" then
					classtext = (L[classtext])
				else
					classtext = "?"
				end
                class:SetText(classtext)
                class:SetTextColor(r, g, b)

                local guild = GUI.ListFrameFields[view][row]["Guild"]
                guild:SetText(unit.guild or "?")
                guild:SetTextColor(r, g, b)

                local wins = GUI.ListFrameFields[view][row]["Wins"]
                wins:SetText(unit.wins or 0)
                wins:SetTextColor(r, g, b)

                local loses = GUI.ListFrameFields[view][row]["Loses"]
                loses:SetText(unit.loses or 0)
                loses:SetTextColor(r, g, b)

				local reason = GUI.ListFrameFields[view][row]["Reason"]
				local reasonText = ""
				if unit.reason then
					for reasonKey, reasonData in pairs(unit.reason) do
						if reasonText ~= "" then
							reasonText = reasonText..", "
						end
						-- Handle new format (table) and old format (true/string)
						if reasonKey == L["KOSReasonOther"] then
							if type(reasonData) == "table" and reasonData.text then
								reasonText = reasonText..reasonData.text
							elseif type(reasonData) == "string" then
								reasonText = reasonText..reasonData
							else
								reasonText = reasonText..reasonKey
							end
						else
							reasonText = reasonText..reasonKey
						end
					end
				end
                reason:SetText(reasonText or "")
                reason:SetTextColor(r, g, b)
					
				local zone = GUI.ListFrameFields[view][row]["Zone"]  
				local location = unit.zone
					if location and unit.subZone and unit.subZone ~= "" and unit.subZone ~= location then
						location = unit.subZone..", "..location
					end
				zone:SetText(location or "?")
                zone:SetTextColor(r, g, b)

				local time = GUI.ListFrameFields[view][row]["Time"]
                time:SetText((unit.time and unit.time > 0) and Spy:FormatTime(unit.time) or "?")				
                time:SetTextColor(r, g, b)

                local tList = GUI.ListFrameFields[view][row]["List"]
                local f = ""
				for key, value in pairs(SpyPerCharDB.KOSData) do
					-- find units that match
					local KoSname = key
					if unit.name == KoSname then
						f = f .. "x"
					end
				end		
                tList:SetText(f)
                tList:SetTextColor(r, g, b)
            end
            line:Show()
        else
            line:Hide()
        end
    end

    self.refreshing = false
end

function SpyStats:OnRefreshButtonUpdate(frame, elapsed)
    if not self.newevents then
		return
	end

    local timer = frame.timer + elapsed

    if (timer < .5) then
        frame.timer = timer
        return
    end

    while (timer >= .5) do
        timer = timer - .5
    end
    frame.timer = timer

    if (frame.state) then
        frame:UnlockHighlight()
        frame.state = nil
    else
        frame:LockHighlight()
        frame.state = true
    end    
end

-- remove all references to units
function SpyStats:Cleanup()
    for _, lines in pairs(GUI.ListFrameLines) do
        for _, line in pairs(lines) do
            line.unit = nil
        end
    end

    for i in ipairs(units.recent) do units.recent[i] = nil end
    for i in ipairs(units.display) do units.display[i] = nil end
end

function CreateStatsDropdown(node)
    local info = {}
    local unit = node.unit
    local session = SpyData:GetUnitSession(unit)
    if UIDROPDOWNMENU_MENU_LEVEL == 1 then
        info = UIDropDownMenu_CreateInfo()
        info.isTitle = true
        info.text = unit.name
		info.notCheckable = true
        UIDropDownMenu_AddButton(info, UIDROPDOWNMENU_MENU_LEVEL)

		if not unit.kos then
			info.isTitle = nil
			info.notCheckable = true
			info.hasArrow = false
			info.disabled = nil
			info.text = L["AddToKOSList"]
			info.func = function()
				Spy:ToggleKOSPlayer(true, unit.name)
			end
			info.value = nil
			UIDropDownMenu_AddButton(info, UIDROPDOWNMENU_MENU_LEVEL)
			
			info.isTitle = nil
			info.notCheckable = true
			info.hasArrow = false
			info.disabled = nil
			info.text = L["RemoveFromStatsList"]
			info.func = function()
				Spy:RemovePlayerDataFromStats(unit.name)
				SpyStats:Recalulate()
			end 
			info.value = nil
			UIDropDownMenu_AddButton(info, UIDROPDOWNMENU_MENU_LEVEL)
		else
			info = UIDropDownMenu_CreateInfo()
			info.notCheckable = true
			info.text = L["KOSReasonDropDownMenu"]
			info.value = unit
			info.func = function()
				Spy:SetKOSReason(unit.name, L["KOSReasonOther"], other)
			end
			info.checked = false
			UIDropDownMenu_AddButton(info, UIDROPDOWNMENU_MENU_LEVEL)

			-- Guild Details option
			info = UIDropDownMenu_CreateInfo()
			info.isTitle = nil
			info.notCheckable = true
			info.hasArrow = false
			info.disabled = nil
			info.text = L["GuildDetails"]
			info.func = function()
				CloseDropDownMenus(1)
				Spy:ShowGuildDetailsPopup(unit)
			end
			info.value = nil
			UIDropDownMenu_AddButton(info, UIDROPDOWNMENU_MENU_LEVEL)

			info.isTitle = nil
			info.notCheckable = true
			info.hasArrow = false
			info.disabled = nil
			info.text = L["RemoveFromKOSList"]
			info.func = function()
				Spy:ToggleKOSPlayer(false, unit.name)
			end
			info.value = nil
			UIDropDownMenu_AddButton(info, UIDROPDOWNMENU_MENU_LEVEL)

			info.isTitle = nil
			info.notCheckable = true
			info.hasArrow = false
			info.disabled = nil
			info.text = L["KOSReasonClear"]
			info.func = function()
				Spy:SetKOSReason(unit.name, nil)
			end
			info.value = nil
			UIDropDownMenu_AddButton(info, UIDROPDOWNMENU_MENU_LEVEL)
		end	

        elseif UIDROPDOWNMENU_MENU_LEVEL == 2 then
    end 
end

function Spy:ShowStatsDropDown(node, button)
    if button == "LeftButton" then
        -- Show guild details popup on left-click
        local unit = node.unit
        if unit and unit.kos then
            Spy:ShowGuildDetailsPopup(unit)
        end
        return
    end
    if button ~= "RightButton" then
		return
	end
    GameTooltip:Hide()
	StatsDropDownMenu.unit = node.unit
    local cursor = GetCursorPosition() / UIParent:GetEffectiveScale()
    local center = node:GetLeft() + (node:GetWidth() / 2)
    UIDropDownMenu_Initialize(StatsDropDownMenu, CreateStatsDropdown, "MENU")
    UIDropDownMenu_SetAnchor(StatsDropDownMenu, cursor - center, 0, "TOPRIGHT", node, "TOP")
    CloseDropDownMenus(1)
    ToggleDropDownMenu(1, nil, StatsDropDownMenu)
end

-- Create the guild details popup frame
local GuildDetailsPopup = nil

function Spy:CreateGuildDetailsPopup()
    if GuildDetailsPopup then return GuildDetailsPopup end

    local frame = CreateFrame("Frame", "SpyGuildDetailsPopup", UIParent, "BackdropTemplate")
    frame:SetSize(400, 350)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 }
    })
    frame:SetBackdropColor(0, 0, 0, 0.9)
    frame:Hide()

    -- Title
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -15)
    frame.title = title

    -- Close button
    local closeBtn = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -5, -5)
    closeBtn:SetScript("OnClick", function() frame:Hide() end)

    -- Scroll frame for content
    local scrollFrame = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 15, -45)
    scrollFrame:SetPoint("BOTTOMRIGHT", -35, 15)

    local content = CreateFrame("Frame", nil, scrollFrame)
    content:SetSize(350, 600)
    scrollFrame:SetScrollChild(content)
    frame.content = content

    -- Content text
    local contentText = content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    contentText:SetPoint("TOPLEFT", 5, -5)
    contentText:SetPoint("TOPRIGHT", -5, -5)
    contentText:SetJustifyH("LEFT")
    contentText:SetJustifyV("TOP")
    contentText:SetSpacing(2)
    frame.contentText = contentText

    GuildDetailsPopup = frame
    table.insert(UISpecialFrames, "SpyGuildDetailsPopup")
    return frame
end

function Spy:ShowGuildDetailsPopup(unit)
    local frame = Spy:CreateGuildDetailsPopup()
    local playerData = SpyPerCharDB.PlayerData[unit.name]

    frame.title:SetText(string.format(L["StatsDetailTitle"], unit.name))

    local lines = {}

    -- Section: Added to KOS By
    table.insert(lines, "|cffffd200"..L["StatsDetailAddedBy"].."|r")
    if playerData and playerData.kosAddedBy then
        local addedList = {}
        for adder, timestamp in pairs(playerData.kosAddedBy) do
            table.insert(addedList, {name = adder, time = timestamp})
        end
        table.sort(addedList, function(a, b) return a.time < b.time end)
        for _, entry in ipairs(addedList) do
            local dateStr = date("%Y-%m-%d %H:%M", entry.time)
            table.insert(lines, "  "..entry.name.." |cff888888("..dateStr..")|r")
        end
    else
        table.insert(lines, "  |cff888888"..L["StatsDetailNoData"].."|r")
    end
    table.insert(lines, "")

    -- Section: KOS Reasons
    table.insert(lines, "|cffffd200"..L["StatsDetailReasons"].."|r")
    if playerData and playerData.reason then
        for reasonKey, reasonData in pairs(playerData.reason) do
            local reasonText = reasonKey
            local addedBy = ""
            if type(reasonData) == "table" then
                if reasonKey == L["KOSReasonOther"] and reasonData.text then
                    reasonText = reasonData.text
                end
                if reasonData.addedBy then
                    addedBy = " |cff888888("..L["KOSReasonAddedBy"].." "..reasonData.addedBy..")|r"
                end
            elseif type(reasonData) == "string" then
                reasonText = reasonData
            end
            table.insert(lines, "  - "..reasonText..addedBy)
        end
    else
        table.insert(lines, "  |cff888888"..L["StatsDetailNoData"].."|r")
    end
    table.insert(lines, "")

    -- Section: Guild PvP Record
    table.insert(lines, "|cffffd200"..L["StatsDetailGuildPvP"].."|r")

    -- Get your per-character stats breakdown
    local yourStatsBreakdown = Spy:GetAccountStatsBreakdown(unit.name)
    local yourTotalWins, yourTotalLosses = Spy:GetAccountStats(unit.name)
    -- Fallback to per-character stats if account stats not available
    if yourTotalWins == 0 and yourTotalLosses == 0 then
        yourTotalWins = playerData and playerData.wins or 0
        yourTotalLosses = playerData and playerData.loses or 0
    end

    local hasGuildStats = playerData and playerData.guildStats and next(playerData.guildStats)
    local hasYourStats = yourTotalWins > 0 or yourTotalLosses > 0
    local hasAnyStats = hasGuildStats or hasYourStats

    if hasAnyStats then
        local statsList = {}
        local myAccountId = Spy.AccountID

        -- Track accounts for total calculation (avoid double-counting)
        local accountTotals = {}  -- accountId -> {wins, losses}

        -- Add your own characters individually
        if yourStatsBreakdown then
            for charName, stats in pairs(yourStatsBreakdown) do
                local wins = stats.wins or 0
                local losses = stats.losses or 0
                if wins > 0 or losses > 0 then
                    local displayName = charName
                    if charName == Spy.CharacterName then
                        displayName = charName.." |cff00ff00(You)|r"
                    else
                        displayName = charName.." |cff00ff00(Your alt)|r"
                    end
                    table.insert(statsList, {
                        name = displayName,
                        wins = wins,
                        losses = losses,
                        lastUpdate = stats.lastUpdate or 0,
                        isYou = true,
                        accountId = myAccountId
                    })
                end
            end
            if myAccountId then
                accountTotals[myAccountId] = {wins = yourTotalWins, losses = yourTotalLosses}
            end
        elseif hasYourStats then
            -- Fallback: no breakdown available, show current char only
            table.insert(statsList, {
                name = Spy.CharacterName.." |cff00ff00(You)|r",
                wins = yourTotalWins,
                losses = yourTotalLosses,
                lastUpdate = playerData and playerData.time or 0,
                isYou = true,
                accountId = myAccountId
            })
            if myAccountId then
                accountTotals[myAccountId] = {wins = yourTotalWins, losses = yourTotalLosses}
            end
        end

        -- Add guild members' stats (show each character individually)
        if hasGuildStats then
            for guildMember, stats in pairs(playerData.guildStats) do
                local wins = stats.wins or 0
                local losses = stats.losses or 0
                local lastUpdate = stats.lastUpdate or 0
                local accId = stats.accountId

                -- Skip if this is your own character or alt (already added from AccountStats)
                local isYourAlt = (accId and accId == myAccountId) or (guildMember == Spy.CharacterName)
                if not isYourAlt and (wins > 0 or losses > 0) then
                    -- Add to display list
                    local displayName = guildMember
                        -- Mark if this char shares account with another listed char
                        if accId and accountTotals[accId] then
                            displayName = guildMember.." |cff888888(alt)|r"
                        end

                        table.insert(statsList, {
                            name = displayName,
                            wins = wins,
                            losses = losses,
                            lastUpdate = lastUpdate,
                            accountId = accId
                        })

                        -- Track for total calculation (ADD individual stats per account)
                        if accId and accId ~= "" then
                            if not accountTotals[accId] then
                                accountTotals[accId] = {wins = 0, losses = 0}
                            end
                            -- Add this character's individual stats to the account total
                            accountTotals[accId].wins = accountTotals[accId].wins + wins
                            accountTotals[accId].losses = accountTotals[accId].losses + losses
                        else
                            -- No accountId, count separately
                            local uniqueKey = "noAcct_"..guildMember
                            accountTotals[uniqueKey] = {wins = wins, losses = losses}
                        end
                end
            end
        end

        -- Calculate guild total from account totals (no double-counting)
        local guildTotalWins = 0
        local guildTotalLosses = 0
        for _, totals in pairs(accountTotals) do
            guildTotalWins = guildTotalWins + totals.wins
            guildTotalLosses = guildTotalLosses + totals.losses
        end

        table.sort(statsList, function(a, b) return (a.wins - a.losses) > (b.wins - b.losses) end)

        table.insert(lines, "  |cff00ff00"..L["StatsDetailGuildMember"].."|r".."    |cff00ff00"..L["StatsDetailRecord"].."|r".."    |cff00ff00"..L["StatsDetailLastSeen"].."|r")
        for _, entry in ipairs(statsList) do
            local dateStr = entry.lastUpdate > 0 and date("%m/%d %H:%M", entry.lastUpdate) or "?"
            local record = entry.wins.."-"..entry.losses
            table.insert(lines, "  "..entry.name.."    "..record.."    "..dateStr)
        end
        table.insert(lines, "")
        table.insert(lines, "  |cffffd200Guild Total: "..guildTotalWins.."-"..guildTotalLosses.."|r")
    else
        table.insert(lines, "  |cff888888"..L["StatsDetailNoData"].."|r")
    end

    frame.contentText:SetText(table.concat(lines, "\n"))

    -- Adjust content height
    local textHeight = frame.contentText:GetStringHeight()
    frame.content:SetHeight(math.max(textHeight + 20, 300))

    frame:Show()
end

-- Watched tab: friendly players on the watch list (Watch.lua), kept separate from enemy history.
local WATCH_ROWS = 34
local WATCH_ROW_HEIGHT = 15
local watchedRows = {}
local watchedNames = {}

-- Controls that only apply to the enemy list.
local function EnemyOnlyControls()
    return {
        SpyStatsPlayerHistoryFrame, SpyStatsTabFrameTabContentFrameScrollFrame,
        SpyStatsFrameShowOnlyText, SpyStatsKosCheckbox, SpyStatsKosCheckboxText,
        SpyStatsWinsLosesCheckbox, SpyStatsWinsLosesCheckboxText,
        SpyStatsReasonCheckbox, SpyStatsReasonCheckboxText,
        SpyStatsSyncButton, SpyStatsForceSyncButton, SpyStatsHonorKillsText,
    }
end

local function ShowWatchedMenu(row)
    local name = row.watchName
    if not name or not MenuUtil then return end
    MenuUtil.CreateContextMenu(row, function(_, rootDescription)
        rootDescription:CreateTitle(name)
        rootDescription:CreateButton(L["WatchMenuEdit"], function() Spy:EditWatchReason(name) end)
        rootDescription:CreateButton(L["WatchMenuRemove"], function() Spy:StopWatching(name) end)
    end)
end

function SpyStats:SetWatchedTab(watched)
    self.showWatched = watched
    for _, control in ipairs(EnemyOnlyControls()) do
        control:SetShown(not watched)
    end
    self.watchedPanel:SetShown(watched)
    self.enemiesTabButton:SetEnabled(watched)
    self.watchedTabButton:SetEnabled(not watched)
    if watched then
        self:RefreshWatched()
    else
        self:Recalulate()
    end
end

function SpyStats:CreateWatchedTab()
    local content = SpyStatsTabFrameTabContentFrame

    -- Tab buttons in the space above the list. The selected tab is shown disabled.
    local enemies = CreateFrame("Button", nil, SpyStatsTabFrame, "UIPanelButtonTemplate")
    enemies:SetSize(90, 20)
    enemies:SetPoint("TOPLEFT", SpyStatsTabFrame, "TOPLEFT", 8, 0)
    enemies:SetText(L["StatsTabEnemies"])
    enemies:SetScript("OnClick", function() SpyStats:SetWatchedTab(false) end)
    enemies:SetEnabled(false)
    self.enemiesTabButton = enemies

    local watched = CreateFrame("Button", nil, SpyStatsTabFrame, "UIPanelButtonTemplate")
    watched:SetSize(90, 20)
    watched:SetPoint("LEFT", enemies, "RIGHT", 4, 0)
    watched:SetText(L["StatsTabWatched"])
    watched:SetScript("OnClick", function() SpyStats:SetWatchedTab(true) end)
    self.watchedTabButton = watched

    local panel = CreateFrame("Frame", nil, content)
    panel:SetAllPoints()
    panel:Hide()
    self.watchedPanel = panel

    -- Column layout: name, reason, last seen, added.
    local columns = {
        { key = "name", title = NAME, x = 8, width = 160 },
        { key = "reason", title = L["Reason"], x = 176, width = 470 },
        { key = "seen", title = L["StatsWatchedLastSeen"], x = 654, width = 300 },
        { key = "added", title = L["StatsWatchedAdded"], x = 962, width = 80 },
    }
    for _, column in ipairs(columns) do
        local header = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        header:SetPoint("TOPLEFT", panel, "TOPLEFT", column.x, -10)
        header:SetText(column.title)
    end

    local scroll = CreateFrame("ScrollFrame", "SpyStatsWatchedScrollFrame", panel, "FauxScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -24)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -30, 10)
    scroll:SetScript("OnVerticalScroll", function(frame, offset)
        FauxScrollFrame_OnVerticalScroll(frame, offset, WATCH_ROW_HEIGHT, function() SpyStats:RefreshWatched() end)
    end)
    self.watchedScroll = scroll

    for i = 1, WATCH_ROWS do
        local row = CreateFrame("Button", nil, panel)
        row:SetHeight(WATCH_ROW_HEIGHT)
        row:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -24 - (i - 1) * WATCH_ROW_HEIGHT)
        row:SetPoint("RIGHT", panel, "RIGHT", -38, 0)
        row:SetHighlightTexture("Interface/FriendsFrame/UI-FriendsFrame-HighlightBar")
        row:RegisterForClicks("RightButtonUp")
        row:SetScript("OnClick", ShowWatchedMenu)
        row.cells = {}
        for _, column in ipairs(columns) do
            local cell = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            cell:SetPoint("LEFT", row, "LEFT", column.x, 0)
            cell:SetWidth(column.width)
            cell:SetJustifyH("LEFT")
            cell:SetWordWrap(false)
            row.cells[column.key] = cell
        end
        watchedRows[i] = row
    end

    local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    empty:SetPoint("TOP", panel, "TOP", 0, -60)
    empty:SetText(L["StatsWatchedEmpty"])
    self.watchedEmpty = empty
end

function SpyStats:RefreshWatched()
    if not self.watchedPanel then return end
    local list = Spy:GetWatchList()
    local filter = strlower(SpyStatsFilterBox:GetText() or "")

    wipe(watchedNames)
    for name, entry in pairs(list) do
        local reason = entry.reason or ""
        if filter == "" or strfind(strlower(name), filter, 1, true) or strfind(strlower(reason), filter, 1, true) then
            watchedNames[#watchedNames + 1] = name
        end
    end
    -- Most recently seen first, then never-seen players by when they were added.
    table.sort(watchedNames, function(a, b)
        local ea, eb = list[a], list[b]
        local ta, tb = ea.lastSeen or 0, eb.lastSeen or 0
        if ta ~= tb then return ta > tb end
        return (ea.addedAt or 0) > (eb.addedAt or 0)
    end)

    FauxScrollFrame_Update(self.watchedScroll, #watchedNames, WATCH_ROWS, WATCH_ROW_HEIGHT)
    local offset = FauxScrollFrame_GetOffset(self.watchedScroll)
    for i = 1, WATCH_ROWS do
        local row = watchedRows[i]
        local name = watchedNames[i + offset]
        if name then
            local entry = list[name]
            row.watchName = name
            row.cells.name:SetText(name)
            row.cells.name:SetTextColor(1, 0.5, 0)
            row.cells.reason:SetText((entry.reason and entry.reason ~= "") and entry.reason or L["WatchNoReason"])
            if entry.lastSeen then
                row.cells.seen:SetText(Spy:FormatTime(entry.lastSeen).." - "..(entry.lastZone or "?"))
            else
                row.cells.seen:SetText(L["StatsWatchedNever"])
            end
            row.cells.added:SetText(entry.addedAt and date("%Y-%m-%d", entry.addedAt) or "?")
            row:Show()
        else
            row.watchName = nil
            row:Hide()
        end
    end
    self.watchedEmpty:SetShown(next(list) == nil)
end
