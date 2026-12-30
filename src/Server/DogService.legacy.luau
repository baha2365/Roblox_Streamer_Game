--!strict
-- Gives every player a dog that follows the character. The dog walks along the
-- way its owner took and cuts corners where it can see farther. Its numbers are
-- in GameConfig.Dog, its model is in ServerStorage.Dogs.
--
-- What the dog does is in its "State" attribute (Follow, Stay, Sit or Lie), and
-- the UserId of its owner in "OwnerId". Living dogs carry the "Dog" tag.
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Floors = require(ReplicatedStorage.Shared.Floors)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Train = require(ReplicatedStorage.Shared.Train)
local Config = GameConfig.Dog
local Movement = GameConfig.Movement

local THINK_TIME = 0.1 -- seconds between decisions
local CRUMB_DISTANCE = 1.5 -- studs between the remembered places of the owner
local JUMP_DISTANCE = 6 -- farther between two of them, and the owner was moved
local LOOK_AHEAD = 14 -- how many of them the dog checks for a shorter way
local ARRIVE_DISTANCE = 1
local EYE = Vector3.new(0, 1.5, 0)
local WIDTH = 0.7 -- studs to each side that must be free for a shorter way
local RUN_FROM = 9 -- studs per second from which it runs instead of walking
local WALK_ANIMATION_SPEED = 6
local RUN_ANIMATION_SPEED = 16

local folder = Instance.new("Folder")
folder.Name = "Dogs"
folder.Parent = workspace

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getRoot(character: Model?): (BasePart?, Humanoid?)
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character and humanoid and humanoid.Health > 0 and character:IsDescendantOf(workspace) then
		return humanoid.RootPart, humanoid
	end
	return nil, nil
end

-- Everything solid except bodies.
local function getParams(): RaycastParams
	local ignored: { Instance } = CollectionService:GetTagged("Zombie")
	for _, tagged in CollectionService:GetTagged("DeadZombie") do
		table.insert(ignored, tagged)
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignored, player.Character)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignored
	params.RespectCanCollide = true
	return params
end

local function isOnStairs(feet: Vector3): boolean
	local place = Floors.locate(feet)
	return place.low ~= place.high
end

-- True if the dog can go straight from one place on the ground to another.
local function isFree(from: Vector3, to: Vector3, params: RaycastParams): boolean
	local way = to - from
	local length = flat(way).Magnitude
	if length < 0.1 then
		return math.abs(way.Y) < 1
	end
	local side = flat(way).Unit:Cross(Vector3.yAxis) * WIDTH
	for _, offset in { side, -side } do
		if workspace:Raycast(from + EYE + offset, way, params) then
			return false
		end
	end
	-- And there must be ground all the way, not the hole of the stairs.
	for i = 1, math.floor(length / 1.5) do
		local point = from + way * math.min(i * 1.5 / length, 1)
		if not workspace:Raycast(point + EYE, Vector3.new(0, -2.6, 0), params) then
			return false
		end
	end
	return true
end

local function isZombieNear(position: Vector3): boolean
	local place = Floors.locate(position)
	for _, zombie in CollectionService:GetTagged("Zombie") do
		local feet = Floors.getFeet(zombie :: Model)
		if
			feet
			and not zombie:GetAttribute("Asleep")
			and (feet - position).Magnitude < Config.AlertDistance
			and Floors.isSameFloor(place, Floors.locate(feet))
		then
			return true
		end
	end
	return false
end

-- A free place beside the character, or where it stands if there is none.
local function findPlaceBeside(character: Model, root: BasePart): Vector3
	local feet = Floors.getFeet(character) or root.Position
	local params = getParams()
	for _, angle in { 150, -150, 180, 110, -110, 60, -60, 0 } do
		local direction = flat((root.CFrame * CFrame.Angles(0, math.rad(angle), 0)).LookVector)
		if direction.Magnitude > 0.1 then
			local place = feet + direction.Unit * Config.StopDistance * 0.8
			if isFree(feet, place, params) then
				local ground = workspace:Raycast(place + EYE, Vector3.new(0, -4, 0), params)
				return if ground then ground.Position else place
			end
		end
	end
	return feet
