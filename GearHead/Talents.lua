-- GearHead talent contributions: what each talent point adds to modeled DPS and survival.
-- Pure Lua. A talent's effect is undone (or applied) on a copy of the snapshot, the
-- scenario is re-evaluated, and the difference is the talent's contribution.
-- Talent effects live in profile.talents[key].effect (see Profiles/FeralBear.lua).

local _, ns = ...
local U, Compare = ns.util, ns.Compare

local Talents = {}
ns.Talents = Talents

local function inBearForm(snapshot, profile)
	if snapshot.formID == nil then return true end -- fixtures and unknown form: assume Bear
	return profile.bearForms[snapshot.formID] == true
end

-- Copy of snapshot with talent `key` at newRank. Stats already on the sheet (crit, hit,
-- dodge, AP, armor, Stamina/health, damage multiplier) are adjusted by the rank
-- difference; ranks the combat model reads (Savage Fury, Rend and Tear, Natural
-- Instinct) take effect through snapshot.talents.
function Talents.withRank(snapshot, profile, key, newRank)
	local t = profile.talents[key]
	local cur = Compare.talentRank(snapshot, profile, key)
	local out = U.copy(snapshot)
	out.talents = out.talents or {}
	out.talents[key] = newRank
	out.conversions = out.conversions or {}
	local d = newRank - cur
	if d == 0 or not t then return out end
	local s, e = out.stats, t.effect or {}
	local lvl = out.level or 60
	local bear = inBearForm(out, profile)
	local function add(stat, v) if s[stat] ~= nil then s[stat] = s[stat] + v end end

	-- Form-only talents (Sharpened Claws, Leader of the Pack, Predatory Strikes, Heart of
	-- the Wild's Stamina, Thick Hide) do nothing outside Bear forms.
	if e.crit and (bear or key == "naturesMajesty") then add("crit", d * e.crit) end
	if e.hit then add("hit", d * e.hit) end
	if e.dodge then add("dodge", d * e.dodge) end
	if e.apPerLevel and bear then add("ap", d * e.apPerLevel * lvl) end
	if e.damage then
		local base = out.damageMultiplier or (1 + cur * e.damage)
		out.damageMultiplier = base * (1 + newRank * e.damage) / (1 + cur * e.damage)
	end
	if e.stamina and bear and s.stamina then
		local f = (1 + newRank * e.stamina) / (1 + cur * e.stamina)
		local dSta = s.stamina * (f - 1)
		s.stamina = s.stamina + dSta
		local perSta = out.conversions.staminaToHealth or profile.conversions.staminaToHealth
		add("maxHealth", dSta * perSta)
		out.conversions.staminaMultiplier = 1 + newRank * e.stamina
	end
	if e.armor and (out.formID == nil or (profile.thickHideForms and profile.thickHideForms[out.formID])) then
		local formMult = out.conversions.itemArmorMultiplier or 1
		local defExcess = s.defense and math.max(0, s.defense - 5 * lvl) or 0
		add("armor", d * (profile.thickHideArmorPerLevelPerRank * lvl + profile.thickHideDefenseArmorPerRank * defExcess) * formMult)
		out.conversions.defenseArmorPerPoint = newRank * profile.thickHideDefenseArmorPerRank * formMult
	end
	return out
end

local function pct(from, to)
	if from == nil or to == nil or from <= 0 then return nil end
	return 100 * (to / from - 1)
end

-- Contribution of every modeled talent. For a talent with ranks, `dps`, `survival`, and
-- `score` are what its current ranks add (vs the same snapshot without it), and
-- `perPoint` = score / rank. For a talent below max rank, `next*` is what one more
-- point would add. Rows are sorted by value per point (then next point).
function Talents.contributions(ctx)
	local snap, enc, prof, set, env = ctx.snapshot, ctx.encounter, ctx.profile, ctx.settings, ctx.env
	local share = (set and set.dpsShare) or 0.5
	local base = Compare.evaluate(snap, enc, prof, set, env)
	local rows = {}
	for key, t in pairs(prof.talents or {}) do
		local rank = Compare.talentRank(snap, prof, key)
		local row = { key = key, name = t.name, rank = rank, max = t.max, source = snap.talentSource and snap.talentSource[key],
			understated = t.understated }
		if rank > 0 then
			local without = Compare.evaluate(Talents.withRank(snap, prof, key, 0), enc, prof, set, env)
			row.dps = pct(without.dps, base.dps)
			row.survival = pct(without.survival, base.survival)
			row.score = Compare.score(row.dps, row.survival, share)
			row.perPoint = row.score and row.score / rank or nil
		end
		if t.max and rank < t.max then
			local plus = Compare.evaluate(Talents.withRank(snap, prof, key, rank + 1), enc, prof, set, env)
			row.nextDps = pct(base.dps, plus.dps)
			row.nextSurvival = pct(base.survival, plus.survival)
			row.nextScore = Compare.score(row.nextDps, row.nextSurvival, share)
		end
		rows[#rows + 1] = row
	end
	table.sort(rows, function(a, b)
		local av, bv = a.perPoint or a.nextScore or -math.huge, b.perPoint or b.nextScore or -math.huge
		if av ~= bv then return av > bv end
		return a.name < b.name
	end)
	return rows, base
end

-- Split sheet hit, crit, and dodge into gear, Agility/Defense, talents, and the rest
-- (base values, buffs). Fractions. Needs the equipped item table of a client snapshot.
function Talents.accounting(snap, profile)
	local c = {}
	for k, v in pairs(profile.conversions) do c[k] = v end
	for k, v in pairs(snap.conversions or {}) do c[k] = v end
	local gear = { hit = 0, crit = 0, dodge = 0 }
	for slot = 1, 19 do
		local item = snap.equipped and snap.equipped[slot]
		if item then
			local st = item.stats or {}
			gear.hit = gear.hit + (st.hitPct or 0) / 100 + (st.hitRating or 0) / c.hitRatingPerPct / 100
			gear.crit = gear.crit + (st.critPct or 0) / 100 + (st.critRating or 0) / c.critRatingPerPct / 100
			gear.dodge = gear.dodge + (st.dodgePct or 0) / 100
				+ (c.dodgeRatingPerPct and (st.dodgeRating or 0) / c.dodgeRatingPerPct / 100 or 0)
		end
	end
	local s = snap.stats
	local lvl = snap.level or 60
	local fromStats = {
		hit = 0,
		crit = s.agility and s.agility / c.agilityPerCritPct / 100 or 0,
		dodge = (s.agility and s.agility / c.agilityPerDodgePct / 100 or 0)
			+ (s.defense and math.max(0, s.defense - 5 * lvl) * (c.dodgePerDefense or 0.0004) or 0),
	}
	local talents, names = { hit = 0, crit = 0, dodge = 0 }, { hit = {}, crit = {}, dodge = {} }
	local bear = inBearForm(snap, profile)
	for key, t in pairs(profile.talents) do
		local rank = Compare.talentRank(snap, profile, key)
		local e = t.effect or {}
		for _, stat in ipairs({ "hit", "crit", "dodge" }) do
			if e[stat] and rank > 0 and (stat ~= "crit" or bear or key == "naturesMajesty") then
				talents[stat] = talents[stat] + rank * e[stat]
				table.insert(names[stat], string.format("%s %s", t.name, U.fmtPct(rank * e[stat], 1)))
			end
		end
	end
	local rows = {}
	for _, stat in ipairs({ "hit", "crit", "dodge" }) do
		if s[stat] ~= nil then
			table.sort(names[stat])
			rows[#rows + 1] = {
				stat = stat, sheet = s[stat], gear = gear[stat], fromStats = fromStats[stat], talents = talents[stat],
				talentNames = names[stat], other = s[stat] - gear[stat] - fromStats[stat] - talents[stat],
			}
		end
	end
	return rows
end

return Talents
