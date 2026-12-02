-- GearHead loadout projection: item stat normalization, slot resolution, gear deltas,
-- and projection of the delta onto the equipped (effective) character snapshot.
-- Pure Lua. Item tables are produced by the client adapter or by fixtures.
--
-- item = {
--   link, name, equipLoc,        -- equipLoc is GetItemInfoInstant's INVTYPE_* value
--   stats = { canonical = n },   -- see Loadout.STAT_KEYS
--   unsupported = { "text" },    -- detected effects the model does not handle
--   ignored = { "text" },        -- detected stats with no effect in this model
-- }
-- equipped = { [slotID] = item | false }  -- false = known empty, nil = unknown/pending

local _, ns = ...
local U = ns.util

local Loadout = {}
ns.Loadout = Loadout

---------------------------------------------------------------------------
-- Stat keys returned by C_Item.GetItemStats
---------------------------------------------------------------------------
local SUPPORTED, NONE, UNSUPPORTED = "supported", "none", "unsupported"
Loadout.SUPPORTED, Loadout.NONE, Loadout.UNSUPPORTED = SUPPORTED, NONE, UNSUPPORTED

-- Ratings that may appear under both a generic and a melee key on one item.
-- Take the largest value rather than summing.
local SHARED = { hitRating = true, critRating = true, hasteRating = true }

local K = {}
local function key(raw, canonical, kind)
	K[raw] = { stat = canonical, kind = kind }
end

-- Supported inputs
key("ITEM_MOD_STRENGTH_SHORT", "strength", SUPPORTED)
key("ITEM_MOD_AGILITY_SHORT", "agility", SUPPORTED)
key("ITEM_MOD_STAMINA_SHORT", "stamina", SUPPORTED)
key("RESISTANCE0_NAME", "armor", SUPPORTED)
-- Bonus armor if the client ever reports it as a separate stat (not seen in Forever so far).
key("ITEM_MOD_EXTRA_ARMOR_SHORT", "bonusArmor", SUPPORTED)
key("ITEM_MOD_HEALTH_SHORT", "health", SUPPORTED)
key("ITEM_MOD_ATTACK_POWER_SHORT", "ap", SUPPORTED)
key("ITEM_MOD_MELEE_ATTACK_POWER_SHORT", "ap", SUPPORTED)
key("ITEM_MOD_FERAL_ATTACK_POWER_SHORT", "feralAP", SUPPORTED)
key("ITEM_MOD_HIT_RATING_SHORT", "hitRating", SUPPORTED)
key("ITEM_MOD_HIT_MELEE_RATING_SHORT", "hitRating", SUPPORTED)
key("ITEM_MOD_CRIT_RATING_SHORT", "critRating", SUPPORTED)
key("ITEM_MOD_CRIT_MELEE_RATING_SHORT", "critRating", SUPPORTED)
key("ITEM_MOD_HASTE_RATING_SHORT", "hasteRating", SUPPORTED)
key("ITEM_MOD_HASTE_MELEE_RATING_SHORT", "hasteRating", SUPPORTED)
key("ITEM_MOD_EXPERTISE_RATING_SHORT", "expertiseRating", SUPPORTED)
key("ITEM_MOD_DAMAGE_PER_SECOND_SHORT", "weaponDPS", SUPPORTED)
-- Health per 5 s; assumed to work in combat like the item text says ("Restores X health per 5 sec").
key("ITEM_MOD_HEALTH_REGEN_SHORT", "hp5", SUPPORTED)

-- Resistances: they matter only when the encounter has a magic share (/gearhead magic).
Loadout.SCHOOLS = { "holy", "fire", "nature", "frost", "shadow", "arcane" } -- resistance index 1..6
for i, school in ipairs(Loadout.SCHOOLS) do
	key("RESISTANCE" .. i .. "_NAME", "resist_" .. school, SUPPORTED)
	key("ITEM_MOD_" .. school:upper() .. "_RESISTANCE_SHORT", "resist_" .. school, SUPPORTED)
end