end

local function createDog(player: Player): Model
	local dog = (ServerStorage.Dogs:FindFirstChild(Config.Breed) :: Model):Clone()
	dog.Name = `{player.Name}'s dog`
	dog:SetAttribute("OwnerId", player.UserId)
	local humanoid = dog:FindFirstChildOfClass("Humanoid") :: Humanoid
	for _, state in
		{
			Enum.HumanoidStateType.Climbing,
			Enum.HumanoidStateType.Jumping,
			Enum.HumanoidStateType.FallingDown,
			Enum.HumanoidStateType.Ragdoll,
			Enum.HumanoidStateType.Seated,
		}
	do
		humanoid:SetStateEnabled(state, false)
	end
	return dog
end

-- Lives until its player leaves.
local function run(player: Player)
	local dog = createDog(player)
	local humanoid = dog:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = dog:FindFirstChild("HumanoidRootPart") :: BasePart
	local height = root.Size.Y / 2 + humanoid.HipHeight
	local path = PathfindingService:CreatePath({
		AgentRadius = Movement.TightRadius,
		AgentHeight = Movement.AgentHeight,
		AgentCanJump = false,
		Costs = { Furniture = math.huge, TrainDoor = math.huge }, -- closed doors
		WaypointSpacing = CRUMB_DISTANCE,
	})

	local function getFeet(): Vector3
		return root.Position - Vector3.new(0, height, 0)
	end

	local tracks: { [string]: AnimationTrack } = {}
	local playing = ""
	local function play(name: string, speed: number)
		local track = tracks[name]
		if playing ~= name then
			-- Sitting and lying down takes longer than a change of pace.
			local slow = name == "Sit" or name == "Lie" or playing == "Sit" or playing == "Lie"
			local fade = if slow and name ~= "Run" then 0.45 else 0.2
			for other, otherTrack in tracks do
				if other ~= name then
					otherTrack:Stop(fade)
				end
			end
			track:Play(fade)
			playing = name
		end
		if math.abs(track.Speed - speed) > 0.05 then
			track:AdjustSpeed(speed)
		end
	end

	local character: Model? = nil
	local crumbs: { Vector3 } = {} -- the way to the owner, the next place first
	local following = false
	local computing = false
	local stillSince = os.clock()
	local lostSince: number? = nil
	local progressPosition = Vector3.zero
	local progressTime = 0
	local pathTime = 0
	local lastShift = Train.getShift()

	local function moveBeside(owner: Model, ownerRoot: BasePart)
		local place = findPlaceBeside(owner, ownerRoot)
		local look = flat(ownerRoot.CFrame.LookVector)
		if look.Magnitude < 0.1 then
			look = Vector3.zAxis
		end
		humanoid:Move(Vector3.zero)
		dog:PivotTo(CFrame.lookAlong(place + Vector3.new(0, height, 0), look))
		root.AssemblyLinearVelocity = if Train.isAboard(place) then Vector3.new(Train.getSpeed(), 0, 0) else Vector3.zero
		table.clear(crumbs)
		following = false
		lostSince = nil
		progressPosition = root.Position
		progressTime = os.clock()
	end

	-- When the owner's own way can't be used, for example after a wall was moved.
	local function findPath(to: Vector3)
		computing = true
		pathTime = os.clock()
		local from = getFeet() + Vector3.new(0, 0.2, 0)
		-- On board, ways are looked for in the plan of the train (see Shared.Train).
		local isPlanned = Train.isAboard(from) and Train.isAboard(to)
		if isPlanned then
			from, to = Train.toPlan(from), Train.toPlan(to)
		end
		local ok = pcall(function()
			path:ComputeAsync(from, to)
		end)
		if ok and path.Status == Enum.PathStatus.Success then
			table.clear(crumbs)
			for _, waypoint in path:GetWaypoints() do
				table.insert(crumbs, if isPlanned then Train.fromPlan(waypoint.Position) else waypoint.Position)
			end
		end
		computing = false
	end

	local function getSpeed(ownerSpeed: number, distance: number): number
		if ownerSpeed > 1 then
			-- As fast as the owner, a little more when it is behind.
			return math.clamp(ownerSpeed + (distance - Config.StopDistance - 1) * 2, Config.WalkSpeed, Config.RunSpeed)
		end
		return if distance > Config.FollowDistance + 2 then Config.RunSpeed * 0.8 else Config.WalkSpeed
	end

	local function think()
		local owner = player.Character
		local ownerRoot, ownerHumanoid = getRoot(owner)
		local now = os.clock()
		-- The train carries both of them, but not the places the dog remembers.
		local shift = Train.getShift()
		local moved = shift - lastShift
		lastShift = shift
		local isRiding = ownerRoot ~= nil and Train.isAboard(getFeet())
		if isRiding and moved ~= Vector3.zero then
			progressPosition += moved
			for i, crumb in crumbs do
				crumbs[i] = crumb + moved
			end
		end
		if not owner or not ownerRoot or not ownerHumanoid then
			-- It waits beside the body until its owner is back.
			humanoid:Move(Vector3.zero)
			following = false
			table.clear(crumbs)
			if dog.Parent then
				play("Idle", 1)
				dog:SetAttribute("State", "Stay")
			end
			return
		end
		if owner ~= character then
			character = owner
			moveBeside(owner, ownerRoot)
			if not dog.Parent then
				dog.Parent = folder
				dog:AddTag("Dog")
				root:SetNetworkOwner(nil) -- the server walks it, whoever is near
				local animator = humanoid:FindFirstChildOfClass("Animator") :: Animator
				for _, name in { "Idle", "Walk", "Run", "Sit", "Lie" } do
					local animation = Instance.new("Animation")
					animation.AnimationId = (GameConfig.Animations :: any)["Dog" .. name]
					local track = animator:LoadAnimation(animation)
					track.Looped = true
					track.Priority = Enum.AnimationPriority.Movement
					tracks[name] = track
				end
				play("Idle", 1)
			end
			stillSince = now
			return
		end

		local feet = getFeet()
		local ownerFeet = Floors.getFeet(owner) or ownerRoot.Position
		local action = owner:GetAttribute("Action") -- on furniture
		local ownerVelocity = flat(ownerRoot.AssemblyLinearVelocity)
		local ownerSpeed = if action then 0 else ownerVelocity.Magnitude
		if ownerSpeed > 1 then
			stillSince = now
		end

		-- Remember where the owner walks.
		local last = crumbs[#crumbs] or feet
		if not action and ownerHumanoid.FloorMaterial ~= Enum.Material.Air then
			local gap = (ownerFeet - last).Magnitude
			if gap > CRUMB_DISTANCE and (#crumbs > 0 or gap > Config.StopDistance * 0.6) then
				table.insert(crumbs, ownerFeet)
			end
		end

		local params = getParams()
		local offset = ownerFeet - feet
		local distance = flat(offset).Magnitude
		local sameHeight = math.abs(offset.Y) < 3
		local seesOwner = sameHeight and not workspace:Raycast(feet + EYE, offset, params)
		if distance > Config.LostDistance or feet.Y < ownerFeet.Y - 80 then
			moveBeside(owner, ownerRoot)
			return
		end

		if not following then
			following = distance > Config.FollowDistance or not (seesOwner or (action and distance < Config.FollowDistance and sameHeight))
			if following then
				progressPosition = root.Position
				progressTime = now
			elseif distance < Config.StopDistance and sameHeight then
				table.clear(crumbs) -- the owner came back
			end
		elseif
			sameHeight
			and (#crumbs == 0 or (seesOwner and (not isOnStairs(feet) or isOnStairs(ownerFeet))))
			-- Closer while the owner walks, or it would stop and start at every corner.
			and distance < (if ownerSpeed > 2 then Config.StopDistance * 0.6 else Config.StopDistance)
		then
			following = false
			table.clear(crumbs)
		end

		local direction = Vector3.zero
		local speed = 0
		if following then
			-- Go to the farthest remembered place with a free way to it.
			for i = math.min(#crumbs, LOOK_AHEAD), 1, -1 do
				if i == 1 or isFree(feet, crumbs[i], params) then
					for _ = 2, i do
						table.remove(crumbs, 1)
					end
					break
				end
			end
			while crumbs[1] and flat(crumbs[1] - feet).Magnitude < ARRIVE_DISTANCE and math.abs(crumbs[1].Y - feet.Y) < 2.5 do
				table.remove(crumbs, 1)
			end
			local nextPlace = crumbs[1]
			local isOpen = nextPlace ~= nil
				and (nextPlace - feet).Magnitude < math.max(JUMP_DISTANCE, distance + 2)
				and not workspace:Raycast(feet + EYE, nextPlace - feet, params)
			if nextPlace and isOpen then
				direction = flat(nextPlace - feet).Unit
				speed = getSpeed(ownerSpeed, math.max(distance, #crumbs * CRUMB_DISTANCE))
				lostSince = nil
			elseif not computing and now - pathTime > 0.7 then
				-- A character on furniture can only be reached beside it.
				task.spawn(findPath, if action then findPlaceBeside(owner, ownerRoot) else ownerFeet)
			end
			if not isOpen then
				lostSince = lostSince or now
			end
			if (root.Position - progressPosition).Magnitude > 2 then
				progressPosition = root.Position
				progressTime = now
			end
			if
				(lostSince and now - lostSince > Config.LostTime)
				or (now - progressTime > Config.LostTime)
			then
				if action and distance < Config.FollowDistance * 1.5 then
					following = false -- as close to the furniture as it gets
					lostSince = nil
				else
					moveBeside(owner, ownerRoot)
					return
				end
			end
		elseif ownerSpeed > 1 and distance < Config.AsideDistance and sameHeight then
			-- The owner comes this way: one step to the side it is already on.
			local side = ownerVelocity.Unit:Cross(Vector3.yAxis)
			if side:Dot(-offset) < 0 then
				side = -side
			end
			for _, try in { side, -side } do
				if isFree(feet, feet + try * 2, params) then
					direction = try
					speed = Config.WalkSpeed
					break
				end
			end
		end

		if direction.Magnitude > 0.1 then
			humanoid.WalkSpeed = speed
			humanoid:Move(direction)
			dog:SetAttribute("State", "Follow")
			local velocity = root.AssemblyLinearVelocity
			local pace = (if isRiding then velocity - Vector3.new(Train.getSpeed(), 0, 0) else velocity).Magnitude
			local isRunning = playing == "Run"
			if speed > (if isRunning then RUN_FROM - 1 else RUN_FROM) then
				play("Run", math.clamp(pace / RUN_ANIMATION_SPEED, 0.6, 1.3))
			else
				play("Walk", math.clamp(pace / WALK_ANIMATION_SPEED, 0.6, 1.6))
			end
			return
		end

		humanoid:Move(Vector3.zero)
		local state = "Stay"
		local ground = workspace:Raycast(feet + EYE, Vector3.new(0, -3, 0), params)
		local isLevel = ground ~= nil and ground.Normal.Y > 0.98 and not Floors.isStairs(ground.Instance)
		if not following and isLevel and not isZombieNear(feet) then
			local still = now - stillSince
			if action == "Lie" or still > Config.LieTime then
				state = "Lie"
			elseif action or still > Config.SitTime then
				state = "Sit"
			end
		end
		dog:SetAttribute("State", state)
		play(if state == "Stay" then "Idle" else state, 1)
	end

	while player.Parent do
		think()
		task.wait(THINK_TIME)
	end
	path:Destroy()
	dog:Destroy()
end

Players.PlayerAdded:Connect(run)
for _, player in Players:GetPlayers() do
	task.spawn(run, player)
end
