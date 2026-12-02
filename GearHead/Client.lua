-- GearHead client adapter: the only module that calls the WoW API.
-- Reads the character snapshot and item data, tracks events, and runs async
-- comparisons whose late results are dropped when superseded.
-- API references: wow-ui-source-forever build 1.60.1.71139 (see docs/).

local addonName, ns = ...
local U, Loadout, Compare, Combat = ns.util, ns.Loadout, ns.Compare, ns.Combat

local Client = {}
ns.Client = Client

local G = _G
local isSecret = G.issecretvalue or function() return false end
local unpack = G.unpack or table.unpack

-- Combat rating indexes (Camelot PaperDollFrame.lua); globals win when present.
local CR = {
	HIT = G.CR_HIT_MELEE or 6,
	CRIT = G.CR_CRIT_MELEE or 9,
	HASTE = G.CR_HASTE_MELEE or 18,
	EXPERTISE = G.CR_EXPERTISE or 24,
	DEFENSE = G.CR_DEFENSE_SKILL or 2,
	DODGE = G.CR_DODGE or 3,
}

Client.requests = ns.newRequestTracker()

---------------------------------------------------------------------------
-- Guarded API access: a missing, failing, or secret value is reported as
-- unavailable and returned as nil, never as zero.
---------------------------------------------------------------------------
local function resolve(path)
	local obj = G
	for part in path:gmatch("[^%.]+") do
		if type(obj) ~= "table" then return nil end
		obj = obj[part]
	end
	return type(obj) == "function" and obj or nil
end
Client.resolve = resolve

local function pack(...) return { n = select("#", ...), ... } end

-- Returns ok, ...results. On failure records unavailable[label] when a table is given.
local function call(unavailable, label, path, ...)
	local fn = resolve(path)
	if not fn then
		if unavailable then unavailable[label] = path .. " is not available" end
		return false
	end
	local r = pack(pcall(fn, ...))
	if not r[1] then
		if unavailable then unavailable[label] = path .. " failed: " .. tostring(r[2]) end
		return false
	end
	for i = 2, r.n do
		if isSecret(r[i]) then
			if unavailable then unavailable[label] = path .. " returned a restricted value" end
			return false
		end
	end
	return true, unpack(r, 2, r.n)
end
Client.call = call

-- Convenience: returns the first result as a number or nil.
local function num(unavailable, label, path, ...)
	local ok, v = call(unavailable, label, path, ...)
	if not ok then return nil end
	if type(v) ~= "number" then
		if unavailable then unavailable[label] = path .. " returned " .. tostring(v) end
		return nil
	end
	return v
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
local TRIGGER_PREFIXES = {
	G.ITEM_SPELL_TRIGGER_ONEQUIP or "Equip:",
	G.ITEM_SPELL_TRIGGER_ONUSE or "Use:",
	G.ITEM_SPELL_TRIGGER_ONPROC or "Chance on hit:",
}