-- Known stats with no effect in the first Bear model. Spirit regenerates health
-- only out of combat; Intellect adds mana and spell crit, which no modeled Bear
-- event uses (Thorns cannot crit: 0 of 480 in the UBRS log).
for _, raw in ipairs({
	"ITEM_MOD_INTELLECT_SHORT", "ITEM_MOD_SPIRIT_SHORT", "ITEM_MOD_MANA_SHORT",
	"ITEM_MOD_MANA_REGENERATION_SHORT", "ITEM_MOD_POWER_REGEN0_SHORT",
	"ITEM_MOD_SPELL_POWER_SHORT", "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_HEALING_DONE_SHORT",
	"ITEM_MOD_HEALING_DONE_SHORT", "ITEM_MOD_SPELL_PENETRATION_SHORT", "ITEM_MOD_SPELL_PENETRATION_RATING_SHORT",
	"ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT", "ITEM_MOD_FIRE_DAMAGE_DONE_SHORT", "ITEM_MOD_FROST_DAMAGE_DONE_SHORT",
	"ITEM_MOD_HOLY_DAMAGE_DONE_SHORT", "ITEM_MOD_NATURE_DAMAGE_DONE_SHORT", "ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT",
	"ITEM_MOD_HIT_SPELL_RATING_SHORT", "ITEM_MOD_CRIT_SPELL_RATING_SHORT", "ITEM_MOD_HASTE_SPELL_RATING_SHORT",
	"ITEM_MOD_HIT_RANGED_RATING_SHORT", "ITEM_MOD_CRIT_RANGED_RATING_SHORT", "ITEM_MOD_HASTE_RANGED_RATING_SHORT",
	"ITEM_MOD_RANGED_ATTACK_POWER_SHORT", "ITEM_MOD_PARRY_RATING_SHORT", "ITEM_MOD_BLOCK_RATING_SHORT",
	"ITEM_MOD_BLOCK_VALUE_SHORT",
	"EMPTY_SOCKET_RED", "EMPTY_SOCKET_YELLOW", "EMPTY_SOCKET_BLUE", "EMPTY_SOCKET_META", "EMPTY_SOCKET_PRISMATIC",
}) do
	key(raw, raw, NONE)
end

-- Supported when the client provides the rating conversion (see Loadout.project)
key("ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", "defenseRating", SUPPORTED)
key("ITEM_MOD_DODGE_RATING_SHORT", "dodgeRating", SUPPORTED)

-- Known stats the model does not handle yet (the result becomes partial)
key("ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT", "armorPenRating", UNSUPPORTED)

Loadout.STAT_KEYS = K

-- Display names for canonical stats (tooltip breakdown and reports).
Loadout.STAT_LABELS = {
	strength = "Strength", agility = "Agility", stamina = "Stamina",
	armor = "Armor", bonusArmor = "Bonus armor", enchantArmor = "Armor (enchant)", enchantArmorFlat = "Armor (flat enchant)",
	health = "Health", hp5 = "Health per 5 sec",
	ap = "Attack Power", feralAP = "Feral Attack Power", weaponDPS = "Weapon DPS",
	hitRating = "Hit rating", critRating = "Crit rating", hasteRating = "Haste rating", expertiseRating = "Expertise rating",
	hitPct = "Hit %", critPct = "Crit %", expertisePct = "Expertise %", dodgePct = "Dodge %",
	defenseRating = "Defense rating", dodgeRating = "Dodge rating",
}
for _, school in ipairs(Loadout.SCHOOLS) do
	Loadout.STAT_LABELS["resist_" .. school] = school:sub(1, 1):upper() .. school:sub(2) .. " resistance"
end

function Loadout.statLabel(stat)
	return Loadout.STAT_LABELS[stat] or tostring(stat)
end

---------------------------------------------------------------------------
-- Permanent enchant text (tooltip line type ItemEnchantmentPermanent).
-- English patterns; text the patterns cannot read is reported as not modeled.
---------------------------------------------------------------------------
-- Stat names in enchant text. Both orders are read: "+40 Armor" and Forever's
-- "Enchanted: Stamina +5 and Armor +40". Longer names come first so "Attack Power"
-- is not read as something shorter.
local ENCHANT_STATS = {
	{ "Critical Strike Rating", "critRating" },
	{ "Expertise Rating", "expertiseRating" },
	{ "Haste Rating", "hasteRating" },
	{ "Hit Rating", "hitRating" },
	{ "Attack Power", "ap" },
	{ "Armor", "enchantArmor" },
	{ "Stamina", "stamina" },
	{ "Strength", "strength" },
	{ "Agility", "agility" },
	{ "Health", "health" },
	{ "Defense", "defenseRating" },
	{ "Dodge", "dodgePct" }, -- "+1% Dodge" / "Dodge +1%"
}
local ENCHANT_IGNORED = { "Intellect", "Spirit", "Mana", "Spell Power", "Healing", "Resistance" }

