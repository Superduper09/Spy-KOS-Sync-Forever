-- Detection on WoW Forever, where the combat log is closed to addons.
--
-- What the combat log used to tell Spy now comes from unit tokens and a few events:
-- * enemies are read from their nameplate, the target, the focus and the mouseover, and
--   the visible ones are scanned again every second so they stay active in the list;
-- * stealth comes from the enemy's own spell cast (UNIT_SPELLCAST_SUCCEEDED);
-- * an enemy whose target is you raises an alert;
-- * a win is your or your pet's killing blow (PARTY_KILL, or your pet's target dying
--   when the game sends no PARTY_KILL for it);
-- * a loss is the killing blow in the Death Recap, or, when the recap cannot say, the
--   one enemy who had you targeted.
-- Ideas follow the official Spy Forever port; the code is written for this Spy.
--
-- The client can hand addons "secret" values that must not be compared or used as keys;
-- everything read from the API goes through Readable first.

local L = LibStub("AceLocale-3.0"):GetLocale("Spy")

local SCAN_INTERVAL = 1        -- seconds between scans of the visible enemies
local CAST_DEDUP = 1           -- one cast arrives once per unit token pointing at the caster
local GONE_WINDOW = 1.5        -- a stealthing rogue loses his nameplate just before his cast arrives
local TARGETS_STALE = 2.5      -- seconds without seeing an enemy target you before it stops counting
local TARGETS_ALERT_COOLDOWN = 30
local DEATH_WINDOW = 6         -- an enemy who targeted you this recently may have killed you
local RECAP_DELAYS = { 0.5, 2 } -- the Death Recap is filled in shortly after PLAYER_DEAD
local PET_WINDOW = 10          -- your pet attacked the victim this recently
local PET_KILL_WAIT = 0.5      -- wait for a PARTY_KILL before calling it the pet's kill
local GUID_LIMIT = 2000

local STEALTH_SPELLS = { [1784] = true, [1785] = true, [1786] = true, [1787] = true, [1856] = true, [1857] = true }
local PROWL_SPELLS = { [5215] = true, [6783] = true, [9913] = true }
local FEIGN_DEATH = 5384

Spy.NamePlateUnits = {}  -- nameplate token -> true while shown
Spy.PlateNames = {}      -- nameplate token -> enemy name read on it
Spy.GonePlates = {}      -- nameplate token -> { name, at } just after it disappeared
Spy.GUIDNames = {}       -- player GUID -> Spy's name key
Spy.TargetingMe = {}     -- enemy name -> GetTime() last seen targeting you (kept a minute, for losses)
Spy.TargetsNow = {}      -- enemy name -> GetTime() last seen targeting you (current, for the alert)
Spy.TargetsAlerted = {}  -- enemy name -> GetTime() of the last "targeting you" alert
Spy.PetTargets = {}      -- GUID -> GetTime() your pet last targeted it
Spy.PartyKillGUIDs = {}  -- victim GUID -> GetTime() a PARTY_KILL named him
local recentCasts = {}
local guidCount = 0
local lastRecapID

-- Secret values ---------------------------------------------------------------------

local function IsSecret(value)
	return issecretvalue ~= nil and issecretvalue(value) == true
end

local function IsSecretTable(value)
	return issecrettable ~= nil and issecrettable(value) == true
end

local function Readable(value)
	if value == nil or IsSecret(value) then return nil end
	return value
end
Spy.Readable = function(_, value) return Readable(value) end

-- Names ------------------------------------------------------------------------------

-- Spy's key for a player unit: GetUnitName(unit, true) with " - " squeezed, as before.
function Spy:UnitNameKey(unit)
	if not Readable(UnitExists(unit)) or not Readable(UnitIsPlayer(unit)) then return nil end
	local name = Readable(GetUnitName(unit, true))
	if type(name) ~= "string" or name == "" or name == UNKNOWNOBJECT then return nil end
	return (string.gsub(name, " %- ", "-"))
end

local function RememberGUID(unit, name)
	local guid = Readable(UnitGUID(unit))
	if type(guid) ~= "string" or Spy.GUIDNames[guid] == name then return end
	if guidCount >= GUID_LIMIT then
		Spy.GUIDNames, guidCount = {}, 0
	end
	if not Spy.GUIDNames[guid] then guidCount = guidCount + 1 end
	Spy.GUIDNames[guid] = name
end

