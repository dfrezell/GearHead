-- GearHead comparison: evaluate scenarios, compute deltas and the weighted score,
-- classify the verdict, and derive stat weights by perturbation.
-- Pure Lua; the client supplies env.armorReduction from the game API when available.

local _, ns = ...
local U = ns.util
local Combat = ns.Combat
local Loadout = ns.Loadout

local Compare = {}
ns.Compare = Compare

Compare.STATUS_ORDER = { "pending", "unavailable", "partial", "estimated", "complete" }

local function defaultEnv()
	return { armorReduction = Combat.armorReduction }
end

local DPS_INPUTS = { "weaponDPS", "ap", "hit", "crit", "expertise", "haste" }
local SURVIVAL_INPUTS = { "maxHealth", "armor", "dodge" }

local function missingInputs(stats, list)
	local missing = {}
	for _, k in ipairs(list) do
		if stats[k] == nil then missing[#missing + 1] = k end
	end
	return missing
end

-- Talent rank from the snapshot (read from the client) or the profile's assumption.
function Compare.talentRank(snapshot, profile, key)
	local ranks = snapshot.talents
	if ranks and ranks[key] ~= nil then return ranks[key] end
	local t = profile.talents and profile.talents[key]
	return t and t.assumed or 0
end

-- Maul damage multiplier: Savage Fury x Rend and Tear weighted by target bleed uptime.
function Compare.maulMultiplier(snapshot, profile, encounter)
	local sf = Compare.talentRank(snapshot, profile, "savageFury") * (profile.savageFuryPerRank or 0)
	local rt = Compare.talentRank(snapshot, profile, "rendAndTear") * (profile.rendAndTearPerRank or 0)
	return (1 + sf) * (1 + rt * (encounter.bleedUptime or 0))
end

-- Maul crit multiplier: 1 + base crit bonus x (1 + Natural Instinct bonus).
-- 2/2: 1 + 1.0 x 1.2 = 2.2. White swings keep profile.whiteCritMultiplier.
function Compare.maulCritMultiplier(snapshot, profile)
	local rank = Compare.talentRank(snapshot, profile, "naturalInstinct")
	local bonus = (profile.maulCritMultiplier or 2) - 1
	return 1 + bonus * (1 + rank * (profile.naturalInstinctCritBonusPerRank or 0))
end

-- Evaluate one scenario. Returns
-- { dps, swing (detail), survival (seconds), ehp, effectiveIncoming, missing = {dps={}, survival={}} }
function Compare.evaluate(snapshot, encounter, profile, settings, env)
	env = env or defaultEnv()
	settings = settings or {}
	local s = snapshot.stats
	local r = { missing = { dps = missingInputs(s, DPS_INPUTS), survival = missingInputs(s, SURVIVAL_INPUTS) } }

	local targetDR = encounter.targetArmorReduction
	if targetDR == nil then
		targetDR = env.armorReduction(encounter.targetArmor, snapshot.level or encounter.playerLevel or 60)
	end
	if targetDR == nil then table.insert(r.missing.dps, "target armor reduction") end

	if #r.missing.dps == 0 then
		r.swing = Combat.swingDPS({
			weaponDPS = s.weaponDPS, ap = s.ap, haste = s.haste,
			crit = s.crit + (encounter.critAdjustment or 0),
			hit = s.hit, expertise = s.expertise,
			T0 = profile.T0, apPerWeaponDPS = profile.apPerWeaponDPS, flatPaw = profile.flatPaw,
			maulBonus = profile.maulBonus,
			whiteCritMultiplier = profile.whiteCritMultiplier,
			maulCritMultiplier = Compare.maulCritMultiplier(snapshot, profile),
			maulFraction = settings.maulFraction or profile.maulFraction,
			maulMultiplier = Compare.maulMultiplier(snapshot, profile, encounter),
			baseMiss = encounter.baseMiss, targetDodge = encounter.targetDodge, targetParry = encounter.targetParry,
			parryPossible = encounter.position ~= "behind",
			glance = encounter.glance, glanceMultiplier = encounter.glanceMultiplier,
			targetArmorReduction = targetDR,
		})
		-- All-damage multiplier from the character sheet (UnitDamage percent), if known.
		r.dps = r.swing.dps * (snapshot.damageMultiplier or 1)
	end

	if #r.missing.survival == 0 then
		local dr = encounter.incomingArmorReduction or env.armorReduction(s.armor, encounter.level)
		-- Defense sets the attacker's miss chance when known; otherwise the encounter default.
		local incomingMiss = Combat.incomingMiss(s.defense, encounter.level)
		if incomingMiss == nil then incomingMiss = encounter.incomingMiss or 0 end
		r.incomingMiss = incomingMiss
		-- Fight-specific magic damage share (settings) and the matching resistance.
		local magicShare = settings.magicShare or encounter.magicShare or 0
		local school = settings.magicSchool or encounter.magicSchool
		local magicReduction
		if magicShare > 0 and school then
			magicReduction = Combat.resistReduction(s["resist_" .. school], encounter.level)
			r.magicReduction = magicReduction
		end
		local sv, why = Combat.survival({
			maxHealth = s.maxHealth,
			incomingRawDPS = encounter.incomingRawDPS,
			armorReduction = dr,
			avoidance = s.dodge + incomingMiss,
			-- Mob crits and crushing blows from Defense (character sheet); 0 when Defense is unknown.
			critChance = Combat.incomingCrit(s.defense, encounter.level) or 0,
			crushChance = Combat.incomingCrush(s.defense, encounter.level, snapshot.level) or 0,
			magicShare = magicShare,
			magicReduction = magicReduction,
			regen = s.combatRegen, -- unknown regen is left out, not assumed
		})
		if sv then
			r.survival = sv.seconds
			r.ehp = sv.landedHitEHP
			r.effectiveIncoming = sv.effectiveIncoming
			r.incomingArmorReduction = dr
		else
			table.insert(r.missing.survival, why)
		end
	end
	return r
end

local function pctChange(base, cand)
	if base == nil or cand == nil or base <= 0 then return nil end
	return 100 * (cand / base - 1)
end

local function diff(a, b)
	if a == nil or b == nil then return nil end
	return b - a
end

-- Combined score: share x dps% + (1 - share) x survival%.
-- A 100/0 split needs only DPS and a 0/100 split needs only survival.
function Compare.score(dpsPct, survivalPct, share)
	local needDPS, needSurvival = share > 0, share < 1
	if needDPS and dpsPct == nil then return nil end
	if needSurvival and survivalPct == nil then return nil end
	local score = 0
	if needDPS then score = score + share * dpsPct end
	if needSurvival then score = score + (1 - share) * survivalPct end
	return score
end

function Compare.verdict(score)
	if score == nil then return "unknown" end
	if math.abs(score) <= ns.TOLERANCE then return "tie" end
	return score > 0 and "upgrade" or "downgrade"
end

-- Compare two snapshots.
-- args = { base, candidate, encounter, profile, settings = {dpsShare, maulFraction}, env,
--          coverage = { unsupported = {}, provisional = {}, pending = bool, notes = {} } }
function Compare.compare(args)
	local settings = args.settings or {}
	local share = settings.dpsShare or 0.5
	local coverage = args.coverage or {}
	local b = Compare.evaluate(args.base, args.encounter, args.profile, settings, args.env)
	local c = Compare.evaluate(args.candidate, args.encounter, args.profile, settings, args.env)

	local result = {
		base = b,
		cand = c,
		share = share,
		delta = { dps = diff(b.dps, c.dps), survival = diff(b.survival, c.survival), ehp = diff(b.ehp, c.ehp) },
		pct = { dps = pctChange(b.dps, c.dps), survival = pctChange(b.survival, c.survival) },
		unsupported = coverage.unsupported or {},
		provisional = coverage.provisional or {},
		notes = coverage.notes or {},
		pending = coverage.pending or false,
	}
	result.score = Compare.score(result.pct.dps, result.pct.survival, share)
	result.verdict = Compare.verdict(result.score)

	if result.pending then
		result.status = "pending"
		result.verdict = "unknown"
		result.score = nil
	elseif result.score == nil then
		result.status = "unavailable"
	elseif #result.unsupported > 0 then
		result.status = "partial"
	elseif #result.provisional > 0 then
		result.status = "estimated"
	else
		result.status = "complete"
	end
	return result
end

-- Compare a candidate item against one replacement option.
-- ctx = { snapshot, encounter, profile, settings, env, provisional = {} }
function Compare.compareOption(ctx, candidate, option)
	local delta = Loadout.gearDelta(candidate, option.displaced)
	local projected, skipped = Loadout.project(ctx.snapshot, delta.stats, ctx.profile)
	-- Stats the projection could not convert (missing client conversion) are not modeled.
	for _, text in ipairs(skipped) do table.insert(delta.unsupported, text) end
	local notes = {}
	if option.pending then
		notes[#notes + 1] = "equipped item data pending for slot(s) " .. table.concat(option.pendingSlots or {}, ", ")
	end
	-- Set pieces: a swap that changes how many pieces of a set are worn can gain or
	-- lose set bonuses, which are not modeled. A piece-for-piece swap within a set is fine.
	local setChange, setInfo = {}, {}
	local function count(item, sign)
		if item and item.setID then
			setChange[item.setID] = (setChange[item.setID] or 0) + sign
			setInfo[item.setID] = setInfo[item.setID] or item.set
		end
	end
	count(candidate, 1)
	for _, d in ipairs(option.displaced) do count(d.item, -1) end
	for setID, change in pairs(setChange) do
		if change ~= 0 then
			local s = setInfo[setID] or {}
			local name = s.name or ("set " .. setID)
			local now = s.equipped
			local text
			if now and change < 0 then
				text = string.format("%s pieces %d -> %d: set bonuses at that threshold may be lost", name, now, now + change)
			elseif now and change > 0 then
				text = string.format("%s pieces %d -> %d: a new set bonus may activate", name, now, now + change)
			else
				text = string.format("%s piece count changes by %+d: set bonuses may change", name, change)
			end
			table.insert(delta.unsupported, "set bonus: " .. text)
		end
	end

	-- An enchant on the displaced item is lost in the swap (it is counted in the delta).
	for _, d in ipairs(option.displaced) do
		local e = d.item and d.item.enchant
		if e and not candidate.enchant then
			notes[#notes + 1] = string.format("swap loses the %s enchant (%s); re-enchant the new item to keep it",
				Loadout.SLOT_NAMES[d.slot] or tostring(d.slot), e.text or ("enchant " .. tostring(e.id)))
		end
	end
	local result = Compare.compare({
		base = ctx.snapshot,
		candidate = projected,
		encounter = ctx.encounter,
		profile = ctx.profile,
		settings = ctx.settings,
		env = ctx.env,
		coverage = {
			unsupported = delta.unsupported,
			provisional = ctx.provisional or ctx.profile.provisional,
			pending = option.pending or candidate.pending,
			notes = notes,
		},
	})
	result.option = option
	result.gearDelta = delta
	result.projected = projected
	return result
end

-- What each stat of a swap contributes to an option's score. Each stat of the gear
-- delta is projected on its own and scored against the same baseline. Stats interact
-- (hit and expertise caps, crit room, the armor curve), so the single-stat scores need
-- not add up to the total; the remainder is returned as `interaction`.
-- Returns rows { stat, value, dpsPct, survivalPct, score } sorted by |score| (largest
-- first), and interaction. Returns nil when the option has no score.
function Compare.statBreakdown(ctx, result)
	local delta = result.gearDelta and result.gearDelta.stats
	if not delta or result.score == nil or not result.base then return nil end
	local rows, sum = {}, 0
	for _, k in ipairs(U.sortedKeys(delta)) do
		local v = delta[k]
		if v ~= 0 then
			local snap = Loadout.project(ctx.snapshot, { [k] = v }, ctx.profile)
			local r = Compare.evaluate(snap, ctx.encounter, ctx.profile, ctx.settings, ctx.env)
			local row = { stat = k, value = v, dpsPct = pctChange(result.base.dps, r.dps),
				survivalPct = pctChange(result.base.survival, r.survival) }
			row.score = Compare.score(row.dpsPct, row.survivalPct, result.share)
			if row.score then sum = sum + row.score end
			rows[#rows + 1] = row
		end
	end
	table.sort(rows, function(a, b)
		local av, bv = a.score and math.abs(a.score) or -1, b.score and math.abs(b.score) or -1
		if av ~= bv then return av > bv end
		return a.stat < b.stat
	end)
	return rows, result.score - sum
end

-- Stat weights: perturb the equipped loadout by each step and report the change.
Compare.DEFAULT_STEPS = {
	{ label = "+1 weapon DPS", stats = { weaponDPS = 1 } },
	{ label = "+10 Strength", stats = { strength = 10 } },
	{ label = "+10 Agility", stats = { agility = 10 } },
	{ label = "+10 Stamina", stats = { stamina = 10 } },
	{ label = "+1% hit", pct = { hit = 0.01 } },
	{ label = "+1% expertise", pct = { expertise = 0.01 } },
	{ label = "+1% crit", pct = { crit = 0.01 } },
	{ label = "+1% haste", pct = { haste = 0.01 } },
	{ label = "+100 armor", stats = { armor = 100 } },
}

function Compare.statWeights(ctx, steps)
	steps = steps or Compare.DEFAULT_STEPS
	local base = Compare.evaluate(ctx.snapshot, ctx.encounter, ctx.profile, ctx.settings, ctx.env)
	local out = {}
	for _, step in ipairs(steps) do
		local snap = Loadout.project(ctx.snapshot, step.stats or {}, ctx.profile)
		for k, v in pairs(step.pct or {}) do
			if snap.stats[k] ~= nil then snap.stats[k] = snap.stats[k] + v end
		end
		local r = Compare.evaluate(snap, ctx.encounter, ctx.profile, ctx.settings, ctx.env)
		out[#out + 1] = {
			label = step.label,
			dps = diff(base.dps, r.dps),
			survival = diff(base.survival, r.survival),
			survivalPct = pctChange(base.survival, r.survival),
			dpsPct = pctChange(base.dps, r.dps),
		}
	end
	return out, base
end

return Compare
