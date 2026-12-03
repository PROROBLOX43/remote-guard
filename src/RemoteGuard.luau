--[[
	RemoteGuard — rate limiting + argument validation for Roblox remotes.
	https://github.com/PROROBLOX43/remote-guard  ·  MIT License

	Exploiters can fire any RemoteEvent with any arguments, as often as they like.
	RemoteGuard sits between the remote and your handler and drops calls that:
	  • come in faster than you allow (per player, per remote)
	  • have the wrong types, NaN / infinite numbers, giant strings, or extra arguments
	  • fail your own checks

	Usage (server):
		local RemoteGuard = require(path.to.RemoteGuard)
		local t = RemoteGuard.t

		RemoteGuard.onServerEvent(remotes.BuyItem, {
			rate = { max = 5, per = 1 },          -- 5 calls per second per player
			args = { "string", t.integer(1, 99) },
		}, function(player, itemId, amount)
			-- only reached with a valid string and a whole number 1..99
		end)
]]

local Players = game:GetService("Players")

export type Check = (value: any) -> (boolean, string?)
export type ArgSpec = string | Check
export type Options = {
	args: { ArgSpec }?,
	rate: { max: number, per: number }?,
	allowExtraArgs: boolean?,
	maxStringLength: number?,
	kickAfter: number?,
	kickMessage: string?,
	onViolation: ((player: Player, reason: string) -> ())?,
}

local RemoteGuard = {}
RemoteGuard.DEFAULT_MAX_STRING = 1000

-- Global hook, called for every violation on every guarded remote.
-- Set this to log to your analytics / admin panel.
RemoteGuard.onAnyViolation = nil :: ((player: Player, remoteName: string, reason: string) -> ())?

local violations: { [Player]: number } = {}
local buckets: { [Player]: { [any]: { tokens: number, last: number } } } = {}

Players.PlayerRemoving:Connect(function(player)
	violations[player] = nil
	buckets[player] = nil
end)

---------------------------------------------------------------- validators

local t = {}
RemoteGuard.t = t

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function t.number(min: number?, max: number?): Check
	return function(v)
		if not isFiniteNumber(v) then
			return false, "expected a finite number, got " .. typeof(v)
		end
		if min and v < min then
			return false, `number {v} is below {min}`
		end
		if max and v > max then
			return false, `number {v} is above {max}`
		end
		return true
	end
end

function t.integer(min: number?, max: number?): Check
	local inner = t.number(min, max)
	return function(v)
		local ok, err = inner(v)
		if not ok then
			return false, err
		end
		if v % 1 ~= 0 then
			return false, `expected a whole number, got {v}`
		end
		return true
	end
end

function t.string(maxLength: number?, minLength: number?): Check
	return function(v)
		if type(v) ~= "string" then
			return false, "expected a string, got " .. typeof(v)
		end
		if maxLength and #v > maxLength then
			return false, `string is {#v} chars (max {maxLength})`
		end
		if minLength and #v < minLength then
			return false, `string is {#v} chars (min {minLength})`
		end
		return true
	end
end

function t.oneOf(...: any): Check
	local allowed = {}
	for _, value in { ... } do
		allowed[value] = true
	end
	return function(v)
		if v ~= nil and allowed[v] then
			return true
		end
		return false, `value {tostring(v)} is not one of the allowed values`
	end
end

function t.instanceOf(className: string): Check
	return function(v)
		if typeof(v) ~= "Instance" then
			return false, "expected an Instance, got " .. typeof(v)
		end
		if not v:IsA(className) then
			return false, `expected a {className}, got {v.ClassName}`
		end
		return true
	end
end

-- An Instance that is a descendant of `ancestor` (e.g. workspace.Shops).
function t.descendantOf(ancestor: Instance, className: string?): Check
	return function(v)
		if typeof(v) ~= "Instance" then
			return false, "expected an Instance, got " .. typeof(v)
		end
		if not v:IsDescendantOf(ancestor) then
			return false, `{v:GetFullName()} is not inside {ancestor:GetFullName()}`
		end
		if className and not v:IsA(className) then
			return false, `expected a {className}, got {v.ClassName}`
		end
		return true
	end
