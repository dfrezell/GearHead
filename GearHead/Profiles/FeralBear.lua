-- GearHead profile: level 60 Dire Bear, single front-facing target.
-- Values marked provisional come from simulators, tooltips, or one log and must be
-- validated further (docs/feral-bear-dps.md, docs/calibration.md).

local _, ns = ...

local P = {
	id = "FeralBear",
	label = "Feral Bear (Dire Bear)",
	class = "DRUID",
	ruleset = "forever-1.60.1-prototype-2",
	-- GetShapeshiftFormID values treated as Bear. Forever defines DRUID_BEAR_FORM = 8 (Dire Bear).
	bearForms = { [5] = true, [8] = true },
	direBearSpellID = 9634,

	-- Weapon and swing rules. See docs/calibration.md for log evidence.
	T0 = 2.5,                 -- unhasted paw period; confirmed by log swing gaps (2.49 s, 2.17 s at +15% haste)
	apPerWeaponDPS = 14,      -- character sheet convention
	flatPaw = 0,
	maulBonus = 128,          -- Maul rank 7; talent multipliers below (log: (paw+128) x 1.31 on bleeding targets)
	whiteCritMultiplier = 2.0, -- confirmed: white crit / normal = 1.995 (n=145)
	maulCritMultiplier = 2.0,  -- base; Natural Instinct raises the bonus (Compare.maulCritMultiplier)
	maulFraction = 0.25,       -- fixed share of swings replaced by Maul, provisional

	-- Talents with a modeled Bear effect (text from data/druid.json). Ranks are read from
	-- the active trait config by spell name; `assumed` (Walnut's build) is used only when
	-- the client cannot be read. `effect` drives Talents.withRank (talent contributions):
	--   crit / hit / dodge  = fraction per rank, already inside the sheet stats
	--   apPerLevel          = AP per rank per character level, already inside the sheet AP
	--   damage              = all-damage multiplier per rank (sheet damage multiplier)
	--   stamina             = Stamina multiplier per rank in Bear forms
	--   armor               = Thick Hide base armor (see thickHide* below)
	--   model               = a rank the combat model reads directly (Maul multipliers)
	talents = {
		-- Feral Combat
		feralSwiftness = { name = "Feral Swiftness", max = 2, assumed = 2, effect = { dodge = 0.02 } },
		thickHide = { name = "Thick Hide", max = 3, assumed = 3, effect = { armor = true } },
		savageFury = { name = "Savage Fury", max = 2, assumed = 2, effect = { model = "+5% Maul damage" },
			understated = "also Swipe (not modeled yet)" },
		sharpenedClaws = { name = "Sharpened Claws", max = 2, assumed = 2, effect = { crit = 0.03 } },
		predatoryStrikes = { name = "Predatory Strikes", max = 3, assumed = 3, effect = { apPerLevel = 0.5 } },
		leaderOfThePack = { name = "Leader of the Pack", max = 1, assumed = 1, effect = { crit = 0.03 } },
		-- +10% crit damage bonus of melee abilities per rank (2/2: Maul crit 1 + 1.0 x 1.2 = 2.2).
		-- White swings are unaffected (logs: white 2.0, Maul 2.11-2.20).
		naturalInstinct = { name = "Natural Instinct", aliases = { "Natural Instincts" }, max = 2, assumed = 2,
			effect = { model = "+10% Maul crit bonus" }, understated = "also Primal Bite, Swipe, and Lacerate crits (not modeled yet)" },
		rendAndTear = { name = "Rend and Tear", max = 5, assumed = 5, effect = { model = "+3% ability damage vs bleeding" },
			understated = "also Lacerate hits and ticks and Primal Bite (not modeled yet)" },
		naturalReaction = { name = "Natural Reaction", max = 5, assumed = 0, effect = { dodge = 0.01 },
			understated = "also 5 Rage per dodge (Rage not modeled yet)" },
		-- Balance
		naturesMajesty = { name = "Nature's Majesty", max = 2, assumed = 2, effect = { crit = 0.02 } },
		-- "improves your chance to hit by 4%": applies to melee (sheet hit 7% = gear 3% + 4%)
		naturesReach = { name = "Nature's Reach", max = 2, assumed = 2, effect = { hit = 0.02 } },
		-- Restoration
		heartOfTheWild = { name = "Heart of the Wild", max = 5, assumed = 5, effect = { stamina = 0.04 } },
		naturalist = { name = "Naturalist", max = 5, assumed = 5, effect = { damage = 0.02 } },
	},
	-- Taken talents the swing model does not quantify yet, by reason.
	talentNotes = {
		["Ferocity"] = "Rage cost (Rage and rotation not modeled yet)",
		["Blood Frenzy"] = "Rage from crits (Rage not modeled yet)",
		["Natural Reaction"] = "also Rage from dodges (Rage not modeled yet)",
		["Furor"] = "Rage on shapeshift (not modeled)",
		["Feral Instinct"] = "Swipe damage (Swipe not modeled yet)",
		["Lacerate"] = "ability (Lacerate not modeled yet; enables Rend and Tear)",
		["Primal Bite"] = "ability (Primal Bite not modeled yet)",
		["Genesis"] = "periodic damage, e.g. Lacerate ticks (not modeled yet)",
		["Shredding Attacks"] = "Lacerate Rage cost (not modeled yet)",
		["Brutal Impact"] = "Bash/Pounce utility",
		["Feral Charge"] = "utility",
	},
	savageFuryPerRank = 0.05,
	naturalInstinctCritBonusPerRank = 0.10,
	rendAndTearPerRank = 0.03,         -- applies to abilities only: white swings are unchanged on bleeding targets (log)
	thickHideArmorPerLevelPerRank = 1, -- 3/3: 3 base armor per level
	-- Thick Hide is active only in these forms (Bear, Dire Bear, Moonkin). The caster
	-- snapshot S4 matched the sheet exactly with no Thick Hide armor.
	thickHideForms = { [5] = true, [8] = true, [31] = true, [35] = true },
	thickHideDefenseArmorPerRank = 2 / 3, -- 3/3: 2.0 base armor per Defense above 5 x level
	-- Form multipliers on item armor and Thick Hide base armor. Dire Bear tooltip:
	-- "increase armor contribution from items by 360%".
	formArmorMultiplier = { [8] = 4.6 },
	-- Armor enchants by enchant ID (measured with in-game swaps, S6):
	--   8490 Rugged Armor Kit (Stamina +5, Armor +40): multiplied like item armor
	--   1504 libram (Armor +125): flat (Feralheart Legguards removal: 962 = 160 x 4.6 + 125 + ...)
	-- Armor enchants not listed are treated as flat and labeled "assumed flat".
	armorEnchants = { [8490] = "multiplied", [1504] = "flat" },
	-- Dire Bear also adds +180 AP and +1240 health (and Predatory Strikes +90 AP at 60).
	-- These are flat and cancel out of gear deltas.

	-- Known buffs (in-game tooltips, 2026-12-01). Their effects are already inside the
	-- effective stats the client reads, so they cancel out of gear deltas. They are used
	-- only to explain the snapshot (armor check, dump). Flat buff armor is not multiplied
	-- by Dire Bear, which multiplies armor from items only.
	knownBuffs = {
		["Mark of the Wild"] = { armor = 385, attributes = 16, resist = 27 },
		["Gift of the Wild"] = { armor = 385, attributes = 16, resist = 27 }, -- assumed equal to Mark of the Wild
		["Warchief's Blessing"] = { health = 300, haste = 0.15, mp5 = 10 },
	},

	-- Heart of the Wild: +4% per rank (5/5 = "+20% health" in the tooltip) in Bear forms.
	-- It works through Stamina: Bear/caster Stamina 397/331 = 1.20, and the Bear - caster
	-- health difference 1995 = 1.05 x (66 Stamina x 10 + 1240) only fits a Stamina multiplier.
	heartOfTheWildStaminaPerRank = 0.04,

	-- Stat conversions used for projecting a gear change onto the equipped snapshot.
	-- The client replaces these with values from the game API where it can (see Client.lua).
	-- A conversion left nil here has no safe default; stats that need it are reported
	-- as not modeled when the client does not provide it.
	conversions = {
		strengthToAP = 2,
		agilityToAP = 0,           -- Bear gains no AP from Agility (Cat does)
		apMultiplier = 1,
		agilityPerCritPct = 20,    -- classic-era level 60 druid, provisional
		agilityPerDodgePct = 20,   -- classic-era level 60 druid, provisional
		agilityToArmor = 2,        -- ARMOR_PER_AGILITY
		staminaToHealth = 10,
		staminaMultiplier = 1,
		itemArmorMultiplier = 1,
		defenseArmorPerPoint = 0,  -- Thick Hide x form multiplier, set by the client
		dodgePerDefense = 0.0004,  -- STAT_PER_DEFENSE 0.04%
		hitRatingPerPct = 10,
		critRatingPerPct = 14,
		hasteRatingPerPct = 10,
		expertiseRatingPerPct = 10,
		-- defenseRatingPerPoint and dodgeRatingPerPct come from the client only.
	},

	-- Rules that make a result "estimated" rather than complete.
	provisional = {
		"fixed Maul fraction 25%",
		"target bleed uptime for Rend and Tear",
		"encounter attack table values are working inputs",
	},

	encounters = {
		["same-level"] = {
			id = "same-level",
			label = "Same-level target",
			level = 60,
			position = "front",
			baseMiss = 0.05,
			targetDodge = 0.05,
			targetParry = 0.05,
			glance = 0.10,
			glanceMultiplier = 0.95,
			targetArmor = 3000,
			critAdjustment = 0,
			bleedUptime = 0.75,    -- share of white hits on bleeding targets in the UBRS log
			-- Incoming pressure for the survival estimate. The percentage change
			-- does not depend on this value; only the displayed seconds do.
			incomingRawDPS = 300,
			incomingMiss = 0.05,   -- used only when Defense is unavailable
		},
		["boss"] = {
			id = "boss",
			label = "Raid boss (+3)",
			level = 63,
			position = "front",
			baseMiss = 0.08,
			targetDodge = 0.065,
			targetParry = 0.14,
			glance = 0.40,
			glanceMultiplier = 0.65,
			targetArmor = 3731,
			critAdjustment = 0,
			bleedUptime = 1.0,     -- tank keeps Lacerate up on a single boss
			incomingRawDPS = 1500,
			incomingMiss = 0.05,
		},
	},
}

ns.Profiles.FeralBear = P
return P
