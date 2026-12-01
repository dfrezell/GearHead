-- Checks the Bear profile's talent table against data/druid.json (the Forever talent
-- tree): every modeled talent and every noted talent exists, with matching max ranks.
-- Run through tests/run.lua. Returns the number of failures.

local M = ...
local path = M.ROOT .. "/data/druid.json"
local fh = io.open(path, "rb")
if not fh then
	print("SKIP data/druid.json not found")
	return 0
end
local text = fh:read("*a")
fh:close()

-- Minimal extraction: each talent object starts with "name", "required_points", "max_ranks".
local talents = {}
for name, maxRanks in text:gmatch('"name":%s*"([^"]+)",%s*"required_points":%s*%d+,%s*"max_ranks":%s*(%d+)') do
	talents[name] = tonumber(maxRanks)
end

local ns = M.loadAddon({}, function(rel) return rel == "Core.lua" or rel:find("^Profiles/") end)
local profile = ns.Profiles.FeralBear
local failures = {}
local count = 0
for key, t in pairs(profile.talents) do
	count = count + 1
	local found = talents[t.name]
	for _, alias in ipairs(t.aliases or {}) do found = found or talents[alias] end
	if not found then
		failures[#failures + 1] = string.format("%s (%s) not in druid.json", t.name, key)
	elseif t.max ~= found then
		failures[#failures + 1] = string.format("%s max %s, druid.json %d", t.name, tostring(t.max), found)
	end
end
for name in pairs(profile.talentNotes or {}) do
	if not talents[name] then failures[#failures + 1] = string.format("talentNotes: %s not in druid.json", name) end
end

local total = 0
for _ in pairs(talents) do total = total + 1 end
for _, f in ipairs(failures) do print("FAIL " .. f) end
print(string.format("%d modeled talents checked against %d in druid.json%s", count, total,
	#failures > 0 and (", " .. #failures .. " failed") or ", all match"))
return #failures
