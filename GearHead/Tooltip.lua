-- GearHead item tooltips. Hovering an equippable item (bags, bank, chat links) adds the
-- comparison against what it would replace: the score change for each replacement
-- option (both ring or trinket slots), the DPS and survival change, and what each stat
-- of the swap contributes to the score. Green = better, red = worse, grey = no change.
-- WoW-only (tooltip hook). Tooltip.lines() only formats a report and is tested with the mock.

local _, ns = ...
local U, Client, Compare, Loadout = ns.util, ns.Client, ns.Compare, ns.Loadout

local Tooltip = {}
ns.Tooltip = Tooltip

local G = _G

Tooltip.COLORS = {
	up = { 0.25, 1, 0.25 },
	down = { 1, 0.31, 0.31 },
	neutral = { 0.62, 0.62, 0.62 },
	header = { 1, 0.82, 0 },
	text = { 1, 1, 1 },
}
-- Changes smaller than this (in percent) display as +0.00% and are shown grey.
Tooltip.TIE = 0.005

local function colorFor(v)
	if v == nil or math.abs(v) < Tooltip.TIE then return Tooltip.COLORS.neutral end
	return v > 0 and Tooltip.COLORS.up or Tooltip.COLORS.down
end
Tooltip.colorFor = colorFor

local function pctText(v) return v == nil and "n/a" or (U.fmtSigned(v, 2) .. "%") end

-- Percentage wrapped in its sign color, for values inside a line of another color.
local function pctColored(v)
	local c = colorFor(v)
	return string.format("|cff%02x%02x%02x%s|r", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5),
		math.floor(c[3] * 255 + 0.5), pctText(v))
end

local function valueText(v)
	if v == math.floor(v) then return string.format("%+d", v) end
	return string.format("%+.1f", v)
end

local function isSameItem(a, b)
	return a and b and a.link ~= nil and a.link == b.link
end