-- The PlayerData key for a name from some other API, or nil when Spy does not know him.
-- Forever names are "First Last"; some APIs give "First-Last" or the surname as a realm.
function Spy:KnownPlayerKey(name)
	name = Readable(name)
	if type(name) ~= "string" or name == "" then return nil end
	local known = SpyPerCharDB.PlayerData
	if known[name] then return name end
	local spaced = string.gsub(name, "%-", " ")
	if known[spaced] then return spaced end
	local base = strsplit("-", name)
	if base and known[base] then return base end
	return nil
end

-- The PlayerData key for a player GUID: from the units Spy has read, else from the game.
function Spy:PlayerNameFromGUID(guid)
	guid = Readable(guid)
	if type(guid) ~= "string" or not guid:find("^Player%-") then return nil end
	if Spy.GUIDNames[guid] then return Spy.GUIDNames[guid] end
	local ok, _, _, _, _, _, name, realm = pcall(GetPlayerInfoByGUID, guid)
	name, realm = ok and Readable(name), ok and Readable(realm)
	if type(name) ~= "string" or name == "" then return nil end
	if type(realm) == "string" and realm ~= "" then
		return Spy:KnownPlayerKey(name.." "..realm) or Spy:KnownPlayerKey(name.."-"..realm)
	end
	return Spy:KnownPlayerKey(name)
end

-- Units -------------------------------------------------------------------------------

-- Reads a unit as the old target/mouseover/nameplate handlers did. Returns the name when
-- it is an enemy player.
function Spy:ScanUnit(unit)
	local name = Spy:UnitNameKey(unit)
	if not name or SpyPerCharDB.IgnoreData[name] then return nil end
	local playerData = SpyPerCharDB.PlayerData[name]
	local isEnemy = Readable(UnitIsEnemy("player", unit))
	if isEnemy == false then
		if playerData then Spy:RemovePlayerData(name) end
		return nil
	elseif not isEnemy then
		return nil
	end
	RememberGUID(unit, name)

	local class = Readable(select(2, UnitClass(unit)))
	local race = Readable((UnitRace(unit)))
	local level = tonumber(Readable(UnitLevel(unit)))
	local guild = Readable((GetGuildInfo(unit)))
	local guess = false
	if level == Spy.Skull then
		if playerData and playerData.level then
			if playerData.level > (UnitLevel("player") + 10) and playerData.level < Spy.MaximumPlayerLevel then
				guess = true
				level = nil
			elseif UnitLevel("player") < Spy.MaximumPlayerLevel - 9 then
				guess = true
				level = UnitLevel("player") + 10
			end
		else
			guess = true
			level = UnitLevel("player") + 10
		end
	end
	-- Only a newcomer redraws the list; a rescan of an active enemy just keeps him active.
	local learnt = not Spy.ActiveList[name] and not (playerData and playerData.isGuess == false)
	Spy:UpdatePlayerData(name, class, level, race, guild, true, guess)
	if Spy.EnabledInZone then
		Spy:AddDetected(name, time(), learnt)
	end
	return name
end

function Spy:PlayerTargetEvent()
	local name = Spy:ScanUnit("target")
	if name then Spy:NoteTargetingMe("target", name) end
end

function Spy:PlayerMouseoverEvent()
	Spy:ScanUnit("mouseover")
end

function Spy:NamePlateEvent(event, unit)
	if type(unit) ~= "string" then return end
	if event == "NAME_PLATE_UNIT_ADDED" then
		Spy.NamePlateUnits[unit] = true
		Spy.GonePlates[unit] = nil
		Spy.PlateNames[unit] = Spy:ScanUnit(unit)
	else
		Spy.NamePlateUnits[unit] = nil
		if Spy.PlateNames[unit] then
			Spy.GonePlates[unit] = { name = Spy.PlateNames[unit], at = GetTime() }
		end
		Spy.PlateNames[unit] = nil
	end
end

-- Enemies targeting you ----------------------------------------------------------------

local function ShowTargetsYouAlert(name)
	local now = GetTime()
	if Spy.TargetsAlerted[name] and now - Spy.TargetsAlerted[name] < TARGETS_ALERT_COOLDOWN then return end
	Spy.TargetsAlerted[name] = now
	if not Spy.db.profile.WarnOnTargetsYou then return end
	if Spy.db.profile.StopAlertsOnTaxi and UnitOnTaxi("player") then return end
	if Spy.db.profile.DisplayWarnings == "ErrorFrame" then
		local text = Spy.db.profile.Colors.Warning["Warning Text"]
		UIErrorsFrame:AddMessage(L["TargetsYouWarning"]..name, text.r, text.g, text.b, 1.0, UIERRORS_HOLD_TIME)
	else
		Spy:ShowAlert("targetsyou", name)
	end
	if Spy.db.profile.EnableSound then
		PlaySoundFile("Interface\\AddOns\\Spy\\Sounds\\detected-kosaway.mp3", Spy.db.profile.SoundChannel)
	end
