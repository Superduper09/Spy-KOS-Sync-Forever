local L = LibStub("AceLocale-3.0"):GetLocale("Spy", true)
local Spy = Spy

local Watch = Spy:NewModule("SpyWatch", "AceEvent-3.0")

local ALERT_COOLDOWN = 300
local WHISPER_COOLDOWN = 60

-- Right-click menus on player names and portraits, including chat names.
local MENU_TAGS = {
	"MENU_UNIT_PLAYER",
	"MENU_UNIT_TARGET",
	"MENU_UNIT_FOCUS",
	"MENU_UNIT_PARTY",
	"MENU_UNIT_RAID_PLAYER",
	"MENU_UNIT_FRIEND",
	"MENU_UNIT_COMMUNITIES_GUILD_MEMBER",
	"MENU_UNIT_COMMUNITIES_WOW_MEMBER",
	"MENU_UNIT_RECENT_ALLY",
	"MENU_UNIT_RECENT_ALLY_OFFLINE",
}

local lastAlert = {}
local lastWhisperAlert = {}
local groupAlerted = {}
local menusAdded = false
local popupName

local function GetList()
	return SpyDB.WatchData[Spy.RealmName]
end

local function Print(message)
	DEFAULT_CHAT_FRAME:AddMessage(L["SpySignatureColored"]..message)
end

-- Forever can hand addons "secret" unit tokens and names (e.g. from tooltips); using them errors.
local function IsSecret(value)
	return issecretvalue and issecretvalue(value)
end

local function UnitKey(unit)
	if not unit or IsSecret(unit) then return nil end
	local isPlayer = UnitIsPlayer(unit)
	if IsSecret(isPlayer) or not isPlayer then return nil end
	local name = GetUnitName(unit, true)
	if not name or IsSecret(name) then return nil end
	return (string.gsub(name, " %- ", "-"))
end

-- Lowercase, and ignore spaces in the realm part, for comparing typed names with stored ones.
local function NameKey(full)
	local name, realm = strsplit("-", full, 2)
	name = strlower(strtrim(name))
	if realm and realm ~= "" then
		return name.."-"..strlower((string.gsub(realm, "%s", "")))
	end
	return name
end

-- Returns the stored key and entry for a player, matching spelling loosely.
local function FindWatched(name)
	local list = GetList()
	if list[name] then
		return name, list[name]
	end
	local key = NameKey(name)
	for known, entry in pairs(list) do
		if NameKey(known) == key then
			return known, entry
		end
	end
	-- An entry saved without a realm matches that name on any realm, and vice versa.
	local base, realm = strsplit("-", key, 2)
	for known, entry in pairs(list) do
		local knownBase, knownRealm = strsplit("-", NameKey(known), 2)
		if knownBase == base and (not knownRealm or not realm) then
			return known, entry
		end
	end
end

local function NormalizeName(input)
	-- Forever names can contain spaces and capitals, so prefer the spelling of a player we have already seen.
	local key = NameKey(input)
	for known in pairs(GetList()) do
		if NameKey(known) == key then return known end
	end
	for known in pairs(SpyPerCharDB.PlayerData) do
		if NameKey(known) == key then return known end
	end

	local name, realm = strsplit("-", input, 2)
	name = strtrim(name)
	name = strupper(strsub(name, 1, 1))..strsub(name, 2)
	if realm and realm ~= "" then
		realm = strtrim(realm)
		if string.gsub(realm, "%s", "") ~= string.gsub(GetRealmName(), "%s", "") then
			return name.."-"..realm
		end
	end
	return name
end

local function ResolvePlayer(who)
	if strlower(who) == "target" then
		local name = UnitKey("target")
		if not name then
			Print(L["WatchNoTarget"])
		end
		return name
	end
	if strmatch((strsplit("-", who)), "%d") then
		Print(who.." - "..L["InvalidInput"])
		return nil
	end
	return NormalizeName(who)
end

local function ReasonText(entry)
	if entry.reason and entry.reason ~= "" then
		return entry.reason
	end
	return L["WatchNoReason"]
end

local ALERTS = {
	nearby = { chat = "WatchChatNearby", window = "watch" },
	group = { chat = "WatchChatGroup", window = "watchgroup" },
	whisper = { chat = "WatchChatWhisper", window = "watchwhisper" },
}