-- "Ring A (Finger 1)", "Old Maul (Main hand)", "empty Finger 2"
local function targetText(r)
	local option = r.option
	if #option.displaced == 0 then
		return "empty " .. (Loadout.SLOT_NAMES[option.slots[1]] or "slot")
	end
	local parts = {}
	for _, d in ipairs(option.displaced) do
		parts[#parts + 1] = string.format("%s (%s)", d.item.name or "?", Loadout.SLOT_NAMES[d.slot] or tostring(d.slot))
	end
	return table.concat(parts, " + ")
end

-- Tooltip lines for a Client.buildReport report. Each line is
-- { left, right = nil|text, color = {r,g,b}, rightColor = {r,g,b} }.
-- Returns {} when there is nothing to show (not equippable, or the item is the one equipped).
function Tooltip.lines(report)
	local out = {}
	if not report or report.error or not report.options then return out end
	local ctx = report.context
	local function add(left, right, color, rightColor)
		out[#out + 1] = { left = left, right = right, color = color or Tooltip.COLORS.text, rightColor = rightColor or color }
	end
	local warnings = ctx and ctx.warnings or {}
	-- An item that is already equipped (character pane, or the same ring worn in the
	-- other slot) says nothing: comparing it with itself or its neighbor is not a swap.
	local equipped = ctx and ctx.snapshot and ctx.snapshot.equipped or {}
	for slot = 1, 19 do
		if isSameItem(equipped[slot], report.candidate) then return out end
	end
	for _, r in ipairs(report.options) do
		local target = "vs " .. targetText(r)
		if r.status == "pending" then
			add(target, "loading...", Tooltip.COLORS.neutral)
		elseif r.score == nil then
			add(target, "unavailable", Tooltip.COLORS.neutral)
		else
			local c = colorFor(r.score)
			add(target, pctText(r.score), c)
			add(string.format("  DPS %s, survival %s", pctColored(r.pct.dps), pctColored(r.pct.survival)), nil, Tooltip.COLORS.neutral)
			local rows, interaction = Compare.statBreakdown(ctx, r)
			for _, row in ipairs(rows or {}) do
				add(string.format("  %s %s", valueText(row.value), Loadout.statLabel(row.stat)), pctText(row.score), colorFor(row.score))
			end
			if interaction and math.abs(interaction) >= Tooltip.TIE then
				add("  stat interactions (caps, armor curve)", pctText(interaction), colorFor(interaction))
			end
			local unmodeled = #r.unsupported - #warnings
			if unmodeled > 0 then
				add(string.format("  %d effect%s not modeled (partial)", unmodeled, unmodeled == 1 and "" or "s"),
					nil, Tooltip.COLORS.neutral)
			end
		end
	end
	if #out == 0 then return out end
	local e = ctx.encounter
	local share = ctx.settings and ctx.settings.dpsShare or 0.5
	table.insert(out, 1, { left = string.format("GearHead: %s, %d%% DPS / %d%% survival", e.label,
		U.round(share * 100), U.round((1 - share) * 100)), color = Tooltip.COLORS.header })
	for _, w in ipairs(warnings) do add("  " .. w, nil, Tooltip.COLORS.neutral) end
	return out
end

---------------------------------------------------------------------------
-- Hook
---------------------------------------------------------------------------
Tooltip.cache = { gen = -1 }

local function settingsKey()
	local s = ns.settings
	return table.concat({ tostring(s.encounter), tostring(s.dpsShare), tostring(s.magicShare), tostring(s.magicSchool) }, "|")
end

-- Lines for an item link, from the cache when the snapshot and settings are unchanged.
-- Returns lines and whether item data is still loading.
function Tooltip.linesFor(link)
	local snap, gen = Client.cachedSnapshot()
	if snap.class and snap.class ~= Client.profile().class then return {}, false end
	if Tooltip.cache.gen ~= gen then Tooltip.cache = { gen = gen } end
	local key = settingsKey() .. "|" .. link
	local hit = Tooltip.cache[key]
	if hit then return hit, false end
	local report = Client.buildReport(link, snap)
	local pending = report.candidate and report.candidate.pending or false
	for _, r in ipairs(report.options or {}) do
		if r.status == "pending" then pending = true end
	end
	local lines = Tooltip.lines(report)
	if not pending then Tooltip.cache[key] = lines end
	return lines, pending, snap
end

function Tooltip.linkFrom(tooltip, data)
	local link
	if type(data) == "table" then
		if data.guid then
			local ok, l = Client.call(nil, nil, "C_Item.GetItemLinkByGUID", data.guid)
			if ok then link = l end
		end
		link = link or data.hyperlink
	end
	if not link and tooltip and tooltip.GetItem then
		local ok, _, l = pcall(tooltip.GetItem, tooltip)
		if ok then link = l end
	end
	if type(link) ~= "string" or not link:find("item:", 1, true) then return nil end
	return link
end

-- Load the item and equipped gear, then redraw the tooltip if it still shows the item.
local function refreshWhenLoaded(tooltip, link, snap)
	if Tooltip.loading == link then return end
	Tooltip.loading = link
	if Tooltip.cancelLoad then Tooltip.cancelLoad() end
	local links = { link }
	for _, l in pairs(snap and snap.links or {}) do links[#links + 1] = l end
	Tooltip.cancelLoad = Client.loadLinks(links, function()
		Tooltip.loading = nil
		Client.invalidateSnapshot()
		if tooltip.IsShown and tooltip:IsShown() and tooltip.RefreshData and Tooltip.linkFrom(tooltip) == link then
			tooltip:RefreshData()
		end
	end)
end

-- Tooltips that get the comparison: the main tooltip (bags, bank, vendors) and
-- chat-link tooltips. Shopping (compare) tooltips show equipped items.
Tooltip.ALLOWED = { GameTooltip = true, ItemRefTooltip = true }

function Tooltip.onItem(tooltip, data)
	if not (ns.settings and ns.settings.tooltip) then return end
	local name = tooltip and tooltip.GetName and tooltip:GetName()
	if not Tooltip.ALLOWED[name] then return end
	local ok, err = pcall(function()
		local link = Tooltip.linkFrom(tooltip, data)
		if not link then return end
		local lines, pending, snap = Tooltip.linesFor(link)
		if pending then refreshWhenLoaded(tooltip, link, snap) end
		if #lines == 0 then return end
		tooltip:AddLine(" ")
		for _, l in ipairs(lines) do
			local c, rc = l.color, l.rightColor
			if l.right then
				tooltip:AddDoubleLine(l.left, l.right, c[1], c[2], c[3], rc[1], rc[2], rc[3])
			else
				tooltip:AddLine(l.left, c[1], c[2], c[3])
			end
		end
	end)
	if not ok then ns.log("tooltip: %s", tostring(err)) end
end

local TDP = G.TooltipDataProcessor
local itemType = G.Enum and G.Enum.TooltipDataType and G.Enum.TooltipDataType.Item
if TDP and TDP.AddTooltipPostCall and itemType then
	TDP.AddTooltipPostCall(itemType, Tooltip.onItem)
	Tooltip.hooked = true
end

return Tooltip
