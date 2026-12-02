-- Standalone test runner for GearHead.
--   luajit tests/run.lua            (Lua 5.1 semantics, like the WoW client)
--   lua tests/run.lua               (5.1 through 5.4 also work)
--
-- 1. Loads the pure modules in GearHead.toc order and runs the shared TestSuite,
--    exactly as /gearhead test does in game.
-- 2. Runs tests/client_spec.lua, which loads every addon file against a mock WoW API.
-- Exits non-zero on any failure.

local function scriptDir()
	local src = debug.getinfo(1, "S").source:sub(2)
	return (src:match("^(.*)[/\\][^/\\]*$") or ".")
end

local TESTS = scriptDir()
local ROOT = TESTS .. "/.."
local ADDON = ROOT .. "/GearHead"

-- Files that call the WoW API. They are exercised by client_spec.lua instead.
local CLIENT_ONLY = { ["Client.lua"] = true, ["Tooltip.lua"] = true, ["Window.lua"] = true, ["Commands.lua"] = true }

local function tocFiles()
	local files = {}
	local fh = assert(io.open(ADDON .. "/GearHead.toc", "r"))
	for line in fh:lines() do
		line = line:gsub("\r$", ""):gsub("^%s+", ""):gsub("%s+$", "")
		if line ~= "" and line:sub(1, 1) ~= "#" then
			files[#files + 1] = (line:gsub("\\", "/"))
		end
	end
	fh:close()
	return files
end

local function loadAddon(ns, filter)
	for _, rel in ipairs(tocFiles()) do
		if not filter or filter(rel) then
			local chunk, err = loadfile(ADDON .. "/" .. rel)
			if not chunk then error("load " .. rel .. ": " .. tostring(err)) end
			chunk("GearHead", ns)
		end
	end
	return ns
end

local M = { ROOT = ROOT, ADDON = ADDON, TESTS = TESTS, tocFiles = tocFiles, loadAddon = loadAddon }

-- When required by client_spec.lua, only expose helpers.
if ... == "gearhead_test_runner" then return M end

print("== GearHead calculation suite (" .. (_VERSION or "?") .. (jit and (", " .. jit.version) or "") .. ") ==")
local ns = loadAddon({}, function(rel) return not CLIENT_ONLY[rel] end)
if arg and (arg[1] == "-v" or arg[1] == "--verbose") then ns.debugEnabled = true end
local _, failed = ns.TestSuite.run(print)

print("")
print("== GearHead client integration (mock WoW API) ==")
package.loaded["gearhead_test_runner"] = M
local spec = assert(loadfile(TESTS .. "/client_spec.lua"))
local specFailed = spec(M)

print("")
print("== GearHead talent data (data/druid.json) ==")
local dataFailed = assert(loadfile(TESTS .. "/data_spec.lua"))(M)

local total = (failed or 0) + (specFailed or 0) + (dataFailed or 0)
print("")
print(total == 0 and "ALL TESTS PASSED" or ("FAILURES: " .. total))
os.exit(total == 0 and 0 or 1)
