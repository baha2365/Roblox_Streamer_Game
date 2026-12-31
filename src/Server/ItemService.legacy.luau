--!strict
-- Gives every character its food, drinks and medicines, and lets it use them. The client
-- asks with the Consume event, for a certain place in the backpack or for any; the character then takes the item in the hand for
-- UseTime seconds and goes back to its gun (see Server.Hands). Picking a gun, using furniture or
-- dying stops it, and then nothing is used up. The movement is in Client.EatDrink,
-- the numbers of each item are in GameConfig.Items. What is still inside food or a
-- drink is in its "Left" attribute; a medicine is gone after one use.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Inventory = require(ReplicatedStorage.Shared.Inventory)
local ItemNeeds = require(ReplicatedStorage.Shared.ItemNeeds)
local Hands = require(script.Parent.Hands)
local Storage = require(script.Parent.Storage)
local Consume = ReplicatedStorage.Remotes.Consume
local templates = ServerStorage.Items

local FULL = 100
local MINIMUM = 0.5 -- less than this left in an item counts as empty

local busy: { [Player]: boolean } = {}

-- Moves as much as the character needs out of the item. Returns whether the item
-- is empty now.
local function take(character: Model, tool: Tool, item: GameConfig.Item): boolean
	if not item.Fills then
		return true
	end
	local value = character:GetAttribute(item.Fills) :: number
	local left = tool:GetAttribute("Left") :: number
	local amount = math.min(FULL - value, left)
	character:SetAttribute(item.Fills, value + amount)
	tool:SetAttribute("Left", left - amount)
	return left - amount < MINIMUM
end

-- What a medicine does. NeedsService makes the health grow faster until
-- HealthGrowthUntil, which is a time of workspace:GetServerTimeNow().
local function heal(character: Model, humanoid: Humanoid, item: GameConfig.Item)
	if item.Health then
		humanoid.Health = math.min(humanoid.Health + item.Health, humanoid.MaxHealth)
	end
	if item.Energy then
		local energy = character:GetAttribute("Energy") :: number
		character:SetAttribute("Energy", math.min(energy + item.Energy, FULL))
	end
	if item.HealthGrowth and item.GrowthTime then
		character:SetAttribute("HealthGrowth", item.HealthGrowth)
		character:SetAttribute("HealthGrowthUntil", workspace:GetServerTimeNow() + item.GrowthTime)
	end
end

-- An item that needs both hands has a LeftHandWeld for the part in the left one.
local function holdInLeftHand(character: Model, tool: Tool)
	local weld = tool:FindFirstChild("LeftHandWeld", true) :: Weld?
	local hand = character:FindFirstChild("LeftHand") :: BasePart?
	local grip = hand and hand:FindFirstChild("LeftGripAttachment") :: Attachment?
	if weld and hand and grip then
		weld.Part0 = hand
		weld.C0 = grip.CFrame
	end
end

local function consume(player: Player, name: string, slot: string?)
	local item = GameConfig.Items[name]
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local backpack = player:FindFirstChildOfClass("Backpack")
	local tool = Inventory.pick(player, name, slot)
	if
		not item
		or not character
		or not humanoid
		or not backpack
		or humanoid.Health <= 0
		or character:GetAttribute("Action") -- on furniture
		or not tool
		or ItemNeeds.whyNot(character, item) -- needs nothing
	then
		return
	end

	local token = Hands.free(player)
	if not token then
		return
	elseif tool.Parent ~= backpack then
		Hands.done(player, token)
		return
	end
	holdInLeftHand(character, tool)
	humanoid:EquipTool(tool)
	local finish = os.clock() + item.UseTime
	while os.clock() < finish do
		task.wait()
		if tool.Parent ~= character or humanoid.Health <= 0 then
			Hands.done(player, token)
			return -- put away before it was finished
		end
	end

	heal(character, humanoid, item)
	local empty = take(character, tool, item)
	humanoid:UnequipTools()
	if empty then
		tool:Destroy()
	end
	Hands.done(player, token)
end

Consume.OnServerEvent:Connect(function(player, name: any, slot: any)
	if type(name) ~= "string" or (slot ~= nil and not Inventory.isSlot(slot)) or busy[player] then
		return
	end
	busy[player] = true
	local ok, message = pcall(consume, player, name, slot)
	busy[player] = nil
	if not ok then
		warn(message)
	end
end)

local function onCharacter(player: Player, character: Model)
	player:WaitForChild("Backpack")
	if not character:IsDescendantOf(workspace) then
		return -- replaced by a newer character meanwhile
	end
	for _, name in GameConfig.StartingItems do
		local tool = templates:FindFirstChild(name)
		if tool then
			for _ = 1, GameConfig.StartingCounts[name] or 1 do
				local item = tool:Clone()
				item:SetAttribute("Left", GameConfig.Items[name].Amount)
				if not Storage.give(player, item) then
					warn(`There is no room for {name} in the backpack`)
					item:Destroy()
				end
			end
		else
			warn(`There is no item named {name} in ServerStorage.Items`)
		end
	end
end

local function onPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	if player.Character then
		onCharacter(player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end
