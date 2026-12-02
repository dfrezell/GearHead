-- GearHead client integration tests against the mock WoW API.
-- Run through tests/run.lua, or directly: luajit tests/client_spec.lua
-- Returns the number of failed cases when loaded by run.lua.

local M = ...
if type(M) ~= "table" then
	local dir = (debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\][^/\\]*$") or ".")
	M = assert(loadfile(dir .. "/run.lua"))("gearhead_test_runner")
end
local Mock = assert(loadfile(M.TESTS .. "/wow_mock.lua"))()

local setfenv = rawget(_G, "setfenv")

local function loadInEnv(path, env)
	local chunk, err
	if setfenv then
		chunk, err = loadfile(path)
		if chunk then setfenv(chunk, env) end
	else
		chunk, err = loadfile(path, "t", env)
	end
	if not chunk then error(err) end
	return chunk
end

-- Standard character: level 60 Dire Bear with the synthetic fixture stats.
local IDS = {
	helm = 100, ringA = 101, ringB = 102, trinket = 103, maul = 104,
	betterHelm = 200, bigMaul = 201, ring = 202, procHelm = 203, apHelm = 204, setHelm = 205, otherMaul = 206,
}

local function fresh(opts)
	opts = opts or {}
	local env = setmetatable({}, { __index = _G })
	local mock = Mock.install(env)
	mock.invalidEvents = opts.invalidEvents

	mock.addItem({ id = IDS.helm, name = "Old Helm", equipLoc = "INVTYPE_HEAD",
		stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 20, RESISTANCE0_NAME = 200 } })
	mock.addItem({ id = IDS.ringA, name = "Ring A", equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 8 } })
	mock.addItem({ id = IDS.ringB, name = "Ring B", equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_AGILITY_SHORT = 6 } })
	mock.addItem({ id = IDS.trinket, name = "Old Trinket", equipLoc = "INVTYPE_TRINKET", stats = {} })
	mock.addItem({ id = IDS.maul, name = "Old Maul", equipLoc = "INVTYPE_2HWEAPON",
		stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 45 } })
	mock.equip(1, IDS.helm); mock.equip(11, IDS.ringA); mock.equip(12, IDS.ringB)
	mock.equip(14, IDS.trinket); mock.equip(16, IDS.maul)

	mock.addItem({ id = IDS.betterHelm, name = "Better Helm", equipLoc = "INVTYPE_HEAD",
		stats = { ITEM_MOD_STRENGTH_SHORT = 20, ITEM_MOD_STAMINA_SHORT = 25, RESISTANCE0_NAME = 250 } })
	mock.addItem({ id = IDS.bigMaul, name = "Big Maul", equipLoc = "INVTYPE_2HWEAPON", cached = false,
		stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 50, ITEM_MOD_STAMINA_SHORT = 10 } })
	mock.addItem({ id = IDS.otherMaul, name = "Other Maul", equipLoc = "INVTYPE_2HWEAPON", cached = false,
		stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 47 } })
	mock.addItem({ id = IDS.ring, name = "New Ring", equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 12 } })
	mock.addItem({ id = IDS.procHelm, name = "Proc Helm", equipLoc = "INVTYPE_HEAD",
		stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 20, RESISTANCE0_NAME = 200 },
		tooltip = { "Equip: Your attacks sometimes summon a tiny storm." } })
	mock.addItem({ id = IDS.apHelm, name = "AP Helm", equipLoc = "INVTYPE_HEAD",
		stats = { ITEM_MOD_ATTACK_POWER_SHORT = 40, RESISTANCE0_NAME = 200 },
		tooltip = { "Equip: +40 Attack Power." } })
	mock.addItem({ id = IDS.setHelm, name = "Set Helm", equipLoc = "INVTYPE_HEAD", setID = 77,
		stats = { ITEM_MOD_STRENGTH_SHORT = 15, RESISTANCE0_NAME = 200 } })

	if opts.setup then opts.setup(mock, env) end

	local ns = {}
	for _, rel in ipairs(M.tocFiles()) do
		loadInEnv(M.ADDON .. "/" .. rel, env)("GearHead", ns)
	end
	mock.fire("ADDON_LOADED", "GearHead")
	mock.fire("PLAYER_LOGIN")
	return mock, env, ns
end

local function slash(env, msg) env.SlashCmdList.GEARHEAD(msg) end

