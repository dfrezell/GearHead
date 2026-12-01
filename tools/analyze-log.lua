-- GearHead combat log analyzer (advanced combat logging, COMBAT_LOG_VERSION 22).
--   luajit tools/analyze-log.lua <WoWCombatLog.txt> [player name prefix]
-- With no name, uses the logging player (source flags 0x511).
--
-- Reports the observations the Bear model needs (docs/addon-architecture.md,
-- "Combat log validation cases"): attack table per target level, swing interval,
-- raw paw damage (baseAmount) against the paw formula, observed armor reduction,
-- crit multiplier, glance damage, and the ability mix.

local path, who = arg[1], arg[2]
if not path then
	io.stderr:write("usage: luajit tools/analyze-log.lua <WoWCombatLog.txt> [player name prefix]\n")
	os.exit(2)
end

-- Split a CSV payload, respecting double quotes and (), [] nesting.
local function split(s)
	local out, buf, depth, inq = {}, {}, 0, false
	for i = 1, #s do
		local c = s:sub(i, i)
		if inq then
			if c == '"' then inq = false else buf[#buf + 1] = c end
		elseif c == '"' then
			inq = true
		elseif c == "(" or c == "[" then
			depth = depth + 1; buf[#buf + 1] = c
		elseif c == ")" or c == "]" then
			depth = depth - 1; buf[#buf + 1] = c
		elseif c == "," and depth == 0 then
			out[#out + 1] = table.concat(buf); buf = {}
		else
			buf[#buf + 1] = c
		end
	end
	out[#out + 1] = table.concat(buf)
	return out
end

local function clock(stamp)
	local h, m, s = stamp:match("(%d+):(%d+):([%d%.]+)")
	return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s)
end

local ADV = 19 -- advanced-info fields in COMBAT_LOG_VERSION 22
-- Offsets inside the advanced block (1-based)
local A = { hp = 3, maxHP = 4, ap = 5, sp = 6, armor = 7, powerType = 11, power = 12, level = 19 }

local fh = assert(io.open(path, "r"))
local playerGUID, playerName
local mobLevel, mobArmor = {}, {}
local swings, misses, spells, spellMiss = {}, {}, {}, {}
local landedInfo = {} -- key time|amount -> target advanced info
-- Bear/Dire Bear Form on the player. nil = unknown (no form event seen yet); resolved
-- after parsing from the first form event: a first REMOVED means the log began in Bear.
local inBear = nil
local firstFormEvent = nil
local BLEEDS = { ["Deep Wound"] = true, ["Lacerate"] = true, ["Rend"] = true, ["Garrote"] = true,
	["Rupture"] = true, ["Rake"] = true, ["Rip"] = true, ["Pounce Bleed"] = true }
local bleeds = {} -- target GUID -> set of active bleeds
local lacStacks = {} -- target GUID -> the player's Lacerate stacks
local function isBleeding(guid) local b = bleeds[guid]; return b ~= nil and next(b) ~= nil end

for line in fh:lines() do
	local stamp, payload = line:match("^(%S+ %S+)%s%s(.*)$")
	if payload then
		local event = payload:match("^([A-Z_]+),")
		if event and (event:find("^SWING") or event:find("^SPELL") or event == "DAMAGE_SHIELD" or event == "RANGE_DAMAGE") then
			local f = split(payload)
			local srcGUID, srcName, srcFlags = f[2], f[3], f[4]
			if not playerGUID and ((who and srcName:sub(1, #who) == who) or (not who and srcFlags == "0x511")) then
				playerGUID, playerName = srcGUID, srcName
			end
			local t = clock(stamp)
			-- Advanced info describes a creature when it is the info unit: record its level/armor.
			local advStart = (event:find("^SWING")) and 10 or 13
			local infoGUID = f[advStart]
			if infoGUID and infoGUID:find("^Creature") and f[advStart + ADV - 1] then
				mobLevel[infoGUID] = tonumber(f[advStart + A.level - 1]) or mobLevel[infoGUID]
				mobArmor[infoGUID] = tonumber(f[advStart + A.armor - 1]) or mobArmor[infoGUID]
			end
			if srcGUID == playerGUID and f[6] == playerGUID and (event == "SPELL_AURA_APPLIED" or event == "SPELL_AURA_REMOVED") and (f[11] == "Dire Bear Form" or f[11] == "Bear Form") then
				inBear = event == "SPELL_AURA_APPLIED"
				firstFormEvent = firstFormEvent or event
			end
			-- Bleeds from anyone on any target (for Rend and Tear).
			if (event == "SPELL_AURA_APPLIED" or event == "SPELL_AURA_REMOVED") and BLEEDS[f[11]] then
				bleeds[f[6]] = bleeds[f[6]] or {}
				bleeds[f[6]][srcGUID .. f[11]] = (event == "SPELL_AURA_APPLIED") or nil
			end
			if srcGUID == playerGUID and f[11] == "Lacerate" then
				if event == "SPELL_AURA_APPLIED" then lacStacks[f[6]] = 1
				elseif event == "SPELL_AURA_APPLIED_DOSE" or event == "SPELL_AURA_REMOVED_DOSE" then lacStacks[f[6]] = tonumber(f[14])
				elseif event == "SPELL_AURA_REMOVED" then lacStacks[f[6]] = nil end
			end
			if srcGUID == playerGUID then
				local dst = f[6]
				if event == "SWING_DAMAGE" or event == "SWING_DAMAGE_LANDED" then
					local d = 10 + ADV
					local rec = {
						t = t, dst = dst, amount = tonumber(f[d]), base = tonumber(f[d + 1]),
						crit = f[d + 7] == "1", glance = f[d + 8] == "1",
					}
					if event == "SWING_DAMAGE" then
						rec.ap = tonumber(f[10 + A.ap - 1])
						rec.bear = inBear
						rec.bleed = isBleeding(dst)
						rec.rage = tonumber(f[10 + A.power - 1])
						swings[#swings + 1] = rec
					else
						rec.level = tonumber(f[10 + A.level - 1])
						rec.armor = tonumber(f[10 + A.armor - 1])
						landedInfo[string.format("%.3f|%s|%s", t, dst, f[d])] = rec
					end
				elseif event == "SWING_MISSED" then
					misses[#misses + 1] = { t = t, dst = dst, kind = f[10] }
				elseif event == "SPELL_DAMAGE" or event == "SPELL_PERIODIC_DAMAGE" or event == "DAMAGE_SHIELD" then
					local d = 13 + ADV
					spells[#spells + 1] = {
						t = t, dst = dst, id = tonumber(f[10]), name = f[11], periodic = event == "SPELL_PERIODIC_DAMAGE",
						amount = tonumber(f[d]), base = tonumber(f[d + 1]), crit = f[d + 7] == "1",
						event = event, bleed = isBleeding(dst), lacStacks = lacStacks[dst] or 0,
					}
				elseif event == "SPELL_MISSED" then
					spellMiss[#spellMiss + 1] = { t = t, dst = dst, id = tonumber(f[10]), name = f[11], kind = f[13] }
				end
			end
		end
	end
end
fh:close()

if not playerGUID then print("player not found"); os.exit(1) end

-- Swings before the first form event: in Bear if that event was a removal (or if the
-- log has no form events at all, assume a Bear-only log).
local startedInBear = firstFormEvent ~= "SPELL_AURA_APPLIED"
for _, s in ipairs(swings) do
	if s.bear == nil then s.bear = startedInBear end
end

local function attachTarget(rec)
	for dt = -0.002, 0.002, 0.001 do
		local info = landedInfo[string.format("%.3f|%s|%s", rec.t + dt, rec.dst, tostring(rec.amount))]
		if info then rec.level, rec.armor = info.level, info.armor; return end
	end
	rec.level, rec.armor = mobLevel[rec.dst], mobArmor[rec.dst]
end
for _, s in ipairs(swings) do attachTarget(s) end
for _, m in ipairs(misses) do m.level = mobLevel[m.dst] end
for _, s in ipairs(spells) do s.level = mobLevel[s.dst]; s.armor = mobArmor[s.dst] end
for _, m in ipairs(spellMiss) do m.level = mobLevel[m.dst] end

local function pct(n, d) return d > 0 and string.format("%5.1f%%", 100 * n / d) or "  n/a" end
local function mean(list) local s = 0; for _, v in ipairs(list) do s = s + v end; return #list > 0 and s / #list or nil end
local function median(list)
	if #list == 0 then return nil end
	table.sort(list); local n = #list
	return n % 2 == 1 and list[(n + 1) / 2] or (list[n / 2] + list[n / 2 + 1]) / 2
end
local function f2(x, p) return x and string.format("%." .. (p or 2) .. "f", x) or "n/a" end

print(string.format("Player: %s (%s)", playerName, playerGUID))

-- White attack table by target level (target level minus 60).
print("\nWhite swing outcomes by target level (attempts exclude Maul):")
print("  lvl  attempts   miss   dodge  parry  glance   crit  crit/landed")
local byLevel = {}
local function bucket(level)
	local k = level or -1
	byLevel[k] = byLevel[k] or { n = 0, miss = 0, dodge = 0, parry = 0, glance = 0, crit = 0, landed = 0 }
	return byLevel[k]
end
for _, s in ipairs(swings) do
	local b = bucket(s.level); b.n = b.n + 1; b.landed = b.landed + 1
	if s.glance then b.glance = b.glance + 1 end
	if s.crit then b.crit = b.crit + 1 end
end
for _, m in ipairs(misses) do
	local b = bucket(m.level); b.n = b.n + 1
	local k = (m.kind or ""):lower()
	if b[k] then b[k] = b[k] + 1 end
end
local totals = { n = 0, miss = 0, dodge = 0, parry = 0, glance = 0, crit = 0, landed = 0 }
local levels = {}
for k in pairs(byLevel) do levels[#levels + 1] = k end
table.sort(levels)
for _, k in ipairs(levels) do
	local b = byLevel[k]
	for key in pairs(totals) do totals[key] = totals[key] + b[key] end
	print(string.format("  %3s  %8d  %s  %s  %s  %s  %s  %s", k < 0 and "?" or k, b.n,
		pct(b.miss, b.n), pct(b.dodge, b.n), pct(b.parry, b.n), pct(b.glance, b.n), pct(b.crit, b.n), pct(b.crit, b.landed)))
end
local T = totals
print(string.format("  all  %8d  %s  %s  %s  %s  %s  %s", T.n, pct(T.miss, T.n), pct(T.dodge, T.n), pct(T.parry, T.n),
	pct(T.glance, T.n), pct(T.crit, T.n), pct(T.crit, T.landed)))

-- Swing interval: gaps between consecutive swing attempts (white + Maul) under 4 s.
local attempts = {}
for _, s in ipairs(swings) do attempts[#attempts + 1] = s.t end
for _, m in ipairs(misses) do attempts[#attempts + 1] = m.t end
for _, s in ipairs(spells) do if s.id == 9881 then attempts[#attempts + 1] = s.t end end
for _, m in ipairs(spellMiss) do if m.id == 9881 then attempts[#attempts + 1] = m.t end end
table.sort(attempts)
local gaps = {}
for i = 2, #attempts do
	local g = attempts[i] - attempts[i - 1]
	if g > 0.5 and g < 4 then gaps[#gaps + 1] = g end
end
local med = median(gaps)
print(string.format("\nSwing interval: median %s s over %d gaps (2.5 s / median = %s, implied haste %s)",
	f2(med, 3), #gaps, f2(med and 2.5 / med, 3), med and string.format("%.1f%%", (2.5 / med - 1) * 100) or "n/a"))

-- Raw paw damage: baseAmount on non-crit, non-glancing white hits, against logged AP.
local bases, aps, ratios = {}, {}, {}
for _, s in ipairs(swings) do
	if s.bear and not s.crit and not s.glance and s.base and s.base > 0 then
		bases[#bases + 1] = s.base
		if s.ap then aps[#aps + 1] = s.ap end
		ratios[#ratios + 1] = s.amount / s.base
	end
end
local mb, ma = mean(bases), mean(aps)
print(string.format("\nRaw paw hit in Bear form (baseAmount, normal hits): mean %s, min %s, max %s, n=%d",
	f2(mb), f2(math.min(unpack(bases))), f2(math.max(unpack(bases))), #bases))
print(string.format("  logged AP on those swings: mean %s", f2(ma, 0)))
-- Least squares base = a + b*AP to separate weapon and AP contributions.
do
	local n, sx, sy, sxx, sxy = 0, 0, 0, 0, 0
	for _, s in ipairs(swings) do
		if s.bear and not s.crit and not s.glance and s.base and s.ap then
			n = n + 1; sx = sx + s.ap; sy = sy + s.base; sxx = sxx + s.ap * s.ap; sxy = sxy + s.ap * s.base
		end
	end
	local den = n * sxx - sx * sx
	if n > 2 and den > 0 then
		local b = (n * sxy - sx * sy) / den
		local a = (sy - b * sx) / n
		print(string.format("  fit base = %s + %s x AP  (paw formula with T0 = 2.5: slope %s, intercept 2.5 x weapon DPS)",
			f2(a), f2(b, 4), f2(2.5 / 14, 4)))
		print(string.format("  implied AP per DPS at T0 2.5: %s; implied weapon DPS: %s", f2(b > 0 and 2.5 / b, 2), f2(a / 2.5)))
	end
end
print(string.format("  amount/base on normal hits (1 - armor DR): mean %s", f2(mean(ratios), 4)))

-- Armor reduction by logged target armor, compared with the fallback formula at attacker level 60.
do
	local rows = {}
	for _, s in ipairs(swings) do
		if not s.crit and not s.glance and s.base and s.base > 0 and s.armor then
			local k = s.armor
			rows[k] = rows[k] or { n = 0, sum = 0, level = s.level }
			rows[k].n = rows[k].n + 1
			rows[k].sum = rows[k].sum + (1 - s.amount / s.base)
		end
	end
	print("\nObserved armor reduction (normal white hits) vs armor / (armor + 400 + 85 x 60):")
	print("   armor  lvl     n  observed  formula")
	local keys = {}
	for k, r in pairs(rows) do if r.n >= 10 then keys[#keys + 1] = k end end
	table.sort(keys)
	for _, k in ipairs(keys) do
		local r = rows[k]
		print(string.format("  %6d  %3s  %4d   %6.3f   %6.3f", k, tostring(r.level), r.n, r.sum / r.n, k / (k + 400 + 85 * 60)))
	end
end

-- Crit and glance damage relative to a normal hit on the same baseAmount scale.
do
	local critMult, glanceMult = {}, {}
	for _, s in ipairs(swings) do
		if s.base and s.base > 0 and s.armor then
			local dr = s.armor / (s.armor + 400 + 85 * 60)
			local normal = s.base * (1 - dr)
			if s.crit then critMult[#critMult + 1] = s.amount / normal end
			if s.glance then glanceMult[#glanceMult + 1] = s.amount / normal end
		end
	end
	print(string.format("\nWhite crit damage / normal (formula DR): mean %s (n=%d)", f2(mean(critMult), 3), #critMult))
	print(string.format("Glance damage / normal (formula DR): mean %s (n=%d)", f2(mean(glanceMult), 3), #glanceMult))
end

-- Ability summary.
print("\nAbilities:")
print("  spell                     hits  crits  crit%   mean dmg  mean base  misses")
local ab = {}
for _, s in ipairs(spells) do
	local k = s.name .. (s.periodic and " (tick)" or "")
	ab[k] = ab[k] or { n = 0, crit = 0, dmg = 0, base = 0, miss = 0 }
	local a = ab[k]
	a.n = a.n + 1; a.dmg = a.dmg + (s.amount or 0); a.base = a.base + (s.base or 0)
	if s.crit then a.crit = a.crit + 1 end
end
for _, m in ipairs(spellMiss) do
	ab[m.name] = ab[m.name] or { n = 0, crit = 0, dmg = 0, base = 0, miss = 0 }
	ab[m.name].miss = ab[m.name].miss + 1
end
local names = {}
for k in pairs(ab) do names[#names + 1] = k end
table.sort(names, function(x, y) return ab[x].n > ab[y].n end)
for _, k in ipairs(names) do
	local a = ab[k]
	print(string.format("  %-24s %5d  %5d  %s  %9s  %9s  %6d", k:sub(1, 24), a.n, a.crit, pct(a.crit, a.n),
		f2(a.n > 0 and a.dmg / a.n or nil, 1), f2(a.n > 0 and a.base / a.n or nil, 1), a.miss))
end

-- Weapon-based abilities against white hits at the same logged AP.
-- Spell events carry the target as the info unit, so the player's AP comes from
-- the nearest white swing (within 5 s). Comparing with white hits at the same AP
-- and within 20 s cancels buffs and gear.
do
	local normals = {}
	for _, w in ipairs(swings) do
		if not w.crit and not w.glance and w.base and w.ap then normals[#normals + 1] = w end
	end
	local function apAt(t)
		local best, bd
		for _, w in ipairs(swings) do
			local d = math.abs(w.t - t)
			if w.ap and (not bd or d < bd) then best, bd = w, d end
		end
		return bd and bd < 5 and best.ap or nil
	end
	-- White hits on bleeding vs non-bleeding targets at the same AP (Rend and Tear check).
	do
		local num, den, n = 0, 0, 0
		for _, a in ipairs(normals) do
			if a.bear and a.bleed then
				local sum, c = 0, 0
				for _, b in ipairs(normals) do
					if b.bear and not b.bleed and b.ap == a.ap and math.abs(a.t - b.t) < 30 then sum = sum + b.base; c = c + 1 end
				end
				if c >= 2 then num = num + a.base; den = den + sum / c; n = n + 1 end
			end
		end
		print(string.format("\nWhite base on bleeding / non-bleeding targets at same AP: %s (n=%d; 1.00 = no bleed bonus on white)",
			f2(den > 0 and num / den or nil, 3), n))
	end

	-- Ability base / (same-AP white base + listed rank bonus), split by target bleed.
	-- baseAmount is raw damage before crit and glance, so every Bear white swing is a
	-- usable baseline (a short fight may have only one normal hit). Matching by logged AP
	-- removes buffs such as Crusader's Holy Strength.
	-- Two predictions: "talents" = Savage Fury 2/2 (x1.10, Maul) and Rend and Tear 5/5
	-- (x1.15 vs bleeding) only; "+sheet" also applies the x1.10 sheet damage multiplier to
	-- the rank bonus (white already includes it): (W/N + bonus) x N x talents / (W + bonus).
	local whites = {}
	for _, w in ipairs(swings) do
		if w.bear and w.base and w.base > 0 and w.ap then whites[#whites + 1] = w end
	end
	local N = 1.10
	local listed = {
		{ id = 9881, label = "Maul", bonus = 128, predicted = { [true] = 1.10 * 1.15, [false] = 1.10 } },
		{ id = 1238070, label = "Primal Bite", bonus = 77, predicted = { [true] = 1.15, [false] = 1.00 } },
	}
	print("Ability base / (same-AP white base + rank bonus), all white swings as baseline:")
	for _, ab in ipairs(listed) do
		for _, bleeding in ipairs({ true, false }) do
			local ratios, whiteSum = {}, 0
			for _, s in ipairs(spells) do
				if s.id == ab.id and s.bleed == bleeding and s.base and s.base > 0 then
					local ap = apAt(s.t)
					local sum, c = 0, 0
					for _, w in ipairs(whites) do
						if w.ap == ap and math.abs(w.t - s.t) < 60 then sum = sum + w.base; c = c + 1 end
					end
					if c >= 2 then
						ratios[#ratios + 1] = s.base / (sum / c + ab.bonus)
						whiteSum = whiteSum + sum / c
					end
				end
			end
			local talents = ab.predicted[bleeding]
			local withSheet
			if #ratios > 0 then
				local W = whiteSum / #ratios
				withSheet = (W / N + ab.bonus) * N * talents / (W + ab.bonus)
			end
			local se
			if #ratios > 1 then
				local m, ss = mean(ratios), 0
				for _, r in ipairs(ratios) do ss = ss + (r - m) ^ 2 end
				se = math.sqrt(ss / (#ratios - 1)) / math.sqrt(#ratios)
			end
			print(string.format("  %-12s %-13s ratio %s%s (n=%d; predicted: talents %s, +sheet x1.10 on bonus %s)", ab.label,
				bleeding and "bleeding" or "not bleeding", f2(mean(ratios), 3), se and (" +/- " .. f2(se, 3)) or "",
				#ratios, f2(talents, 3), f2(withSheet, 3)))
		end
	end
end

-- Lacerate by stack count. Ticks: 15 per stack x Naturalist 1.10 x Genesis 1.10 x Rend and
-- Tear 1.15 = 20.87 per stack per 3 s, floored. Direct hit: about 10% of a white hit per stack
-- (including the new application), x1.15 once the target is bleeding.
do
	local whiteMean, wn = 0, 0
	for _, w in ipairs(swings) do if w.base and w.base > 0 then whiteMean = whiteMean + w.base; wn = wn + 1 end end
	whiteMean = wn > 0 and whiteMean / wn or nil
	local tick, direct = {}, {}
	for _, sp in ipairs(spells) do
		if sp.name == "Lacerate" and sp.base and sp.base > 0 then
			if sp.periodic and sp.lacStacks > 0 then
				local b = tick[sp.lacStacks] or { n = 0, s = 0 }; tick[sp.lacStacks] = b
				b.n = b.n + 1; b.s = b.s + sp.base
			elseif not sp.periodic then
				local k = sp.lacStacks -- stacks before this application
				local b = direct[k] or { n = 0, s = 0 }; direct[k] = b
				b.n = b.n + 1; b.s = b.s + sp.base
			end
		end
	end
	if next(tick) or next(direct) then
		print("\nLacerate by stacks (predicted tick = floor(20.87 x stacks)):")
		for k = 1, 5 do
			local b = tick[k]
			if b then print(string.format("  tick at %d stack(s): n=%3d mean raw %6.1f (predicted %d)", k, b.n, b.s / b.n, math.floor(20.87 * k))) end
		end
		for k = 0, 5 do
			local b = direct[k]
			if b and whiteMean then
				local after = math.min(k + 1, 5)
				print(string.format("  hit with %d stack(s) before: n=%3d mean raw %6.1f = %.3f x white per stack after (%d)",
					k, b.n, b.s / b.n, b.s / b.n / whiteMean / after, after))
			end
		end
	end
end

-- Haste regimes: buffs such as Warchief's Blessing (+15% melee haste) show up as a second mode.
do
	local fast, slow = 0, 0
	for _, g in ipairs(gaps) do
		if g < 2.35 then fast = fast + 1 elseif g < 2.7 then slow = slow + 1 end
	end
	print(string.format("\nSwing gaps: %d near %.2f s (+15%% haste), %d near 2.50 s (no haste)", fast, 2.5 / 1.15, slow))
end