end

function Spy:NoteTargetingMe(unit, name)
	local ok, same = pcall(UnitIsUnit, unit.."target", "player")
	if not ok or IsSecret(same) then return end -- kept secret: no guess either way
	if same then
		Spy.TargetingMe[name] = GetTime()
		local fresh = Spy.TargetsNow[name] == nil
		Spy.TargetsNow[name] = GetTime()
		if fresh then ShowTargetsYouAlert(name) end
	else
		Spy.TargetsNow[name] = nil
	end
end

-- Every second ------------------------------------------------------------------------

local function NotePetTarget()
	local pet = Readable(UnitGUID("pet"))
	if not pet then return end
	Spy.PetGUID[pet] = time()
	local target = Readable(UnitGUID("pettarget"))
	if target then Spy.PetTargets[target] = GetTime() end
end

function Spy:ScanVisibleUnits()
	if not Spy.EnabledInZone then return end
	for unit in pairs(Spy.NamePlateUnits) do
		if Readable(UnitExists(unit)) then
			local name = Spy:ScanUnit(unit)
			Spy.PlateNames[unit] = name
			if name then Spy:NoteTargetingMe(unit, name) end
		else
			Spy.NamePlateUnits[unit] = nil
		end
	end
	for _, unit in ipairs({ "target", "focus" }) do
		local name = Spy:ScanUnit(unit)
		if name then Spy:NoteTargetingMe(unit, name) end
	end
	NotePetTarget()

	local now = GetTime()
	for name, when in pairs(Spy.TargetsNow) do
		if now - when > TARGETS_STALE then Spy.TargetsNow[name] = nil end
	end
	for _, list in ipairs({ Spy.TargetingMe, Spy.PetTargets, Spy.PartyKillGUIDs }) do
		for key, when in pairs(list) do
			if now - when > 60 then list[key] = nil end
		end
	end
	for key, when in pairs(recentCasts) do
		if now - when > CAST_DEDUP then recentCasts[key] = nil end
	end
	for unit, gone in pairs(Spy.GonePlates) do
		if now - gone.at > GONE_WINDOW then Spy.GonePlates[unit] = nil end
	end
end

function Spy:StartUnitScan()
	if not Spy.UnitScanTimer then
		Spy.UnitScanTimer = Spy:ScheduleRepeatingTimer("ScanVisibleUnits", SCAN_INTERVAL)
	end
end

function Spy:StopUnitScan()
	if Spy.UnitScanTimer then
		Spy:CancelTimer(Spy.UnitScanTimer)
		Spy.UnitScanTimer = nil
	end
end

-- Stealth -----------------------------------------------------------------------------

local function StealthKind(spellID)
	if STEALTH_SPELLS[spellID] then return "stealth" end
	if PROWL_SPELLS[spellID] then return "prowl" end
	local spellName = C_Spell and C_Spell.GetSpellName and Readable(C_Spell.GetSpellName(spellID))
	if spellName == L["Stealth"] then return "stealth" end
	if spellName == L["Prowl"] then return "prowl" end
	return nil
end

local CAST_UNITS = { target = true, focus = true, mouseover = true }

function Spy:SpellCastEvent(event, unit, castGUID, spellID)
	if not Spy.EnabledInZone or type(unit) ~= "string" then return end
	if not (CAST_UNITS[unit] or unit:find("^nameplate%d+$")) then return end
	local name = Spy:ScanUnit(unit)
	local gone = false
	if not name then
		-- A rogue who stealths loses his nameplate just before the cast reaches us.
		local last = Spy.GonePlates[unit]
		if not (last and GetTime() - last.at <= GONE_WINDOW) then return end
		name, gone = last.name, true
	end
	spellID = Readable(spellID)
	if type(spellID) ~= "number" then return end
	local key = name..":"..spellID
	local now = GetTime()
	if recentCasts[key] and now - recentCasts[key] < CAST_DEDUP then return end
	recentCasts[key] = now
	if not gone then Spy:NoteTargetingMe(unit, name) end

	-- The combat log used to teach Spy a skull's level and class from his abilities.
	local playerData = SpyPerCharDB.PlayerData[name]
	if playerData and playerData.isGuess then
		local spellName = C_Spell and C_Spell.GetSpellName and Readable(C_Spell.GetSpellName(spellID))
		local learnt = Spy:ParseUnitAbility(true, "SPELL_CAST_SUCCESS", name, playerData.class, playerData.race, spellID, spellName)
		if learnt and Spy.EnabledInZone then
			Spy:AddDetected(name, time(), learnt)
		end
	end

	local kind = StealthKind(spellID)
	if kind == "prowl" then
		Spy:AlertProwlPlayer(name)
	elseif kind == "stealth" then
		Spy:AlertStealthPlayer(name)
	end