-- Run Client.compare directly and capture reports.
local function compareDirect(ns, input)
	local reports = {}
	ns.Client.compare(input, function(r) reports[#reports + 1] = r end)
	return reports
end

---------------------------------------------------------------------------
local cases = {}
local function case(name, fn) cases[#cases + 1] = { name = name, fn = fn } end

local function newT()
	local t = { failures = {} }
	function t.ok(label, cond, detail)
		if not cond then t.failures[#t.failures + 1] = label .. (detail and (": " .. tostring(detail)) or "") end
	end
	function t.eq(label, expected, actual)
		t.ok(label, expected == actual, string.format("expected %s, got %s", tostring(expected), tostring(actual)))
	end
	function t.has(label, haystack, needle)
		t.ok(label, haystack:find(needle, 1, true) ~= nil, "missing '" .. needle .. "'")
	end
	function t.lacks(label, haystack, needle)
		t.ok(label, haystack:find(needle, 1, true) == nil, "unexpected '" .. needle .. "'")
	end
	return t
end

case("addon loads and registers the slash command", function(t)
	local _, env, ns = fresh()
	t.eq("slash handler", "function", type(env.SlashCmdList.GEARHEAD))
	t.eq("slash text", "/gearhead", env.SLASH_GEARHEAD1)
	t.eq("saved variables created", "table", type(env.GearHeadDB))
	t.eq("default encounter", "boss", env.GearHeadDB.encounter)
	t.eq("settings bound to saved variables", env.GearHeadDB, ns.settings)
end)

case("unknown events do not break loading", function(t)
	local _, env = fresh({ invalidEvents = { TRAIT_CONFIG_UPDATED = true } })
	t.eq("slash handler", "function", type(env.SlashCmdList.GEARHEAD))
end)

case("/gearhead test runs the shared suite in game", function(t)
	local mock, env = fresh()
	slash(env, "test")
	t.has("passes", mock.allText(), "all reference cases passed")
	t.lacks("no failures", mock.allText(), "FAIL")
end)

case("/gearhead status reports context", function(t)
	local mock, env = fresh()
	slash(env, "status")
	local text = mock.allText()
	t.has("build", text, "1.60.1.71139")
	t.has("form", text, "Bear (form 8)")
	t.has("talent config", text, "talent config: 1234")
	t.has("encounter", text, "Raid boss (+3)")
	t.has("glance from client", text, "client (skill 300 vs defense 315)")
	t.has("nothing unavailable", text, "Unavailable inputs: none")
	t.has("buffs listed", text, "Buffs: Dire Bear Form")
end)

case("snapshot reads effective stats and client rating conversions", function(t)
	local _, _, ns = fresh()
	local snap = ns.Client.captureSnapshot()
	t.eq("ap", 700, snap.stats.ap)
	t.eq("strength", 200, snap.stats.strength)
	t.eq("weapon DPS from main hand", 45, snap.stats.weaponDPS)
	t.ok("crit fraction", math.abs(snap.stats.crit - 0.20) < 1e-9)
	t.eq("hit rating per pct", 10, snap.conversions.hitRatingPerPct)
	t.eq("crit rating per pct", 14, snap.conversions.critRatingPerPct)
	t.eq("empty trinket slot is known empty", false, snap.equipped[13])
end)

case("conversions come from the client API", function(t)
	local _, _, ns = fresh()
	local snap = ns.Client.captureSnapshot()
	local c, src = snap.conversions, snap.conversionSource
	t.eq("strength to AP", 2, c.strengthToAP)
	t.eq("strength source", "GetAttackPowerForStat", src.strengthToAP)
	t.eq("agility to AP in Bear", 0, c.agilityToAP)
	t.ok("agility per crit", math.abs(c.agilityPerCritPct - 20) < 1e-9, c.agilityPerCritPct)
	t.ok("agility per dodge", math.abs(c.agilityPerDodgePct - 20) < 1e-9, c.agilityPerDodgePct)
	t.eq("health per stamina", 10, c.staminaToHealth)
	t.eq("Bear stamina multiplier", 1.2, c.staminaMultiplier)
	t.eq("item armor sum", 200, snap.itemArmor)
	t.eq("Dire Bear item armor multiplier", 4.6, c.itemArmorMultiplier)
	t.ok("Thick Hide armor per Defense", math.abs(c.defenseArmorPerPoint - 9.2) < 1e-9, c.defenseArmorPerPoint)
	t.eq("defense rating per point", 1.5, c.defenseRatingPerPoint)
	t.eq("dodge rating per pct", 12, c.dodgeRatingPerPct)
	t.eq("defense skill", 315, snap.stats.defense)
	t.ok("armor check balances", math.abs(snap.armorCheck.residual) < 1e-9, snap.armorCheck.residual)
end)

case("talent ranks are read from the trait config", function(t)
	local mock, env, ns = fresh()
	local snap = ns.Client.captureSnapshot()
	t.eq("Savage Fury", 2, snap.talents.savageFury)
	t.eq("Rend and Tear", 5, snap.talents.rendAndTear)
	t.eq("Natural Instinct read via its \"Natural Instincts\" spelling", 2, snap.talents.naturalInstinct)
	t.eq("Natural Instinct source", "client", snap.talentSource.naturalInstinct)
	t.eq("source", "client", snap.talentSource.thickHide)
	slash(env, "status")
	t.has("talents shown", mock.allText(), "Savage Fury 2")
	t.lacks("not assumed", mock.allText(), "(assumed)")
	t.has("Maul multiplier on a boss (100% bleed uptime)", mock.allText(), "Maul multiplier: x1.265")
	t.has("Maul crit shown", mock.allText(), "Maul crit x2.20 (Natural Instinct)")
	t.eq("Heart of the Wild 5/5 -> Stamina x1.2", 1.2, snap.conversions.staminaMultiplier)
	t.eq("stamina multiplier source", "Heart of the Wild 5 (Bear form)", snap.conversionSource.staminaMultiplier)
	mock.talents["Savage Fury"] = 0
	mock.talents["Heart of the Wild"] = 2
	snap = ns.Client.captureSnapshot()
	t.eq("untaken talent reads as 0, not assumed", 0, snap.talents.savageFury)
	t.ok("Heart of the Wild 2/5 -> Stamina x1.08", math.abs(snap.conversions.staminaMultiplier - 1.08) < 1e-12)
end)

case("talent ranks fall back to assumptions without C_Traits", function(t)
	local mock, env, ns = fresh({ setup = function(m) m.remove("C_Traits") end })
	local snap = ns.Client.captureSnapshot()
	t.eq("no client ranks", nil, snap.talents.savageFury)
	t.eq("assumed rank used", 2, ns.Compare.talentRank(snap, ns.Profiles.FeralBear, "savageFury"))
	slash(env, "status")
	t.has("assumed shown", mock.allText(), "Savage Fury 2 (assumed)")
end)

case("defense rating adds Thick Hide armor, dodge, and incoming miss", function(t)
	local mock, _, ns = fresh({ setup = function(m)
		m.addItem({ id = 210, name = "Defender Helm", equipLoc = "INVTYPE_HEAD",
			stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 20, RESISTANCE0_NAME = 200,
				ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 15 } })
	end })
	local r = compareDirect(ns, { link = mock.link(210) })[1].options[1]
	-- +15 rating / 1.5 = +10 Defense, all above 300: +10 x 9.2 armor, +0.4% dodge.
	t.eq("defense", 325, r.projected.stats.defense)
	t.ok("armor +92", math.abs(r.projected.stats.armor - (2086 + 92)) < 1e-9, r.projected.stats.armor)
	t.ok("dodge +0.4%", math.abs(r.projected.stats.dodge - 0.154) < 1e-12, r.projected.stats.dodge)
	t.ok("incoming miss +0.4%", math.abs(r.cand.incomingMiss - r.base.incomingMiss - 0.004) < 1e-12)
	t.ok("survival improves", r.delta.survival > 0)
	t.eq("not partial", "estimated", r.status)
end)

case("resistance gear counts only when the fight has magic damage", function(t)
	local mock, env, ns = fresh({ setup = function(m)
		m.addItem({ id = 220, name = "Fire Helm", equipLoc = "INVTYPE_HEAD",
			stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 20, RESISTANCE0_NAME = 200, RESISTANCE2_NAME = 40 } })
	end })
	local r = compareDirect(ns, { link = mock.link(220) })[1].options[1]
	t.eq("fire resistance projected", 70, r.projected.stats.resist_fire)
	t.ok("no survival change with physical-only damage", math.abs(r.delta.survival) < 1e-9, r.delta.survival)
	t.eq("not partial", "estimated", r.status)
	slash(env, "magic fire 50")
	t.eq("magic share", 0.5, ns.settings.magicShare)
	r = compareDirect(ns, { link = mock.link(220) })[1].options[1]
	t.ok("survival improves in a fire fight", r.delta.survival > 0, r.delta.survival)
	-- 30 -> 70 fire resistance vs level 63: 0.75 x R / 315.
	t.ok("resist reduction", math.abs(r.cand.magicReduction - 0.75 * 70 / 315) < 1e-12)
	slash(env, "status")
	t.has("encounter shows magic", mock.allText(), "incoming 50% fire")
	slash(env, "magic lava 50")
	t.has("bad school rejected", mock.allText(), "usage: /gearhead magic")
	slash(env, "magic off")
	t.eq("magic off", 0, ns.settings.magicShare)
end)

case("HP5 adds in-combat regeneration to survival", function(t)
	local mock, _, ns = fresh({ setup = function(m)
		m.player.regen = { outOfCombat = 9.2, combat = 2 }
		m.addItem({ id = 221, name = "Regen Helm", equipLoc = "INVTYPE_HEAD",
			stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 20, RESISTANCE0_NAME = 200, ITEM_MOD_HEALTH_REGEN_SHORT = 10 } })
	end })
	local snap = ns.Client.captureSnapshot()
	t.eq("combat regen read", 2, snap.stats.combatRegen)
	local r = compareDirect(ns, { link = mock.link(221) })[1].options[1]
	t.eq("+10 HP5 = +2 health/s", 4, r.projected.stats.combatRegen)
	t.ok("survival improves", r.delta.survival > 0)
	t.ok("DPS unchanged", math.abs(r.delta.dps) < 1e-9)
	t.eq("not partial", "estimated", r.status)
end)

case("defense rating without a conversion is reported, not dropped", function(t)
	local mock, _, ns = fresh({ setup = function(m)
		m.ratingPerPct[2] = nil
		m.addItem({ id = 211, name = "Defender Helm", equipLoc = "INVTYPE_HEAD",
			stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 20, RESISTANCE0_NAME = 200,
				ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 15 } })
	end })
	local r = compareDirect(ns, { link = mock.link(211) })[1].options[1]
	t.eq("partial", "partial", r.status)
	t.has("listed", table.concat(r.unsupported, "|"), "defense rating")
	t.eq("defense unchanged", 315, r.projected.stats.defense)
end)