local function startsWith(s, prefix)
	return s:sub(1, #prefix) == prefix
end

-- An "Equip: +40 Attack Power." line is covered when GetItemStats already
-- returned a supported stat with the same number.
local function coveredByStats(text, raw)
	local n = tonumber(text:match("(%d+%.?%d*)"))
	if not n or type(raw) ~= "table" then return false end
	for rawKey, value in pairs(raw) do
		local info = Loadout.STAT_KEYS[rawKey] or Loadout.STAT_KEYS[tostring(rawKey) .. "_SHORT"]
		if info and info.kind ~= Loadout.UNSUPPORTED and value == n then return true end
	end
	return false
end

-- Enum.TooltipDataLineType.ItemEnchantmentPermanent
local ENCHANT_LINE_TYPE = (G.Enum and G.Enum.TooltipDataLineType and G.Enum.TooltipDataLineType.ItemEnchantmentPermanent) or 15

-- item:ID:enchantID:... -> item:ID:0:...
function Client.stripEnchant(link)
	local stripped = link:gsub("(item:%-?%d+):%-?%d*", "%1:0", 1)
	return stripped
end

function Client.sameStats(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if b[k] ~= v then return false end end
	for k, v in pairs(b) do if a[k] ~= v then return false end end
	return true
end

-- Read an item that is already loaded. Returns the normalized item table.
function Client.readItem(link)
	local item = { link = link, stats = {}, unsupported = {}, ignored = {} }
	item.name = link and link:match("%[(.-)%]") or tostring(link)
	local ok, itemID, _, _, equipLoc = call(nil, nil, "C_Item.GetItemInfoInstant", link)
	if ok then
		item.id, item.equipLoc = itemID, equipLoc
	else
		item.pending = true
		return item
	end

	local okStats, raw = call(nil, nil, "C_Item.GetItemStats", link)
	if not okStats or type(raw) ~= "table" then
		-- GetItemStats may return nothing until data is cached. An item with no
		-- stats at all (e.g. a shirt) also returns nothing; treat it as empty
		-- only when the item data is known to be cached.
		local cachedOK, cached = call(nil, nil, "C_Item.IsItemDataCachedByID", itemID)
		if not (cachedOK and cached) then item.pending = true end
		raw = {}
	end
	item.raw = raw
	item.stats, item.unsupported, item.ignored = Loadout.normalizeStats(raw)

	-- Equip, use, and proc effects the model does not represent.
	local scanned = false
	local enchantText
	local okTip, data = call(nil, nil, "C_TooltipInfo.GetHyperlink", link)
	if okTip and type(data) == "table" and type(data.lines) == "table" then
		scanned = true
		item.tooltipLines = data.lines
		for _, line in ipairs(data.lines) do
			local text = line.leftText
			if type(text) == "string" and not isSecret(text) and line.type == ENCHANT_LINE_TYPE then
				enchantText = enchantText and (enchantText .. "; " .. text) or text
			elseif type(text) == "string" and not isSecret(text) then
				for _, prefix in ipairs(TRIGGER_PREFIXES) do
					if startsWith(text, prefix) then
						local equipStats, covered = Loadout.parseEquip(text, raw)
						if covered then
							ns.log("%s: '%s' already in item stats", item.name, text)
						elseif equipStats then
							for k, v in pairs(equipStats) do item.stats[k] = (item.stats[k] or 0) + v end
							item.equipRead = item.equipRead or {}
							table.insert(item.equipRead, equipStats)
						elseif coveredByStats(text, raw) then
							ns.log("%s: '%s' covered by item stats", item.name, text)
						else
							table.insert(item.unsupported, text)
						end
						break
					end
				end
			end
		end
	end
	if not scanned then
		local okSpell, spellName, spellID = call(nil, nil, "C_Item.GetItemSpell", link)
		if okSpell and spellID then
			table.insert(item.unsupported, "item effect: " .. tostring(spellName or spellID))
		end
	end

	-- Armor lines, for display only. GetItemStats reports the total (RESISTANCE0_NAME =
	-- 186 for the Pauldrons' "136 Armor" + "+50 Armor"). In-game swaps showed Dire Bear
	-- multiplies the whole total, including "+N Armor" lines (Ouroboros Ring: 100 -> 460).
	if item.tooltipLines then
		local base, bonus = nil, 0
		for _, line in ipairs(item.tooltipLines) do
			local text = line.leftText
			if type(text) == "string" and not isSecret(text) and (line.type == nil or line.type == 0) then
				local b = tonumber(text:match("^(%d+) Armor$"))
				if b and not base then base = b end
				local plus = tonumber(text:match("^%+(%d+) Armor$"))
				if plus then bonus = bonus + plus end
				-- Set membership: "Feralheart Raiment (6/8)"
				local setName, have, total = text:match("^(.-) %((%d+)/(%d+)%)$")
				if setName and not item.set then
					item.set = { name = setName, equipped = tonumber(have), total = tonumber(total) }
				end
			end
		end
		-- Record how the armor was read, for /gearhead item all.
		if item.stats.armor then
			item.armorSplit = { total = item.stats.armor, base = base, bonus = bonus }
			item.armorSplit.mismatch = (base ~= nil or bonus > 0) and (base or 0) + bonus ~= item.stats.armor
		end
	end

	-- Permanent enchant. Its stats are added unless GetItemStats already includes
	-- them, which is detected by comparing the link with and without the enchant.
	local enchantID = link and tonumber(link:match("item:%-?%d+:(%d+)"))
	if enchantID and enchantID > 0 then
		local stripped = Client.stripEnchant(link)
		local okBase, rawBase = call(nil, nil, "C_Item.GetItemStats", stripped)
		local included = okBase and type(rawBase) == "table" and not Client.sameStats(raw, rawBase)
		local stats, ignored, unparsed = Loadout.parseEnchant(enchantText)
		item.enchant = { id = enchantID, text = enchantText, stats = stats, includedInItemStats = included }
		if not included then
			-- Armor enchants differ: Rugged Armor Kits are multiplied by Dire Bear like item
			-- armor, the +125 libram is flat (measured). Unknown armor enchants are assumed flat.
			if stats.enchantArmor then
				local kind = Client.profile().armorEnchants[enchantID]
				item.enchant.armorKind = kind or "assumed flat"
				if kind ~= "multiplied" then
					stats.enchantArmorFlat, stats.enchantArmor = stats.enchantArmor, nil
				end
			end
			for k, v in pairs(stats) do item.stats[k] = (item.stats[k] or 0) + v end
			for _, t in ipairs(ignored) do table.insert(item.ignored, "enchant: " .. t) end
			if unparsed then table.insert(item.unsupported, "enchant: " .. unparsed) end
			if not enchantText then table.insert(item.unsupported, "enchant " .. enchantID .. " (text not found)") end
		end
	end

	local okInfo = pack(call(nil, nil, "C_Item.GetItemInfo", link))
	local setID = okInfo[1] and okInfo[17] or nil -- 16th return value
	-- Set bonuses already active are inside the snapshot's stats. Only a swap that
	-- changes the number of pieces worn can change them; Compare reports that case.
	if type(setID) == "number" and setID > 0 then
		item.setID = setID
		item.set = item.set or {}
		item.set.id = setID
	end
	return item
end

-- Ensure item data is loaded for every link, then call done(). Returns a cancel function.
function Client.loadLinks(links, done)
	local unique, list = {}, {}
	for _, link in pairs(links) do
		if type(link) == "string" and not unique[link] then
			unique[link] = true
			list[#list + 1] = link
		end
	end
	local remaining = #list
	local cancels = {}
	local finished = false
	local function finish()
		if not finished then finished = true; done() end
	end
	if remaining == 0 then finish(); return function() end end
	local ItemAPI = G.Item
	for _, link in ipairs(list) do
		local obj = ItemAPI and ItemAPI.CreateFromItemLink and ItemAPI:CreateFromItemLink(link)
		if obj and obj.ContinueWithCancelOnItemLoad then
			cancels[#cancels + 1] = obj:ContinueWithCancelOnItemLoad(function()
				remaining = remaining - 1
				if remaining == 0 then finish() end
			end)
		else
			remaining = remaining - 1
		end
	end
	if remaining == 0 then finish() end
	return function()
		finished = true
		for _, c in ipairs(cancels) do pcall(c) end
	end
end

---------------------------------------------------------------------------
-- Snapshot
---------------------------------------------------------------------------
local function pct(v) return v and v / 100 or nil end

function Client.profile()
	return ns.Profiles.FeralBear
end

-- Read the profile's talent ranks from the active trait config, matching by spell name.
-- Returns ranks (profile key -> rank; keys not found are left nil so the profile's
-- assumed rank applies) and a source table (key -> "client" or "assumed").
function Client.readTalents(configID, profile)
	local ranks, source = {}, {}
	for key in pairs(profile.talents or {}) do source[key] = "assumed" end
	local all = {}
	if not configID then return ranks, source, all end
	local okCfg, info = call(nil, nil, "C_Traits.GetConfigInfo", configID)
	if not okCfg or type(info) ~= "table" or type(info.treeIDs) ~= "table" then return ranks, source, all end

	local wanted = {}
	for key, t in pairs(profile.talents or {}) do
		wanted[t.name] = key
		for _, alias in ipairs(t.aliases or {}) do wanted[alias] = key end
	end
	local function spellName(spellID)
		local ok, name = call(nil, nil, "C_Spell.GetSpellName", spellID)
		if ok and name then return name end
		ok, name = call(nil, nil, "GetSpellInfo", spellID)
		return ok and name or nil
	end

	for _, treeID in ipairs(info.treeIDs) do
		local okNodes, nodes = call(nil, nil, "C_Traits.GetTreeNodes", treeID)
		for _, nodeID in ipairs(okNodes and type(nodes) == "table" and nodes or {}) do
			local okNode, node = call(nil, nil, "C_Traits.GetNodeInfo", configID, nodeID)
			if okNode and type(node) == "table" then
				local entryID = (node.activeEntry and node.activeEntry.entryID) or (node.entryIDs and node.entryIDs[1])
				local okEntry, entry = call(nil, nil, "C_Traits.GetEntryInfo", configID, entryID)
				local defID = okEntry and type(entry) == "table" and entry.definitionID
				local okDef, def = call(nil, nil, "C_Traits.GetDefinitionInfo", defID)
				if okDef and type(def) == "table" then
					local name = def.overrideName or (def.spellID and spellName(def.spellID))
					local rank = node.activeRank or node.currentRank or 0
					local key = name and wanted[name]
					if key then
						ranks[key] = rank
						source[key] = "client"
					end
					-- Every taken talent, modeled or not (for /gearhead talents).
					if name and rank > 0 then
						all[name] = { rank = rank, max = okEntry and type(entry) == "table" and entry.maxRanks or nil }
					end
				end
			end
		end
	end
	return ranks, source, all
end

-- Capture the character context and effective stats together.
function Client.captureSnapshot()
	local profile = Client.profile()
	local un = {}
	local snap = { source = "client", unavailable = un, stats = {}, conversions = {}, links = {}, equipped = {} }

	local okBuild, version, build = call(un, "client build", "GetBuildInfo")
	if okBuild then snap.build = tostring(version) .. "." .. tostring(build) end
	snap.level = num(un, "level", "UnitLevel", "player")
	local okClass, _, classFile = call(un, "class", "UnitClass", "player")
	if okClass then snap.class = classFile end

	-- GetShapeshiftFormID returns nil in caster form, which is a known value.
	local okForm, formID = call(un, "form", "GetShapeshiftFormID")
	if okForm then
		snap.formID = formID or 0
		snap.inBear = profile.bearForms[snap.formID] == true
	end
	local okSpell, known = call(nil, nil, "C_SpellBook.IsSpellKnown", profile.direBearSpellID)
	if not okSpell then okSpell, known = call(nil, nil, "IsPlayerSpell", profile.direBearSpellID) end
	if okSpell then snap.knowsDireBear = known and true or false end

	local okGroup, group = call(un, "spec group", "C_SpecializationInfo.GetActiveSpecGroup")
	if okGroup then
		snap.specGroup = group
		local okCfg, configID = call(un, "talent config", "C_SpecializationInfo.GetCombatConfigIDForSpecGroup", group)
		if okCfg then snap.configID = configID end
	end
	snap.talents, snap.talentSource, snap.allTalents = Client.readTalents(snap.configID, profile)

	local s = snap.stats
	local okStr, _, str = call(un, "strength", "UnitStat", "player", 1)
	if okStr then s.strength = str end
	local okAgi, _, agi = call(un, "agility", "UnitStat", "player", 2)
	if okAgi then s.agility = agi end
	local okSta, _, sta = call(un, "stamina", "UnitStat", "player", 3)
	if okSta then s.stamina = sta end
	local okAP, base, posBuff, negBuff = call(un, "attack power", "UnitAttackPower", "player")
	if okAP and base then s.ap = base + (posBuff or 0) + (negBuff or 0) end

	s.crit = pct(num(un, "crit", "GetCritChance"))
	local hitRating = num(un, "hit", "GetCombatRatingBonus", CR.HIT)
	local hitMod = num(un, "hit", "GetHitModifier")
	if hitRating and hitMod then s.hit = (hitRating + hitMod) / 100 end
	s.expertise = pct(num(un, "expertise", "GetExpertise"))
	s.haste = pct(num(un, "haste", "GetMeleeHaste"))
	s.maxHealth = num(un, "max health", "UnitHealthMax", "player")
	-- UnitArmor: baseline, effective (the sheet value), real, bonus.
	local okArmor, armorBase, effectiveArmor, armorReal, armorBonus = call(un, "armor", "UnitArmor", "player")
	if okArmor and type(effectiveArmor) == "number" then
		s.armor = effectiveArmor
		snap.armorParts = { baseline = armorBase, effective = effectiveArmor, real = armorReal, bonus = armorBonus }
	end
	-- Active buffs, to explain flat armor, resistances, haste, and AP in the dump.
	snap.buffs = {}
	for i = 1, 40 do
		local okAura, aura = call(nil, nil, "C_UnitAuras.GetBuffDataByIndex", "player", i)
		if not okAura or type(aura) ~= "table" then break end
		if type(aura.name) == "string" then snap.buffs[#snap.buffs + 1] = aura.name end
	end
	s.dodge = pct(num(un, "dodge", "GetDodgeChance"))
	-- Health regeneration per second: the second value applies in combat (Spirit regen
	-- is out of combat only unless a talent or effect says otherwise).
	local okRegen, outRegen, combatRegen = call(un, "combat regen", "GetHealthRegen")
	if okRegen and type(combatRegen) == "number" then
		s.combatRegen = combatRegen
		snap.outOfCombatRegen = outRegen
	end
	for i, school in ipairs(Loadout.SCHOOLS) do
		local okRes, _, total = call(un, school .. " resistance", "UnitResistance", "player", i)
		if okRes and type(total) == "number" then s["resist_" .. school] = total end
	end
	local okDef, defBase, defMod = call(un, "defense", "UnitDefenseSkill", "player")
	if okDef and type(defBase) == "number" then s.defense = math.max(0, defBase + (tonumber(defMod) or 0)) end

	-- Conversions from the client when available; profile defaults otherwise.
	-- snap.conversionSource records where each value came from.
	local conv, source = snap.conversions, {}
	snap.conversionSource = source
	local function set(key, value, from)
		if value and value == value and value > 0 and value < math.huge then
			conv[key], source[key] = value, from
		end
	end
	local function ratingPerPct(index, key)
		local v = num(nil, nil, "GetCombatRatingBonusForCombatRatingValue", index, 100)
		if v and v > 0 then set(key, 100 / v, "GetCombatRatingBonusForCombatRatingValue") end
	end
	ratingPerPct(CR.HIT, "hitRatingPerPct")
	ratingPerPct(CR.CRIT, "critRatingPerPct")
	ratingPerPct(CR.HASTE, "hasteRatingPerPct")
	ratingPerPct(CR.EXPERTISE, "expertiseRatingPerPct")
	ratingPerPct(CR.DODGE, "dodgeRatingPerPct")
	-- For Defense the bonus is in skill points, so this is rating per Defense point.
	ratingPerPct(CR.DEFENSE, "defenseRatingPerPoint")

	-- Form and Thick Hide armor. Dire Bear multiplies item armor and Thick Hide base armor.
	local formMult = profile.formArmorMultiplier and profile.formArmorMultiplier[snap.formID or 0] or 1
	conv.itemArmorMultiplier, source.itemArmorMultiplier = formMult,
		formMult ~= 1 and "Dire Bear tooltip (+360% item armor)" or "no form multiplier"
	-- Armor kits count as item armor; flat armor enchants (libram) are added as is.
	local enchMult = formMult
	conv.enchantArmorMultiplier, source.enchantArmorMultiplier = enchMult, "armor kits: same as item armor (measured)"
	-- Thick Hide counts only in Bear, Dire Bear, and Moonkin forms.
	local thickHide = ns.Compare.talentRank(snap, profile, "thickHide")
	if not (profile.thickHideForms and profile.thickHideForms[snap.formID or 0]) then thickHide = 0 end
	conv.defenseArmorPerPoint = thickHide * (profile.thickHideDefenseArmorPerRank or 0) * formMult
	source.defenseArmorPerPoint = string.format("Thick Hide %d x form %.1f", thickHide, formMult)

	-- Attribute conversions at the current level and form (linear at a fixed level).
	if s.strength and s.strength > 0 then
		set("strengthToAP", (num(nil, nil, "GetAttackPowerForStat", 1, s.strength) or 0) / s.strength, "GetAttackPowerForStat")
	end
	if s.agility and s.agility > 0 then
		local apFromAgi = num(nil, nil, "GetAttackPowerForStat", 2, s.agility)
		if apFromAgi then
			conv.agilityToAP, source.agilityToAP = apFromAgi / s.agility, "GetAttackPowerForStat"
		end
		local critFromAgi = num(nil, nil, "GetCritChanceFromStat", 2, s.agility)
		if critFromAgi and critFromAgi > 0 then
			-- Returned as a fraction (the character sheet multiplies by 100).
			set("agilityPerCritPct", s.agility / (critFromAgi * 100), "GetCritChanceFromStat")
		end
		local dodgeFromAgi = num(nil, nil, "GetDodgeChanceFromAttribute")
		if dodgeFromAgi and dodgeFromAgi > 0 then
			set("agilityPerDodgePct", s.agility / (dodgeFromAgi * 100), "GetDodgeChanceFromAttribute")
		end
	end
	local healthMod = num(nil, nil, "GetUnitMaxHealthModifier", "player")
	if healthMod and healthMod > 0 then
		set("staminaToHealth", 10 * healthMod, "GetUnitMaxHealthModifier")
	end
	if snap.inBear then
		local hotw = ns.Compare.talentRank(snap, profile, "heartOfTheWild")
		conv.staminaMultiplier = 1 + hotw * (profile.heartOfTheWildStaminaPerRank or 0)
		source.staminaMultiplier = string.format("Heart of the Wild %d (Bear form)", hotw)
	end

	-- Character sheet paw damage and attack speed, used to check the paw formula.
	local okDmg, minDmg, maxDmg, _, _, dmgPos, dmgNeg, dmgPct = call(nil, nil, "UnitDamage", "player")
	if okDmg and type(minDmg) == "number" and type(maxDmg) == "number" then
		snap.sheetDamage = { min = minDmg, max = maxDmg, posBuff = dmgPos, negBuff = dmgNeg, percent = dmgPct }
		-- All-damage multiplier (talents such as Naturalist, buffs). It cancels out of
		-- percentage changes but sets the absolute DPS.
		if type(dmgPct) == "number" and dmgPct > 0.5 and dmgPct < 2 then snap.damageMultiplier = dmgPct end
	end
	snap.attackSpeed = num(nil, nil, "UnitAttackSpeed", "player")

	-- Equipped items: link = loaded, false = empty, nil = present but unknown.
	for slot = 1, 19 do
		local okLink, link = call(nil, nil, "GetInventoryItemLink", "player", slot)
		if okLink and link then
			snap.links[slot] = link
			local item = Client.readItem(link)
			snap.equipped[slot] = (not item.pending) and item or nil
		else
			local okID, id = call(nil, nil, "GetInventoryItemID", "player", slot)
			if okID and id then
				snap.equipped[slot] = nil
			else
				snap.equipped[slot] = false
			end
		end
	end

	-- Weapon DPS feeding the paw comes from the main-hand item.
	local mh = snap.equipped[16]
	if mh == false then
		s.weaponDPS = 0
	elseif mh and mh.stats.weaponDPS then
		s.weaponDPS = mh.stats.weaponDPS
	elseif mh then
		un["weapon DPS"] = "main-hand item reports no DPS stat"
	else
		un["weapon DPS"] = "main-hand item data pending"
	end

	-- Armor breakdown: form x (item armor + Thick Hide base armor) + Agility armor.
	-- The residual is armor the model does not explain (flat buffs such as Mark of
	-- the Wild, enchants, or a wrong multiplier).
	local itemArmor, enchantArmor, enchantFlat, bonusArmor, complete = 0, 0, 0, 0, true
	for slot = 1, 19 do
		local item = snap.equipped[slot]
		if item == nil then complete = false
		elseif item then
			itemArmor = itemArmor + (item.stats.armor or 0)
			enchantArmor = enchantArmor + (item.stats.enchantArmor or 0)
			enchantFlat = enchantFlat + (item.stats.enchantArmorFlat or 0)
			bonusArmor = bonusArmor + (item.stats.bonusArmor or 0)
		end
	end
	snap.itemArmor = complete and itemArmor or nil
	if complete and s.armor and s.agility and snap.level then
		local perAgi = conv.agilityToArmor or profile.conversions.agilityToArmor
		local thickBase = thickHide * (profile.thickHideArmorPerLevelPerRank or 0) * snap.level
		if s.defense then
			thickBase = thickBase + thickHide * (profile.thickHideDefenseArmorPerRank or 0) * math.max(0, s.defense - 5 * snap.level)
		end
		-- Flat armor from known active buffs (e.g. Mark of the Wild).
		local buffArmor, buffNames = 0, {}
		for _, name in ipairs(snap.buffs or {}) do
			local b = profile.knownBuffs and profile.knownBuffs[name]
			if b and b.armor then
				buffArmor = buffArmor + b.armor
				buffNames[#buffNames + 1] = name
			end
		end
		local modeled = formMult * (itemArmor + thickBase) + enchMult * enchantArmor + enchantFlat + bonusArmor
			+ perAgi * s.agility + buffArmor
		snap.armorCheck = {
			item = itemArmor, enchant = enchantArmor, enchantMultiplier = enchMult, enchantFlat = enchantFlat, bonus = bonusArmor,
			thickHide = thickBase, formMultiplier = formMult,
			agility = perAgi * s.agility, buffs = buffArmor, buffNames = buffNames,
			modeled = modeled, residual = s.armor - modeled,
		}
		-- Note: UnitArmor's "bonus" is not the form bonus (caster form reports one too),
		-- so it is shown raw in the dump but not used here.
	end

	snap.pawCheck = Client.pawCheck(snap)
	return snap
end

-- Compare the model's average raw paw hit with the character sheet (UnitDamage)
-- and the model's swing period with UnitAttackSpeed.
function Client.pawCheck(snap)
	local profile = Client.profile()
	local s = snap.stats
	if not snap.inBear then return { notBear = true } end
	if not (snap.sheetDamage and s.weaponDPS and s.ap) then return nil end
	local model = Combat.rawPawHit(s.weaponDPS, s.ap, profile.T0, profile.apPerWeaponDPS, profile.flatPaw)
		* (snap.damageMultiplier or 1)
	local sheet = (snap.sheetDamage.min + snap.sheetDamage.max) / 2
	local check = { model = model, sheet = sheet, ratio = sheet > 0 and model / sheet or nil }
	if s.haste and snap.attackSpeed then
		check.modelSpeed = profile.T0 / (1 + s.haste)
		check.sheetSpeed = snap.attackSpeed
	end
	return check
end

---------------------------------------------------------------------------
-- Context
---------------------------------------------------------------------------
function Client.armorReduction(armor, attackerLevel)
	if armor == nil or attackerLevel == nil then return nil end
	local v = num(nil, nil, "C_PaperDollInfo.GetArmorEffectiveness", armor, attackerLevel)
	if v and v >= 0 and v <= 1 then return v end
	return Combat.armorReduction(armor, attackerLevel)
end

-- Build the evaluation context from a snapshot and the saved settings.
function Client.buildContext(snapshot)
	local profile = Client.profile()
	local settings = ns.settings
	local encounter = U.copy(profile.encounters[settings.encounter] or profile.encounters.boss)
	local provisional = U.copy(profile.provisional)
	local warnings = {}

	-- Glancing blows from the client for Feral skill (assumed level x 5) vs target Defense.
	if snapshot.level then
		local skill, defense = snapshot.level * 5, encounter.level * 5
		local chance = num(nil, nil, "GetGlancingBlowChance", skill, defense)
		local penalty = num(nil, nil, "GetGlancingBlowPenalty", skill, defense)
		if chance and penalty and chance >= 0 and chance <= 1 and penalty >= 0 and penalty <= 1 then
			encounter.glance = chance
			encounter.glanceMultiplier = 1 - penalty
			encounter.glanceSource = string.format("client (skill %d vs defense %d)", skill, defense)
		else
			encounter.glanceSource = "profile default"
		end
	end

	if snapshot.class and snapshot.class ~= profile.class then
		table.insert(warnings, "character is not a Druid; the Bear profile does not apply")
	end
	if snapshot.formID ~= nil and not snapshot.inBear then
		table.insert(warnings, "not in Bear form; snapshot stats are not Bear stats")
	end

	return {
		snapshot = snapshot,
		encounter = encounter,
		profile = profile,
		settings = {
			dpsShare = settings.dpsShare, maulFraction = profile.maulFraction,
			magicShare = settings.magicShare or 0, magicSchool = settings.magicSchool,
		},
		env = { armorReduction = Client.armorReduction },
		provisional = provisional,
		warnings = warnings,
	}
end

---------------------------------------------------------------------------
-- Async comparison
---------------------------------------------------------------------------
local function linkFromInput(input)
	if input.link then return input.link end
	if input.itemID then
		local ok, _, link = call(nil, nil, "C_Item.GetItemInfo", input.itemID)
		if ok and link then return link end
	end
	return nil
end

-- Compare a loaded item link against the snapshot's equipped gear, synchronously.
-- Returns { candidate, options = { result... }, context } or { candidate, context, error }.
-- A result is "pending" when the candidate or a displaced item is not loaded yet.
function Client.buildReport(link, snapshot)
	snapshot = snapshot or Client.captureSnapshot()
	local ctx = Client.buildContext(snapshot)
	local candidate = Client.readItem(link)
	local options, why = Loadout.resolveOptions(candidate, snapshot.equipped)
	if not options then
		return { candidate = candidate, context = ctx, error = why }
	end
	local results = {}
	for i, option in ipairs(options) do
		local r = Compare.compareOption(ctx, candidate, option)
		for _, w in ipairs(ctx.warnings) do table.insert(r.unsupported, w) end
		if #ctx.warnings > 0 and r.status ~= "pending" and r.status ~= "unavailable" then
			r.status = "partial"
		end
		results[i] = r
	end
	return { candidate = candidate, options = results, context = ctx }
end

-- Snapshot reused across tooltip hovers. Reading all 19 slots is too slow to repeat
-- on every tooltip refresh, so the snapshot is kept until gear, form, talents, buffs,
-- or stats change (events below) or it is SNAPSHOT_MAX_AGE seconds old. A snapshot
-- with equipped items still loading is not kept.
Client.SNAPSHOT_MAX_AGE = 5
Client.snapshotGen = 0
function Client.invalidateSnapshot()
	Client.snapshotCache = nil
end

function Client.cachedSnapshot()
	local now = num(nil, nil, "GetTime")
	local c = Client.snapshotCache
	if c and (now == nil or c.time == nil or now - c.time <= Client.SNAPSHOT_MAX_AGE) then
		return c.snap, c.gen
	end
	local snap = Client.captureSnapshot()
	Client.snapshotGen = Client.snapshotGen + 1
	local complete = true
	for slot in pairs(snap.links) do
		if snap.equipped[slot] == nil then complete = false end
	end
	Client.snapshotCache = complete and { snap = snap, time = now, gen = Client.snapshotGen } or nil
	return snap, Client.snapshotGen
end

-- input = { link = "|Hitem:...|h" } or { itemID = n }
-- onResult(report) is called only for the current request. report =
-- { candidate, options = { result... }, context, error? }
-- Returns the request token.
function Client.compare(input, onResult)
	local token = Client.requests:begin()
	if Client.cancelLoad then Client.cancelLoad() end
	Client.last = { input = input, onResult = onResult }
	ns.log("request %d started", token)

	local function deliver(report)
		if not Client.requests:isCurrent(token) then
			ns.log("request %d superseded; result dropped", token)
			return
		end
		report.token = token
		Client.lastReport = report
		onResult(report)
	end

	local function run(link)
		-- Load the candidate and every equipped item before calculating.
		local links = { link }
		for slot = 1, 19 do
			local ok, l = call(nil, nil, "GetInventoryItemLink", "player", slot)
			if ok and l then links[#links + 1] = l end
		end
		Client.cancelLoad = Client.loadLinks(links, function()
			if not Client.requests:isCurrent(token) then
				ns.log("request %d superseded before calculation", token)
				return
			end
			-- Recheck class, form, and gear immediately before calculating.
			deliver(Client.buildReport(link, Client.captureSnapshot()))
		end)
	end

	local link = linkFromInput(input)
	if link then
		run(link)
	elseif input.itemID and G.Item and G.Item.CreateFromItemID then
		local obj = G.Item:CreateFromItemID(input.itemID)
		Client.cancelLoad = obj:ContinueWithCancelOnItemLoad(function()
			local l = obj:GetItemLink()
			if l then run(l) else deliver({ error = "item " .. input.itemID .. " not found" }) end
		end)
	else
		deliver({ error = "could not resolve item" })
	end
	return token
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local REFRESH_EVENTS = {
	"PLAYER_EQUIPMENT_CHANGED", "UPDATE_SHAPESHIFT_FORM", "ACTIVE_TALENT_GROUP_CHANGED",
	"TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE",
}
-- Events that only invalidate the cached snapshot (unit events: player only).
local SNAPSHOT_EVENTS = {
	UNIT_AURA = true, UNIT_STATS = true, UNIT_MAXHEALTH = true, UNIT_RESISTANCES = true,
	UNIT_ATTACK_POWER = true, COMBAT_RATING_UPDATE = true, PLAYER_LEVEL_UP = true,
}
Client.SNAPSHOT_EVENTS = SNAPSHOT_EVENTS

-- After the compared item is equipped, compare the projection with the new
-- character sheet. Returns the matching result and the fresh snapshot, or nil.
Client.PREDICTION_STATS = { "ap", "armor", "maxHealth", "crit", "dodge", "hit", "expertise", "defense", "weaponDPS" }
function Client.checkPrediction()
	local report = Client.lastReport
	if not (report and report.options and report.candidate and report.candidate.id) then return nil end
	local snap = Client.captureSnapshot()
	for _, r in ipairs(report.options) do
		local slot = r.option.slots[1]
		local now = snap.equipped[slot]
		-- Only a real swap: the compared item was not already the one in that slot.
		local alreadyEquipped = false
		for _, d in ipairs(r.option.displaced) do
			if d.item and d.item.id == report.candidate.id then alreadyEquipped = true end
		end
		if now and now.id == report.candidate.id and r.projected and not alreadyEquipped then
			Client.lastReport = nil -- check each comparison once
			if ns.Commands and ns.Commands.printPrediction then
				ns.Commands.printPrediction(report.candidate, r, snap)
			end
			return r, snap
		end
	end
	return nil
end

local function scheduleRefresh(event)
	if not Client.last or not Client.autoRefresh then return end
	if Client.refreshPending then return end
	Client.refreshPending = true
	local function update()
		if event == "PLAYER_EQUIPMENT_CHANGED" then Client.checkPrediction() end
		if Client.last then
			ns.log("re-running last comparison after %s", event)
			Client.compare(Client.last.input, Client.last.onResult)
		end
	end
	local function rerun()
		Client.refreshPending = false
		-- The prediction check and the refreshed comparison share one window.
		if ns.Commands and ns.Commands.capture then
			ns.Commands.capture("update after " .. event:lower():gsub("_", " "), update)
		else
			update()
		end
	end
	if G.C_Timer and G.C_Timer.After then
		G.C_Timer.After(0.5, rerun) -- let stats settle after the change
	else
		rerun()
	end
end

Client.autoRefresh = true

function Client.onEvent(_, event, arg1)
	if event == "ADDON_LOADED" and arg1 == addonName then
		G.GearHeadDB = ns.applyDefaults(G.GearHeadDB)
		ns.settings = G.GearHeadDB
		ns.debugEnabled = ns.settings.debug and true or false
		ns.log("loaded v%s", ns.VERSION)
	elseif event == "PLAYER_LOGIN" then
		local snap = Client.captureSnapshot()
		ns.log("login snapshot: class=%s form=%s build=%s", tostring(snap.class), tostring(snap.formID), tostring(snap.build))
	elseif SNAPSHOT_EVENTS[event] then
		if not (event:sub(1, 5) == "UNIT_" and arg1 ~= "player") then Client.invalidateSnapshot() end
	else
		for _, e in ipairs(REFRESH_EVENTS) do
			if e == event then
				Client.invalidateSnapshot()
				scheduleRefresh(event)
				break
			end
		end
	end
end

if G.DEFAULT_CHAT_FRAME then
	ns.out = function(msg) G.DEFAULT_CHAT_FRAME:AddMessage(msg) end
end

if G.CreateFrame then
	local frame = G.CreateFrame("Frame")
	Client.frame = frame
	frame:SetScript("OnEvent", Client.onEvent)
	local events = { "ADDON_LOADED", "PLAYER_LOGIN", unpack(REFRESH_EVENTS) }
	for _, e in ipairs(U.sortedKeys(SNAPSHOT_EVENTS)) do events[#events + 1] = e end
	for _, event in ipairs(events) do
		-- Some events may not exist in this client; registering them must not break loading.
		local ok = pcall(frame.RegisterEvent, frame, event)
		if not ok then ns.log("event %s not available", event) end
	end
end

return Client
