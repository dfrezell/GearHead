-- GearHead combat math: attack outcomes, swing damage, mitigation, survival.
-- Pure functions over plain Lua values (see docs/feral-bear-dps.md).
-- Probabilities are fractions: one percentage point is 0.01.

local _, ns = ...
local U = ns.util
local clamp = U.clamp

local Combat = {}
ns.Combat = Combat

-- average raw paw hit ~= T0 x (weapon DPS + AP / apPerWeaponDPS) + flat paw damage
function Combat.rawPawHit(weaponDPS, ap, T0, apPerWeaponDPS, flat)
	return T0 * (weaponDPS + ap / apPerWeaponDPS) + (flat or 0)
end

-- swings per second = (1 + melee haste) / T0
function Combat.swingsPerSecond(haste, T0)
	return (1 + haste) / T0
end

-- Build the frontal melee attack table for one attempt. Block is omitted.
-- p = {
--   baseMiss, hit,                      -- miss = max(0, baseMiss - hit)
--   targetDodge, targetParry, expertise, -- dodge/parry = max(0, target - expertise)
--   dodgePossible, parryPossible,        -- default true (front of target)
--   glance, glanceMultiplier,            -- g and G (damage multiplier on a glance)
--   crit,                                -- adjusted crit chance before the roll
-- }
-- Returns a table whose outcome probabilities are all in [0, 1] and sum to 1:
--   miss, dodge, parry, glance, crit (white), normal
-- plus landed (L), usableHit, and usableExpertise (dodge, parry) diagnostics.
function Combat.attackTable(p)
	local hit = p.hit or 0
	local expertise = p.expertise or 0
	local dodgePossible = p.dodgePossible ~= false
	local parryPossible = p.parryPossible ~= false

	local miss = math.max(0, p.baseMiss - hit)
	local dodge = dodgePossible and math.max(0, p.targetDodge - expertise) or 0
	local parry = parryPossible and math.max(0, p.targetParry - expertise) or 0

	-- Keep the table valid even with extreme avoidance inputs.
	miss = clamp(miss, 0, 1)
	dodge = clamp(dodge, 0, 1 - miss)
	parry = clamp(parry, 0, 1 - miss - dodge)
	local landed = 1 - miss - dodge - parry

	local glance = clamp(p.glance or 0, 0, landed)
	local whiteCrit = clamp(p.crit or 0, 0, landed - glance)
	local normal = landed - glance - whiteCrit

	return {
		miss = miss,
		dodge = dodge,
		parry = parry,
		glance = glance,
		crit = whiteCrit,
		normal = normal,
		landed = landed,
		glanceMultiplier = p.glanceMultiplier or 1,
		-- The separate crit roll for special attacks (Maul) is not capped by the white table.
		specialCrit = clamp(p.crit or 0, 0, 1),
		usableHit = math.min(hit, p.baseMiss),
		usableExpertiseDodge = dodgePossible and math.min(expertise, p.targetDodge) or 0,
		usableExpertiseParry = parryPossible and math.min(expertise, p.targetParry) or 0,
	}
end

-- Sum of the white outcome probabilities (should be 1).
function Combat.tableSum(t)
	return t.miss + t.dodge + t.parry + t.glance + t.crit + t.normal
end

-- white outcome factor = L - g x (1 - G) + white crit per attempt x (K - 1)
function Combat.whiteFactor(t, K)
	return t.landed - t.glance * (1 - t.glanceMultiplier) + t.crit * (K - 1)
end

-- Maul outcome factor = L x [1 + crit chance on eligible hits x (K - 1)]
function Combat.maulFactor(t, K)
	return t.landed * (1 + t.specialCrit * (K - 1))
end

-- Fallback physical armor reduction when the client API is unavailable.
-- Classic-style formula, capped at 75%. Provisional for Forever.
function Combat.armorReduction(armor, attackerLevel)
	if armor == nil or attackerLevel == nil then return nil end
	if armor <= 0 then return 0 end
	local dr = armor / (armor + 400 + 85 * attackerLevel)
	return clamp(dr, 0, 0.75)
end

-- Chance for an attacker to miss the player, from the Forever character sheet:
-- 5% - (attacker weapon skill - Defense) x 0.04%, attacker skill = 5 x level.
Combat.BASE_ENEMY_MISS = 0.05
Combat.PER_DEFENSE = 0.0004
function Combat.incomingMiss(defense, attackerLevel)
	if defense == nil or attackerLevel == nil then return nil end
	return clamp(Combat.BASE_ENEMY_MISS - (attackerLevel * 5 - defense) * Combat.PER_DEFENSE, 0, 1)
end

-- Chance for an attacker to crit the player (Forever character sheet):
-- 5% + (attacker weapon skill - Defense) x 0.04%. Crits deal 2x.
Combat.BASE_ENEMY_CRIT = 0.05
function Combat.incomingCrit(defense, attackerLevel)
	if defense == nil or attackerLevel == nil then return nil end
	return clamp(Combat.BASE_ENEMY_CRIT + (attackerLevel * 5 - defense) * Combat.PER_DEFENSE, 0, 1)