local function ShowAlert(name, entry, kind)
	local alert = ALERTS[kind]
	local reason = ReasonText(entry)
	Print(string.format(L[alert.chat], name, reason))
	if Spy.db.profile.DisplayWarnings == "ErrorFrame" then
		local text = Spy.db.profile.Colors.Warning["Warning Text"]
		UIErrorsFrame:AddMessage(L["WatchWarning"]..name, text.r, text.g, text.b, 1.0, UIERRORS_HOLD_TIME)
	else
		Spy:ShowAlert(alert.window, name, nil, reason)
	end
	if Spy.db.profile.EnableSound then
		PlaySoundFile("Interface\\AddOns\\Spy\\Sounds\\detected-kosaway.mp3", Spy.db.profile.SoundChannel)
	end
end

local function PlayerSeen(name, inGroup)
	if not Spy.db.profile.Enabled then return end
	local key, entry = FindWatched(name)
	if not entry then return end

	local now = time()
	entry.lastSeen = now
	entry.lastZone = GetZoneText()

	if not Spy.db.profile.WarnOnWatch then return end
	if Spy.db.profile.StopAlertsOnTaxi and UnitOnTaxi("player") then return end
	if not inGroup and lastAlert[key] and now - lastAlert[key] < ALERT_COOLDOWN then return end

	lastAlert[key] = now
	ShowAlert(key, entry, inGroup and "group" or "nearby")
end

local function CheckUnit(unit)
	local name = UnitKey(unit)
	if name then
		PlayerSeen(name)
	end
end

local function AddTooltipLine(tooltip)
	if tooltip ~= GameTooltip or not tooltip.GetUnit then return end
	local _, unit = tooltip:GetUnit()
	-- The tooltip's own unit token is often secret; the mouseover unit usually isn't.
	if not unit or IsSecret(unit) then unit = "mouseover" end
	local name = UnitKey(unit)
	if not name then return end
	local _, entry = FindWatched(name)
	if entry then
		tooltip:AddLine(string.format(L["WatchTooltip"], ReasonText(entry)), 1, 0.5, 0, true)
	end
end

-- Recent Allies list (Social window): mark watched players and show the reason in the tooltip.
local allyFrames = setmetatable({}, { __mode = "k" })

-- Works out the player name from a Recent Allies entry's data.
local function AllyName(elementData)
	-- The Social window's list is a tree: each entry is a node whose data holds characterData.
	if type(elementData) == "table" and elementData.GetData then
		elementData = elementData:GetData()
	end
	local data = type(elementData) == "table" and (elementData.characterData or elementData)
	if type(data) ~= "table" then return nil end
	local name, realm = data.fullName or data.name, data.realmName
	if (not name or IsSecret(name)) and data.guid and not IsSecret(data.guid) then
		local _, _, _, _, _, guidName, guidRealm = GetPlayerInfoByGUID(data.guid)
		name, realm = guidName, guidRealm
	end
	if not name or IsSecret(name) or name == "" then return nil end
	if realm and not IsSecret(realm) and realm ~= "" and not strfind(name, "-", 1, true) then
		name = name.."-"..realm
	end
	return NormalizeName(name)
end

local function UpdateAllyMark(frame)
	local _, entry
	if frame.spyAllyName then
		_, entry = FindWatched(frame.spyAllyName)
	end
	if not entry then
		if frame.spyWatchMark then frame.spyWatchMark:Hide() end
		return
	end
	if not frame.spyWatchMark then
		-- Its own frame above the card, so the card's child frames can't cover it.
		local mark = CreateFrame("Frame", nil, frame)
		mark:SetSize(18, 18)
		mark:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -52, -6)
		mark:SetFrameLevel(frame:GetFrameLevel() + 20)
		local icon = mark:CreateTexture(nil, "OVERLAY")
		icon:SetAllPoints()
		icon:SetTexture("Interface/Icons/Ability_EyeOfTheOwl")
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		frame.spyWatchMark = mark
	end
	frame.spyWatchMark:Show()
end

local function AllyOnEnter(frame)
	if not frame.spyAllyName or not GameTooltip:IsShown() then return end
	local _, entry = FindWatched(frame.spyAllyName)
	if entry then
		GameTooltip:AddLine(string.format(L["WatchTooltip"], ReasonText(entry)), 1, 0.5, 0, true)
		GameTooltip:Show()
	end
end

local function DecorateAlly(frame, elementData)
	if not frame then return end
	frame.spyAllyName = AllyName(elementData or frame.elementData)
	if not allyFrames[frame] then
		allyFrames[frame] = true
		frame:HookScript("OnEnter", AllyOnEnter)
	end
	UpdateAllyMark(frame)
end

local function RefreshAllyMarks()
	for frame in pairs(allyFrames) do
		UpdateAllyMark(frame)
	end
end

