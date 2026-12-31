--!strict
-- Gives every character its weapons and bullets: the first weapon in the hand, the
-- others in their places of the backpack. All guns are loaded. The player picks them there or in the quick cells
-- (see Client.QuickBar and Client.BackpackScreen); how they get into the hand is in
-- Server.Hands.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Inventory = require(ReplicatedStorage.Shared.Inventory)
local Hands = require(script.Parent.Hands)
local Storage = require(script.Parent.Storage)
local templates = ServerStorage.Weapons
local items = ServerStorage.Items

local function onCharacter(player: Player, character: Model)
	player:WaitForChild("Backpack")
	if not character:IsDescendantOf(workspace) then
		return -- replaced by a newer character meanwhile
	end
	local inHand: Tool? = nil
	for i, name in GameConfig.StartingWeapons do
		local template = templates:FindFirstChild(name)
		if not template then
			warn(`There is no weapon named {name} in ServerStorage.Weapons`)
			continue
		end
		local tool = template:Clone()
		tool:SetAttribute("Loaded", GameConfig.Weapons[name].Magazine)
		if not Storage.give(player, tool, if i == 1 then character else nil) then
			warn(`There is no room for {name} in the backpack`)
			tool:Destroy()
		elseif i == 1 then
			inHand = tool
		end
	end
	for name, count in GameConfig.StartingBullets do
		local template = items:FindFirstChild(name)
		if not template then
			warn(`There are no bullets named {name} in ServerStorage.Items`)
			continue
		end
		local tool = template:Clone()
		tool:SetAttribute("Count", count)
		if not Storage.give(player, tool) then
			warn(`There is no room for all {name} in the backpack`)
			tool:Destroy()
		end
	end
	Hands.start(player, character, inHand)
end

-- The player picks the weapon in this place, or puts it away.
ReplicatedStorage.Remotes.PickWeapon.OnServerEvent:Connect(function(player, slot: any)
	local tool = if Inventory.isSlot(slot) then Inventory.getSlot(player, slot)[1] else nil
	if tool and GameConfig.Weapons[tool.Name] then
		Hands.toggle(player, tool)
	end
end)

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