end

-- Crushing blows (1.5x) from the character sheet: with skill gap d = 5 x attacker level
-- - min(Defense, 5 x player level), chance = 2% x d - 15% when d >= 15, else 0.
-- Defense above 5 x player level does not reduce it (15% against a +3 boss at 60).
function Combat.incomingCrush(defense, attackerLevel, playerLevel)
	if defense == nil or attackerLevel == nil or playerLevel == nil then return nil end
	local d = attackerLevel * 5 - math.min(defense, playerLevel * 5)
	if d < 15 then return 0 end
	return clamp(0.02 * d - 0.15, 0, 1)
end

-- Swing DPS for white swings plus Maul replacing a fixed fraction of swings.
-- s = {
--   weaponDPS, ap, haste, crit, hit, expertise,  -- character inputs
--   T0, apPerWeaponDPS, flatPaw, maulBonus,      -- profile rules
--   whiteCritMultiplier, maulCritMultiplier,
--   maulFraction, maulMultiplier (default 1),
--   baseMiss, targetDodge, targetParry, glance, glanceMultiplier, -- encounter
--   targetArmorReduction,
-- }
function Combat.swingDPS(s)
	local t = Combat.attackTable({
		baseMiss = s.baseMiss,
		hit = s.hit,
		targetDodge = s.targetDodge,
		targetParry = s.targetParry,
		expertise = s.expertise,
		parryPossible = s.parryPossible,
		dodgePossible = s.dodgePossible,
		glance = s.glance,
		glanceMultiplier = s.glanceMultiplier,
		crit = s.crit,
	})
	local paw = Combat.rawPawHit(s.weaponDPS, s.ap, s.T0, s.apPerWeaponDPS, s.flatPaw)
	local mitigation = 1 - (s.targetArmorReduction or 0)
	local wf = Combat.whiteFactor(t, s.whiteCritMultiplier)
	local mf = Combat.maulFactor(t, s.maulCritMultiplier)
	local white = paw * mitigation * wf
	-- maulMultiplier carries talent effects such as Savage Fury and Rend and Tear.
	local maul = (paw + s.maulBonus) * (s.maulMultiplier or 1) * mitigation * mf
	local sps = Combat.swingsPerSecond(s.haste or 0, s.T0)
	local f = s.maulFraction
	local dps = sps * ((1 - f) * white + f * maul)
	return {
		dps = dps,
		pawHit = paw,
		expectedWhite = white,
		expectedMaul = maul,
		swingsPerSecond = sps,
		whiteFactor = wf,
		maulFactor = mf,
		whiteDPS = sps * (1 - f) * white,
		maulDPS = sps * f * maul,
		table = t,
	}
end

-- Average magic damage reduction from resistance (classic-era rule):
-- 0.75 x resistance / (5 x attacker level), capped at 75%.
function Combat.resistReduction(resistance, attackerLevel)
	if resistance == nil or attackerLevel == nil then return nil end
	return clamp(0.75 * resistance / (5 * attackerLevel), 0, 0.75)
end

-- Steady-pressure survival estimate with no external healing.
-- v = { maxHealth, incomingRawDPS, armorReduction, avoidance,
--       critChance, crushChance (incoming, default 0),
--       magicShare (default 0), magicReduction (default 0), regen (health/s, default 0) }
-- The physical share is reduced by armor and avoidance; the magic share only by
-- resistance. In-combat regeneration offsets incoming damage.
-- Returns nil plus a reason when an input is missing or the estimate is undefined.
function Combat.survival(v)
	if v.maxHealth == nil then return nil, "max health unavailable" end
	if v.incomingRawDPS == nil then return nil, "incoming DPS unavailable" end
	if v.armorReduction == nil then return nil, "armor reduction unavailable" end
	if v.avoidance == nil then return nil, "avoidance unavailable" end
	local avoid = clamp(v.avoidance, 0, 1)
	local m = clamp(v.magicShare or 0, 0, 1)
	if m > 0 and v.magicReduction == nil then return nil, "resistance unavailable" end
	-- One-roll table for attacks against the player: miss/dodge, then crits (x2) and
	-- crushing blows (x1.5) take room from normal hits.
	local crit = clamp(v.critChance or 0, 0, 1 - avoid)
	local crush = clamp(v.crushChance or 0, 0, 1 - avoid - crit)
	local landedFactor = (1 - avoid) + crit * 1 + crush * 0.5
	local physical = (1 - m) * (1 - v.armorReduction) * landedFactor
	local magic = m * (1 - (v.magicReduction or 0))
	local effective = v.incomingRawDPS * (physical + magic)
	local net = effective - (v.regen or 0)
	if net <= 0 then return nil, "regeneration matches incoming damage (no time limit)" end
	return {
		seconds = v.maxHealth / net,
		effectiveIncoming = effective,
		netIncoming = net,
		landedHitEHP = (v.armorReduction < 1) and (v.maxHealth / (1 - v.armorReduction)) or nil,
	}
end

return Combat
