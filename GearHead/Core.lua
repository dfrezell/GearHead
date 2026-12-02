-- GearHead core: namespace bootstrap, shared utilities, logging, and request tracking.
-- Pure Lua 5.1. No WoW API calls here so the standalone test runner can load it.

local addonName, ns = ...
ns = ns or {}
ns.name = addonName or "GearHead"
ns.VERSION = "0.1.0"
ns.TOLERANCE = 1e-6
ns.Profiles = ns.Profiles or {}

---------------------------------------------------------------------------
-- Utilities
---------------------------------------------------------------------------
local U = {}
ns.util = U

function U.clamp(x, lo, hi)
	if x < lo then return lo end
	if x > hi then return hi end
	return x
end

function U.approxEq(a, b, tol)
	if a == nil or b == nil then return a == b end
	return math.abs(a - b) <= (tol or ns.TOLERANCE)
end

function U.round(x, places)
	local m = 10 ^ (places or 0)
	if x >= 0 then
		return math.floor(x * m + 0.5) / m
	end
	return -math.floor(-x * m + 0.5) / m
end

function U.copy(t)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do out[k] = U.copy(v) end
	return out
end

function U.sortedKeys(t)
	local keys = {}
	for k in pairs(t) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
	return keys
end

function U.isEmpty(t)
	return next(t) == nil
end

-- Number formatting. nil is shown as "n/a" and is never coerced to zero.
function U.fmt(x, places)
	if x == nil then return "n/a" end
	return string.format("%." .. (places or 2) .. "f", x)
end

function U.fmtSigned(x, places)
	if x == nil then return "n/a" end
	local s = string.format("%." .. (places or 2) .. "f", x)
	if x >= 0 and s:sub(1, 1) ~= "-" then s = "+" .. s end
	return s
end

-- Fraction (0.075) -> "7.50%".
function U.fmtPct(fraction, places)
	if fraction == nil then return "n/a" end
	return string.format("%." .. (places or 2) .. "f%%", fraction * 100)
end

function U.trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

---------------------------------------------------------------------------
-- Output and debug logging
---------------------------------------------------------------------------
ns.PREFIX = "GearHead: "

-- ns.out is replaced by the client with a chat-frame writer. Standalone it is print.
ns.out = ns.out or function(msg) print(msg) end

function ns.print(msg)
	ns.out(ns.PREFIX .. tostring(msg))
end

ns.debugEnabled = false

-- Debug lines are kept in a ring buffer (/gearhead log). ns.onLog, when set by the
-- command layer, also routes them into the current command's window; without it
-- (standalone tests) they are printed.
ns.debugLines = {}
ns.DEBUG_LINES_MAX = 500

function ns.log(fmtString, ...)
	if not ns.debugEnabled then return end
	local ok, msg = pcall(string.format, fmtString, ...)
	if not ok then msg = tostring(fmtString) end
	local line = "[debug] " .. msg
	table.insert(ns.debugLines, line)
	if #ns.debugLines > ns.DEBUG_LINES_MAX then table.remove(ns.debugLines, 1) end
	if ns.onLog then
		ns.onLog(line)
	else
		ns.out(ns.PREFIX .. line)
	end
end

---------------------------------------------------------------------------
-- Request tracker: a late async response for a superseded request is dropped.
---------------------------------------------------------------------------
local Tracker = {}
Tracker.__index = Tracker

function ns.newRequestTracker()
	return setmetatable({ seq = 0 }, Tracker)
end

function Tracker:begin()
	self.seq = self.seq + 1
	return self.seq
end

function Tracker:isCurrent(token)
	return token == self.seq
end

function Tracker:cancelAll()
	self.seq = self.seq + 1
end

---------------------------------------------------------------------------
-- Saved settings
---------------------------------------------------------------------------
ns.DEFAULTS = {
	encounter = "boss",   -- "boss" or "same-level"
	dpsShare = 0.5,       -- DPS share of the combined score; survival gets the rest
	magicShare = 0,       -- share of incoming damage that is magic (fight-specific)
	magicSchool = "fire",
	debug = false,
	tooltip = true,       -- add the comparison to item tooltips (bags, bank, links)
}

-- Fill missing keys in a saved table from DEFAULTS and return it.
function ns.applyDefaults(saved)
	saved = type(saved) == "table" and saved or {}
	for k, v in pairs(ns.DEFAULTS) do
		if saved[k] == nil then saved[k] = v end
	end
	return saved
end

ns.settings = ns.applyDefaults(nil)

return ns
