-- Minimal WoW API mock for GearHead client tests.
-- Only the calls GearHead uses are provided. Item loads are deferred until
-- mock.flush() so asynchronous behavior can be tested deterministically.

local Mock = {}

local function copy(t)
	if type(t) ~= "table" then return t end
	local o = {}
	for k, v in pairs(t) do o[k] = copy(v) end
	return o
end

-- Install the mock into env (a globals table) and return the controller.
function Mock.install(env)
	local m = {
		chat = {},
		errors = {},
		frames = {},
		queue = {},
		timers = {},
		items = {},
		equipped = {},
		ignoreCancel = false,
		player = {
			level = 60, className = "Druid", class = "DRUID", formID = 8,
			stats = { { 180, 200 }, { 90, 100 }, { 280, 300 } }, -- {base, effective} Str, Agi, Sta
			apBase = 700, apPos = 0, apNeg = 0,
			critPct = 20, hitRatingPct = 0, hitModifier = 0, expertisePct = 0, hastePct = 0,
			-- Armor 2086 = 4.6 x (200 item armor + Thick Hide 3x60 + 2.0 x 15 Defense above 300)
			--            + 200 Agility armor.
			maxHealth = 4500, armor = 2086, dodgePct = 15, healthMod = 1,
			defenseBase = 300, defenseMod = 15,
			-- Character sheet paw: 2.5 x (45 + 700/14) = 237.5 average.
			damageMin = 220, damageMax = 255, attackSpeed = 2.5,
		},
		-- Rating per 1% (rating per Defense point for index 2).
		ratingPerPct = { [2] = 1.5, [3] = 12, [6] = 10, [9] = 14, [18] = 10, [24] = 10 },
		-- Trait tree: spell name -> active rank.
		talents = { ["Savage Fury"] = 2, ["Rend and Tear"] = 5, ["Thick Hide"] = 3,
			["Predatory Strikes"] = 3, ["Heart of the Wild"] = 5, ["Natural Instincts"] = 2, ["Feral Instinct"] = 3,
			["Sharpened Claws"] = 2, ["Leader of the Pack"] = 1, ["Nature's Majesty"] = 2, ["Nature's Reach"] = 2,
			["Feral Swiftness"] = 2, ["Naturalist"] = 5, ["Natural Reaction"] = 0, ["Ferocity"] = 5,
			["Blood Frenzy"] = 2, ["Genesis"] = 5 },
	}
	env._G = env

	function m.link(id)
		local item = m.items[id]
		-- item:ID:enchantID:... (enchant field empty when the item has no enchant)
		local enchant = item and item.enchant and tostring(item.enchant.id) or ""
		return string.format("|cffa335ee|Hitem:%d:%s:::::::60:::::|h[%s]|h|r", id, enchant, item and item.name or ("Item " .. id))
	end

	local function idOf(linkOrID)
		if type(linkOrID) == "number" then return linkOrID end
		if type(linkOrID) == "string" then return tonumber(linkOrID:match("item:(%d+)")) end
		return nil
	end

	-- item = { id, name, equipLoc, stats (raw GetItemStats keys), tooltip = {lines}, setID, cached,
	--          enchant = { id, text, stats (raw keys added when m.statsIncludeEnchant) } }
	function m.addItem(item)
		item.stats = item.stats or {}
		if item.cached == nil then item.cached = true end
		m.items[item.id] = item
		return m.link(item.id)
	end

	function m.equip(slot, id) m.equipped[slot] = id end

	-- Chat and errors
	env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) table.insert(m.chat, msg) end }
	env.geterrorhandler = function() return function(err) table.insert(m.errors, err) end end
	env.SlashCmdList = {}

	m.windowTexts = {}
	local NL = string.char(10)
	function m.chatText() return table.concat(m.chat, NL) end
	-- Chat plus every text shown in a window (EditBox SetText), in order.
	function m.allText() return table.concat(m.chat, NL) .. NL .. table.concat(m.windowTexts, NL) end
	function m.clearChat() m.chat = {}; m.windowTexts = {} end

	-- Frames and events
	-- Frames accept any method (no-op) and record events, scripts, text, and visibility.
	-- Unknown fields stay nil (like real frames); only these methods are no-ops.
	local noop = function() end
	local METHODS = {}
	for _, name in ipairs({ "SetSize", "SetPoint", "SetFrameStrata", "SetMovable", "EnableMouse", "RegisterForDrag",
		"StartMoving", "StopMovingOrSizing", "SetClampedToScreen", "SetMultiLine", "SetAutoFocus", "SetFontObject",
		"SetWidth", "SetScrollChild", "SetFocus", "HighlightText", "UnregisterEvent" }) do
		METHODS[name] = noop
	end
	local FrameMeta = { __index = METHODS }
	local function newObject()
		local f = setmetatable({ events = {}, scripts = {}, shown = false }, FrameMeta)
		function f:RegisterEvent(e)
			if m.invalidEvents and m.invalidEvents[e] then error("Attempt to register unknown event \"" .. e .. "\"") end
			self.events[e] = true
		end
		function f:SetScript(name, fn) self.scripts[name] = fn end
		function f:SetText(text) self.text = text; table.insert(m.windowTexts, tostring(text)) end
		function f:GetText() return self.text end
		function f:Show() self.shown = true end
		function f:Hide() self.shown = false end
		function f:IsShown() return self.shown end
		function f:CreateFontString() return newObject() end
		return f
	end
	m.named = {}
	env.CreateFrame = function(_, name)
		local f = newObject()
		if name then m.named[name] = f; env[name] = f end
		table.insert(m.frames, f)
		return f
	end
	env.UIParent = newObject()
	env.UISpecialFrames = {}
	function m.fire(event, ...)
		for _, f in ipairs(m.frames) do
			if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
		end
	end

	env.C_Timer = { After = function(_, fn) table.insert(m.timers, fn) end }
	function m.runTimers()
		local t = m.timers
		m.timers = {}
		for _, fn in ipairs(t) do fn() end
	end

	-- Character
	local p = m.player
	env.GetBuildInfo = function() return "1.60.1", "71139", "Nov 1 2026", 16001 end
	env.UnitLevel = function() return p.level end
	env.UnitClass = function() return p.className, p.class, 11 end
	env.GetShapeshiftFormID = function() return p.formID end
	env.UnitStat = function(_, i) local s = p.stats[i]; return s[1], s[2], s[2] - s[1], 0 end
	env.UnitAttackPower = function() return p.apBase, p.apPos, p.apNeg end
	env.GetCritChance = function() return p.critPct end
	env.GetCombatRatingBonus = function(cr) if cr == 6 then return p.hitRatingPct end return 0 end
	env.GetHitModifier = function() return p.hitModifier end
	env.GetExpertise = function() return p.expertisePct, 0, 0 end
	env.GetMeleeHaste = function() return p.hastePct end
	env.UnitHealthMax = function() return p.maxHealth end
	-- baseline (before form bonus), effective, real, bonus (the form's extra armor)
	env.UnitArmor = function()
		local bonus = p.armorFormBonus or 0
		return p.armor - bonus, p.armor, p.armor, bonus
	end
	env.GetDodgeChance = function() return p.dodgePct end
	env.GetCombatRatingBonusForCombatRatingValue = function(cr, value)
		local per = m.ratingPerPct[cr]
		return per and value / per or nil
	end
	env.GetAttackPowerForStat = function(stat, value) if stat == 1 then return 2 * value end return 0 end
	env.GetCritChanceFromStat = function(stat, value) if stat == 2 then return value / 20 / 100 end return 0 end
	env.GetDodgeChanceFromAttribute = function() return p.stats[2][2] / 20 / 100 end
	env.GetUnitMaxHealthModifier = function() return p.healthMod end
	env.UnitDamage = function() return p.damageMin, p.damageMax, 0, 0, 0, 0, 1 end
	env.UnitAttackSpeed = function() return p.attackSpeed end
	env.GetGlancingBlowChance = function(skill, defense) return math.max(0, 0.10 + (defense - skill) * 0.02) end
	env.GetGlancingBlowPenalty = function(skill, defense) return math.max(0.05, (defense - skill) * 0.0233) end
	env.C_PaperDollInfo = {
		GetArmorEffectiveness = function(armor, level) return armor / (armor + 400 + 85 * level) end,
	}
	env.C_SpecializationInfo = {
		GetActiveSpecGroup = function() return 1 end,
		GetCombatConfigIDForSpecGroup = function() return 1234 end,
	}
	env.C_SpellBook = { IsSpellKnown = function() return true end }
	env.UnitDefenseSkill = function() return p.defenseBase, p.defenseMod end
	p.regen = p.regen or { outOfCombat = 9.2, combat = 0 }
	p.resist = p.resist or { 0, 30, 10, 0, 0, 0 } -- holy, fire, nature, frost, shadow, arcane
	env.GetHealthRegen = function() return p.regen.outOfCombat, p.regen.combat end
	p.buffs = p.buffs or { "Dire Bear Form" }
	env.C_UnitAuras = {
		GetBuffDataByIndex = function(_, i) return p.buffs[i] and { name = p.buffs[i] } or nil end,
	}
	env.UnitResistance = function(_, i) return p.resist[i], p.resist[i], 0, 0 end

	-- Traits: one tree; node i -> entry 100+i -> definition 200+i -> spell 300+i.
	local talentNames = {}
	for name in pairs(m.talents) do talentNames[#talentNames + 1] = name end
	table.sort(talentNames)
	env.C_Traits = {
		GetConfigInfo = function(configID) return { ID = configID, treeIDs = { 7 } } end,
		GetTreeNodes = function() local ids = {}; for i = 1, #talentNames do ids[i] = i end; return ids end,
		GetNodeInfo = function(_, nodeID)
			local rank = m.talents[talentNames[nodeID]]
			return { ID = nodeID, entryIDs = { 100 + nodeID }, activeRank = rank,
				activeEntry = rank > 0 and { entryID = 100 + nodeID, rank = rank } or nil }
		end,
		GetEntryInfo = function(_, entryID) return { definitionID = entryID + 100, maxRanks = 5 } end,
		GetDefinitionInfo = function(defID) return { spellID = defID + 100 } end,
	}
	env.C_Spell = { GetSpellName = function(spellID) return talentNames[spellID - 300] end }

	-- Equipment
	env.GetInventoryItemLink = function(_, slot)
		local id = m.equipped[slot]
		return id and m.link(id) or nil
	end
	env.GetInventoryItemID = function(_, slot) return m.equipped[slot] end

	-- Items
	env.C_Item = {
		GetItemInfoInstant = function(x)
			local item = m.items[idOf(x)]
			if not item then return nil end
			return item.id, "Armor", "Leather", item.equipLoc, 0, 4, 2
		end,
		GetItemStats = function(x)
			local item = m.items[idOf(x)]
			if not item or not item.cached then return nil end
			local out = copy(item.stats)
			local enchantID = type(x) == "string" and tonumber(x:match("item:%d+:(%d+)")) or nil
			if m.statsIncludeEnchant and item.enchant and enchantID and enchantID > 0 then
				for k, v in pairs(item.enchant.stats or {}) do out[k] = (out[k] or 0) + v end
			end
			return out
		end,
		IsItemDataCachedByID = function(id)
			local item = m.items[id]
			return item and item.cached or false
		end,
		GetItemSpell = function() return nil end,
		GetItemInfo = function(x)
			local item = m.items[idOf(x)]
			if not item or not item.cached then return nil end
			return item.name, m.link(item.id), 4, 60, 60, "Armor", "Leather", 1, item.equipLoc, 0, 0, 4, 2, 1, 0, item.setID
		end,
	}
	env.C_TooltipInfo = {
		GetHyperlink = function(link)
			local item = m.items[idOf(link)]
			if not item or not item.cached then return nil end
			local lines = { { leftText = item.name } }
			for _, text in ipairs(item.tooltip or {}) do lines[#lines + 1] = { leftText = text } end
			local enchantID = tonumber(link:match("item:%d+:(%d+)"))
			if item.enchant and enchantID and enchantID > 0 then
				lines[#lines + 1] = { leftText = item.enchant.text, type = 15 } -- ItemEnchantmentPermanent
			end
			return { lines = lines }
		end,
	}
	env.ITEM_SPELL_TRIGGER_ONEQUIP = "Equip:"
	env.ITEM_SPELL_TRIGGER_ONUSE = "Use:"
	env.ITEM_SPELL_TRIGGER_ONPROC = "Chance on hit:"

	local function newItemObject(id)
		local obj = { id = id }
		function obj:ContinueWithCancelOnItemLoad(cb)
			local item = m.items[self.id]
			if item and item.cached then
				cb()
				return function() end
			end
			local entry = { id = self.id, cb = cb }
			table.insert(m.queue, entry)
			return function() if not m.ignoreCancel then entry.cancelled = true end end
		end
		function obj:GetItemLink()
			return m.items[self.id] and m.link(self.id) or nil
		end
		return obj
	end
	env.Item = {
		CreateFromItemLink = function(_, link) return newItemObject(idOf(link)) end,
		CreateFromItemID = function(_, id) return newItemObject(id) end,
	}

	-- Clock (GetTime) and item tooltips (TooltipDataProcessor post-calls).
	m.time = 100
	env.GetTime = function() return m.time end
	env.Enum = { TooltipDataType = { Item = 0 } }
	m.tooltipPostCalls = {}
	env.TooltipDataProcessor = {
		AddTooltipPostCall = function(kind, fn)
			m.tooltipPostCalls[kind] = m.tooltipPostCalls[kind] or {}
			table.insert(m.tooltipPostCalls[kind], fn)
		end,
	}
	-- Bag and bank items carry a GUID; chat links carry a hyperlink.
	m.guids = {}
	env.C_Item.GetItemLinkByGUID = function(guid)
		local id = m.guids[guid]
		return id and m.link(id) or nil
	end
	local function newTooltip(name)
		local tip = { name = name, lines = {}, shown = false, refreshes = 0 }
		function tip:GetName() return self.name end
		function tip:AddLine(text, r, g, b) table.insert(self.lines, { left = text, color = { r, g, b } }) end
		function tip:AddDoubleLine(l, rt, lr, lg, lb, rr, rg, rb)
			table.insert(self.lines, { left = l, right = rt, color = { lr, lg, lb }, rightColor = { rr, rg, rb } })
		end
		function tip:IsShown() return self.shown end
		function tip:GetItem() return self.itemName, self.itemLink end
		-- Show the item: clear lines and run the item post-calls, like ProcessInfo.
		function tip:SetData(data)
			self.lines, self.shown, self.data = {}, true, data
			self.itemLink = data.hyperlink or (data.guid and m.guids[data.guid] and m.link(m.guids[data.guid])) or nil
			for _, fn in ipairs(m.tooltipPostCalls[0] or {}) do fn(self, data) end
		end
		function tip:RefreshData()
			self.refreshes = self.refreshes + 1
			self:SetData(self.data)
		end
		env[name] = tip
		return tip
	end
	newTooltip("GameTooltip")
	newTooltip("ItemRefTooltip")
	newTooltip("ShoppingTooltip1")
	-- Hover a bag item: m.hoverBag(itemID) -> GameTooltip
	function m.hoverBag(id, tipName)
		local guid = "Item-" .. id
		m.guids[guid] = id
		local tip = env[tipName or "GameTooltip"]
		tip:SetData({ guid = guid, id = id })
		return tip
	end
	function m.tooltipText(tip)
		local out = {}
		for _, l in ipairs(tip.lines) do out[#out + 1] = l.left .. (l.right and ("  " .. l.right) or "") end
		return table.concat(out, NL)
	end

	-- Deliver every pending item load in request order.
	function m.flush()
		while #m.queue > 0 do
			local entry = table.remove(m.queue, 1)
			local item = m.items[entry.id]
			if item then item.cached = true end
			if not entry.cancelled then entry.cb() end
		end
	end

	-- Remove an API (dotted path allowed) to simulate an unavailable call.
	function m.remove(path)
		local parent, last = env, nil
		for part in path:gmatch("[^%.]+") do
			if last then parent = parent[last] end
			last = part
		end
		parent[last] = nil
	end

	return m
end

return Mock
