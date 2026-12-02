-- GearHead shared test suite. Runs in game (/gearhead test) and standalone (tests/run.lua).
-- Each case names the stage it exercises (projection, outcomes, frequency, scoring,
-- slots, requests) so a failure points at the part of the model that differs.

local _, ns = ...
local U = ns.util
local Combat, Loadout, Compare, F = ns.Combat, ns.Loadout, ns.Compare, ns.Fixtures

local T = {}
ns.TestSuite = T

T.cases = {}

local function case(name, stage, fn)
	table.insert(T.cases, { name = name, stage = stage, fn = fn })
end

-- Assertion context handed to each case. Failures are collected, not thrown, so
-- one run reports every mismatch.
local function newContext()
	local ctx = { failures = {}, checks = 0 }
	function ctx.near(label, expected, actual, tol)
		ctx.checks = ctx.checks + 1
		if type(actual) ~= "number" or not U.approxEq(expected, actual, tol or ns.TOLERANCE) then
			table.insert(ctx.failures, string.format("%s: expected %s, got %s",
				label, tostring(expected), type(actual) == "number" and string.format("%.9f", actual) or tostring(actual)))
		end
	end
	function ctx.eq(label, expected, actual)
		ctx.checks = ctx.checks + 1
		if expected ~= actual then
			table.insert(ctx.failures, string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
		end
	end
	function ctx.ok(label, cond, detail)
		ctx.checks = ctx.checks + 1
		if not cond then
			table.insert(ctx.failures, label .. (detail and (": " .. detail) or ""))
		end
	end
	return ctx
end

local function fixtureCompare(candidateItem, optionIndex, settingsOverride)
	local ctx = F.context()
	if settingsOverride then
		for k, v in pairs(settingsOverride) do ctx.settings[k] = v end
	end
	local options = assert(Loadout.resolveOptions(candidateItem, ctx.snapshot.equipped))
	return Compare.compareOption(ctx, candidateItem, options[optionIndex or 1]), options
end

local function swingFixtureInputs()
	local p = F.profile()
	local e = F.encounter()
	local s = F.snapshot().stats
	return {
		weaponDPS = s.weaponDPS, ap = s.ap, haste = s.haste, crit = s.crit, hit = s.hit, expertise = s.expertise,
		T0 = p.T0, apPerWeaponDPS = p.apPerWeaponDPS, flatPaw = 0, maulBonus = p.maulBonus,
		whiteCritMultiplier = 2, maulCritMultiplier = 2, maulFraction = 0.25,
		baseMiss = e.baseMiss, targetDodge = e.targetDodge, targetParry = e.targetParry,
		glance = e.glance, glanceMultiplier = e.glanceMultiplier, targetArmorReduction = e.targetArmorReduction,
	}
end

---------------------------------------------------------------------------
-- Acceptance tests (docs/addon-architecture.md "First build acceptance tests")
---------------------------------------------------------------------------

case("Reference swing breakdown", "outcomes", function(t)
	local r = Combat.swingDPS(swingFixtureInputs())
	t.near("raw paw hit", 237.5, r.pawHit)
	t.near("expected white", 128.84375, r.expectedWhite)
	t.near("expected Maul", 219.5193, r.expectedMaul)
	t.near("swing DPS", 60.605055, r.dps)
end)

case("Reference DPS and survival", "scoring", function(t)
	local ctx = F.context()
	local r = Compare.evaluate(ctx.snapshot, ctx.encounter, ctx.profile, ctx.settings, ctx.env)
	t.near("swing DPS", 60.605055, r.dps)
	t.near("incoming effective DPS", 400, r.effectiveIncoming)
	t.near("survival seconds", 11.25, r.survival)
	t.near("landed-hit EHP", 4500 / 0.625, r.ehp)
end)

case("Realistic synthetic upgrade", "scoring", function(t)
	local r = fixtureCompare(F.items.upgradeWeapon)
	t.near("projected weapon DPS", 46, r.projected.stats.weaponDPS)
	t.near("projected max health", 4590, r.projected.stats.maxHealth)
	t.near("candidate swing DPS", 61.162080, r.cand.dps)
	t.near("candidate survival", 11.475, r.cand.survival)
	t.near("DPS change %", 0.919107, r.pct.dps)
	t.near("survival change %", 2, r.pct.survival)
	t.near("50/50 score", 1.459553, r.score)
	t.eq("verdict", "upgrade", r.verdict)
	t.eq("status", "complete", r.status)
end)

case("Identical loadouts", "scoring", function(t)
	local r = fixtureCompare(F.items.sameHelm)
	t.near("DPS delta", 0, r.delta.dps)
	t.near("survival delta", 0, r.delta.survival)
	t.near("EHP delta", 0, r.delta.ehp)
	t.near("score", 0, r.score)
	t.eq("verdict", "tie", r.verdict)
end)

case("Hit cap boundary", "outcomes", function(t)
	local function usableGain(baseMiss)
		local before = Combat.attackTable({ baseMiss = baseMiss, hit = 0.075, targetDodge = 0, targetParry = 0 })
		local after = Combat.attackTable({ baseMiss = baseMiss, hit = 0.095, targetDodge = 0, targetParry = 0 })
		return after.usableHit - before.usableHit, before.miss - after.miss
	end
	local bossUsable, bossMiss = usableGain(0.08)
	local sameUsable, sameMiss = usableGain(0.05)
	t.near("boss usable hit gained", 0.005, bossUsable)
	t.near("boss miss removed", 0.005, bossMiss)
	t.near("same-level usable hit gained", 0, sameUsable)
	t.near("same-level miss removed", 0, sameMiss)
end)

case("Expertise thresholds", "outcomes", function(t)
	local before = Combat.attackTable({ baseMiss = 0, targetDodge = 0.065, targetParry = 0.14, expertise = 0.06 })
	local after = Combat.attackTable({ baseMiss = 0, targetDodge = 0.065, targetParry = 0.14, expertise = 0.07 })
	t.near("dodge removed", 0.005, before.dodge - after.dodge)
	t.near("parry removed", 0.01, before.parry - after.parry)
end)

case("White crit room", "outcomes", function(t)
	local inputs = swingFixtureInputs()
	local tbl = Combat.attackTable({ baseMiss = inputs.baseMiss, targetDodge = inputs.targetDodge,
		targetParry = inputs.targetParry, glance = inputs.glance, crit = 0.9 })
	t.near("white crit cap (L - g)", 0.315, tbl.crit)
	t.near("special crit is not capped by the white table", 0.9, tbl.specialCrit)
	-- Crit above the white cap still raises expected Maul damage.
	inputs.crit = 0.315
	local atCap = Combat.swingDPS(inputs)
	inputs.crit = 0.40
	local above = Combat.swingDPS(inputs)
	t.near("white damage unchanged above cap", atCap.expectedWhite, above.expectedWhite)
	t.ok("Maul damage still increases above white cap", above.expectedMaul > atCap.expectedMaul)
end)

case("Attack outcome bounds", "outcomes", function(t)
	local grid = {
		{ baseMiss = 0.08, targetDodge = 0.065, targetParry = 0.14, glance = 0.40, crit = 0.20 },
		{ baseMiss = 0.60, targetDodge = 0.30, targetParry = 0.30, glance = 0.40, crit = 0.50 },
		{ baseMiss = 0.05, targetDodge = 0.05, targetParry = 0.05, glance = 0.90, crit = 0.90 },
		{ baseMiss = 0.0, targetDodge = 0.0, targetParry = 0.0, glance = 0.0, crit = 1.5 },
		{ baseMiss = 0.08, hit = 0.20, targetDodge = 0.065, expertise = 0.30, targetParry = 0.14, glance = 0.4, crit = -0.1 },
	}
	for i, p in ipairs(grid) do
		local tbl = Combat.attackTable(p)
		for _, k in ipairs({ "miss", "dodge", "parry", "glance", "crit", "normal" }) do
			t.ok(string.format("case %d %s in [0,1]", i, k), tbl[k] >= -1e-12 and tbl[k] <= 1 + 1e-12, tostring(tbl[k]))
		end
		t.near(string.format("case %d sums to one", i), 1, Combat.tableSum(tbl), 1e-12)
	end
end)

case("Maul replacement", "frequency", function(t)
	local inputs = swingFixtureInputs()
	inputs.maulFraction = 0
	local none = Combat.swingDPS(inputs)
	t.near("fraction 0: Maul DPS", 0, none.maulDPS)
	t.near("fraction 0: all white", none.dps, none.whiteDPS)
	inputs.maulFraction = 1
	local all = Combat.swingDPS(inputs)
	t.near("fraction 1: white DPS", 0, all.whiteDPS)
	t.near("fraction 1: all Maul", all.dps, all.maulDPS)
	t.near("scheduled swings identical", none.swingsPerSecond, all.swingsPerSecond)
end)

case("Ratio endpoints", "scoring", function(t)
	local full = fixtureCompare(F.items.upgradeWeapon, 1, { dpsShare = 1 })
	t.near("100% DPS score = DPS change", full.pct.dps, full.score)
	local zero = fixtureCompare(F.items.upgradeWeapon, 1, { dpsShare = 0 })
	t.near("0% DPS score = survival change", zero.pct.survival, zero.score)
end)

case("Unavailable baseline", "scoring", function(t)
	local ctx = F.context()
	ctx.snapshot.stats.maxHealth = nil
	local opts = Loadout.resolveOptions(F.items.upgradeWeapon, ctx.snapshot.equipped)
	local half = Compare.compareOption(ctx, F.items.upgradeWeapon, opts[1])
	t.eq("50/50 survival baseline", nil, half.base.survival)
	t.eq("50/50 score unavailable", nil, half.score)
	t.eq("50/50 status", "unavailable", half.status)
	t.ok("50/50 still shows DPS component", half.pct.dps ~= nil)
	ctx.settings.dpsShare = 1
	local dpsOnly = Compare.compareOption(ctx, F.items.upgradeWeapon, opts[1])
	t.near("100% DPS score available", dpsOnly.pct.dps, dpsOnly.score)
	t.eq("100% DPS verdict", "upgrade", dpsOnly.verdict)
	t.eq("zero DPS baseline has no % change", nil, Compare.compare({
		base = { stats = { weaponDPS = 0, ap = 0, hit = 0, crit = 0, expertise = 0, haste = 0 } },
		candidate = { stats = { weaponDPS = 1, ap = 0, hit = 0, crit = 0, expertise = 0, haste = 0 } },
		encounter = F.encounter(), profile = F.profile(), settings = { dpsShare = 1, maulFraction = 0 },
	}).pct.dps)
end)

case("Pending or unsupported gear", "projection", function(t)
	-- Missing inputs stay missing: never treated as zero.
	local ctx = F.context()
	ctx.snapshot.stats.expertise = nil
	local proj = Loadout.project(ctx.snapshot, { expertiseRating = 10 }, ctx.profile)
	t.eq("unknown expertise stays unknown after projection", nil, proj.stats.expertise)
	local r = Compare.evaluate(ctx.snapshot, ctx.encounter, ctx.profile, ctx.settings, ctx.env)
	t.eq("DPS unavailable without expertise", nil, r.dps)
	t.eq("missing input reported", "expertise", r.missing.dps[1])

	-- An unsupported effect gives a partial result with the known contribution.
	local partial = fixtureCompare(F.items.procHelm)
	t.eq("unsupported effect -> partial", "partial", partial.status)
	t.ok("coverage lists the effect", #partial.unsupported == 1)
	t.ok("known contribution still scored", partial.score ~= nil and partial.delta.dps > 0)

	-- Unknown equipped slot keeps the comparison pending.
	local ctx2 = F.context()
	ctx2.snapshot.equipped[1] = nil
	local opts = Loadout.resolveOptions(F.items.sameHelm, ctx2.snapshot.equipped)
	local pending = Compare.compareOption(ctx2, F.items.sameHelm, opts[1])
	t.eq("unknown equipped item -> pending", "pending", pending.status)
	t.eq("pending has no verdict", "unknown", pending.verdict)

	-- Unrecognized raw stat keys are reported, never dropped.
	local stats, unsupported, ignored = Loadout.normalizeStats({
		ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_INTELLECT_SHORT = 7, ITEM_MOD_SOMETHING_NEW = 3,
		ITEM_MOD_HIT_RATING = 10, ITEM_MOD_HIT_RATING_SHORT = 10, ITEM_MOD_HIT_MELEE_RATING_SHORT = 10,
	})
	t.eq("strength normalized", 5, stats.strength)
	t.eq("duplicate hit keys counted once", 10, stats.hitRating)
	t.eq("unknown key reported", 1, #unsupported)
	t.eq("no-effect key listed", 1, #ignored)
end)

case("Superseded request is dropped", "requests", function(t)
	local tracker = ns.newRequestTracker()
	local first = tracker:begin()
	local second = tracker:begin()
	t.ok("first request superseded", not tracker:isCurrent(first))
	t.ok("second request current", tracker:isCurrent(second))
	tracker:cancelAll()
	t.ok("cancelAll supersedes everything", not tracker:isCurrent(second))
end)

---------------------------------------------------------------------------
-- Additional checks
---------------------------------------------------------------------------

case("Single-input weights (synthetic swing example)", "projection", function(t)
	local ctx = F.context()
	local base = Compare.evaluate(ctx.snapshot, ctx.encounter, ctx.profile, ctx.settings, ctx.env)
	for _, w in ipairs(F.expectedWeights) do
		local snap = Loadout.project(ctx.snapshot, w.stats, ctx.profile)
		local r = Compare.evaluate(snap, ctx.encounter, ctx.profile, ctx.settings, ctx.env)
		t.near(w.label, w.expected, r.dps - base.dps)
	end
end)

case("Slot resolution", "slots", function(t)
	local eq = F.equipped()
	local ring = Loadout.resolveOptions(F.items.ring, eq)
	t.eq("two occupied rings -> two options", 2, #ring)
	t.eq("ring option 1 displaces finger 1", 11, ring[1].displaced[1].slot)
	local trinket = Loadout.resolveOptions(F.items.trinket, eq)
	t.eq("empty trinket slot -> one option", 1, #trinket)
	t.eq("empty trinket slot used", 13, trinket[1].slots[1])
	t.eq("empty slot displaces nothing", 0, #trinket[1].displaced)
	local oh = Loadout.resolveOptions(F.items.offhand, eq)
	t.eq("off-hand with 2H equipped displaces the 2H", 16, oh[1].displaced[1].slot)
	local oneH = Loadout.resolveOptions(F.items.oneHander, eq)
	t.eq("1H main hand replaces slot 16", 16, oneH[1].slots[1])
	local twoH = Loadout.resolveOptions(F.items.upgradeWeapon, eq)
	t.eq("2H covers both hands", 2, #twoH[1].slots)
	local none, why = Loadout.resolveOptions({ equipLoc = "" }, eq)
	t.eq("non-equippable has no options", nil, none)
	t.ok("non-equippable has reason", why ~= nil)
end)

case("Grip change removes weapon DPS", "projection", function(t)
	local r = fixtureCompare(F.items.offhand)
	t.near("projected weapon DPS without the 2H", 0, r.projected.stats.weaponDPS)
	t.eq("verdict", "downgrade", r.verdict)
end)

case("Talent multipliers on Maul", "outcomes", function(t)
	local p = ns.Profiles.FeralBear
	local snap = { talents = { savageFury = 2, rendAndTear = 5 } }
	t.near("Savage Fury 2/2 and Rend and Tear 5/5, always bleeding", 1.10 * 1.15,
		Compare.maulMultiplier(snap, p, { bleedUptime = 1 }))
	t.near("no bleed: Savage Fury only", 1.10, Compare.maulMultiplier(snap, p, { bleedUptime = 0 }))
	t.near("half uptime", 1.10 * 1.075, Compare.maulMultiplier(snap, p, { bleedUptime = 0.5 }))
	t.near("untaken talents", 1, Compare.maulMultiplier({ talents = { savageFury = 0, rendAndTear = 0 } }, p, { bleedUptime = 1 }))
	t.eq("assumed rank when unread", 2, Compare.talentRank({}, p, "savageFury"))
	t.near("Natural Instinct 2/2: Maul crit x2.2", 2.2, Compare.maulCritMultiplier({ talents = { naturalInstinct = 2 } }, p))
	t.near("Natural Instinct 0/2: Maul crit x2.0", 2.0, Compare.maulCritMultiplier({ talents = { naturalInstinct = 0 } }, p))
	-- The multiplier scales Maul damage only; white damage is unchanged.
	local inputs = swingFixtureInputs()
	local plain = Combat.swingDPS(inputs)
	inputs.maulMultiplier = 1.265
	local talented = Combat.swingDPS(inputs)
	t.near("white unchanged", plain.expectedWhite, talented.expectedWhite)
	t.near("Maul scaled", plain.expectedMaul * 1.265, talented.expectedMaul)
end)

case("Defense projection and incoming miss", "projection", function(t)
	t.near("315 Defense vs level 63", 0.05, Combat.incomingMiss(315, 63))
	t.near("300 Defense vs level 63", 0.044, Combat.incomingMiss(300, 63))
	t.eq("unknown Defense", nil, Combat.incomingMiss(nil, 63))
	local ctx = F.context()
	ctx.snapshot.stats.defense = 295
	ctx.snapshot.conversions = { defenseRatingPerPoint = 1.5, defenseArmorPerPoint = 9.2, dodgeRatingPerPct = 12 }
	-- +15 rating = +10 Defense: 295 -> 305 crosses 300, so only 5 points add armor and dodge.
	local proj, skipped = Loadout.project(ctx.snapshot, { defenseRating = 15, dodgeRating = 12 }, ctx.profile)
	t.near("defense", 305, proj.stats.defense)
	t.near("armor above threshold only", 5000 + 5 * 9.2, proj.stats.armor)
	t.near("dodge: 5 x 0.04% + 1% from rating", 0.15 + 0.002 + 0.01, proj.stats.dodge)
	t.eq("nothing skipped", 0, #skipped)
	ctx.snapshot.conversions = {}
	local _, skipped2 = Loadout.project(ctx.snapshot, { defenseRating = 15, dodgeRating = 12 }, ctx.profile)
	t.eq("missing conversions reported", 2, #skipped2)
end)

case("Survival with regeneration and magic damage", "scoring", function(t)
	local base = { maxHealth = 4500, incomingRawDPS = 800, armorReduction = 0.375, avoidance = 0.2 }
	t.near("reference", 11.25, Combat.survival(base).seconds)
	base.regen = 40
	t.near("regen offsets incoming: 4500 / (400 - 40)", 12.5, Combat.survival(base).seconds)
	base.regen = 400
	local none, why = Combat.survival(base)
	t.eq("regen >= incoming has no time limit", nil, none)
	t.ok("reason given", why ~= nil)
	base.regen = nil
	base.magicShare, base.magicReduction = 0.5, 0.2
	-- 800 x (0.5 x 0.625 x 0.8 + 0.5 x 0.8) = 520
	t.near("half magic damage", 4500 / 520, Combat.survival(base).seconds)
	base.magicReduction = nil
	t.eq("magic share without resistance is unavailable", nil, Combat.survival(base))
	t.near("resistance 70 vs level 63", 0.75 * 70 / 315, Combat.resistReduction(70, 63))
	t.near("resistance cap", 0.75, Combat.resistReduction(10000, 60))
end)

case("Enchant text and armor kinds", "projection", function(t)
	local st, ign, unparsed = Loadout.parseEnchant("Reinforced (+5 Stamina and +40 Armor)")
	t.eq("kit stamina", 5, st.stamina)
	t.eq("kit armor", 40, st.enchantArmor)
	t.eq("kit fully read", nil, unparsed)
	st, _, unparsed = Loadout.parseEnchant("Enchanted: Stamina +5 and Armor +40")
	t.eq("Forever order: stamina", 5, st.stamina)
	t.eq("Forever order: armor", 40, st.enchantArmor)
	t.eq("Forever order fully read", nil, unparsed)
	st = Loadout.parseEnchant("Enchanted: Dodge +1%")
	t.eq("Forever order: dodge", 1, st.dodgePct)
	st = Loadout.parseEnchant("+125 Armor")
	t.eq("libram armor", 125, st.enchantArmor)
	st = Loadout.parseEnchant("+1% Dodge")
	t.eq("dodge enchant", 1, st.dodgePct)
	st = Loadout.parseEnchant("+3 All Stats")
	t.eq("all stats -> stamina", 3, st.stamina)
	_, ign = Loadout.parseEnchant("+8 Intellect")
	t.eq("intellect has no effect", 1, #ign)
	_, _, unparsed = Loadout.parseEnchant("Crusader")
	t.eq("unreadable text reported", "Crusader", unparsed)

	local ctx = F.context()
	ctx.snapshot.conversions = { itemArmorMultiplier = 4.6, enchantArmorMultiplier = 4.6 }
	local proj = Loadout.project(ctx.snapshot, { armor = 100, enchantArmor = 40, bonusArmor = 50, dodgePct = 1 }, ctx.profile)
	t.near("item and enchant armor x4.6, bonus armor x1", 5000 + 460 + 184 + 50, proj.stats.armor)
	t.near("+1% dodge", 0.16, proj.stats.dodge)
end)

case("Equip lines that are plain stats", "projection", function(t)
	local function read(text, raw) return Loadout.parseEquip(text, raw) or {} end
	t.eq("hit", 2, read("Equip: Improves your chance to hit by 2.0%.").hitPct)
	t.eq("crit", 1, read("Equip: Improves your chance to get a critical strike by 1.0%.").critPct)
	t.eq("dodge", 0.5, read("Equip: Increases your chance to Dodge an attack by 0.5%.").dodgePct)
	t.eq("expertise", 1.1, read("Equip: Reduces chance to be Dodged or Parried by 1.1%.").expertisePct)
	t.eq("feral AP", 60, read("Equip: +60 Attack Power in Cat, Bear, Dire Bear, and Moonkin forms only.").feralAP)
	local stats, covered = Loadout.parseEquip("Equip: Increased Defense +5.", { ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 5 })
	t.eq("defense already in item stats", true, covered)
	t.eq("not added twice", nil, stats)
	t.eq("use effects are not stats", nil, Loadout.parseEquip("Use: Increases your chance to Dodge by 5% for 15 sec."))
	t.eq("rage cost is not a stat", nil, Loadout.parseEquip("Equip: Reduces the Rage cost of Maul and Swipe by 2."))
	local ctx = F.context()
	local proj = Loadout.project(ctx.snapshot, { hitPct = 2, critPct = 1, expertisePct = 1.1 }, ctx.profile)
	t.near("hit +2%", 0.02, proj.stats.hit)
	t.near("crit +1%", 0.21, proj.stats.crit)
	t.near("expertise +1.1%", 0.011, proj.stats.expertise)
end)

case("Dire Bear armor: Walnut's in-game removals (S6)", "projection", function(t)
	-- Snapshot: Dire Bear, Defense 343, armor 8330. Each removal's sheet drop vs model.
	local snap = { level = 60, stats = { armor = 8330, defense = 343, agility = 156, dodge = 0.1685, crit = 0.227 },
		conversions = { itemArmorMultiplier = 4.6, enchantArmorMultiplier = 4.6, defenseArmorPerPoint = 9.2,
			defenseRatingPerPoint = 1, agilityToArmor = 2 } }
	local p = ns.Profiles.FeralBear
	local function drop(delta)
		local neg = {}
		for k, v in pairs(delta) do neg[k] = -v end
		return 8330 - Loadout.project(snap, neg, p).stats.armor
	end
	t.near("Ouroboros Ring (+100 Armor)", 460, drop({ armor = 100 }), 0.5)
	t.near("Ezra's Seal (+3 Defense)", 28, drop({ defenseRating = 3 }), 0.5)
	t.near("Feralheart Pauldrons (186, +8 Agi, +5 Def)", 918, drop({ armor = 186, agility = 8, defenseRating = 5 }), 0.5)
	t.near("Feralheart Legguards (160, +9 Agi, +9 Def, +125 libram)", 962,
		drop({ armor = 160, agility = 9, defenseRating = 9, enchantArmorFlat = 125 }), 0.5)
	-- Rugged Armor Kit removals (enchant 8490, multiplied): within rounding (<= 1.2)
	t.near("Warbear Harness (158, +18 Agi, kit +40)", 947, drop({ armor = 158, agility = 18, enchantArmor = 40 }), 1.5)
	t.near("Feralheart Grips (108, +7 Agi, +7 Def, kit +40)", 760,
		drop({ armor = 108, agility = 7, defenseRating = 7, enchantArmor = 40 }), 1.5)
	t.near("Feralheart Treads (127, +7 Agi, +3 Def, kit +40)", 811,
		drop({ armor = 127, agility = 7, defenseRating = 3, enchantArmor = 40 }), 1.5)
	-- Leg enchant swap, libram -> Rugged Armor Kit: Dire Bear 8360 -> 8419 (+59); caster 2218 -> 2133 (-85)
	-- drop() negates its delta, so for a swap delta it returns the armor gained.
	t.near("libram -> kit in Dire Bear", 59, drop({ enchantArmorFlat = -125, enchantArmor = 40 }), 0.5)
	-- Whole sheet: 4.6 x (1246 items + 266 Thick Hide + 120 kits) + 125 libram + 312 Agi + 385 Gift of the Wild
	t.near("whole Dire Bear sheet", 8330, 4.6 * (1246 + 266 + 120) + 125 + 312 + 385, 1)
end)

case("Incoming crits and crushing blows (character sheet formulas)", "scoring", function(t)
	-- Walnut: Defense 343, level 60.
	t.near("crit vs level 63", 0.05 + (315 - 343) * 0.0004, Combat.incomingCrit(343, 63))
	t.near("crit vs level 60", 0.05 + (300 - 343) * 0.0004, Combat.incomingCrit(343, 60))
	t.near("crushing vs +3 boss is 15% regardless of Defense above 300", 0.15, Combat.incomingCrush(343, 63, 60))
	t.near("crushing vs +3 boss at Defense 290", 0.02 * 25 - 0.15, Combat.incomingCrush(290, 63, 60))
	t.near("no crushing vs same level", 0, Combat.incomingCrush(343, 60, 60))
	t.near("no crushing vs +2", 0, Combat.incomingCrush(300, 62, 60))
	t.eq("unknown Defense", nil, Combat.incomingCrit(nil, 63))
	-- Survival factor: avoid 20%, crit 4%, crush 15% -> landed factor 0.8 + 0.04 + 0.075 = 0.915
	local sv = Combat.survival({ maxHealth = 4500, incomingRawDPS = 800, armorReduction = 0.375, avoidance = 0.2,
		critChance = 0.04, crushChance = 0.15 })
	t.near("incoming with crits and crushing", 800 * 0.625 * 0.915, sv.effectiveIncoming)
	-- Crit and crushing only take room left by avoidance.
	local capped = Combat.survival({ maxHealth = 1, incomingRawDPS = 100, armorReduction = 0, avoidance = 0.9,
		critChance = 0.2, crushChance = 0.2 })
	t.near("table capped at 100%", 100 * (0.1 + 0.1), capped.effectiveIncoming)
end)

-- Walnut in Dire Bear (2026-12-01 dumps), used by the talent cases.
local function walnutSnapshot()
	return {
		level = 60, formID = 8, inBear = true, damageMultiplier = 1.10,
		talents = { savageFury = 2, rendAndTear = 5, thickHide = 3, predatoryStrikes = 3, heartOfTheWild = 5, naturalInstinct = 2,
			feralSwiftness = 2, sharpenedClaws = 2, leaderOfThePack = 1, naturesMajesty = 2, naturesReach = 2, naturalist = 5,
			naturalReaction = 0 },
		stats = { strength = 235, agility = 156, stamina = 397, ap = 784, weaponDPS = 51.4, maxHealth = 7154,
			armor = 8330, defense = 343, hit = 0.07, crit = 0.227, expertise = 0.031, haste = 0, dodge = 0.1685, combatRegen = 0 },
		conversions = { strengthToAP = 2, agilityToAP = 0, agilityPerCritPct = 20, agilityPerDodgePct = 20,
			staminaToHealth = 10.5, staminaMultiplier = 1.2, itemArmorMultiplier = 4.6, enchantArmorMultiplier = 4.6,
			defenseArmorPerPoint = 9.2, defenseRatingPerPoint = 1, dodgeRatingPerPct = 12,
			hitRatingPerPct = 10, critRatingPerPct = 14, hasteRatingPerPct = 10, expertiseRatingPerPct = 10 },
		equipped = {
			[1] = { stats = { hitRating = 20, critRating = 14, dodgePct = 1 } }, -- Mask of the Unforgiven + dodge enchant
			[2] = { stats = { hitRating = 10 } },                                -- Beads of Ogre Might
			[10] = { stats = { dodgeRating = 12 } },                             -- Feralheart Grips
			[11] = { stats = { dodgeRating = 6 } },                              -- Ezra's Seal of Authenticity
		},
	}
end

case("Talent removal undoes each talent's effect", "projection", function(t)
	local Talents, p = ns.Talents, ns.Profiles.FeralBear
	local snap = walnutSnapshot()
	local function without(key) return Talents.withRank(snap, p, key, 0) end
	t.near("Nature's Reach: -4% hit", 0.03, without("naturesReach").stats.hit)
	t.near("Sharpened Claws: -6% crit", 0.167, without("sharpenedClaws").stats.crit)
	t.near("Leader of the Pack: -3% crit", 0.197, without("leaderOfThePack").stats.crit)
	t.near("Nature's Majesty: -4% crit", 0.187, without("naturesMajesty").stats.crit)
	t.near("Feral Swiftness: -4% dodge", 0.1285, without("feralSwiftness").stats.dodge)
	t.near("Predatory Strikes: -150% of level AP", 784 - 90, without("predatoryStrikes").stats.ap)
	t.near("Naturalist: x1.10 -> x1.00", 1.0, without("naturalist").damageMultiplier)
	local hotw = without("heartOfTheWild")
	t.near("Heart of the Wild: Stamina / 1.2", 397 / 1.2, hotw.stats.stamina)
	t.near("Heart of the Wild: health -(66.2 x 10.5)", 7154 - (397 - 397 / 1.2) * 10.5, hotw.stats.maxHealth)
	-- Thick Hide 3/3 at Defense 343: (3 x 60 + 2 x 43) x 4.6 = 1223.6
	t.near("Thick Hide: armor", 8330 - 1223.6, without("thickHide").stats.armor)
	t.eq("Savage Fury: rank read by the model", 0, without("savageFury").talents.savageFury)
	t.near("Natural Reaction +1 rank: +1% dodge", 0.1785, Talents.withRank(snap, p, "naturalReaction", 1).stats.dodge)
	-- Caster form: Bear-only talents do nothing.
	snap.formID, snap.inBear = 0, false
	t.near("caster: Sharpened Claws has no effect", 0.227, without("sharpenedClaws").stats.crit)
	t.near("caster: Thick Hide has no effect", 8330, without("thickHide").stats.armor)
end)

case("Talent contributions and sheet accounting (Walnut)", "scoring", function(t)
	local Talents, p = ns.Talents, ns.Profiles.FeralBear
	local snap = walnutSnapshot()
	local enc = U.copy(p.encounters.boss)
	local rows = Talents.contributions({ snapshot = snap, encounter = enc, profile = p, settings = { dpsShare = 0.5, maulFraction = 0.25 } })
	local byKey = {}
	for _, r in ipairs(rows) do byKey[r.key] = r end
	t.near("Naturalist: exactly +10% DPS", 10, byKey.naturalist.dps)
	t.near("Naturalist: no survival effect", 0, byKey.naturalist.survival)
	t.ok("Thick Hide: survival only", byKey.thickHide.survival > 0 and math.abs(byKey.thickHide.dps) < 1e-9)
	t.ok("Nature's Reach: worth more vs boss (8% cap) than its per-point floor", byKey.naturesReach.dps > 4)
	t.near("per point = score / rank", byKey.heartOfTheWild.score / 5, byKey.heartOfTheWild.perPoint)
	t.ok("Natural Reaction: next point adds survival", byKey.naturalReaction.nextSurvival > 0)
	t.eq("maxed talents have no next point", nil, byKey.naturalist.nextScore)
	-- Same-level target: hit is capped at 5%, so Nature's Reach is worth less.
	local same = Talents.contributions({ snapshot = snap, encounter = U.copy(p.encounters["same-level"]), profile = p,
		settings = { dpsShare = 0.5, maulFraction = 0.25 } })
	for _, r in ipairs(same) do
		if r.key == "naturesReach" then t.ok("Nature's Reach smaller vs same-level", r.dps < byKey.naturesReach.dps) end
	end
	-- Accounting: hit 7% = gear 3% + Nature's Reach 4%.
	local acc = {}
	for _, a in ipairs(Talents.accounting(snap, p)) do acc[a.stat] = a end
	t.near("hit: gear", 0.03, acc.hit.gear)
	t.near("hit: talents", 0.04, acc.hit.talents)
	t.near("hit: nothing left over", 0, acc.hit.other)
	t.near("crit: talents (Sharpened Claws 6 + Nature's Majesty 4 + Leader of the Pack 3)", 0.13, acc.crit.talents)
	t.near("dodge: Agility + Defense", 156 / 20 / 100 + 43 * 0.0004, acc.dodge.fromStats)
end)

case("Per-stat score breakdown (tooltip)", "scoring", function(t)
	-- Doc upgrade: +1 weapon DPS gives all of the DPS change (+0.919107%) and +9 Stamina
	-- all of the survival change (+2%). They do not interact, so the rows add up to the score.
	local ctx = F.context()
	local r = fixtureCompare(F.items.upgradeWeapon)
	local rows, interaction = Compare.statBreakdown(ctx, r)
	t.eq("rows", 2, rows and #rows)
	local by = {}
	for _, row in ipairs(rows or {}) do by[row.stat] = row end
	t.eq("largest first", "stamina", rows and rows[1].stat)
	t.near("weapon DPS row", 0.5 * 0.919107, by.weaponDPS and by.weaponDPS.score, 1e-5)
	t.near("weapon DPS adds no survival", 0, by.weaponDPS and by.weaponDPS.survivalPct)
	t.near("Stamina row", 0.5 * 2, by.stamina and by.stamina.score, 1e-9)
	t.eq("Stamina value", 9, by.stamina and by.stamina.value)
	t.near("no interaction", 0, interaction, 1e-9)

	-- Ring C (+12 Strength) replacing Ring A (+8 Stamina): a gain and a loss.
	local opts = assert(Loadout.resolveOptions(F.items.ring, ctx.snapshot.equipped))
	local ring = Compare.compareOption(ctx, F.items.ring, opts[1])
	local rrows, rint = Compare.statBreakdown(ctx, ring)
	local sum = rint or 0
	local signs = {}
	for _, row in ipairs(rrows or {}) do
		sum = sum + row.score
		signs[row.stat] = row.score > 0 and "+" or "-"
	end
	t.eq("Strength gains", "+", signs.strength)
	t.eq("lost Stamina costs", "-", signs.stamina)
	t.near("rows plus interaction = score", ring.score, sum, 1e-9)

	-- No score, no breakdown.
	t.eq("pending has no breakdown", nil, Compare.statBreakdown(ctx, { gearDelta = { stats = { strength = 1 } } }))
end)

case("Armor reduction fallback", "outcomes", function(t)
	t.near("zero armor", 0, Combat.armorReduction(0, 63))
	t.near("3731 armor vs level 60", 3731 / (3731 + 400 + 85 * 60), Combat.armorReduction(3731, 60))
	t.near("capped at 75%", 0.75, Combat.armorReduction(1e9, 60))
	t.eq("nil armor", nil, Combat.armorReduction(nil, 60))
end)

---------------------------------------------------------------------------
-- Runner
---------------------------------------------------------------------------

-- Runs every case. out(line) receives the report. Returns passed, failed, total.
function T.run(out)
	out = out or ns.print
	local passed, failed = 0, 0
	for _, c in ipairs(T.cases) do
		local ctx = newContext()
		local ok, err = pcall(c.fn, ctx)
		if not ok then
			table.insert(ctx.failures, "error: " .. tostring(err))
		end
		if #ctx.failures == 0 then
			passed = passed + 1
			ns.log("PASS %s (%d checks)", c.name, ctx.checks)
		else
			failed = failed + 1
			out(string.format("FAIL [%s] %s", c.stage, c.name))
			for _, f in ipairs(ctx.failures) do out("    " .. f) end
		end
	end
	out(string.format("%d/%d test cases passed%s", passed, passed + failed, failed > 0 and (", " .. failed .. " failed") or ""))
	return passed, failed, passed + failed
end

return T