end

function t.vector3(maxMagnitude: number?): Check
	return function(v)
		if typeof(v) ~= "Vector3" then
			return false, "expected a Vector3, got " .. typeof(v)
		end
		if not (isFiniteNumber(v.X) and isFiniteNumber(v.Y) and isFiniteNumber(v.Z)) then
			return false, "Vector3 contains NaN or infinity"
		end
		if maxMagnitude and v.Magnitude > maxMagnitude then
			return false, `Vector3 magnitude {v.Magnitude} is above {maxMagnitude}`
		end
		return true
	end
end

function t.cframe(): Check
	return function(v)
		if typeof(v) ~= "CFrame" then
			return false, "expected a CFrame, got " .. typeof(v)
		end
		for _, n in { v:GetComponents() } do
			if not isFiniteNumber(n) then
				return false, "CFrame contains NaN or infinity"
			end
		end
		return true
	end
end

-- A plain array whose items all pass `item`, with at most `maxLength` entries.
function t.array(item: ArgSpec, maxLength: number): Check
	return function(v)
		if type(v) ~= "table" then
			return false, "expected an array, got " .. typeof(v)
		end
		local count = 0
		for key in v do
			count += 1
			if type(key) ~= "number" or key % 1 ~= 0 or key < 1 then
				return false, "array has a non-index key"
			end
			if count > maxLength then
				return false, `array has more than {maxLength} items`
			end
		end
		if count ~= #v then
			return false, "array has holes"
		end
		for i, value in v do
			local ok, err = RemoteGuard.checkValue(item, value, RemoteGuard.DEFAULT_MAX_STRING)
			if not ok then
				return false, `item {i}: {err}`
			end
		end
		return true
	end
end

function t.optional(spec: ArgSpec): Check
	return function(v)
		if v == nil then
			return true
		end
		return RemoteGuard.checkValue(spec, v, RemoteGuard.DEFAULT_MAX_STRING)
	end
end

t.any = function(_v)
	return true
end :: Check

---------------------------------------------------------------- type-name shorthands

-- "string", "number", "boolean", "Vector3", "Part" (any class name), "any";
-- add "?" for optional: "number?".
function RemoteGuard.checkValue(spec: ArgSpec, value: any, maxString: number): (boolean, string?)
	if type(spec) == "function" then
		local ok, err = spec(value)
		return ok == true, err
	end

	local name = spec :: string
	if string.sub(name, -1) == "?" then
		if value == nil then
			return true
		end
		name = string.sub(name, 1, -2)
	end

	if name == "any" then
		return true
	elseif name == "number" then
		return t.number()(value)
	elseif name == "integer" then
		return t.integer()(value)
	elseif name == "string" then
		return t.string(maxString)(value)
	elseif name == "boolean" then
		if type(value) == "boolean" then
			return true
		end
		return false, "expected a boolean, got " .. typeof(value)
	elseif name == "Vector3" then
		return t.vector3()(value)
	elseif name == "CFrame" then
		return t.cframe()(value)
	elseif name == "Instance" then
		return t.instanceOf("Instance")(value)
	end

	local kind = typeof(value)
	if kind == name then
		return true
	end
	if kind == "Instance" then
		if value:IsA(name) then
			return true
		end
		return false, `expected a {name}, got {value.ClassName}`
	end
	return false, `expected {name}, got {kind}`
end

