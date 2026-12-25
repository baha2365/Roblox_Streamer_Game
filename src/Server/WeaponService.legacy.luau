--!strict
-- Gives every character a pistol, already in the hand. It goes away while the
-- character uses furniture (the "Action" attribute, see Interactions) and comes
-- back afterwards, unless the player had put it away.
local Players = game:GetService("Players")
local ServerStorage = game:GetService("ServerStorage")

local pistolTemplate = ServerStorage.Weapons.Pistol :: Tool

local function onCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	if not character:IsDescendantOf(workspace) then
		return -- replaced by a newer character meanwhile
	end

	local pistol = pistolTemplate:Clone()
	local usingFurniture = false
	local wasHeld = true

	local function update()
		local nowUsing = character:GetAttribute("Action") ~= nil
		if nowUsing == usingFurniture or humanoid.Health <= 0 then
			return
		end
		usingFurniture = nowUsing
		if nowUsing then
			wasHeld = pistol.Parent == character
			humanoid:UnequipTools()
		elseif wasHeld then
			humanoid:EquipTool(pistol)
		end
	end

	pistol.Parent = character
	character:GetAttributeChangedSignal("Action"):Connect(update)
	update()
end

local function onPlayer(player: Player)
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		onCharacter(player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end
