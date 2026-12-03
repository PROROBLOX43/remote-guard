-- Example: a guarded shop. Put in ServerScriptService.
-- Expects ReplicatedStorage.RemoteGuard and ReplicatedStorage.Remotes.{BuyItem, PlaceBlock, GetPrice}

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RemoteGuard = require(ReplicatedStorage.RemoteGuard)
local t = RemoteGuard.t
local remotes = ReplicatedStorage.Remotes

local PRICES = { Sword = 100, Shield = 75, Potion = 10 }

-- Log every violation in one place (e.g. to your admin panel or a webhook proxy).
RemoteGuard.onAnyViolation = function(player, remoteName, reason)
	warn(`[RemoteGuard] {player.Name} -> {remoteName}: {reason}`)
end

-- 1. Buy an item: max 3 purchases per second, item must exist, amount 1..10.
RemoteGuard.onServerEvent(remotes.BuyItem, {
	rate = { max = 3, per = 1 },
	args = { t.oneOf("Sword", "Shield", "Potion"), t.integer(1, 10) },
	kickAfter = 20, -- 20 malformed calls = definitely an exploiter
}, function(player, itemName, amount)
	local cost = PRICES[itemName] * amount
	print(`{player.Name} buys {amount}x {itemName} for {cost}`)
end)

-- 2. Place a block: position must be a sane Vector3 near the map, colour from a fixed list.
RemoteGuard.onServerEvent(remotes.PlaceBlock, {
	rate = { max = 10, per = 1 },
	args = { t.vector3(2048), t.oneOf("Red", "Green", "Blue") },
}, function(player, position, color)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	-- Validation stops bad data; game rules (like reach distance) are still your job:
	if not root or (root.Position - position).Magnitude > 30 then
		return
	end
	local block = Instance.new("Part")
	block.Size = Vector3.new(4, 4, 4)
	block.Anchored = true
	block.Position = position
	block.BrickColor = BrickColor.new(color == "Red" and "Bright red" or color == "Green" and "Bright green" or "Bright blue")
	block.Parent = workspace
end)

-- 3. RemoteFunction: rejected calls return the rejectValue instead of running the handler.
RemoteGuard.onServerInvoke(remotes.GetPrice, {
	rate = { max = 20, per = 1 },
	args = { "string" },
	rejectValue = 0,
}, function(_player, itemName)
	return PRICES[itemName] or 0
end)