-- Returns stats (canonical -> n), ignored (list), unparsed (text or nil).
function Loadout.parseEnchant(text)
	local stats, ignored = {}, {}
	if type(text) ~= "string" then return stats, ignored, nil end
	local matched = false
	local rest = text
	local function take(pattern)
		local total = 0
		rest = rest:gsub(pattern, function(n) total = total + tonumber(n); return " " end)
		return total
	end
	local all = take("%+(%d+) [Aa]ll [Ss]tats") + take("[Aa]ll [Ss]tats %+(%d+)")
	if all > 0 then
		for _, k in ipairs({ "strength", "agility", "stamina" }) do stats[k] = (stats[k] or 0) + all end
		matched = true
	end
	for _, p in ipairs(ENCHANT_STATS) do
		-- Consume each match so a value is never counted for two stats.
		local n = take("%+(%d+)%%? " .. p[1]) + take(p[1] .. " %+(%d+)%%?")
		if p[2] == "dodgePct" then n = n + take("%+(%d+)%% [Cc]hance to [Dd]odge") end
		if n > 0 then
			stats[p[2]] = (stats[p[2]] or 0) + n
			matched = true
		end
	end
	for _, word in ipairs(ENCHANT_IGNORED) do
		if text:find(word, 1, true) then ignored[#ignored + 1] = text; matched = true; break end
	end
	return stats, ignored, (not matched) and text or nil
end

-- Normalize a raw GetItemStats table.
-- Returns stats (canonical -> number), unsupported (list), ignored (list).
function Loadout.normalizeStats(raw)
	local stats, unsupported, ignored = {}, {}, {}
	if type(raw) ~= "table" then return stats, unsupported, ignored end
	for _, rawKey in ipairs(U.sortedKeys(raw)) do
		local value = raw[rawKey]
		-- Prefer the _SHORT key when the API returns both spellings.
		local shortKey = (type(rawKey) == "string" and not rawKey:find("_SHORT$")) and (rawKey .. "_SHORT") or nil
		if type(value) == "number" and not (shortKey and raw[shortKey] ~= nil) then
			local info = K[rawKey] or (shortKey and K[shortKey])
			if not info then
				unsupported[#unsupported + 1] = string.format("%s %s", tostring(rawKey), tostring(value))
			elseif info.kind == SUPPORTED then
				if SHARED[info.stat] then
					stats[info.stat] = math.max(stats[info.stat] or 0, value)
				else
					stats[info.stat] = (stats[info.stat] or 0) + value
				end
			elseif info.kind == NONE then
				ignored[#ignored + 1] = string.format("%s %s", rawKey, tostring(value))
			else
				unsupported[#unsupported + 1] = string.format("%s %s", rawKey, tostring(value))
			end
		end
	end
	return stats, unsupported, ignored
end

---------------------------------------------------------------------------
-- "Equip:" lines that are plain stats. Forever items express hit, crit, dodge,
-- and expertise as percentage lines rather than ratings. `rawKey` is the
-- GetItemStats key that would already carry the same stat; if the item has it,
-- the line is treated as covered and not added again.
---------------------------------------------------------------------------
local EQUIP_PATTERNS = {
	{ "chance to hit by ([%d%.]+)%%", "hitPct", "ITEM_MOD_HIT_RATING_SHORT" },
	{ "chance to get a critical strike by ([%d%.]+)%%", "critPct", "ITEM_MOD_CRIT_RATING_SHORT" },
	{ "chance to [Dd]odge an attack by ([%d%.]+)%%", "dodgePct", "ITEM_MOD_DODGE_RATING_SHORT" },
	-- Forever's expertise: "Reduces chance to be Dodged or Parried by 2.0%."
	{ "chance to be [Dd]odged or [Pp]arried by ([%d%.]+)%%", "expertisePct", "ITEM_MOD_EXPERTISE_RATING_SHORT" },
	{ "Increased Defense %+(%d+)", "defenseRating", "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT" },
	{ "(%d+) Attack Power in Cat, Bear", "feralAP", "ITEM_MOD_FERAL_ATTACK_POWER_SHORT" },
	{ "^Equip: %+(%d+) Attack Power%.?$", "ap", "ITEM_MOD_ATTACK_POWER_SHORT" },
}

-- Returns stats (canonical -> n) or nil when the line is not a plain stat.
-- covered = true when GetItemStats already reports the same stat.
function Loadout.parseEquip(text, raw)
	if type(text) ~= "string" or not text:find("^Equip:") then return nil end
	for _, p in ipairs(EQUIP_PATTERNS) do
		local n = tonumber(text:match(p[1]))
		if n then
			if type(raw) == "table" and raw[p[3]] ~= nil then return nil, true end
			return { [p[2]] = n }
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Slots
---------------------------------------------------------------------------
Loadout.SLOT_NAMES = {
	[1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest", [6] = "Waist",
	[7] = "Legs", [8] = "Feet", [9] = "Wrist", [10] = "Hands", [11] = "Finger 1", [12] = "Finger 2",
	[13] = "Trinket 1", [14] = "Trinket 2", [15] = "Back", [16] = "Main hand", [17] = "Off hand",
	[18] = "Ranged/Relic", [19] = "Tabard",
}

local SINGLE = {
	INVTYPE_HEAD = 1, INVTYPE_NECK = 2, INVTYPE_SHOULDER = 3, INVTYPE_BODY = 4,
	INVTYPE_CHEST = 5, INVTYPE_ROBE = 5, INVTYPE_WAIST = 6, INVTYPE_LEGS = 7,
	INVTYPE_FEET = 8, INVTYPE_WRIST = 9, INVTYPE_HAND = 10, INVTYPE_CLOAK = 15,
	INVTYPE_RANGED = 18, INVTYPE_RANGEDRIGHT = 18, INVTYPE_THROWN = 18, INVTYPE_RELIC = 18,
	INVTYPE_TABARD = 19,
	INVTYPE_WEAPON = 16, INVTYPE_WEAPONMAINHAND = 16,
}
local PAIRED = {
	INVTYPE_FINGER = { 11, 12 },
	INVTYPE_TRINKET = { 13, 14 },
}
local OFFHAND = { INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }

local function isTwoHand(item)
	return type(item) == "table" and item.equipLoc == "INVTYPE_2HWEAPON"
end

local function makeOption(slots, equipped, label)
	local option = { slots = slots, displaced = {}, label = label }
	for _, slot in ipairs(slots) do
		local item = equipped[slot]
		if item == nil then
			option.pending = true
			option.pendingSlots = option.pendingSlots or {}
			table.insert(option.pendingSlots, slot)
		elseif item then
			table.insert(option.displaced, { slot = slot, item = item })
		end
	end
	return option
end

-- Returns a list of replacement options, or nil plus a reason.
-- Each option = { slots, displaced = { {slot, item} }, label, pending? }
function Loadout.resolveOptions(candidate, equipped)
	local loc = candidate and candidate.equipLoc
	if not loc or loc == "" then return nil, "item is not equippable" end

	if PAIRED[loc] then
		local a, b = PAIRED[loc][1], PAIRED[loc][2]
		if equipped[a] == false then return { makeOption({ a }, equipped, Loadout.SLOT_NAMES[a]) } end
		if equipped[b] == false then return { makeOption({ b }, equipped, Loadout.SLOT_NAMES[b]) } end
		return {
			makeOption({ a }, equipped, "replace " .. Loadout.SLOT_NAMES[a]),
			makeOption({ b }, equipped, "replace " .. Loadout.SLOT_NAMES[b]),
		}
	end

	if loc == "INVTYPE_2HWEAPON" then
		-- A two-hander displaces both hands as one atomic swap.
		return { makeOption({ 16, 17 }, equipped, "Main hand + Off hand") }
	end

	if OFFHAND[loc] then
		if isTwoHand(equipped[16]) then
			-- Grip change: the off-hand also removes the equipped two-hander.
			return { makeOption({ 17, 16 }, equipped, "Off hand (removes two-hander)") }
		end
		return { makeOption({ 17 }, equipped, Loadout.SLOT_NAMES[17]) }
	end

	local slot = SINGLE[loc]
	if slot then
		return { makeOption({ slot }, equipped, Loadout.SLOT_NAMES[slot]) }
	end
	return nil, "unsupported equip location " .. tostring(loc)
end

---------------------------------------------------------------------------
-- Gear delta and projection
---------------------------------------------------------------------------

-- delta = candidate stats - sum of displaced stats.
-- Returns { stats = {canonical = n}, unsupported = {text}, ignored = {text} }.
function Loadout.gearDelta(candidate, displaced)
	local delta = { stats = {}, unsupported = {}, ignored = {} }
	local function add(item, sign, tag)
		for stat, value in pairs(item.stats or {}) do
			delta.stats[stat] = (delta.stats[stat] or 0) + sign * value
		end
		for _, text in ipairs(item.unsupported or {}) do
			table.insert(delta.unsupported, tag .. text)
		end
		for _, text in ipairs(item.ignored or {}) do
			table.insert(delta.ignored, tag .. text)
		end
	end
	if candidate then add(candidate, 1, "+ ") end
	for _, entry in ipairs(displaced or {}) do
		add(entry.item or entry, -1, "- ")
	end
	return delta
end

local function conv(snapshot, profile)
	local c = {}
	for k, v in pairs(profile.conversions) do c[k] = v end
	for k, v in pairs(snapshot.conversions or {}) do c[k] = v end
	return c
end

-- Add d to stats[k] only when the baseline is known; nil stays nil (never zero).
local function bump(stats, k, d)
	if d == 0 then return end
	if stats[k] ~= nil then stats[k] = stats[k] + d end
end

-- Project a gear delta onto an effective-stat snapshot.
-- snapshot.stats fields: strength, agility, stamina, armor, ap, weaponDPS,
--   hit, crit, expertise, haste (fractions), maxHealth, dodge (fraction).
-- Returns a new snapshot (the input is not modified) and a list of stat changes
-- that could not be converted, which the caller reports as not modeled.
function Loadout.project(snapshot, deltaStats, profile)
	local out = U.copy(snapshot)
	local s = out.stats
	local c = conv(snapshot, profile)
	local d = function(k) return deltaStats[k] or 0 end
	local skipped = {}

	-- Defense rating -> Defense skill. Above 5 x level, each point adds dodge and
	-- Thick Hide base armor (already multiplied by the form in defenseArmorPerPoint).
	local defRating = d("defenseRating")
	if defRating ~= 0 then
		if c.defenseRatingPerPoint and s.defense ~= nil then
			local threshold = 5 * (snapshot.level or 60)
			local old = s.defense
			local new = old + defRating / c.defenseRatingPerPoint
			local above = math.max(0, new - threshold) - math.max(0, old - threshold)
			s.defense = new
			bump(s, "dodge", above * c.dodgePerDefense)
			bump(s, "armor", above * c.defenseArmorPerPoint)
		else
			skipped[#skipped + 1] = string.format("%+g defense rating (Defense or its rating conversion unavailable)", defRating)
		end
	end
	local dodgeRating = d("dodgeRating")
	if dodgeRating ~= 0 then
		if c.dodgeRatingPerPct then
			bump(s, "dodge", dodgeRating / c.dodgeRatingPerPct / 100)
		else
			skipped[#skipped + 1] = string.format("%+g dodge rating (rating conversion unavailable)", dodgeRating)
		end
	end

	local str, agi, sta = d("strength"), d("agility"), d("stamina")
	local staEff = sta * c.staminaMultiplier

	bump(s, "strength", str)
	bump(s, "agility", agi)
	bump(s, "stamina", staEff)
	bump(s, "ap", (str * c.strengthToAP + agi * (c.agilityToAP or 0) + d("ap") + d("feralAP")) * c.apMultiplier)
	bump(s, "crit", agi / c.agilityPerCritPct / 100 + d("critRating") / c.critRatingPerPct / 100)
	bump(s, "dodge", agi / c.agilityPerDodgePct / 100)
	-- Base item armor and armor enchants take the form multiplier; green bonus armor does not.
	bump(s, "armor", agi * c.agilityToArmor + d("armor") * c.itemArmorMultiplier
		+ d("enchantArmor") * (c.enchantArmorMultiplier or c.itemArmorMultiplier) + d("enchantArmorFlat") + d("bonusArmor"))
	bump(s, "dodge", d("dodgePct") / 100)
	-- Percentage stats from "Equip:" lines.
	bump(s, "hit", d("hitPct") / 100)
	bump(s, "crit", d("critPct") / 100)
	bump(s, "expertise", d("expertisePct") / 100)
	bump(s, "maxHealth", staEff * c.staminaToHealth + d("health"))
	bump(s, "hit", d("hitRating") / c.hitRatingPerPct / 100)
	bump(s, "haste", d("hasteRating") / c.hasteRatingPerPct / 100)
	bump(s, "expertise", d("expertiseRating") / c.expertiseRatingPerPct / 100)
	bump(s, "weaponDPS", d("weaponDPS"))

	-- Stats that need a known baseline: an unknown baseline means the change is not modeled.
	local function known(stat, deltaValue, text)
		if deltaValue == 0 then return end
		if s[stat] == nil then
			skipped[#skipped + 1] = string.format("%+g %s (current value unavailable)", deltaValue, text)
		else
			s[stat] = s[stat] + deltaValue
		end
	end
	known("combatRegen", d("hp5") / 5, "health per second from HP5")
	for _, school in ipairs(Loadout.SCHOOLS) do
		known("resist_" .. school, d("resist_" .. school), school .. " resistance")
	end
	return out, skipped
end

return Loadout
