--!strict
-- The server's part of the opening cutscene, which each client plays for itself
-- (Client.Opening). While a player watches it, the attribute "Watching" of the
-- player is true: zombies leave the character alone and it doesn't get hungry.
-- The first morning begins when the first player has seen it.
--
-- It also says where characters begin: in the cargo office of the airport, and
-- after the player has reached the city, at the house in the city.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DayCycle = require(ReplicatedStorage.Shared.DayCycle)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)

local LONGEST = 260 -- seconds after which the cutscene counts as seen in any case
local FAR = 40 -- studs a new character may stand away from its place

local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("OpeningDone") :: RemoteEvent
local airportSpawn = workspace:WaitForChild("Airport"):WaitForChild("StartSpawn") :: SpawnLocation
local citySpawn = workspace:WaitForChild("TestMap"):WaitForChild("SpawnLocation") :: SpawnLocation

local hasBegun = false

local function finish(player: Player)
	if not player:GetAttribute("Watching") then
		return
	end
	player:SetAttribute("Watching", false)
	if not hasBegun then
		hasBegun = true
		DayCycle.setClock(GameConfig.DayNight.StartHour)
	end
end

local function onCharacter(player: Player, character: Model)
	local root = character:WaitForChild("HumanoidRootPart", 10) :: BasePart?
	task.wait(0.2)
	local place = player.RespawnLocation :: BasePart?
	if root and place and (root.Position - place.Position).Magnitude > FAR then
		character:PivotTo(place.CFrame * CFrame.new(0, 3.5, 0))
	end
end

local function onPlayer(player: Player)
	player:SetAttribute("Watching", true)
	player.RespawnLocation = airportSpawn
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	if player.Character then
		task.spawn(onCharacter, player, player.Character)
	end
	task.delay(LONGEST, finish, player)
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end
remote.OnServerEvent:Connect(finish)

-- From the city on, a new character begins in the city.
while true do
	task.wait(1)
	for _, player in Players:GetPlayers() do
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root and not player:GetAttribute("Watching") and player.RespawnLocation == airportSpawn and root.Position.X > GameConfig.Story.CityEntrance.X then
			player.RespawnLocation = citySpawn
		end
	end
end