case("conversions fall back to the profile in caster form and without APIs", function(t)
	local mock, _, ns = fresh({ setup = function(m)
		m.remove("GetCritChanceFromStat"); m.remove("GetAttackPowerForStat")
	end })
	mock.player.formID = nil
	local snap = ns.Client.captureSnapshot()
	t.eq("no client strength conversion", nil, snap.conversions.strengthToAP)
	t.eq("no Bear stamina multiplier", nil, snap.conversions.staminaMultiplier)
	t.eq("caster item armor multiplier", 1, snap.conversions.itemArmorMultiplier)
	local proj = ns.Loadout.project(snap, { strength = 10 }, ns.Profiles.FeralBear)
	t.eq("profile default strength to AP", 720, proj.stats.ap)
end)

case("paw check compares the formula with the character sheet", function(t)
	local mock, env, ns = fresh()
	local snap = ns.Client.captureSnapshot()
	t.ok("model paw", math.abs(snap.pawCheck.model - 237.5) < 1e-9, snap.pawCheck.model)
	t.eq("sheet paw", 237.5, snap.pawCheck.sheet)
	slash(env, "status")
	t.has("paw line", mock.allText(), "Paw check: model avg hit 237.5 vs sheet 237.5 (+0.0%)")
	t.lacks("no mismatch", mock.allText(), "MISMATCH")
	mock.clearChat()
	mock.player.damageMin, mock.player.damageMax = 300, 340
	mock.player.attackSpeed = 2.0
	slash(env, "dump chat")
	t.has("paw mismatch flagged", mock.allText(), "MISMATCH")
	t.has("swing line", mock.allText(), "Swing check: model 2.500s vs sheet 2.000s")
	t.has("conversion source shown", mock.allText(), "(GetCritChanceFromStat)")
	t.has("armor check shown", mock.allText(), "Armor check: 4.6 x (items 200 + Thick Hide 210) + Agility 200 = 2086; sheet 2086; unexplained +0")
end)