-- Forever's Social window (SocialUIFrame) has its own Recent Allies list, separate from the standard one.
local allyHooked = {}
local function HookRecentAllies()
	local lists = {
		SocialUIFrame and SocialUIFrame.RecentAlliesList,
		RecentAlliesFrame and RecentAlliesFrame.List,
	}
	if not (ScrollUtil and ScrollUtil.AddInitializedFrameCallback) then return end
	for _, list in pairs(lists) do
		local scrollBox = list and list.ScrollBox
		if scrollBox and not allyHooked[scrollBox] then
			allyHooked[scrollBox] = true
			ScrollUtil.AddInitializedFrameCallback(scrollBox, function(_, frame, elementData)
				DecorateAlly(frame, elementData)
			end, Watch, true)
		end
	end
end

-- Adds or updates a player. With replaceReason false, an empty reason keeps the old one.
local function SetWatch(name, reason, replaceReason)
	local list = GetList()
	local entry = list[name]
	if entry then
		if replaceReason or reason ~= "" then entry.reason = reason end
		Print(string.format(L["WatchUpdated"], name, ReasonText(entry)))
	else
		entry = { reason = reason, addedAt = time(), addedBy = Spy.CharacterName }
		list[name] = entry
		Print(string.format(L["WatchAdded"], name, ReasonText(entry)))
	end
	RefreshAllyMarks()
end

local function RemoveWatch(name)
	local key, entry = FindWatched(name)
	if not entry then
		Print(string.format(L["WatchNotListed"], name))
		return
	end
	GetList()[key] = nil
	lastAlert[key] = nil
	lastWhisperAlert[key] = nil
	groupAlerted[key] = nil
	Print(string.format(L["WatchRemoved"], key))
	RefreshAllyMarks()
end

local function PopupEditBox(dialog)
	return (dialog.GetEditBox and dialog:GetEditBox()) or dialog.editBox or dialog.EditBox
end

local function SaveFromPopup(dialog)
	local editBox = PopupEditBox(dialog)
	local name = dialog.data or popupName
	if editBox and name then
		SetWatch(name, strtrim(editBox:GetText() or ""), true)
	end
end

StaticPopupDialogs["Spy_WatchReason"] = {
	text = L["WatchReasonPrompt"],
	button1 = L["WatchReasonSave"],
	button2 = CANCEL,
	timeout = 0,
	hasEditBox = true,
	editBoxWidth = 260,
	maxLetters = 200,
	whileDead = true,
	hideOnEscape = true,
	OnShow = function(self)
		local editBox = PopupEditBox(self)
		if editBox then
			local _, entry = FindWatched(popupName)
			editBox:SetText(entry and entry.reason or "")
			editBox:HighlightText()
			editBox:SetFocus()
		end
	end,
	OnAccept = function(self)
		SaveFromPopup(self)
	end,
	EditBoxOnEnterPressed = function(self)
		local dialog = self:GetParent()
		SaveFromPopup(dialog)
		dialog:Hide()
	end,
	EditBoxOnEscapePressed = function(self)
		self:GetParent():Hide()
	end,
}

local function ShowReasonPopup(name)
	popupName = name
	StaticPopup_Show("Spy_WatchReason", name, nil, name)
end

-- The friendly player a right-click menu is for, or nil.
local function MenuPlayerName(contextData)
	if not contextData then return nil end
	local unit = contextData.unit
	if unit and UnitExists(unit) then
		if not UnitIsPlayer(unit) or UnitIsUnit(unit, "player") or UnitIsEnemy("player", unit) then
			return nil
		end
		return UnitKey(unit)
	end
	local name = contextData.name
	if not name or IsSecret(name) or name == "" then
		return nil
	end
	local server = contextData.server
	if server and server ~= "" and not strfind(name, "-", 1, true) then
		name = name.."-"..server
	end
	name = NormalizeName(name)
	if name == Spy.CharacterName then return nil end
	return name
end

local function AddMenuButtons(owner, rootDescription, contextData)
	local name = MenuPlayerName(contextData)
	if not name then return end
	local key, entry = FindWatched(name)
	rootDescription:CreateDivider()
	if entry then
		rootDescription:CreateButton(L["WatchMenuEdit"], function()
			ShowReasonPopup(key)
		end)
		rootDescription:CreateButton(L["WatchMenuRemove"], function()
			RemoveWatch(key)
		end)
	else
		rootDescription:CreateButton(L["WatchMenuAdd"], function()
			ShowReasonPopup(name)
		end)
	end
end