end

-- Wins ---------------------------------------------------------------------------------

function Spy:RecordWin(name)
	local key = Spy:KnownPlayerKey(name)
	if not key then return end
	local playerData = SpyPerCharDB.PlayerData[key]
	playerData.wins = (playerData.wins or 0) + 1
	-- Update account-wide stats (for your own cross-alt tracking)
	Spy:UpdateAccountStats(key, 1, 0)
	-- Broadcast PvP update if this is a KOS player (per-character stats)
	if SpyPerCharDB.KOSData[key] then
		Spy:BroadcastKOSPvPUpdate(key, "WIN", playerData.wins, playerData.loses or 0)
	end
end

local function IsMineGUID(guid)
	return guid == Readable(UnitGUID("player")) or guid == Readable(UnitGUID("pet")) or Spy.PetGUID[guid] ~= nil
end

-- Forever's PARTY_KILL event (killer GUID, victim GUID), separate from the closed combat log.
-- Like the old combat log PARTY_KILL, only your own or your pet's killing blow counts.
function Spy:PartyKillEvent(event, attackerGUID, targetGUID)
	targetGUID = Readable(targetGUID)
	if targetGUID then Spy.PartyKillGUIDs[targetGUID] = GetTime() end
	attackerGUID = Readable(attackerGUID)
	if not attackerGUID or not targetGUID or not IsMineGUID(attackerGUID) then return end
	local victim = Spy:PlayerNameFromGUID(targetGUID)
	if victim then Spy:RecordWin(victim) end
end

-- The game may send no PARTY_KILL for a pet's killing blow: an enemy your pet was attacking
-- who dies with no PARTY_KILL naming him counts as your pet's kill.
local function UnitDied(guid)
	guid = Readable(guid)
	local seen = guid and Spy.PetTargets[guid]
	if not Spy.EnabledInZone or not seen or GetTime() - seen > PET_WINDOW then return end
	local name = Spy:PlayerNameFromGUID(guid)
	local playerData = name and SpyPerCharDB.PlayerData[name]
	if not playerData or playerData.isEnemy == false then return end
	local died = GetTime()
	C_Timer.After(PET_KILL_WAIT, function()
		local kill = Spy.PartyKillGUIDs[guid]
		if kill and math.abs(kill - died) <= 3 then return end -- the game said who killed him
		Spy.PetTargets[guid] = nil
		Spy:RecordWin(name)
	end)
end

local petFrame = CreateFrame("Frame")
pcall(petFrame.RegisterEvent, petFrame, "UNIT_DIED")
pcall(petFrame.RegisterUnitEvent, petFrame, "UNIT_TARGET", "pet")
petFrame:SetScript("OnEvent", function(_, event, ...)
	if not Spy.IsEnabled then return end
	if event == "UNIT_DIED" then
		UnitDied(...)
	else
		NotePetTarget()
	end
end)

-- Losses -------------------------------------------------------------------------------

function Spy:RecordLoss(name)
	local key = Spy:KnownPlayerKey(name)
	if not key then return end
	local playerData = SpyPerCharDB.PlayerData[key]
	playerData.loses = (playerData.loses or 0) + 1
	Spy:UpdateAccountStats(key, 0, 1)
	if SpyPerCharDB.KOSData[key] then
		Spy:BroadcastKOSPvPUpdate(key, "LOSS", playerData.wins or 0, playerData.loses)
	end
end

local function RecapID()
	if not (C_DeathRecap and C_DeathRecap.GetRecapLink) then return nil end
	local ok, link = pcall(C_DeathRecap.GetRecapLink)
	link = ok and Readable(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("death:(%d+)"))
end