case("compare a cached armor piece", function(t)
	local mock, env, ns = fresh()
	local reports = compareDirect(ns, { link = mock.link(IDS.betterHelm) })
	t.eq("delivered synchronously", 1, #reports)
	local r = reports[1].options[1]
	t.eq("displaces helm", 1, r.option.displaced[1].slot)
	t.eq("projected AP +20", 720, r.projected.stats.ap)
	-- +5 Stamina x 1.2 Bear multiplier x 10 health.
	t.ok("projected max health +60", math.abs(r.projected.stats.maxHealth - 4560) < 1e-9, r.projected.stats.maxHealth)
	-- +50 item armor x Dire Bear 4.6.
	t.ok("projected armor +230", math.abs(r.projected.stats.armor - 2316) < 1e-9, r.projected.stats.armor)
	t.ok("DPS gain", r.delta.dps > 0)
	t.ok("survival gain", r.delta.survival > 0)
	t.eq("verdict", "upgrade", r.verdict)
	t.eq("status estimated", "estimated", r.status)

	slash(env, "compare " .. mock.link(IDS.betterHelm))
	local text = mock.allText()
	t.has("label", text, "Swing DPS estimate")
	t.has("verdict shown", text, "UPGRADE")
	t.has("assumptions shown", text, "Maul 25% of swings")
	t.lacks("no waiting message when cached", text, "waiting for item data")
end)

case("compare waits for item data, then reports", function(t)
	local mock, env = fresh()
	slash(env, "compare " .. mock.link(IDS.bigMaul))
	t.has("pending message", mock.allText(), "waiting for item data")
	t.lacks("no result yet", mock.allText(), "Swing DPS estimate")
	mock.flush()
	t.has("result after load", mock.allText(), "Swing DPS estimate")
	t.has("weapon upgrade", mock.allText(), "UPGRADE")
end)

case("superseded request is dropped (cancel)", function(t)
	local mock, _, ns = fresh()
	local first = compareDirect(ns, { link = mock.link(IDS.bigMaul) })
	local second = compareDirect(ns, { link = mock.link(IDS.otherMaul) })
	mock.flush()
	t.eq("first never delivered", 0, #first)
	t.eq("second delivered", 1, #second)
	t.eq("second is the latest item", "Other Maul", second[1] and second[1].candidate.name)
end)

case("superseded request is dropped (late response, no cancel)", function(t)
	local mock, _, ns = fresh()
	mock.ignoreCancel = true
	ns.debugEnabled = true
	local first = compareDirect(ns, { link = mock.link(IDS.bigMaul) })
	ns.Client.cancelLoad = nil -- the first load cannot be cancelled; only the token protects it
	local second = compareDirect(ns, { link = mock.link(IDS.otherMaul) })
	mock.flush()
	t.eq("late first response dropped", 0, #first)
	t.eq("second delivered once", 1, #second)
	t.has("debug trace explains the drop", table.concat(ns.debugLines, " | "), "superseded")
end)

case("ring with two occupied slots shows both options", function(t)
	local mock, env, ns = fresh()
	local reports = compareDirect(ns, { link = mock.link(IDS.ring) })
	t.eq("two options", 2, #reports[1].options)
	t.eq("option 1 slot", 11, reports[1].options[1].option.slots[1])
	t.eq("option 2 slot", 12, reports[1].options[2].option.slots[1])
	slash(env, "compare " .. mock.link(IDS.ring))
	t.has("option labels", mock.allText(), "Option 2: replace Finger 2")
end)

case("unmodeled equip effect gives a partial result", function(t)
	local mock, _, ns = fresh()
	local r = compareDirect(ns, { link = mock.link(IDS.procHelm) })[1].options[1]
	t.eq("partial", "partial", r.status)
	t.has("effect listed", table.concat(r.unsupported, "|"), "tiny storm")
end)

case("equip line already covered by item stats is not flagged", function(t)
	local mock, _, ns = fresh()
	local r = compareDirect(ns, { link = mock.link(IDS.apHelm) })[1].options[1]
	t.eq("estimated, not partial", "estimated", r.status)
	-- +40 AP from the new helm, -20 AP from the displaced helm's 10 Strength.
	t.eq("AP projected", 720, r.projected.stats.ap)
end)

case("set item is flagged as partial", function(t)
	local mock, _, ns = fresh()
	local r = compareDirect(ns, { link = mock.link(IDS.setHelm) })[1].options[1]
	t.eq("partial", "partial", r.status)
	t.has("set noted", table.concat(r.unsupported, "|"), "set bonus")
end)

case("missing API is reported as unavailable, never zero", function(t)
	local mock, env, ns = fresh({ setup = function(m) m.remove("GetExpertise") end })
	slash(env, "status")
	t.has("status lists expertise", mock.allText(), "expertise: GetExpertise is not available")
	local r = compareDirect(ns, { link = mock.link(IDS.betterHelm) })[1].options[1]
	t.eq("baseline DPS unavailable", nil, r.base.dps)
	t.eq("status", "unavailable", r.status)
	ns.settings.dpsShare = 0
	r = compareDirect(ns, { link = mock.link(IDS.betterHelm) })[1].options[1]
	t.ok("survival-only split still scores", r.score ~= nil)
end)

case("restricted (secret) values are unavailable", function(t)
	local _, _, ns = fresh({ setup = function(m, env)
		local secret = {}
		env.issecretvalue = function(v) return v == secret end
		env.GetDodgeChance = function() return secret end
	end })
	local snap = ns.Client.captureSnapshot()
	t.eq("dodge unavailable", nil, snap.stats.dodge)
	t.ok("reason recorded", snap.unavailable.dodge ~= nil)
end)

case("caster form is flagged", function(t)
	local mock, env, ns = fresh()
	mock.player.formID = nil
	local r = compareDirect(ns, { link = mock.link(IDS.betterHelm) })[1].options[1]
	t.eq("partial when not in Bear", "partial", r.status)
	slash(env, "status")
	t.has("warning", mock.allText(), "not in Bear form")
end)

case("profile and split commands validate input", function(t)
	local mock, env, ns = fresh()
	slash(env, "split 150")
	t.eq("rejected split leaves setting", 0.5, ns.settings.dpsShare)
	t.has("usage", mock.allText(), "usage: /gearhead split")
	slash(env, "split 70")
	t.ok("split set", math.abs(ns.settings.dpsShare - 0.7) < 1e-12)
	slash(env, "profile same-level")
	t.eq("profile set", "same-level", ns.settings.encounter)
	slash(env, "profile raid")
	t.eq("bad profile rejected", "same-level", ns.settings.encounter)
	t.eq("saved", "same-level", env.GearHeadDB.encounter)
end)

case("result updates after an equipment change", function(t)
	local mock, env = fresh()
	slash(env, "compare " .. mock.link(IDS.betterHelm))
	mock.clearChat()
	mock.equip(1, IDS.betterHelm)
	mock.fire("PLAYER_EQUIPMENT_CHANGED", 1, false)
	t.eq("debounced", 1, #mock.timers)
	mock.runTimers()
	t.has("re-ran", mock.allText(), "Swing DPS estimate")
	t.has("now identical -> tie", mock.allText(), "TIE")
end)

case("equipping the compared item prints a prediction check", function(t)
	local mock, env = fresh()
	slash(env, "compare " .. mock.link(IDS.betterHelm))
	mock.clearChat()
	-- Equip it: the sheet gains exactly the projected armor (+50 x 4.6) and AP (+20).
	mock.equip(1, IDS.betterHelm)
	mock.player.armor = 2086 + 230
	mock.player.apBase = 720
	mock.fire("PLAYER_EQUIPMENT_CHANGED", 1, false)
	mock.runTimers()
	local text = mock.allText()
	t.has("header", text, "Prediction check after equipping")
	t.has("armor matches", text, "armor      predicted 2316.0 actual 2316.0 (+0.0)")
	t.has("ap matches", text, "ap         predicted 720.0 actual 720.0 (+0.0)")
	-- Stamina was not changed in the mock, so health shows the miss.
	t.has("max health difference shown", text, "maxHealth  predicted 4560.0 actual 4500.0 (-60.0)")
	mock.clearChat()
	mock.fire("PLAYER_EQUIPMENT_CHANGED", 1, false)
	mock.runTimers()
	t.lacks("checked only once", mock.allText(), "Prediction check")
end)

case("white +N Armor lines count as item armor (multiplied)", function(t)
	local mock, _, ns = fresh({ setup = function(m)
		-- Like Feralheart Pauldrons: GetItemStats 186 = 136 base + 50 bonus.
		m.addItem({ id = 240, name = "Bonus Helm", equipLoc = "INVTYPE_HEAD",
			stats = { RESISTANCE0_NAME = 186, ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 20 },
			tooltip = { "136 Armor", "+10 Strength", "+20 Stamina", "+50 Armor" } })
	end })
	local item = ns.Client.readItem(mock.link(240))
	t.eq("item armor is the full total", 186, item.stats.armor)
	t.eq("no separate bonus armor", nil, item.stats.bonusArmor)
	local r = compareDirect(ns, { link = mock.link(240) })[1].options[1]
	-- Old helm 200 -> 186, all x4.6: -14 x 4.6 = -64.4
	t.ok("armor delta", math.abs(r.projected.stats.armor - (2086 - 14 * 4.6)) < 1e-6, r.projected.stats.armor)
end)

case("set pieces: only a change in pieces worn is flagged", function(t)
	local mock, _, ns = fresh({ setup = function(m)
		m.addItem({ id = 250, name = "Raiment Helm", equipLoc = "INVTYPE_HEAD", setID = 90,
			stats = { RESISTANCE0_NAME = 200, ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 20 },
			tooltip = { "200 Armor", "Test Raiment (2/8)" } })
		m.addItem({ id = 251, name = "Raiment Helm II", equipLoc = "INVTYPE_HEAD", setID = 90,
			stats = { RESISTANCE0_NAME = 210, ITEM_MOD_STRENGTH_SHORT = 12, ITEM_MOD_STAMINA_SHORT = 20 },
			tooltip = { "210 Armor", "Test Raiment (2/8)" } })
		m.equip(1, 250)
	end })
	local same = compareDirect(ns, { link = mock.link(251) })[1].options[1]
	t.eq("same set swap is not partial", "estimated", same.status)
	local away = compareDirect(ns, { link = mock.link(IDS.betterHelm) })[1].options[1]
	t.eq("leaving the set is partial", "partial", away.status)
	t.has("pieces change shown", table.concat(away.unsupported, "|"), "Test Raiment pieces 2 -> 1: set bonuses at that threshold may be lost")
end)

case("caster form: no Thick Hide armor, no form multiplier, no paw check", function(t)
	local mock, env, ns = fresh({ setup = function(m)
		m.player.formID = nil
		-- Caster: helm 200 + Agility 200, nothing multiplied, Thick Hide inactive.
		m.player.armor = 400
	end })
	local snap = ns.Client.captureSnapshot()
	t.eq("Thick Hide armor", 0, snap.armorCheck.thickHide)
	t.eq("Defense adds no Thick Hide armor", 0, snap.conversions.defenseArmorPerPoint)
	t.ok("armor check exact", math.abs(snap.armorCheck.residual) < 1e-9, snap.armorCheck.residual)
	t.eq("paw check not applicable", true, snap.pawCheck.notBear)
	slash(env, "dump chat")
	t.has("paw n/a", mock.allText(), "Paw check: n/a (not in Bear form")
	t.lacks("no mismatch", mock.allText(), "MISMATCH")
end)

case("/gearhead item all summarizes every slot", function(t)
	local mock, env = fresh({ setup = function(m)
		m.addItem({ id = 230, name = "Kitted Chest", equipLoc = "INVTYPE_CHEST", stats = { RESISTANCE0_NAME = 300 },
			enchant = { id = 1843, text = "Enchanted: Stamina +5 and Armor +40" } })
		m.equip(5, 230)
		m.addItem({ id = 240, name = "Bonus Helm", equipLoc = "INVTYPE_HEAD",
			stats = { RESISTANCE0_NAME = 186 }, tooltip = { "136 Armor", "+50 Armor" } })
		m.addItem({ id = 241, name = "Odd Cloak", equipLoc = "INVTYPE_CLOAK",
			stats = { RESISTANCE0_NAME = 90 }, tooltip = { "60 Armor", "+20 Armor" } })
		m.equip(1, 240); m.equip(15, 241)
	end })
	slash(env, "item all")
	local text = mock.named.GearHeadOutputFrame.Edit.text
	t.has("armor lines", text, "[1] Bonus Helm: armor 136 + 50 = 186")
	t.has("unknown armor enchant assumed flat", text,
		"[5] Kitted Chest: armor 300; enchant 1843 \"Enchanted: Stamina +5 and Armor +40\" -> enchantArmorFlat 40, stamina 5 (armor assumed flat)")
	t.has("mismatch flagged", text, "[15] Odd Cloak: armor 90; ARMOR LINES DO NOT ADD UP (base 60, bonus 20)")
	t.has("totals", text, "Totals: item armor 576, armor kits 0 (multiplied), flat armor enchants 40")
	t.has("flag count", text, "Flagged: 2")
end)

case("percentage equip lines become stats; bonus-only armor is labeled", function(t)
	local mock, env, ns = fresh({ setup = function(m)
		m.addItem({ id = 260, name = "Hit Mask", equipLoc = "INVTYPE_HEAD",
			stats = { RESISTANCE0_NAME = 132, ITEM_MOD_STAMINA_SHORT = 20 },
			tooltip = { "132 Armor", "Equip: Improves your chance to hit by 2.0%.", "Equip: Improves your chance to get a critical strike by 1.0%." } })
		m.addItem({ id = 261, name = "Armor Ring", equipLoc = "INVTYPE_FINGER",
			stats = { RESISTANCE0_NAME = 100 }, tooltip = { "+100 Armor" } })
		m.addItem({ id = 262, name = "Dodge Trinket", equipLoc = "INVTYPE_TRINKET",
			stats = {}, tooltip = { "Use: Increases your chance to Dodge by 5% for 15 sec. (5 |4Min:Min; Cooldown)" } })
		m.equip(1, 260); m.equip(11, 261); m.equip(13, 262)
	end })
	local mask = ns.Client.readItem(mock.link(260))
	t.eq("hit read", 2, mask.stats.hitPct)
	t.eq("crit read", 1, mask.stats.critPct)
	t.eq("not flagged", 0, #mask.unsupported)
	local r = compareDirect(ns, { link = mock.link(IDS.betterHelm) })[1].options[1]
	t.ok("swap loses 2% hit", math.abs(r.projected.stats.hit - (0 - 0.02)) < 1e-12, r.projected.stats.hit)
	t.eq("not partial", "estimated", r.status)
	slash(env, "item all")
	local text = mock.named.GearHeadOutputFrame.Edit.text
	t.has("equip read shown", text, "equip -> hitPct 2")
	t.has("ring armor is item armor", text, "[11] Armor Ring: armor 0 + 100 = 100")
	t.has("grammar escape cleaned", text, "(5 Min Cooldown)")
end)

case("dump shows armor parts and buffs", function(t)
	local mock, env = fresh()
	slash(env, "dump chat")
	t.has("UnitArmor parts", mock.allText(), "UnitArmor: baseline 2086, effective 2086")
	t.has("buffs", mock.allText(), "Buffs: Dire Bear Form")
end)

case("armor check subtracts known flat buff armor", function(t)
	local mock, env, ns = fresh({ setup = function(m)
		m.player.buffs = { "Dire Bear Form", "Mark of the Wild", "Warchief's Blessing" }
		m.player.armor = 2086 + 385
	end })
	local snap = ns.Client.captureSnapshot()
	t.eq("buff armor", 385, snap.armorCheck.buffs)
	t.ok("balances with Mark of the Wild", math.abs(snap.armorCheck.residual) < 1e-9, snap.armorCheck.residual)
	slash(env, "dump chat")
	t.has("buff shown in breakdown", mock.allText(), "+ buffs 385 (Mark of the Wild)")
	-- Flat buffs cancel out of gear deltas: the same swap gives the same armor change.
	local r = compareDirect(ns, { link = mock.link(IDS.betterHelm) })[1].options[1]
	t.ok("armor delta unaffected by buffs", math.abs(r.projected.stats.armor - snap.stats.armor - 230) < 1e-9)
end)

local function withEnchantedChest(m)
	m.addItem({ id = 230, name = "Kitted Chest", equipLoc = "INVTYPE_CHEST",
		stats = { RESISTANCE0_NAME = 300 },
		enchant = { id = 8490, text = "Enchanted: Stamina +5 and Armor +40",
			stats = { RESISTANCE0_NAME = 40, ITEM_MOD_STAMINA_SHORT = 5 } } })
	m.addItem({ id = 231, name = "Plain Chest", equipLoc = "INVTYPE_CHEST", stats = { RESISTANCE0_NAME = 300 } })
	m.equip(5, 230)
	-- 4.6 x (items 500 + Thick Hide 210) + 4.6 x enchant 40 + Agility 200
	m.player.armor = 4.6 * 710 + 4.6 * 40 + 200
end

case("enchants on equipped items are read and lost in a swap", function(t)
	local mock, env, ns = fresh({ setup = withEnchantedChest })
	local snap = ns.Client.captureSnapshot()
	local chest = snap.equipped[5]
	t.eq("enchant id", 8490, chest.enchant.id)
	t.eq("kit armor is multiplied", "multiplied", chest.enchant.armorKind)
	t.eq("enchant armor added", 40, chest.stats.enchantArmor)
	t.eq("enchant stamina added", 5, chest.stats.stamina)
	t.ok("armor check balances with enchants", math.abs(snap.armorCheck.residual) < 1e-6, snap.armorCheck.residual)
	local r = compareDirect(ns, { link = mock.link(231) })[1].options[1]
	t.ok("loses 40 x 4.6 armor", math.abs(r.projected.stats.armor - (snap.stats.armor - 184)) < 1e-6, r.projected.stats.armor)
	t.ok("loses 5 x 1.2 stamina", math.abs(r.projected.stats.stamina - (snap.stats.stamina - 6)) < 1e-9)
	t.has("note", table.concat(r.notes, "|"), "swap loses the Chest enchant (Enchanted: Stamina +5 and Armor +40)")
	slash(env, "compare " .. mock.link(231))
	t.has("note shown", mock.allText(), "Note: swap loses the Chest enchant")
end)

case("enchant stats already in GetItemStats are not counted twice", function(t)
	local _, _, ns = fresh({ setup = function(m) withEnchantedChest(m); m.statsIncludeEnchant = true end })
	local chest = ns.Client.captureSnapshot().equipped[5]
	t.eq("included", true, chest.enchant.includedInItemStats)
	t.eq("armor from item stats", 340, chest.stats.armor)
	t.eq("no separate enchant armor", nil, chest.stats.enchantArmor)
	t.eq("stamina once", 5, chest.stats.stamina)
end)

case("/gearhead item shows how an item is read", function(t)
	local mock, env = fresh({ setup = withEnchantedChest })
	slash(env, "item 5")
	local text = mock.named.GearHeadOutputFrame.Edit.text
	t.has("raw key", text, "RESISTANCE0_NAME = 300")
	t.has("enchant", text, "Enchant 8490: Enchanted: Stamina +5 and Armor +40")
	t.has("enchant source", text, "added from the enchant text")
	t.has("tooltip line type", text, "15: Enchanted:")
	slash(env, "item 13")
	t.has("empty slot", mock.allText(), "slot 13 is empty")
	slash(env, "item")
	t.has("usage", mock.allText(), "usage: /gearhead item")
end)

case("item ID input and unknown items", function(t)
	local mock, env = fresh()
	slash(env, "compare " .. IDS.betterHelm)
	t.has("item ID resolves", mock.allText(), "UPGRADE")
	mock.clearChat()
	slash(env, "compare 99999")
	mock.flush()
	t.has("unknown item reported", mock.allText(), "not found")
	slash(env, "compare")
	t.has("usage", mock.allText(), "usage: /gearhead compare")
end)

case("debug, dump, and weights commands", function(t)
	local mock, env, ns = fresh()
	slash(env, "debug on")
	t.eq("debug on", true, ns.debugEnabled)
	t.eq("debug saved", true, env.GearHeadDB.debug)
	slash(env, "compare " .. mock.link(IDS.betterHelm))
	t.has("trace lines", mock.allText(), "[debug] request")
	mock.clearChat()
	slash(env, "dump")
	local win = mock.named.GearHeadOutputFrame
	t.ok("dump window created", win ~= nil)
	t.ok("dump window shown", win and win.shown)
	local text = win and win.Edit and win.Edit.text or ""
	t.has("window lists main hand", text, "[16] [Old Maul]")
	t.lacks("window text has no color codes", text, "|c")
	t.lacks("window text has no hyperlink codes", text, "|H")
	t.has("chat gets one summary line pointing to the window", mock.chatText(), "dump: snapshot of")
	t.eq("exactly one chat line", 1, #mock.chat)
	t.lacks("dump not printed to chat", mock.chatText(), "[16]")
	mock.clearChat()
	slash(env, "dump chat")
	t.has("dump chat prints lines", mock.chatText(), "[16]")
	t.eq("Escape closes the window", "GearHeadOutputFrame", env.UISpecialFrames[1])
	slash(env, "weights")
	t.has("weights", mock.allText(), "+1% expertise")
	slash(env, "debug off")
	t.eq("debug off", false, ns.debugEnabled)
end)

case("/gearhead talents reports contributions, unmodeled talents, and accounting", function(t)
	local mock, env, ns = fresh()
	slash(env, "talents")
	local text = mock.named.GearHeadOutputFrame.Edit.text
	t.has("header", text, "Talent contributions")
	t.has("Naturalist row: +10% DPS", text, "Naturalist           5/5    +10.00%")
	t.has("Natural Reaction next point", text, "Natural Reaction *   0/5")
	t.has("understated footnote", text, "* Rend and Tear: also Lacerate hits and ticks and Primal Bite")
	t.has("understated marker on the row", text, "Rend and Tear *")
	t.has("unmodeled section", text, "Taken talents not quantified:")
	t.has("Ferocity noted", text, "Ferocity 5/5: Rage cost")
	t.has("Genesis noted", text, "Genesis 5/5: periodic damage")
	t.lacks("modeled talents not listed as unquantified", text, "Naturalist 5/5:")
	t.has("accounting", text, "Sheet accounting")
	t.has("summary", mock.chatText(), "talents: best per point:")
	local snap = ns.Client.captureSnapshot()
	t.eq("all taken talents recorded", 5, snap.allTalents["Ferocity"].rank)
	t.eq("untaken talents not recorded", nil, snap.allTalents["Natural Reaction"])
end)

case("every command opens the window and writes one chat line", function(t)
	local mock, env = fresh()
	for _, cmd in ipairs({ "help", "test", "status", "dump", "weights", "talents", "item all", "item 1", "profile boss",
		"split 60", "magic off", "debug off", "log", "compare " .. mock.link(IDS.betterHelm) }) do
		mock.clearChat()
		local win = mock.named.GearHeadOutputFrame
		if win then win.shown = false end
		slash(env, cmd)
		t.eq(cmd .. ": one chat line", 1, #mock.chat)
		t.ok(cmd .. ": window shown", mock.named.GearHeadOutputFrame and mock.named.GearHeadOutputFrame.shown)
	end
	-- Bare "/gearhead" (empty or whitespace message) shows help without erroring.
	for _, msg in ipairs({ "", "   " }) do
		mock.clearChat()
		slash(env, msg)
		t.eq("bare /gearhead '" .. msg .. "': no error", 0, #mock.errors)
		t.has("bare /gearhead shows help", mock.allText(), "/gearhead status")
		t.eq("bare /gearhead: one chat line", 1, #mock.chat)
	end
	mock.clearChat()
	slash(env, "status chat")
	t.ok("'chat' suffix prints the full output to chat", #mock.chat > 5, #mock.chat)
	t.has("status in chat", mock.chatText(), "Unavailable inputs")
end)

case("async compare: one waiting line, then one result line; equip update is one window", function(t)
	local mock, env = fresh()
	slash(env, "compare " .. mock.link(IDS.bigMaul))
	t.eq("waiting line only", 1, #mock.chat)
	mock.flush()
	t.eq("result adds one line", 2, #mock.chat)
	t.has("verdict in chat", mock.chat[2], "compare: Big Maul: UPGRADE")
	mock.clearChat()
	mock.equip(16, IDS.bigMaul)
	mock.fire("PLAYER_EQUIPMENT_CHANGED", 16, false)
	mock.runTimers()
	t.eq("one chat line for the update", 1, #mock.chat)
	local text = mock.named.GearHeadOutputFrame.Edit.text
	t.has("prediction check in the update window", text, "Prediction check after equipping")
	t.has("refreshed comparison in the same window", text, "Swing DPS estimate")
end)

case("handler errors are caught and sent to the error handler", function(t)
	local mock, env, ns = fresh()
	ns.Commands.handlers.boom = function() error("kaboom") end
	slash(env, "boom")
	t.has("chat error", mock.allText(), "error in 'boom'")
	t.eq("error handler called", 1, #mock.errors)
	slash(env, "nope")
	t.has("unknown command", mock.allText(), "unknown command 'nope'")
end)

---------------------------------------------------------------------------
-- Item tooltips
---------------------------------------------------------------------------
local function sameColor(a, b) return a[1] == b[1] and a[2] == b[2] and a[3] == b[3] end

-- Every line with a percentage on the right is green when positive, red when negative.
local function checkColors(t, ns, tip)
	local C = ns.Tooltip.COLORS
	local checked = 0
	for _, l in ipairs(tip.lines) do
		local v = l.right and tonumber(l.right:match("^([%+%-]%d+%.%d+)%%$"))
		if v then
			checked = checked + 1
			local want = math.abs(v) < 0.005 and C.neutral or (v > 0 and C.up or C.down)
			t.ok("color of '" .. l.left .. "' " .. l.right, sameColor(want, l.rightColor) and sameColor(want, l.color))
		end
	end
	t.ok("colored lines checked", checked > 0)
end

local function findLine(tip, needle)
	for _, l in ipairs(tip.lines) do
		if l.left:find(needle, 1, true) then return l end
	end
end

case("tooltip hook is registered for item tooltips", function(t)
	local mock, _, ns = fresh()
	t.ok("hooked", ns.Tooltip.hooked)
	t.eq("item post-call", 1, mock.tooltipPostCalls[0] and #mock.tooltipPostCalls[0])
	t.eq("tooltip on by default", true, ns.settings.tooltip)
end)

case("tooltip compares a bag ring against both equipped rings", function(t)
	local mock, _, ns = fresh()
	local tip = mock.hoverBag(IDS.ring)
	local text = mock.tooltipText(tip)
	t.has("header", text, "GearHead: Raid boss (+3), 50% DPS / 50% survival")
	t.has("ring 1 option", text, "vs Ring A (Finger 1)")
	t.has("ring 2 option", text, "vs Ring B (Finger 2)")
	t.has("DPS change in color", text, "DPS |cff40ff40+")
	t.has("survival change", text, ", survival |cff")
	t.has("Strength row", text, "+12 Strength")
	t.has("lost Stamina row", text, "-8 Stamina")
	t.has("lost Agility row", text, "-6 Agility")
	checkColors(t, ns, tip)
	local C = ns.Tooltip.COLORS
	t.ok("Strength is green", sameColor(C.up, findLine(tip, "+12 Strength").rightColor))
	t.ok("lost Stamina is red", sameColor(C.down, findLine(tip, "-8 Stamina").rightColor))
end)

case("tooltip breakdown rows add up to the option score", function(t)
	local mock, _, ns = fresh()
	local tip = mock.hoverBag(IDS.betterHelm)
	local total, sum = nil, 0
	for _, l in ipairs(tip.lines) do
		local v = l.right and tonumber(l.right:match("^([%+%-]%d+%.%d+)%%$"))
		if v then
			if l.left:find("^vs ") then total = v else sum = sum + v end
		end
	end
	t.ok("option score shown", total ~= nil)
	t.ok("rows add up within rounding", total and math.abs(total - sum) <= 0.02, string.format("%s vs %.2f", tostring(total), sum))
	t.has("armor row", mock.tooltipText(tip), "+50 Armor")
	t.has("one option", mock.tooltipText(tip), "vs Old Helm (Head)")
	checkColors(t, ns, tip)
end)

case("tooltip says nothing for equipped items and non-equippable items", function(t)
	local mock = fresh({ setup = function(m)
		m.addItem({ id = 300, name = "Bandage", equipLoc = "", stats = {} })
	end })
	t.eq("equipped ring", "", mock.tooltipText(mock.hoverBag(IDS.ringA)))
	t.eq("not equippable", "", mock.tooltipText(mock.hoverBag(300)))
end)

case("tooltip comparison follows settings and can be turned off", function(t)
	local mock, env, ns = fresh()
	slash(env, "profile same-level")
	t.has("encounter in header", mock.tooltipText(mock.hoverBag(IDS.ring)), "Same-level target")
	slash(env, "tooltip off")
	t.eq("setting saved", false, env.GearHeadDB.tooltip)
	t.eq("nothing added", "", mock.tooltipText(mock.hoverBag(IDS.ring)))
	slash(env, "tooltip on")
	t.has("back on", mock.tooltipText(mock.hoverBag(IDS.ring)), "vs Ring A")
	t.eq("shopping tooltips skipped", "", mock.tooltipText(mock.hoverBag(IDS.ring, "ShoppingTooltip1")))
	t.has("chat links", (function()
		env.ItemRefTooltip:SetData({ hyperlink = mock.link(IDS.ring) })
		return mock.tooltipText(env.ItemRefTooltip)
	end)(), "vs Ring B")
	t.ok("no errors", #mock.errors == 0)
	t.ok("snapshot cached", ns.Client.snapshotCache ~= nil)
end)

case("tooltip shows loading, then refreshes when item data arrives", function(t)
	local mock = fresh()
	local tip = mock.hoverBag(IDS.bigMaul)
	t.has("loading", mock.tooltipText(tip), "loading...")
	mock.flush()
	t.eq("refreshed once", 1, tip.refreshes)
	local text = mock.tooltipText(tip)
	t.lacks("loaded", text, "loading...")
	t.has("weapon option", text, "vs Old Maul (Main hand)")
	t.has("weapon DPS row", text, "+5 Weapon DPS")
end)

case("tooltip snapshot is refreshed after gear and stat changes", function(t)
	local mock, _, ns = fresh()
	local tip = mock.hoverBag(IDS.ring)
	local gen = ns.Client.snapshotGen
	mock.hoverBag(IDS.ring)
	t.eq("cached between hovers", gen, ns.Client.snapshotGen)
	-- Swap Ring B for the new ring: hovering Ring B now compares it against the new ring.
	mock.equip(12, IDS.ring)
	mock.fire("PLAYER_EQUIPMENT_CHANGED", 12)
	tip = mock.hoverBag(IDS.ringB)
	t.has("new gear", mock.tooltipText(tip), "vs New Ring (Finger 2)")
	t.ok("snapshot recaptured", ns.Client.snapshotGen > gen)
	gen = ns.Client.snapshotGen
	mock.fire("UNIT_AURA", "target")
	mock.hoverBag(IDS.ringB)
	t.eq("other units ignored", gen, ns.Client.snapshotGen)
	mock.fire("UNIT_AURA", "player")
	mock.hoverBag(IDS.ringB)
	t.eq("player buffs invalidate", gen + 1, ns.Client.snapshotGen)
	mock.time = mock.time + 10
	mock.hoverBag(IDS.ringB)
	t.eq("stale after max age", gen + 2, ns.Client.snapshotGen)
end)

case("tooltip is skipped for other classes", function(t)
	local mock = fresh()
	mock.player.class, mock.player.className = "WARRIOR", "Warrior"
	mock.fire("UNIT_STATS", "player")
	t.eq("nothing added", "", mock.tooltipText(mock.hoverBag(IDS.ring)))
end)

---------------------------------------------------------------------------
local passed, failed = 0, 0
for _, c in ipairs(cases) do
	local t = newT()
	local ok, err = pcall(c.fn, t)
	if not ok then t.failures[#t.failures + 1] = "error: " .. tostring(err) end
	if #t.failures == 0 then
		passed = passed + 1
	else
		failed = failed + 1
		print("FAIL " .. c.name)
		for _, f in ipairs(t.failures) do print("    " .. f) end
	end
end
print(string.format("%d/%d client cases passed%s", passed, passed + failed, failed > 0 and (", " .. failed .. " failed") or ""))

if ... == nil then os.exit(failed == 0 and 0 or 1) end
return failed