function Watch:OnEnable()
	-- Spy failed to start, so there is no saved data to check against.
	if not (SpyDB and SpyDB.WatchData) then return end
	-- Leftover from a removed combat log test command.
	SpyDB.CombatLogTest = nil

	self:RegisterEvent("PLAYER_TARGET_CHANGED")
	self:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
	self:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	self:RegisterEvent("GROUP_ROSTER_UPDATE")
	self:RegisterEvent("PLAYER_ENTERING_WORLD", "GROUP_ROSTER_UPDATE")
	self:RegisterEvent("CHAT_MSG_WHISPER")

	if TooltipDataProcessor and Enum and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, AddTooltipLine)
	elseif GameTooltip:HasScript("OnTooltipSetUnit") then
		GameTooltip:HookScript("OnTooltipSetUnit", AddTooltipLine)
	end

	HookRecentAllies()
	-- In case the Social window loads later.
	self:RegisterEvent("ADDON_LOADED", HookRecentAllies)

	-- Menus can't be unhooked, so only add them once even if Spy is toggled off and on.
	if not menusAdded and Menu and Menu.ModifyMenu then
		menusAdded = true
		for _, tag in ipairs(MENU_TAGS) do
			Menu.ModifyMenu(tag, AddMenuButtons)
		end
	end
end

function Watch:PLAYER_TARGET_CHANGED()
	CheckUnit("target")
end

function Watch:UPDATE_MOUSEOVER_UNIT()
	CheckUnit("mouseover")
end

function Watch:NAME_PLATE_UNIT_ADDED(_, unit)
	CheckUnit(unit)
end

function Watch:CHAT_MSG_WHISPER(_, _, sender)
	if not sender or IsSecret(sender) then return end
	if not Spy.db.profile.Enabled or not Spy.db.profile.WarnOnWatch then return end
	local key, entry = FindWatched(Ambiguate(sender, "none"))
	if not entry then return end

	local now = time()
	if lastWhisperAlert[key] and now - lastWhisperAlert[key] < WHISPER_COOLDOWN then return end
	lastWhisperAlert[key] = now
	ShowAlert(key, entry, "whisper")
end

function Watch:GROUP_ROSTER_UPDATE()
	local prefix, count = "party", GetNumSubgroupMembers()
	if IsInRaid() then
		prefix, count = "raid", GetNumGroupMembers()
	end
	local inGroup = {}
	for i = 1, count do
		local name = UnitKey(prefix..i)
		local key = name and FindWatched(name)
		if key then
			inGroup[key] = true
			if not groupAlerted[key] then
				PlayerSeen(key, true)
			end
		end
	end
	groupAlerted = inGroup
end

-- Used by the stats window's Watched tab.
function Spy:GetWatchList()
	return SpyDB and SpyDB.WatchData and GetList() or {}
end

function Spy:EditWatchReason(name)
	ShowReasonPopup(name)
end

function Spy:StopWatching(name)
	RemoveWatch(name)
end

function Spy:WatchCommand(value)
	-- Names can contain spaces, so a comma separates the name from the reason.
	-- "target" is one word, so "/spy watch target stole my mob" needs no comma.
	value = strtrim(value or "")
	local who, reason
	if strmatch(strlower(value), "^target$") or strmatch(strlower(value), "^target[%s,]") then
		who = "target"
		reason = string.gsub(strsub(value, 7), "^%s*,", "")
	else
		who, reason = strmatch(value, "^([^,]+),?(.*)$")
	end
	who = who and strtrim(who)
	reason = strtrim(reason or "")
	if not who or who == "" then
		Print(L["WatchUsage"])
		return
	end
	local name = ResolvePlayer(who)
	if not name then return end
	if name == Spy.CharacterName then
		Print(who.." - "..L["InvalidInput"])
		return
	end
	SetWatch(name, reason, false)
end

function Spy:UnwatchCommand(value)
	local who = strtrim(value or "")
	if who == "" then
		Print(L["UnwatchUsage"])
		return
	end
	local name = ResolvePlayer(who)
	if not name then return end
	RemoveWatch(name)
end

function Spy:WatchListCommand()
	local list = GetList()
	local names = {}
	for name in pairs(list) do
		names[#names + 1] = name
	end
	if #names == 0 then
		Print(L["WatchListEmpty"])
		return
	end
	table.sort(names)
	Print(string.format(L["WatchListHeader"], #names))
	for _, name in ipairs(names) do
		local entry = list[name]
		local line = name..": "..ReasonText(entry)
		if entry.lastSeen then
			line = line.." ("..string.format(L["WatchLastSeen"], date("%Y-%m-%d %H:%M", entry.lastSeen), entry.lastZone or "?")..")"
		end
		DEFAULT_CHAT_FRAME:AddMessage(line)
	end
end
