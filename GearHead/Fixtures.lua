-- GearHead synthetic fixtures shared by /gearhead test and tests/run.lua.
-- Values follow the synthetic swing example in docs/feral-bear-dps.md and the
-- survival fixture in docs/addon-architecture.md. They are arithmetic fixtures,
-- not an actual boss attack table.

local _, ns = ...
local U = ns.util

local F = {}
ns.Fixtures = F

-- Profile: the Bear profile with no provisional rules, so a fixture comparison
-- can reach "complete" status. Values used by the worked example are pinned here
-- so calibrating the live profile never changes the reference arithmetic.
function F.profile()
	local p = U.copy(ns.Profiles.FeralBear)
	p.provisional = {}
	p.T0 = 2.5
	p.apPerWeaponDPS = 14
	p.flatPaw = 0
	p.maulBonus = 128
	p.whiteCritMultiplier = 2.0
	p.maulCritMultiplier = 2.0
	p.maulFraction = 0.25
	p.talents = {} -- no talent multipliers in the worked example
	p.formArmorMultiplier = {}
	p.conversions = {
		strengthToAP = 2, agilityToAP = 0, apMultiplier = 1,
		agilityPerCritPct = 20, agilityPerDodgePct = 20, agilityToArmor = 2,
		staminaToHealth = 10, staminaMultiplier = 1, itemArmorMultiplier = 1,
		defenseArmorPerPoint = 0, dodgePerDefense = 0.0004,
		hitRatingPerPct = 10, critRatingPerPct = 14, hasteRatingPerPct = 10, expertiseRatingPerPct = 10,
	}
	return p
end

-- Encounter: 8% miss, 6.5% dodge, 14% parry, 40% glances at 65% damage, 30% armor DR.
-- Survival: 800 raw incoming DPS x (1 - 0.375) x (1 - (0.15 dodge + 0.05 miss)) = 400.
function F.encounter()
	return {
		id = "fixture",
		label = "Synthetic fixture",
		level = 63,
		position = "front",
		baseMiss = 0.08,
		targetDodge = 0.065,
		targetParry = 0.14,
		glance = 0.40,
		glanceMultiplier = 0.65,
		targetArmorReduction = 0.30,
		critAdjustment = 0,
		incomingRawDPS = 800,
		incomingArmorReduction = 0.375,
		incomingMiss = 0.05,
	}
end

function F.settings()
	return { dpsShare = 0.5, maulFraction = 0.25 }
end

-- Equipped items used by the projection fixtures.
function F.equipped()
	return {
		[1] = { name = "Fixture Helm", equipLoc = "INVTYPE_HEAD", stats = { armor = 200, stamina = 20, strength = 10 } },
		[11] = { name = "Fixture Ring A", equipLoc = "INVTYPE_FINGER", stats = { stamina = 8 } },
		[12] = { name = "Fixture Ring B", equipLoc = "INVTYPE_FINGER", stats = { agility = 6 } },
		[13] = false,
		[14] = { name = "Fixture Trinket", equipLoc = "INVTYPE_TRINKET", stats = {} },
		[16] = { name = "Fixture Maul", equipLoc = "INVTYPE_2HWEAPON", stats = { weaponDPS = 45 } },
		[17] = false,
	}
end

-- Character snapshot with effective stats. Only the fields the model uses matter.
function F.snapshot()
	return {
		source = "fixture",
		level = 60,
		class = "DRUID",
		formID = 8,
		stats = {
			strength = 200, agility = 100, stamina = 300,
			armor = 5000, ap = 700, weaponDPS = 45,
			hit = 0, crit = 0.20, expertise = 0, haste = 0,
			maxHealth = 4500, dodge = 0.15,
		},
		equipped = F.equipped(),
		unavailable = {},
	}
end

-- Candidate items.
F.items = {
	-- +1 weapon DPS and +9 Stamina (= +90 max health) over the equipped two-hander.
	upgradeWeapon = { name = "Fixture Upgrade Maul", equipLoc = "INVTYPE_2HWEAPON", stats = { weaponDPS = 46, stamina = 9 } },
	-- Identical to the equipped helm.
	sameHelm = { name = "Fixture Helm (copy)", equipLoc = "INVTYPE_HEAD", stats = { armor = 200, stamina = 20, strength = 10 } },
	-- A helm with an equip effect the model does not support.
	procHelm = { name = "Fixture Proc Helm", equipLoc = "INVTYPE_HEAD",
		stats = { armor = 200, stamina = 20, strength = 20 },
		unsupported = { "Equip: Chance on hit to do something unmodeled." } },
	ring = { name = "Fixture Ring C", equipLoc = "INVTYPE_FINGER", stats = { strength = 12 } },
	trinket = { name = "Fixture Trinket B", equipLoc = "INVTYPE_TRINKET", stats = { ap = 30 } },
	offhand = { name = "Fixture Off-hand", equipLoc = "INVTYPE_HOLDABLE", stats = { stamina = 5 } },
	oneHander = { name = "Fixture Mace", equipLoc = "INVTYPE_WEAPONMAINHAND", stats = { weaponDPS = 40 } },
}

-- Expected single-input swing DPS gains from the synthetic swing example.
F.expectedWeights = {
	{ label = "+1 weapon DPS", stats = { weaponDPS = 1 }, expected = 0.557025 },
	{ label = "+10 effective Strength (+20 AP)", stats = { strength = 10 }, expected = 0.795750 },
	{ label = "+1% hit (10 rating)", stats = { hitRating = 10 }, expected = 0.805770 },
	{ label = "+1% expertise (10 rating)", stats = { expertiseRating = 10 }, expected = 1.611540 },
	{ label = "+1% crit (14 rating)", stats = { critRating = 14 }, expected = 0.681683 },
	{ label = "+1% haste (10 rating)", stats = { hasteRating = 10 }, expected = 0.606051 },
}

-- Context bundle used by Compare.compareOption and Compare.statWeights.
function F.context()
	return {
		snapshot = F.snapshot(),
		encounter = F.encounter(),
		profile = F.profile(),
		settings = F.settings(),
		env = { armorReduction = ns.Combat.armorReduction },
		provisional = {},
	}
end

return F
