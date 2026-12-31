--!strict
-- Characters shoot by themselves: whoever holds a gun aims at the nearest
-- zombie in sight and fires until it falls. The knife works the same way, only
-- up close. An empty gun is reloaded first (see Server.Reloading); without bullets the
-- character behaves as if it had no gun. The numbers of each weapon are in
-- GameConfig.Weapons. All of it is decided here. The
-- AimTarget value in the character tells its player's client where to turn, and
-- the Shot event tells every client what to draw (see Client.Shooting).
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Ammo = require(ReplicatedStorage.Shared.Ammo)
local Floors = require(ReplicatedStorage.Shared.Floors)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Reloading = require(script.Parent.Reloading)
local Config = GameConfig.Shooting
local Shot = ReplicatedStorage.Remotes.Shot

local THINK_TIME = 0.05
local FACING = math.cos(math.rad(30)) -- how well the body must face the zombie
-- Studs another zombie must be closer before a character turns to it, so it
-- finishes one first. With a knife the closest one matters most.
local KEEP_DISTANCE = 6
local MELEE_KEEP_DISTANCE = 2

type Aim = {
	value: ObjectValue,
	since: number, -- when this target was picked
	nextShot: number,
}
local aims: { [Model]: Aim } = {}

local function getAim(character: Model): Aim
	local aim = aims[character]
	if not aim then
		local value = Instance.new("ObjectValue")
		value.Name = "AimTarget"
		value.Parent = character
		aim = { value = value, since = 0, nextShot = 0 }
		aims[character] = aim
		character.Destroying:Once(function()
			aims[character] = nil
		end)
	end
	return aim
end

local function isAlive(zombie: Instance?): boolean
	if not zombie or not zombie:HasTag("Zombie") or not zombie:IsDescendantOf(workspace) then
		return false
	end
	local humanoid = zombie:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

-- Walls, trees and furniture block the view. Windows don't, and neither do
-- other characters or zombies.
local function canSee(eye: Vector3, zombie: Model): boolean
	local ignored: { Instance } = CollectionService:GetTagged("Zombie")
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignored, player.Character)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	for _, name in { "Head", "UpperTorso" } do
		local part = zombie:FindFirstChild(name) :: BasePart?
		if part then
			local through = table.clone(ignored)
			for _ = 1, 6 do
				params.FilterDescendantsInstances = through
				local hit = workspace:Raycast(eye, part.Position - eye, params)
				if not hit then
					return true
				elseif hit.Instance.Transparency < 0.5 then
					break
				end
				table.insert(through, hit.Instance)
			end
		end
	end
	return false
end

-- The range is measured along the ground, like the circle the player sees (see
-- Client.RangeCircle). A zombie outside it, or on another floor, is never shot.
local function findTarget(
	eye: Vector3,
	root: BasePart,
	place: Floors.Place,
	range: number,
	current: Instance?,
	keepDistance: number
): Model?
	local best, bestDistance = nil :: Model?, math.huge
	for _, zombie in CollectionService:GetTagged("Zombie") do
		local isLeftAlone = zombie:GetAttribute("Asleep") and not GameConfig.Zombies.ShootAsleep
		if zombie:IsA("Model") and isAlive(zombie) and not isLeftAlone then
			local offset = (zombie:GetPivot().Position - root.Position) * Vector3.new(1, 0, 1)
			local distance = offset.Magnitude
			if distance > range then
				continue
			end
			local feet = Floors.getFeet(zombie)
			if not feet or not Floors.isSameFloor(place, Floors.locate(feet)) then
				continue
			end
			if zombie == current then
				distance -= keepDistance
			end
			if distance < bestDistance and canSee(eye, zombie) then
				best, bestDistance = zombie, distance
			end
		end
	end
	return best
end

local function getDamage(weapon: GameConfig.Weapon, distance: number): number
	if weapon.CloseRange and weapon.CloseDamage and distance <= weapon.CloseRange then
		return weapon.CloseDamage
	end
	return weapon.Damage
end

local function think(player: Player, character: Model)
	local aim = getAim(character)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	local head = character:FindFirstChild("Head") :: BasePart?
	local tool = character:FindFirstChildOfClass("Tool")
	local weapon = tool and GameConfig.Weapons[tool.Name]
	local isMoving = character:GetAttribute("WeaponMotion") -- taking it out or putting it back
	if not humanoid or humanoid.Health <= 0 or not root or not head or not weapon or isMoving then
		aim.value.Value = nil -- the gun is away while using furniture
		return
	end

	local now = os.clock()
	local usesBullets = Ammo.usesBullets(weapon)
	local isReloading = character:GetAttribute("Reloading") ~= nil
	if usesBullets and not isReloading and Ammo.getLoaded(tool) <= 0 then
		if Ammo.getReserve(player, weapon) <= 0 then
			aim.value.Value = nil
			return
		elseif now >= aim.nextShot then
			isReloading = Reloading.start(player)
		end
	end

	local place = Floors.locate(Floors.getFeet(character) or root.Position)
	local target = findTarget(
		head.Position,
		root,
		place,
		weapon.AimRange or weapon.Range,
		aim.value.Value,
		if weapon.Melee then MELEE_KEEP_DISTANCE else KEEP_DISTANCE
	)
	if target ~= aim.value.Value then
		aim.value.Value = target
		aim.since = now
	end
	if not target or now < aim.nextShot or now - aim.since < Config.AimTime then
		return
	end

	local offset = (target:GetPivot().Position - root.Position) * Vector3.new(1, 0, 1)
	if offset.Magnitude > weapon.Range then
		return -- only turning to it so far
	end
	local look = root.CFrame.LookVector * Vector3.new(1, 0, 1)
	if offset.Magnitude > 1 and look.Magnitude > 0.01 and look.Unit:Dot(offset.Unit) < FACING then
		return -- still turning
	end
	-- It keeps facing the zombie while it reloads.
	if isReloading or usesBullets and Ammo.getLoaded(tool) <= 0 then
		return
	elseif usesBullets then
		tool:SetAttribute("Loaded", Ammo.getLoaded(tool) - 1)
	end
	-- Counted from when this shot was due, so the thinking steps don't slow a fast
	-- gun down.
	aim.nextShot = math.max(aim.nextShot, now - THINK_TIME) + weapon.FireInterval
	local body = (target:FindFirstChild("UpperTorso") or target.PrimaryPart) :: BasePart
	Shot:FireAllClients(character, target, body.Position)
	local targetHumanoid = target:FindFirstChildOfClass("Humanoid") :: Humanoid
	targetHumanoid:TakeDamage(getDamage(weapon, offset.Magnitude))
end

-- The player wants to reload before the gun is empty.
ReplicatedStorage.Remotes.Reload.OnServerEvent:Connect(function(player)
	Reloading.start(player)
end)

while true do
	for _, player in Players:GetPlayers() do
		local character = player.Character
		if character and character:IsDescendantOf(workspace) then
			think(player, character)
		end
	end
	task.wait(THINK_TIME)
end