-- Checks a full argument list. Returns ok, reason.
function RemoteGuard.checkArgs(options: Options, ...: any): (boolean, string?)
	local specs = options.args
	if not specs then
		return true
	end
	local count = select("#", ...)
	local args = { ... }
	if count > #specs and not options.allowExtraArgs then
		return false, `got {count} arguments, expected at most {#specs}`
	end
	local maxString = options.maxStringLength or RemoteGuard.DEFAULT_MAX_STRING
	for i, spec in specs do
		local ok, err = RemoteGuard.checkValue(spec, args[i], maxString)
		if not ok then
			return false, `argument {i}: {err or "invalid"}`
		end
	end
	return true
end

---------------------------------------------------------------- rate limiting

-- Token bucket: `max` calls allowed, refilling fully over `per` seconds.
function RemoteGuard.takeToken(player: Player, key: any, max: number, per: number, now: number?): boolean
	local clock = now or os.clock()
	local playerBuckets = buckets[player]
	if not playerBuckets then
		playerBuckets = {}
		buckets[player] = playerBuckets
	end
	local bucket = playerBuckets[key]
	if not bucket then
		bucket = { tokens = max, last = clock }
		playerBuckets[key] = bucket
	end
	local refill = (clock - bucket.last) * (max / per)
	bucket.tokens = math.min(max, bucket.tokens + refill)
	bucket.last = clock
	if bucket.tokens >= 1 then
		bucket.tokens -= 1
		return true
	end
	return false
end

---------------------------------------------------------------- core

local function reportViolation(player: Player, remoteName: string, options: Options, reason: string)
	local count = (violations[player] or 0) + 1
	violations[player] = count

	if options.onViolation then
		task.spawn(options.onViolation, player, reason)
	end
	if RemoteGuard.onAnyViolation then
		task.spawn(RemoteGuard.onAnyViolation, player, remoteName, reason)
	end
	if options.kickAfter and count >= options.kickAfter and player.Parent then
		player:Kick(options.kickMessage or "Kicked for sending invalid requests.")
	end
end

-- Returns true if the call should go through.
local function admit(remote: Instance, options: Options, player: Player, ...: any): boolean
	local rate = options.rate
	if rate and not RemoteGuard.takeToken(player, remote, rate.max, rate.per) then
		-- Rate-limit hits are not counted towards kickAfter by default; lag can cause bursts.
		if options.onViolation then
			task.spawn(options.onViolation, player, "rate limited")
		end
		return false
	end
	local ok, reason = RemoteGuard.checkArgs(options, ...)
	if not ok then
		reportViolation(player, remote.Name, options, reason or "invalid arguments")
		return false
	end
	return true
end

--[[
	Guard a RemoteEvent. Returns the RBXScriptConnection.
]]
function RemoteGuard.onServerEvent(
	remote: RemoteEvent,
	options: Options,
	handler: (player: Player, ...any) -> ()
): RBXScriptConnection
	assert(typeof(remote) == "Instance" and remote:IsA("RemoteEvent"), "RemoteGuard.onServerEvent expects a RemoteEvent")
	assert(type(handler) == "function", "RemoteGuard.onServerEvent expects a handler function")
	return remote.OnServerEvent:Connect(function(player, ...)
		if admit(remote, options, player, ...) then
			handler(player, ...)
		end
	end)
end

--[[
	Guard a RemoteFunction. Rejected calls return `options.rejectValue` (default nil)
	to the client instead of running the handler.
]]
function RemoteGuard.onServerInvoke(
	remote: RemoteFunction,
	options: Options & { rejectValue: any? },
	handler: (player: Player, ...any) -> ...any
)
	assert(typeof(remote) == "Instance" and remote:IsA("RemoteFunction"), "RemoteGuard.onServerInvoke expects a RemoteFunction")
	assert(type(handler) == "function", "RemoteGuard.onServerInvoke expects a handler function")
	remote.OnServerInvoke = function(player, ...)
		if admit(remote, options, player, ...) then
			return handler(player, ...)
		end
		return options.rejectValue
	end
end

function RemoteGuard.getViolations(player: Player): number
	return violations[player] or 0
end

function RemoteGuard.resetViolations(player: Player)
	violations[player] = nil
end

return RemoteGuard
