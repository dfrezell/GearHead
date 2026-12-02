-- GearHead slash commands: input validation and result formatting.

local _, ns = ...
local U, Client, Compare, Loadout = ns.util, ns.Client, ns.Compare, ns.Loadout

local Commands = {}
ns.Commands = Commands

local G = _G
local unpack = G.unpack or table.unpack
local GREEN, RED, YELLOW, GREY, CLOSE = "|cff40ff40", "|cffff5050", "|cffffd100", "|cff9d9d9d", "|r"

---------------------------------------------------------------------------
-- Output: a command's lines are collected and shown in the copyable window;
-- chat gets one summary line. "chat" as the last word of a command prints the
-- lines to chat instead. Without a window (no UI), lines go to chat.
---------------------------------------------------------------------------
local buffer -- { lines, summary, toChat } while a command or update is running

local function say(line)
	if buffer then buffer.lines[#buffer.lines + 1] = line else ns.print(line) end
end
local raw = say

-- One short chat line, regardless of buffering.
local function note(line) ns.print(line) end
Commands.note = note

-- Set the chat summary for the command being run.
function Commands.summary(text)
	if buffer then buffer.summary = text end
end

-- Show lines in the window (or chat). summary = the single chat line.
function Commands.show(title, lines, summary, toChat)
	if #lines == 0 then return end
	if not toChat and ns.Window and ns.Window.show("GearHead " .. title, lines) then
		note((summary or lines[1]) .. "  [window]")
	else
		ns.print(lines[1])
		for i = 2, #lines do ns.out(lines[i]) end
	end
end

-- Run fn with output collected, then show it. Nested calls join the outer buffer.
function Commands.capture(title, fn, toChat)
	if buffer then return fn() end
	buffer = { lines = {}, toChat = toChat }
	local results = { pcall(fn) }
	local b = buffer
	buffer = nil
	if not results[1] then
		b.lines[#b.lines + 1] = "error: " .. tostring(results[2])
		b.summary = "error in " .. title .. ": " .. tostring(results[2]):match("^[^\n]*")
	end
	Commands.show(title, b.lines, b.summary, b.toChat)
	if not results[1] then error(results[2], 0) end
	return unpack(results, 2)
end

-- Debug lines join the window of the command or update that produced them.
ns.onLog = function(line)
	if buffer then buffer.lines[#buffer.lines + 1] = line end
end

local VERDICT_COLOR = { upgrade = GREEN, downgrade = RED, tie = YELLOW, unknown = GREY }
local STATUS_TEXT = {
	complete = "complete",
	estimated = "estimated (provisional rules)",
	partial = "partial (unmodeled effects)",
	pending = "pending (item data not loaded)",
	unavailable = "unavailable (missing inputs)",
}

---------------------------------------------------------------------------
-- Formatting (pure: returns lines)
---------------------------------------------------------------------------
function Commands.encounterLine(ctx)
	local e = ctx.encounter
	local magic = ""
	if (ctx.settings.magicShare or 0) > 0 then
		magic = string.format(" | incoming %s %s", U.fmtPct(ctx.settings.magicShare, 0), ctx.settings.magicSchool)
	end
	return string.format("Encounter: %s, lvl %d, %s | Maul %s of swings | split %s DPS / %s survival%s",
		e.label, e.level, e.position or "front",
		U.fmtPct(ctx.settings.maulFraction, 0),
		U.fmtPct(ctx.settings.dpsShare, 0), U.fmtPct(1 - ctx.settings.dpsShare, 0), magic)
end

local function itemName(entry)
	return entry.item and (entry.item.link or entry.item.name) or "?"
end

function Commands.formatResult(r, candidate)
	local lines = {}
	local function add(fmtString, ...) lines[#lines + 1] = "  " .. string.format(fmtString, ...) end

	local displaced = {}
	for _, d in ipairs(r.option.displaced) do
		displaced[#displaced + 1] = (Loadout.SLOT_NAMES[d.slot] or d.slot) .. ": " .. itemName(d)
	end
	local header = string.format("%s vs %s", candidate.link or candidate.name or "?",
		#displaced > 0 and table.concat(displaced, ", ") or ("empty " .. (r.option.label or "slot")))
	lines[#lines + 1] = header

	add("DPS       %s -> %s   %s (%s%%)", U.fmt(r.base.dps), U.fmt(r.cand.dps), U.fmtSigned(r.delta.dps), U.fmtSigned(r.pct.dps))
	add("Survival  %ss -> %ss   %ss (%s%%)", U.fmt(r.base.survival), U.fmt(r.cand.survival),
		U.fmtSigned(r.delta.survival), U.fmtSigned(r.pct.survival))
	add("Landed-hit EHP  %s -> %s   %s", U.fmt(r.base.ehp, 0), U.fmt(r.cand.ehp, 0), U.fmtSigned(r.delta.ehp, 0))
	local color = VERDICT_COLOR[r.verdict] or ""
	add("Score %s -> %s%s%s   [%s]", U.fmtSigned(r.score, 3), color, r.verdict:upper(), CLOSE, STATUS_TEXT[r.status] or r.status)

	if #r.base.missing.dps > 0 or #r.base.missing.survival > 0 then
		local miss = {}
		for _, m in ipairs(r.base.missing.dps) do miss[#miss + 1] = m end
		for _, m in ipairs(r.base.missing.survival) do miss[#miss + 1] = m end
		add("Missing inputs: %s", table.concat(miss, ", "))
	end
	for _, u in ipairs(r.unsupported) do add("Not modeled: %s", u) end
	for _, n in ipairs(r.notes) do add("Note: %s", n) end
	return lines
end

function Commands.formatReport(report)
	local lines = {}
	if report.error then
		lines[1] = "Compare failed: " .. report.error
		return lines
	end
	local ctx = report.context
	lines[#lines + 1] = "Swing DPS estimate"
	lines[#lines + 1] = "  " .. Commands.encounterLine(ctx)
	for i, r in ipairs(report.options) do
		if #report.options > 1 then
			lines[#lines + 1] = string.format("Option %d: %s", i, r.option.label or "")
		end
		for _, l in ipairs(Commands.formatResult(r, report.candidate)) do lines[#lines + 1] = l end
	end
	return lines
end

---------------------------------------------------------------------------
-- Handlers
---------------------------------------------------------------------------
local H = {}
Commands.handlers = H

function H.help()
	say("commands (v" .. ns.VERSION .. "):")
	raw("  /gearhead test - run the synthetic reference cases")
	raw("  /gearhead status - show detected context and unavailable inputs")
	raw("  /gearhead compare <item link or item ID> - compare against equipped gear")
	raw("  /gearhead profile <same-level|boss> - set the encounter")
	raw("  /gearhead split <0-100> - DPS share of the combined score")
	raw("  /gearhead weights - stat weights for the equipped loadout")
	raw("  /gearhead talents - what each talent point adds to DPS and survival")
	raw("  /gearhead magic <school> <0-100> | off - magic share of incoming damage (resistance gear)")
	raw("  /gearhead tooltip <on|off> - comparison in item tooltips (bags, bank, links)")
	raw("  /gearhead dump - character snapshot")
	raw("  /gearhead item <slot|link|all> - how GearHead reads an item, or all equipped items")
	raw("  /gearhead debug <on|off> - toggle debug tracing")
	raw("  /gearhead log [clear] - recent debug lines")
	raw("Output opens in a copyable window (Select all, then Ctrl+C). Add 'chat' to any command to print to chat instead.")
	Commands.summary("commands listed")
end

function H.test()
	say("reference cases")
	local passed, failed, total = ns.TestSuite.run(function(line) raw("  " .. line) end)
	if failed == 0 then say(GREEN .. "all reference cases passed" .. CLOSE) end
	Commands.summary(string.format("test: %d/%d reference cases passed", passed, total))
	return failed
end

local function unavailableLines(un)
	local keys = U.sortedKeys(un)
	if #keys == 0 then return { "  Unavailable inputs: none" } end
	local lines = { "  Unavailable inputs:" }
	for _, k in ipairs(keys) do lines[#lines + 1] = "    " .. k .. ": " .. un[k] end
	return lines
end

function H.status()
	local snap = Client.captureSnapshot()
	local ctx = Client.buildContext(snap)
	local form = snap.formID == nil and "unknown" or (snap.inBear and ("Bear (form " .. snap.formID .. ")") or ("form " .. snap.formID))
	say("status v" .. ns.VERSION .. " | ruleset " .. ctx.profile.ruleset)
	raw(string.format("  Client build: %s | level %s %s", tostring(snap.build or "n/a"), tostring(snap.level or "n/a"), tostring(snap.class or "n/a")))
	raw(string.format("  Form: %s | Dire Bear known: %s", form, tostring(snap.knowsDireBear)))
	raw(string.format("  Spec group: %s | talent config: %s", tostring(snap.specGroup or "n/a"), tostring(snap.configID or "n/a")))
	raw("  " .. Commands.encounterLine(ctx))
	raw(string.format("  Glancing: %s at %s damage (%s)", U.fmtPct(ctx.encounter.glance), U.fmtPct(ctx.encounter.glanceMultiplier),
		ctx.encounter.glanceSource or "profile"))
	for _, l in ipairs(Commands.talentLines(snap, ctx)) do raw(l) end
	raw("  Buffs: " .. ((snap.buffs and #snap.buffs > 0) and table.concat(snap.buffs, ", ") or "none read"))
	for _, l in ipairs(unavailableLines(snap.unavailable)) do raw(l) end
	for _, l in ipairs(Commands.pawCheckLines(snap)) do raw(l) end
	for _, w in ipairs(ctx.warnings) do raw("  " .. YELLOW .. "Warning: " .. w .. CLOSE) end
	local un = #U.sortedKeys(snap.unavailable)
	local paw = snap.pawCheck
	local pawText = (paw and paw.ratio) and (math.abs(paw.ratio - 1) <= Commands.PAW_TOLERANCE and "paw check ok" or "paw check MISMATCH")
		or "paw check n/a"
	Commands.summary(string.format("status: %s | %s | %d unavailable input%s%s", form, pawText, un, un == 1 and "" or "s",
		#ctx.warnings > 0 and (" | " .. #ctx.warnings .. " warning(s)") or ""))
	return snap, ctx
end

function Commands.talentLines(snap, ctx)
	local profile = ctx.profile
	local parts = {}
	for _, key in ipairs(U.sortedKeys(profile.talents or {})) do
		local src = snap.talentSource and snap.talentSource[key] or "assumed"
		local rank = Compare.talentRank(snap, profile, key)
		if rank > 0 then
			parts[#parts + 1] = string.format("%s %d%s", profile.talents[key].name, rank, src == "client" and "" or " (assumed)")
		end
	end
	local lines = { "  Talents: " .. table.concat(parts, ", ") }
	lines[#lines + 1] = string.format("  Maul multiplier: x%s (Savage Fury, Rend and Tear at %s bleed uptime); Maul crit x%s (Natural Instinct)",
		U.fmt(Compare.maulMultiplier(snap, profile, ctx.encounter), 3), U.fmtPct(ctx.encounter.bleedUptime or 0, 0),
		U.fmt(Compare.maulCritMultiplier(snap, profile), 2))
	if snap.damageMultiplier then
		lines[#lines + 1] = string.format("  Sheet damage multiplier: x%s", U.fmt(snap.damageMultiplier, 3))
	end
	return lines
end

function Commands.armorLines(snap)
	local a = snap.armorCheck
	if not a then return { "  Armor check: n/a (needs item data, armor, Agility, level)" } end
	local buffs = ""
	if a.buffs and a.buffs > 0 then
		buffs = string.format(" + buffs %s (%s)", U.fmt(a.buffs, 0), table.concat(a.buffNames, ", "))
	end
	local extra = ""
	if (a.enchant or 0) > 0 then extra = extra .. string.format(" + %s x armor kits %d", U.fmt(a.enchantMultiplier, 1), a.enchant) end
	if (a.enchantFlat or 0) > 0 then extra = extra .. string.format(" + flat enchants %d", a.enchantFlat) end
	if (a.bonus or 0) > 0 then extra = extra .. string.format(" + bonus %d", a.bonus) end
	local lines = {
		string.format("  Armor check: %s x (items %d + Thick Hide %s)%s + Agility %s%s = %s; sheet %s; unexplained %s",
			U.fmt(a.formMultiplier, 1), a.item, U.fmt(a.thickHide, 0), extra, U.fmt(a.agility, 0), buffs, U.fmt(a.modeled, 0),
			U.fmt(snap.stats.armor, 0), U.fmtSigned(a.residual, 0)),
	}
	return lines
end

-- Paw formula vs character sheet. A mismatch beyond 5% means the weapon/AP
-- treatment or swing period in the profile does not match this client.
Commands.PAW_TOLERANCE = 0.05
function Commands.pawCheckLines(snap)
	local c = snap.pawCheck
	if not c then return { "  Paw check: n/a (needs UnitDamage, weapon DPS, and AP)" } end
	if c.notBear then return { "  Paw check: n/a (not in Bear form; the paw model applies to Bear only)" } end
	local lines = {}
	local ok = c.ratio and math.abs(c.ratio - 1) <= Commands.PAW_TOLERANCE
	lines[#lines + 1] = string.format("  Paw check: model avg hit %s vs sheet %s (%s)%s",
		U.fmt(c.model, 1), U.fmt(c.sheet, 1), c.ratio and U.fmtSigned((c.ratio - 1) * 100, 1) .. "%" or "n/a",
		ok and "" or (" " .. YELLOW .. "MISMATCH" .. CLOSE))
	if c.modelSpeed then
		local speedOK = math.abs(c.modelSpeed / c.sheetSpeed - 1) <= Commands.PAW_TOLERANCE
		lines[#lines + 1] = string.format("  Swing check: model %ss vs sheet %ss%s", U.fmt(c.modelSpeed, 3), U.fmt(c.sheetSpeed, 3),
			speedOK and "" or (" " .. YELLOW .. "MISMATCH" .. CLOSE))
	end
	return lines
end

function Commands.dumpLines(snap)
	local lines = {}
	local function add(l) lines[#lines + 1] = l end
	local function addAll(list) for _, l in ipairs(list) do add(l) end end
	local s = snap.stats
	add(string.format("GearHead %s snapshot | build %s | level %s %s | form %s", ns.VERSION, tostring(snap.build or "n/a"),
		tostring(snap.level or "n/a"), tostring(snap.class or "n/a"), tostring(snap.formID)))
	for _, k in ipairs({ "strength", "agility", "stamina", "ap", "weaponDPS", "maxHealth", "armor", "defense" }) do
		add(string.format("  %-12s %s", k, U.fmt(s[k], 1)))
	end
	for _, k in ipairs({ "hit", "crit", "expertise", "haste", "dodge" }) do
		add(string.format("  %-12s %s", k, U.fmtPct(s[k])))
	end
	add(string.format("  %-12s %s/s in combat, %s/s out of combat", "health regen",
		U.fmt(s.combatRegen, 2), U.fmt(snap.outOfCombatRegen, 2)))
	local res = {}
	for _, school in ipairs(Loadout.SCHOOLS) do res[#res + 1] = school .. " " .. U.fmt(s["resist_" .. school], 0) end
	add("  resistances  " .. table.concat(res, ", "))
	for _, k in ipairs(U.sortedKeys(snap.conversions)) do
		add(string.format("  %s = %s  (%s)", k, U.fmt(snap.conversions[k], 3), (snap.conversionSource or {})[k] or "client"))
	end
	addAll(Commands.armorLines(snap))
	local ap = snap.armorParts
	if ap then
		add(string.format("  UnitArmor: baseline %s, effective %s, real %s, bonus %s",
			U.fmt(ap.baseline, 0), U.fmt(ap.effective, 0), U.fmt(ap.real, 0), U.fmt(ap.bonus, 0)))
	end
	add("  Buffs: " .. ((snap.buffs and #snap.buffs > 0) and table.concat(snap.buffs, ", ") or "none read"))
	addAll(Commands.talentLines(snap, Client.buildContext(snap)))
	addAll(Commands.pawCheckLines(snap))
	for slot = 1, 19 do
		local e = snap.equipped[slot]
		if e then
			add(string.format("  [%d] %s %s", slot, e.link or e.name or "?", e.pending and "(pending)" or ""))
		elseif e == nil then
			add(string.format("  [%d] %s", slot, "(item data pending)"))
		end
	end
	addAll(unavailableLines(snap.unavailable))
	return lines
end

-- Predicted vs actual stats after the compared item is equipped.
Commands.PCT_STATS = { crit = true, dodge = true, hit = true, expertise = true }
function Commands.predictionLines(candidate, r, snap)
	local lines = { "Prediction check after equipping " .. (candidate.link or candidate.name or "?") .. ":" }
	for _, k in ipairs(Client.PREDICTION_STATS) do
		local predicted, actual = r.projected.stats[k], snap.stats[k]
		if predicted ~= nil or actual ~= nil then
			local diff = (predicted and actual) and (actual - predicted) or nil
			if Commands.PCT_STATS[k] then
				lines[#lines + 1] = string.format("  %-10s predicted %s actual %s (%s)", k, U.fmtPct(predicted), U.fmtPct(actual),
					diff and (U.fmtSigned(diff * 100, 2) .. " pts") or "n/a")
			else
				lines[#lines + 1] = string.format("  %-10s predicted %s actual %s (%s)", k, U.fmt(predicted, 1), U.fmt(actual, 1),
					U.fmtSigned(diff, 1))
			end
		end
	end
	lines[#lines + 1] = "  Buff or form changes since the comparison also show up as differences."
	return lines
end

function Commands.printPrediction(candidate, r, snap)
	local lines = Commands.predictionLines(candidate, r, snap)
	local armor = r.projected.stats.armor and snap.stats.armor and (snap.stats.armor - r.projected.stats.armor)
	local summary = "prediction check: " .. (candidate.name or "item") ..
		(armor and (" | armor " .. U.fmtSigned(armor, 0) .. " vs predicted") or "")
	if buffer then
		for _, l in ipairs(lines) do say(l) end
		Commands.summary(summary)
	else
		Commands.show("prediction check", lines, summary)
	end
end

function H.dump()
	local snap = Client.captureSnapshot()
	local lines = Commands.dumpLines(snap)
	for _, l in ipairs(lines) do raw(l) end
	Commands.summary("dump: snapshot of " .. #lines .. " lines")
	return snap, lines
end

-- /gearhead log [clear]: recent debug lines.
function H.log(arg)
	if (arg or ""):lower() == "clear" then
		for i = #ns.debugLines, 1, -1 do ns.debugLines[i] = nil end
		say("debug log cleared")
		return
	end
	say(string.format("debug log (%d lines, debug %s)", #ns.debugLines, ns.debugEnabled and "on" or "off"))
	for _, l in ipairs(ns.debugLines) do raw(l) end
	Commands.summary(string.format("log: %d debug lines", #ns.debugLines))
end

-- /gearhead item <slot number | item link>: how GearHead reads one item.
function Commands.itemLines(item, link)
	local lines = { "GearHead item: " .. (item.name or tostring(link)) }
	local function add(l) lines[#lines + 1] = l end
	add(string.format("  id %s, equip location %s%s", tostring(item.id), tostring(item.equipLoc), item.pending and " (pending)" or ""))
	add("  GetItemStats (raw keys):")
	for _, k in ipairs(U.sortedKeys(item.raw or {})) do add(string.format("    %s = %s", k, tostring(item.raw[k]))) end
	add("  Modeled stats:")
	for _, k in ipairs(U.sortedKeys(item.stats or {})) do add(string.format("    %s = %s", k, tostring(item.stats[k]))) end
	if item.enchant then
		local e = item.enchant
		add(string.format("  Enchant %d: %s", e.id, tostring(e.text or "(no enchant line found)")))
		add("    " .. (e.includedInItemStats and "already included in GetItemStats" or "added from the enchant text"))
		for _, k in ipairs(U.sortedKeys(e.stats or {})) do add(string.format("    %s = %s", k, tostring(e.stats[k]))) end
	end
	for _, u in ipairs(item.unsupported or {}) do add("  Not modeled: " .. u) end
	for _, g in ipairs(item.ignored or {}) do add("  No effect in this model: " .. g) end
	if item.tooltipLines then
		add("  Tooltip lines (type [color]: text):")
		for _, l in ipairs(item.tooltipLines) do
			local c = l.leftColor
			local color = ""
			if type(c) == "table" and c.r then
				color = string.format(" [%02x%02x%02x]", math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5), math.floor(c.b * 255 + 0.5))
			end
			add(string.format("    %s%s: %s%s", tostring(l.type), color, tostring(l.leftText or ""), l.rightText and ("  ||  " .. l.rightText) or ""))
		end
	end
	return lines
end

-- One line per equipped slot: armor split, enchant, set, and anything not modeled.
function Commands.allItemLines(snap)
	local lines = { "GearHead equipped items (armor: base + bonus = item stat total)" }
	local totals = { base = 0, bonus = 0, enchant = 0, enchantFlat = 0 }
	local flagged = {}
	for slot = 1, 19 do
		local item = snap.equipped[slot]
		if item == nil and snap.links[slot] then
			lines[#lines + 1] = string.format("[%d] %s: item data pending", slot, snap.links[slot])
		elseif item then
			local parts = {}
			local a = item.armorSplit
			if a and a.total then
				if (a.bonus or 0) > 0 and not a.mismatch then
					parts[#parts + 1] = string.format("armor %s + %d = %d", a.base and tostring(a.base) or "0", a.bonus, a.total)
				else
					parts[#parts + 1] = string.format("armor %d", a.total)
				end
				if a.mismatch then
					parts[#parts + 1] = string.format("ARMOR LINES DO NOT ADD UP (base %s, bonus %s)", tostring(a.base), tostring(a.bonus))
					flagged[#flagged + 1] = item.name .. ": armor split"
				end
			end
			totals.base = totals.base + (item.stats.armor or 0)
			totals.bonus = totals.bonus + (item.stats.bonusArmor or 0)
			totals.enchant = totals.enchant + (item.stats.enchantArmor or 0)
			totals.enchantFlat = totals.enchantFlat + (item.stats.enchantArmorFlat or 0)
			if item.enchant then
				local read = {}
				for _, k in ipairs(U.sortedKeys(item.enchant.stats or {})) do read[#read + 1] = k .. " " .. item.enchant.stats[k] end
				parts[#parts + 1] = string.format("enchant %s \"%s\" -> %s%s", tostring(item.enchant.id), tostring(item.enchant.text or "?"),
					#read > 0 and table.concat(read, ", ") or "nothing read",
					item.enchant.armorKind and (" (armor " .. item.enchant.armorKind .. ")") or "")
				if item.enchant.armorKind == "assumed flat" then
					flagged[#flagged + 1] = item.name .. ": armor enchant " .. item.enchant.id .. " assumed flat (unmeasured)"
				end
			end
			for _, st in ipairs(item.equipRead or {}) do
				for k, v in pairs(st) do parts[#parts + 1] = string.format("equip -> %s %s", k, tostring(v)) end
			end
			if item.set and item.set.name then
				parts[#parts + 1] = string.format("set %s %s/%s", item.set.name, tostring(item.set.equipped), tostring(item.set.total))
			end
			for _, u in ipairs(item.unsupported or {}) do
				parts[#parts + 1] = "NOT MODELED: " .. u
				flagged[#flagged + 1] = item.name .. ": " .. u
			end
			lines[#lines + 1] = string.format("[%d] %s: %s", slot, item.name or "?", #parts > 0 and table.concat(parts, "; ") or "-")
		end
	end
	lines[#lines + 1] = string.format("Totals: item armor %d, armor kits %d (multiplied), flat armor enchants %d",
		totals.base, totals.enchant, totals.enchantFlat)
	lines[#lines + 1] = #flagged > 0 and ("Flagged: " .. #flagged) or "Flagged: none"
	for _, f in ipairs(flagged) do lines[#lines + 1] = "  " .. f end
	return lines
end

function H.item(arg)
	arg = U.trim(arg or "")
	if arg:lower() == "all" then
		local lines = Commands.allItemLines(Client.captureSnapshot())
		for _, l in ipairs(lines) do raw(l) end
		for _, l in ipairs(lines) do
			if l:find("^Flagged:") then Commands.summary("item all: " .. l) end
		end
		return lines
	end
	local link
	local slot = tonumber(arg)
	if slot and slot >= 1 and slot <= 19 then
		local ok, l = Client.call(nil, nil, "GetInventoryItemLink", "player", slot)
		link = ok and l or nil
		if not link then say("slot " .. slot .. " is empty"); return false end
	elseif arg:find("|Hitem:", 1, true) then
		link = arg
	else
		say("usage: /gearhead item <slot 1-19 | item link | all>  (e.g. 3 = shoulders, 5 = chest)")
		return false
	end
	local item = Client.readItem(link)
	local lines = Commands.itemLines(item, link)
	for _, l in ipairs(lines) do raw(l) end
	Commands.summary("item: " .. (item.name or "?") .. (#(item.unsupported or {}) > 0 and (" | " .. #item.unsupported .. " not modeled") or ""))
	return lines
end

-- /gearhead magic <school> <0-100> | off : share of incoming damage that is magic.
function H.magic(arg)
	local words = {}
	for w in (arg or ""):lower():gmatch("%S+") do words[#words + 1] = w end
	if words[1] == "off" or words[1] == "0" then
		ns.settings.magicShare = 0
		say("magic damage share off (physical only)")
		return true
	end
	local school, pctValue = words[1], tonumber(words[2] and words[2]:gsub("%%", "") or nil)
	local valid = false
	for _, sch in ipairs(Loadout.SCHOOLS) do if sch == school then valid = true end end
	if not valid or not pctValue or pctValue < 0 or pctValue > 100 then
		say("usage: /gearhead magic <" .. table.concat(Loadout.SCHOOLS, "|") .. "> <0-100>  or  /gearhead magic off")
		return false
	end
	ns.settings.magicSchool, ns.settings.magicShare = school, pctValue / 100
	say(string.format("incoming damage set to %s%% %s, %s%% physical", U.fmt(pctValue, 0), school, U.fmt(100 - pctValue, 0)))
	return true
end

-- /gearhead talents: what each talent point adds to modeled DPS and survival.
function Commands.talentReportLines(snap, ctx)
	local Talents = ns.Talents
	local profile = ctx.profile
	local rows, base = Talents.contributions(ctx)
	local lines = {}
	local function add(l) lines[#lines + 1] = l end
	add(string.format("Talent contributions | base %s DPS, %ss survival", U.fmt(base.dps), U.fmt(base.survival)))
	add("  " .. Commands.encounterLine(ctx))
	add("  'rank' columns: what your current ranks add vs. the same character without them. 'next point': one more rank.")
	add(string.format("  %-19s %5s %9s %10s %8s %10s   %s", "talent", "rank", "DPS", "survival", "score", "per point", "next point"))
	for _, r in ipairs(rows) do
		if r.rank > 0 or r.nextScore then
			local nextText = "maxed"
			if r.nextScore or r.nextDps or r.nextSurvival then
				nextText = string.format("%s (DPS %s%%, survival %s%%)", U.fmtSigned(r.nextScore, 2),
					U.fmtSigned(r.nextDps, 2), U.fmtSigned(r.nextSurvival, 2))
			end
			add(string.format("  %-19s %2d/%-2s %8s%% %9s%% %8s %10s   %s%s", r.name .. (r.understated and " *" or ""), r.rank, tostring(r.max or "?"),
				r.rank > 0 and U.fmtSigned(r.dps, 2) or "-", r.rank > 0 and U.fmtSigned(r.survival, 2) or "-",
				r.rank > 0 and U.fmtSigned(r.score, 2) or "-", r.rank > 0 and U.fmtSigned(r.perPoint, 2) or "-",
				nextText, (r.source and r.source ~= "client") and "  (rank assumed)" or ""))
		end
	end

	-- Talents whose value is understated because abilities they boost are not modeled.
	local notes = {}
	for _, r in ipairs(rows) do
		if r.understated and (r.rank > 0 or r.nextScore) then
			notes[#notes + 1] = string.format("    * %s: %s", r.name, r.understated)
		end
	end
	if #notes > 0 then
		add("  * Understated: the model counts only the effects listed above.")
		for _, l in ipairs(notes) do add(l) end
	end

	-- Taken talents the model does not quantify.
	local modeled = {}
	for _, t in pairs(profile.talents) do
		modeled[t.name] = true
		for _, a in ipairs(t.aliases or {}) do modeled[a] = true end
	end
	local other = {}
	for _, name in ipairs(U.sortedKeys(snap.allTalents or {})) do
		if not modeled[name] then
			local info = snap.allTalents[name]
			other[#other + 1] = string.format("    %s %s/%s: %s", name, tostring(info.rank), tostring(info.max or "?"),
				profile.talentNotes and profile.talentNotes[name] or "no modeled Bear effect")
		end
	end
	if #other > 0 then
		add("  Taken talents not quantified:")
		for _, l in ipairs(other) do add(l) end
	end

	-- Sheet accounting: hit, crit, dodge from gear, Agility/Defense, talents, and the rest.
	add("  Sheet accounting (sheet = gear + Agility/Defense + talents + other):")
	for _, a in ipairs(Talents.accounting(snap, profile)) do
		add(string.format("    %-5s %s = gear %s + stats %s + talents %s + other %s%s", a.stat, U.fmtPct(a.sheet),
			U.fmtPct(a.gear), U.fmtPct(a.fromStats), U.fmtPct(a.talents), U.fmtPct(a.other),
			#a.talentNames > 0 and ("  [" .. table.concat(a.talentNames, ", ") .. "]") or ""))
	end
	if snap.formID ~= nil and not snap.inBear then
		add("  " .. YELLOW .. "Warning: not in Bear form; Bear-only talents show no effect." .. CLOSE)
	end
	return lines, rows
end

function H.talents()
	local snap = Client.captureSnapshot()
	local ctx = Client.buildContext(snap)
	local lines, rows = Commands.talentReportLines(snap, ctx)
	for _, l in ipairs(lines) do raw(l) end
	local top = {}
	for _, r in ipairs(rows) do
		if r.perPoint and #top < 3 then top[#top + 1] = string.format("%s %s", r.name, U.fmtSigned(r.perPoint, 2)) end
	end
	Commands.summary("talents: best per point: " .. (#top > 0 and table.concat(top, ", ") or "n/a"))
end

function H.weights()
	local snap = Client.captureSnapshot()
	local ctx = Client.buildContext(snap)
	local weights, base = Compare.statWeights(ctx)
	say(string.format("stat weights (baseline %s DPS, %ss survival)", U.fmt(base.dps), U.fmt(base.survival)))
	raw("  " .. Commands.encounterLine(ctx))
	for _, w in ipairs(weights) do
		raw(string.format("  %-15s DPS %s  survival %s%%", w.label, U.fmtSigned(w.dps, 3), U.fmtSigned(w.survivalPct, 3)))
	end
	return weights
end

function H.profile(arg)
	local profile = Client.profile()
	arg = arg and arg:lower() or ""
	if arg == "same" or arg == "samelevel" then arg = "same-level" end
	if not profile.encounters[arg] then
		say("usage: /gearhead profile <same-level|boss> (current: " .. ns.settings.encounter .. ")")
		return false
	end
	ns.settings.encounter = arg
	say("encounter set to " .. profile.encounters[arg].label)
	return true
end

function H.split(arg)
	local n = tonumber(arg and arg:gsub("%%", "") or nil)
	if not n or n < 0 or n > 100 then
		say(string.format("usage: /gearhead split <0-100> (current: %d%% DPS)", U.round(ns.settings.dpsShare * 100)))
		return false
	end
	ns.settings.dpsShare = n / 100
	say(string.format("split set to %s%% DPS / %s%% survival", U.fmt(n, 0), U.fmt(100 - n, 0)))
	return true
end

function H.debug(arg)
	arg = arg and arg:lower() or ""
	if arg == "on" then
		ns.settings.debug, ns.debugEnabled = true, true
	elseif arg == "off" then
		ns.settings.debug, ns.debugEnabled = false, false
	else
		ns.settings.debug = not ns.settings.debug
		ns.debugEnabled = ns.settings.debug
	end
	say("debug " .. (ns.debugEnabled and "on" or "off"))
end

function H.tooltip(arg)
	arg = arg and arg:lower() or ""
	if arg == "on" then
		ns.settings.tooltip = true
	elseif arg == "off" then
		ns.settings.tooltip = false
	else
		ns.settings.tooltip = not ns.settings.tooltip
	end
	local hooked = ns.Tooltip and ns.Tooltip.hooked
	say("tooltip comparison " .. (ns.settings.tooltip and "on" or "off")
		.. ((ns.settings.tooltip and not hooked) and " (tooltip hook unavailable in this client)" or ""))
end

-- Show a compare report: in the current window when a command or update is running,
-- otherwise in its own window. Chat gets the verdict.
function Commands.showReport(report)
	local lines = Commands.formatReport(report)
	local summary
	if report.error then
		summary = "compare failed: " .. report.error
	else
		local parts = {}
		for i, r in ipairs(report.options) do
			parts[#parts + 1] = string.format("%s%s %s (%s)", #report.options > 1 and ("option " .. i .. " ") or "",
				r.verdict:upper(), U.fmtSigned(r.score, 2), r.status)
		end
		summary = "compare: " .. (report.candidate and report.candidate.name or "item") .. ": " .. table.concat(parts, "; ")
	end
	if buffer then
		for _, l in ipairs(lines) do say(l) end
		Commands.summary(summary)
	else
		Commands.show("compare", lines, summary)
	end
end

-- Parse "compare" input: a full item link, "item:123" string, or numeric item ID.
function Commands.parseItemInput(arg)
	arg = U.trim(arg or "")
	if arg == "" then return nil end
	if arg:find("|Hitem:", 1, true) or arg:find("^item:%d+") then return { link = arg } end
	local id = tonumber(arg)
	if id then return { itemID = id } end
	return nil
end

function H.compare(arg)
	local input = Commands.parseItemInput(arg)
	if not input then
		say("usage: /gearhead compare <item link or item ID> (shift-click an item into chat)")
		return
	end
	local delivered = false
	local token = Client.compare(input, function(report)
		delivered = true
		Commands.showReport(report)
	end)
	if not delivered then
		note("waiting for item data... (request " .. token .. ")")
	end
	return token
end

function Commands.dispatch(msg)
	msg = U.trim(msg or "")
	local cmd, rest = msg:match("^(%S+)%s*(.-)$")
	cmd = cmd and cmd:lower() or "help"
	-- A bare "/gearhead" has no command or arguments: show help.
	rest = rest or ""
	-- A trailing "chat" prints this command's output to chat instead of the window.
	local toChat = false
	local stripped = rest:match("^(.-)%s*chat$")
	if stripped and (rest == "chat" or rest:sub(-5) == " chat") then rest, toChat = stripped, true end
	local handler = H[cmd]
	if not handler then
		note("unknown command '" .. cmd .. "' (see /gearhead help)")
		return false
	end
	local ok, err
	Commands.capture(cmd, function()
		ok, err = xpcall(function() return handler(rest) end, G.debugstack and function(e)
			return tostring(e) .. "\n" .. G.debugstack(2)
		end or function(e) return tostring(e) end)
		if not ok then
			say(RED .. "error in '" .. cmd .. "': " .. tostring(err):match("^[^\n]*") .. CLOSE)
			Commands.summary("error in '" .. cmd .. "': " .. tostring(err):match("^[^\n]*"))
		end
	end, toChat)
	if not ok and G.geterrorhandler then
		-- Re-raise without blocking so BugGrabber/BugSack captures the full stack.
		G.geterrorhandler()(err)
	end
	return ok, err
end

G.SLASH_GEARHEAD1 = "/gearhead"
if G.SlashCmdList then
	G.SlashCmdList.GEARHEAD = Commands.dispatch
end

return Commands