-- The killing blow of the latest Death Recap. The second value says why there is none:
-- "no player" (a creature, a fall, or someone Spy never saw: no loss), anything else when
-- the recap could not tell.
local function KillerFromRecap()
	local getEvents = (C_DeathRecap and C_DeathRecap.GetRecapEvents) or DeathRecap_GetEvents
	if not getEvents then return nil, "unavailable" end
	local id = RecapID()
	if id and id == lastRecapID then return nil, "stale" end
	lastRecapID = id -- this recap belongs to this death now: never blame it on the next one
	local ok, events = pcall(getEvents)
	if not ok or type(events) ~= "table" or IsSecretTable(events) then return nil, "unreadable" end
	-- Only the killing blow counts: an enemy who hit you earlier did not kill you if a
	-- creature or a fall finished you.
	local killingBlow = events[1]
	if type(killingBlow) ~= "table" or IsSecretTable(killingBlow) then return nil, "empty" end
	local stamp = Readable(killingBlow.timestamp)
	if type(stamp) == "number" and stamp > 1000000000 and math.abs(time() - stamp) > 60 then
		return nil, "stale"
	end
	if Readable(killingBlow.hideCaster) then return nil, "hidden" end
	local name = Spy:PlayerNameFromGUID(killingBlow.sourceGUID) or Spy:KnownPlayerKey(killingBlow.sourceName)
	if name then return name end
	return nil, "no player"
end

local RECAP_UNKNOWN = { unavailable = true, unreadable = true, empty = true, stale = true, hidden = true }

local function IsFeigningDeath()
	if UnitIsFeignDeath then
		local ok, feigning = pcall(UnitIsFeignDeath, "player")
		if ok and Readable(feigning) == true then return true end
	end
	if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, FEIGN_DEATH)
		if ok and type(aura) == "table" and not IsSecretTable(aura) then return true end
	end
	return false
end

-- False only when the game says plainly that you are alive (Feign Death leaves no recap).
local function ReallyDead()
	if IsFeigningDeath() then return false end
	local ok, dead = pcall(UnitIsDeadOrGhost, "player")
	return not (ok and Readable(dead) == false)
end

local function ResolveDeath(suspects, attempt)
	if not ReallyDead() then return end
	local killer, why = KillerFromRecap()
	if not killer and why == "stale" and attempt < #RECAP_DELAYS then
		C_Timer.After(RECAP_DELAYS[attempt + 1] - RECAP_DELAYS[attempt], function()
			ResolveDeath(suspects, attempt + 1)
		end)
		return
	end
	-- The recap could not tell: the one enemy who had you targeted gets the loss.
	-- Two or more of them and nobody does.
	if not killer and RECAP_UNKNOWN[why] and #suspects == 1 then
		killer = suspects[1]
	end
	if killer then Spy:RecordLoss(killer) end
end

function Spy:PlayerDeadEvent()
	if not Spy.EnabledInZone or IsFeigningDeath() then return end
	-- Taken now: the scan keeps running while we wait for the recap.
	local suspects, now = {}, GetTime()
	for name, when in pairs(Spy.TargetingMe) do
		if now - when <= DEATH_WINDOW then suspects[#suspects + 1] = name end
	end
	C_Timer.After(RECAP_DELAYS[1], function() ResolveDeath(suspects, 1) end)
end

-- /spy nameplates ----------------------------------------------------------------------

-- Spy only sees enemies whose nameplates are shown; "always show" keeps them up out of combat.
function Spy:TurnOnNameplates()
	if InCombatLockdown() then
		DEFAULT_CHAT_FRAME:AddMessage(L["SpySignatureColored"]..L["NameplatesCombat"])
		return
	end
	local done = true
	for _, cvar in ipairs({ "nameplateShowEnemies", "nameplateShowAll" }) do
		pcall(C_CVar.SetCVar, cvar, "1")
		local ok, value = pcall(C_CVar.GetCVarBool, cvar)
		if not (ok and value) then done = false end
	end
	DEFAULT_CHAT_FRAME:AddMessage(L["SpySignatureColored"]..(done and L["NameplatesDone"] or L["NameplatesFailed"]))
end

-- Errors ------------------------------------------------------------------------------

-- These run every second or on every cast: an error is reported once (to the game's error
-- handler, so it reaches Logs/General.log) instead of every time.
local reported = {}
local function Guard(label, fn)
	return function(...)
		local ok, err = pcall(fn, ...)
		if not ok and not reported[label] then
			reported[label] = true
			geterrorhandler()("Spy "..label..": "..tostring(err))
		end
	end
end

for _, method in ipairs({ "ScanVisibleUnits", "SpellCastEvent", "PlayerTargetEvent", "PlayerMouseoverEvent",
		"NamePlateEvent", "PartyKillEvent", "PlayerDeadEvent" }) do
	Spy[method] = Guard(method, Spy[method])
end
petFrame:SetScript("OnEvent", Guard("PetKillEvents", petFrame:GetScript("OnEvent")))
