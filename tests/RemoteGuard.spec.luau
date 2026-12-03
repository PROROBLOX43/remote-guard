--[[
	RemoteGuard tests. Run in Roblox Studio:
	  1. Put RemoteGuard (ModuleScript) in ReplicatedStorage.
	  2. Paste this file into the command bar (or a Script) and run it.
	Prints "RemoteGuard: N passed, 0 failed".
]]

local RemoteGuard = require(game:GetService("ReplicatedStorage"):WaitForChild("RemoteGuard"))
local t = RemoteGuard.t

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		warn("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function check(options, ...)
	return (RemoteGuard.checkArgs(options, ...))
end

test("type shorthands", function()
	local o = { args = { "string", "number", "boolean?" } }
	assert(check(o, "a", 1) == true)
	assert(check(o, "a", 1, false) == true)
	assert(check(o, 1, 1) == false)
	assert(check(o, "a") == false, "missing number")
end)

test("NaN and infinity rejected", function()
	local o = { args = { "number" } }
	assert(check(o, 0 / 0) == false)
	assert(check(o, math.huge) == false)
	assert(check(o, -math.huge) == false)
	assert(check(o, 5.5) == true)
end)

test("extra arguments rejected unless allowed", function()
	assert(check({ args = { "number" } }, 1, 2) == false)
	assert(check({ args = { "number" }, allowExtraArgs = true }, 1, 2) == true)
end)

test("string length cap", function()
	local o = { args = { "string" }, maxStringLength = 5 }
	assert(check(o, "12345") == true)
	assert(check(o, "123456") == false)
	assert(check({ args = { "string" } }, string.rep("x", 1001)) == false, "default cap 1000")
end)

test("integer range", function()
	local o = { args = { t.integer(1, 10) } }
	assert(check(o, 1) == true)
	assert(check(o, 10) == true)
	assert(check(o, 11) == false)
	assert(check(o, 2.5) == false)
end)

test("oneOf", function()
	local o = { args = { t.oneOf("Red", "Blue") } }
	assert(check(o, "Red") == true)
	assert(check(o, "Green") == false)
	assert(check(o, nil) == false)
end)

test("instances and class names", function()
	local part = Instance.new("Part")
	assert(check({ args = { "BasePart" } }, part) == true)
	assert(check({ args = { "Model" } }, part) == false)
	assert(check({ args = { t.instanceOf("Part") } }, part) == true)
	local folder = Instance.new("Folder")
	part.Parent = folder
	assert(check({ args = { t.descendantOf(folder, "BasePart") } }, part) == true)
	assert(check({ args = { t.descendantOf(folder) } }, Instance.new("Part")) == false)
	folder:Destroy()
end)

test("vectors", function()
	local o = { args = { t.vector3(100) } }
	assert(check(o, Vector3.new(1, 2, 3)) == true)
	assert(check(o, Vector3.new(0 / 0, 0, 0)) == false)
	assert(check(o, Vector3.new(1000, 0, 0)) == false)
	assert(check({ args = { "CFrame" } }, CFrame.new(1, 2, 3)) == true)
end)

test("arrays", function()
	local o = { args = { t.array("number", 3) } }
	assert(check(o, { 1, 2, 3 }) == true)
	assert(check(o, { 1, 2, 3, 4 }) == false)
	assert(check(o, { 1, "x" }) == false)
	assert(check(o, { a = 1 }) == false)
	assert(check(o, { [1] = 1, [3] = 3 }) == false)
end)

test("optional wrapper", function()
	local o = { args = { t.optional(t.integer(1, 5)) } }
	assert(check(o) == true)
	assert(check(o, 3) == true)
	assert(check(o, 9) == false)
end)

test("token bucket", function()
	local fakePlayer = {}
	local key = {}
	for _ = 1, 3 do
		assert(RemoteGuard.takeToken(fakePlayer :: any, key, 3, 1, 0) == true)
	end
	assert(RemoteGuard.takeToken(fakePlayer :: any, key, 3, 1, 0) == false, "bucket empty")
	assert(RemoteGuard.takeToken(fakePlayer :: any, key, 3, 1, 0.34) == true, "refilled one token")
	assert(RemoteGuard.takeToken(fakePlayer :: any, key, 3, 1, 0.35) == false)
	assert(RemoteGuard.takeToken(fakePlayer :: any, key, 3, 1, 10) == true, "full again")
end)

print(`RemoteGuard: {passed} passed, {failed} failed`)
return failed
