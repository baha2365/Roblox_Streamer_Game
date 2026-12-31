--!strict
-- Hunger, thirst and energy of every character, and what they do to its health
-- and walking speed. They
-- are the attributes Hunger, Thirst and Energy of the character, from 100 to 0.
-- Food and drinks raise them in ItemService, Client.NeedsBars shows them, and the
-- times are in GameConfig.Needs. Vitamins make health grow faster for a while
-- (HealthGrowth and HealthGrowthUntil, set in ItemService). A new character starts with all of them full.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")

local Config = require(ReplicatedStorage.Shared.GameConfig).Needs
local Work = require(ReplicatedStorage.Shared.Work)

local FULL = 100
local STEP_TIME = 0.5 -- seconds between two updates
local WALKING_SPEED = 2 -- studs per second; slower than this counts as standing

-- Cutting trees and carrying wood is as tiring as walking.
local function isWalking(character: Model, humanoid: Humanoid): boolean
	local root = humanoid.RootPart
	if not root or character:GetAttribute("Action") then
		return false -- on furniture
	elseif Work.getTarget(character) then
		return true
	end
	local velocity = root.AssemblyLinearVelocity
	return Vector2.new(velocity.X, velocity.Z).Magnitude > WALKING_SPEED
end

-- ShootingService keeps the zombie a character shoots at in AimTarget.
local function isShooting(character: Model): boolean
	local target = character:FindFirstChild("AimTarget") :: ObjectValue?
	return target ~= nil and target.Value ~= nil
end

local function change(character: Model, need: string, amount: number): number
	local value = math.clamp((character:GetAttribute(need) :: number) + amount, 0, FULL)
	character:SetAttribute(need, value)
	return value
end

-- How many times as fast as usual the health grows now.
local function getHealthGrowth(character: Model): number
	local finish = (character:GetAttribute("HealthGrowthUntil") or 0) :: number
	if workspace:GetServerTimeNow() >= finish then
		return 1
	end
	return (character:GetAttribute("HealthGrowth") or 1) :: number
end

local function step(character: Model, humanoid: Humanoid, time: number)
	local walking = isWalking(character, humanoid)
	-- Resting saves food and water, but not with no energy left.
	local exhausted = (character:GetAttribute("Energy") :: number) <= 0
	local effort = if walking or exhausted or isShooting(character) then 1 else Config.RestShare
	local hunger = change(character, "Hunger", -FULL * time / Config.HungerTime * effort)
	local thirst = change(character, "Thirst", -FULL * time / Config.ThirstTime * effort)

	local starving = hunger <= 0 or thirst <= 0
	local gain = 0
	if starving then
		gain = -FULL * time / Config.EnergyStarveTime
	elseif walking then
		gain = -FULL * time / Config.EnergyWalkTime
	elseif math.min(hunger, thirst) >= Config.RestMinimum then
		gain = FULL * time / Config.EnergyRestTime
	end
	local energy = change(character, "Energy", gain)

	-- In between, the speed stays as it was, or it would change back and forth.
	if energy <= 0 then
		humanoid.WalkSpeed = Config.TiredWalkSpeed
	elseif energy >= Config.TiredUntil then
		humanoid.WalkSpeed = StarterPlayer.CharacterWalkSpeed
	end

	if starving and energy <= 0 then
		local health = humanoid.Health - humanoid.MaxHealth * time / Config.HealthTime
		if health <= 0 then
			-- For the message on the screen.
			character:SetAttribute("DiedOf", if thirst <= 0 then "thirst" else "hunger")
		end
		humanoid.Health = math.max(health, 0)
	elseif math.min(hunger, thirst, energy) > Config.HealthGrowMinimum then
		local growth = humanoid.MaxHealth * time / Config.HealthGrowTime * getHealthGrowth(character)
		local health = humanoid.Health + growth
		humanoid.Health = math.min(health, humanoid.MaxHealth)
	end
end

local function onCharacter(character: Model)
	for _, need in { "Hunger", "Thirst", "Energy" } do
		character:SetAttribute(need, FULL)
	end
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	while true do
		local time = task.wait(STEP_TIME)
		if humanoid.Health <= 0 or not character:IsDescendantOf(workspace) then
			return
		end
		local player = Players:GetPlayerFromCharacter(character)
		if player and player:GetAttribute("Watching") then
			continue -- the opening cutscene, see OpeningService
		end
		step(character, humanoid, time)
	end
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
