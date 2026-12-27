--!strict
-- Gives every character its guns: the first one in the hand, the others in the
-- Backpack, where the player picks them or puts them away (see Client.GunBar).
-- The gun goes away while the character uses furniture (the "Action" attribute,
-- see Interactions) and comes back afterwards, unless the hands were empty.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local templates = ServerStorage.Weapons

local function onCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local backpack = player:WaitForChild("Backpack")
	if not character:IsDescendantOf(workspace) then
		return -- replaced by a newer character meanwhile
	end

	local usingFurniture = false
	local stowed: Tool? = nil -- comes back when the character is done
	-- The one to go back to after food or a drink; nil with empty hands.
	local lastGun: Tool? = nil

	local function stow()
		local tool = character:FindFirstChildOfClass("Tool")
		if usingFurniture and tool then
			stowed = if GameConfig.Weapons[tool.Name] then tool else lastGun
			humanoid:UnequipTools()
		end
	end

	local function update()
		local nowUsing = character:GetAttribute("Action") ~= nil
		if nowUsing == usingFurniture or humanoid.Health <= 0 then
			return
		end
		usingFurniture = nowUsing
		if nowUsing then
			stowed = nil
			stow()
		elseif stowed and stowed.Parent == backpack then
			humanoid:EquipTool(stowed)
		end
	end

	for i, name in GameConfig.StartingWeapons do
		local tool = templates:FindFirstChild(name)
		if tool then
			local gun = tool:Clone()
			gun.Parent = if i == 1 then character else backpack
			if i == 1 then
				lastGun = gun
			end
		else
			warn(`There is no gun named {name} in ServerStorage.Weapons`)
		end
	end
	character:GetAttributeChangedSignal("Action"):Connect(update)
	-- A gun picked while sitting waits until the character gets up.
	character.ChildAdded:Connect(function(child)
		if child:IsA("Tool") and GameConfig.Weapons[child.Name] then
			lastGun = child
		end
		if usingFurniture and child:IsA("Tool") then
			task.defer(stow)
		end
	end)
	character.ChildRemoved:Connect(function(child)
		if child ~= lastGun then
			return
		end
		task.defer(function()
			-- Not if food, a drink or furniture took its place.
			if lastGun == child and not usingFurniture and not character:FindFirstChildOfClass("Tool") then
				lastGun = nil
			end
		end)
	end)
	update()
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
