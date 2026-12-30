--!strict
-- Brings zombies into the world and walks each one to the nearest character,
-- where it hits until the character dies. The kinds of zombies are in
-- GameConfig.Zombies.Types: slow ones and runners.
-- Living zombies carry the "Zombie" tag; ShootingService looks for that.
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Floors = require(ReplicatedStorage.Shared.Floors)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local PathRepair = require(ReplicatedStorage.Shared.PathRepair)
local Train = require(ReplicatedStorage.Shared.Train)
local Config = GameConfig.Zombies
local Movement = GameConfig.Movement

local CHARACTER_SPEED = 14 -- studs per second
local THINK_TIME = 0.1 -- seconds between decisions
local REPATH_TIME = 1 -- the house can change, so paths are never kept long
local REPATH_DISTANCE = 3 -- studs the character may move before a new path
local CROWD_DISTANCE = 12 -- this close to the character, zombies keep apart
local SPACING = 3 -- studs between those zombies
local SURROUND_DISTANCE = 9 -- from here, one that is blocked walks around the others
local EXTRA_REACH = 4 -- studs added when furniture keeps a zombie from coming closer
local APPROACH_RADII = { 3, 5, 7 } -- where to stand when the character is on furniture
local HIT_DELAY = 0.35 -- seconds from raising the arm to the hit
local STUCK_TIME = 12 -- seconds without getting anywhere before it is replaced
local BODY_TIME = 3 -- seconds a dead zombie stays
local PUSH_SPEED = 22 -- studs per second, from the last shot
local LEFT_BEHIND = 300 -- studs from the nearest character where it is given up
-- Around the closed train they stand this far from its middle, spread out by up
-- to this much along it.
local SIEGE_DISTANCE = 9.6
local SIEGE_SPREAD = 7

-- Only for zombies that are faster than the character.
local RUNNER_THINK_TIME = 0.03 -- at that speed a longer step misses corners
local PASS_DISTANCE = 3 -- studs beside a corner that still count as past it
local BRAKE_DISTANCE = 2.5 -- studs before the character where it slows down
local FOLLOW_DISTANCE = 2.5 -- it goes on hitting a character that is this much out of reach
local OVERTAKE_DISTANCE = 7 -- studs before a slower zombie where it steps aside

local templates = ServerStorage.Zombies
local spawns = workspace:WaitForChild("ZombieSpawns")
local folder = Instance.new("Folder")
folder.Name = "Zombies"
folder.Parent = workspace

local alive = 0
local aliveOf: { [string]: number } = {} -- the same for each kind
local owed: { [string]: number } = {} -- grows by the Share with each new zombie; at 1 that kind is due

local function createPath(radius: number): Path
	return PathfindingService:CreatePath({
		AgentRadius = radius,
		AgentHeight = Movement.AgentHeight,
		AgentCanJump = false,
		Costs = { Furniture = math.huge, TrainDoor = math.huge }, -- closed doors
		WaypointSpacing = math.huge, -- only corners
	})
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getTargets(): { BasePart }
	local roots = {}
	for _, player in Players:GetPlayers() do
		local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 and humanoid.RootPart then
			table.insert(roots, humanoid.RootPart)
		end
	end
	return roots
end

local function getNearest(position: Vector3): (BasePart?, number)
	local nearest, distance = nil :: BasePart?, math.huge
	for _, root in getTargets() do
		local new = (root.Position - position).Magnitude
		if new < distance then
			nearest, distance = root, new
		end
	end
	return nearest, distance
end

-- True if no wall or floor stands between a zombie and a character.
local function isOpen(from: Vector3, to: Vector3): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local solids = Floors.getSolids()
	table.insert(solids, workspace.TestMap.House.Walls)
	params.FilterDescendantsInstances = solids
	return workspace:Raycast(from, to - from, params) == nil
end

-- True if another zombie stands right in front, closer to the character. Without
-- this the ones behind would push the first one into the character.
local function isBlocked(zombie: Model, root: BasePart, target: BasePart, distance: number): boolean
	if distance > CROWD_DISTANCE then
		return false
	end
	local ahead = flat(target.Position - root.Position).Unit
	for _, other in CollectionService:GetTagged("Zombie") do
		local otherRoot = other ~= zombie and other:FindFirstChild("HumanoidRootPart") :: BasePart?
		if otherRoot then
			local offset = flat(otherRoot.Position - root.Position)
			if offset.Magnitude < SPACING and offset:Dot(ahead) > 0.7 * offset.Magnitude then
				return true
			end
		end
	end
	return false
end

-- The direction a runner takes to get past the slower zombies in front of it.
local function steerPast(zombie: Model, root: BasePart, direction: Vector3): Vector3
	for _, other in CollectionService:GetTagged("Zombie") do
		local otherRoot = other ~= zombie and other:FindFirstChild("HumanoidRootPart") :: BasePart?
		if otherRoot then
			local offset = flat(otherRoot.Position - root.Position)
			if offset.Magnitude < OVERTAKE_DISTANCE and offset:Dot(direction) > 0.7 * offset.Magnitude then
				local right = direction:Cross(Vector3.yAxis)
				local side = if offset:Dot(right) > 0 then -1 else 1
				return (direction + right * side * 0.8).Unit
			end
		end
	end
	return direction
end

local function computePath(path: Path, from: Vector3, to: Vector3): { Vector3 }?
	local ok = pcall(function()
		path:ComputeAsync(from, to)
	end)
	if not ok or path.Status ~= Enum.PathStatus.Success then
		return nil
	end
	local points = {}
	for _, waypoint in path:GetWaypoints() do
		table.insert(points, waypoint.Position)
	end
	return if #points > 0 then PathRepair.repair(points) else nil
end

local function getFeet(humanoid: Humanoid, root: BasePart): Vector3
	return root.Position - Vector3.new(0, root.Size.Y / 2 + humanoid.HipHeight - 0.2, 0)
end

-- Walks one zombie until it dies.
local function run(zombie: Model, humanoid: Humanoid, root: BasePart, kind: GameConfig.ZombieType)
	local isRunner = kind.Speed > CHARACTER_SPEED
	local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
	local function load(id: string): AnimationTrack
		local animation = Instance.new("Animation")
		animation.AnimationId = id
		local track = animator:LoadAnimation(animation)
		track.Looped = true
		track.Priority = Enum.AnimationPriority.Movement
		return track
	end
	local animations = GameConfig.Animations :: { [string]: string }
	local walkTrack = load(animations[kind.MoveAnimation])
	local idleTrack = load(animations[kind.IdleAnimation])
	idleTrack.Priority = Enum.AnimationPriority.Idle
	idleTrack:Play()
	local hitTrack = load(GameConfig.Animations.ZombieHit)
	hitTrack.Priority = Enum.AnimationPriority.Action
	hitTrack.Looped = false

	local widePath = createPath(Movement.AgentRadius)
	local tightPath = createPath(Movement.TightRadius)
	local points: { Vector3 }? = nil
	local index = 1
	local goal = Vector3.zero -- where the character was when the path was made
	local pathTime = -math.huge
	local computing = false
	local progressPosition = root.Position
	local progressTime = os.clock()
	local nextHit = math.huge -- while nobody is within reach
	local side = if math.random() < 0.5 then 1 else -1 -- which way around others
	local sideTries = 0

	local approach = Vector3.zero -- the spot beside the character that worked last
	local isShutOut = false -- the character is on the train and all doors are closed
	local siegePlace = (math.random() * 2 - 1) * SIEGE_SPREAD
	local lastShift = Train.getShift()

	local function findRoute(from: Vector3, to: Vector3): { Vector3 }?
		local waist = Vector3.new(0, 2, 0)
		-- A path to a spot inside furniture may end on the other side of a wall,
		-- so check that the character can be reached from where it ends.
		local function try(path: Path, offset: Vector3): { Vector3 }?
			local route = computePath(path, from, to + offset)
			local last = route and route[#route]
			if last and flat(last - to).Magnitude < 7.5 and isOpen(last + waist, to + waist) then
				return route
			end
			return nil
		end
		local route = try(widePath, Vector3.zero) or try(tightPath, Vector3.zero)
		if not route and approach ~= Vector3.zero then
			route = try(tightPath, approach)
		end
		if route then
			return route
		end
		-- Furniture is in the way, so look for a free spot around the character.
		for _, radius in APPROACH_RADII do
			for i = 1, 8 do
				local angle = i / 8 * 2 * math.pi
				local offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * radius
				if isOpen(to + offset + waist, to + waist) then
					route = try(tightPath, offset)
					if route then
						approach = offset
						return route
					end
				end
			end
		end
		return nil
	end

	local function repath(to: Vector3)
		computing = true
		pathTime = os.clock()
		goal = to
		local from = getFeet(humanoid, root)
		local isAboard, isTargetAboard = Train.isAboard(from), Train.isAboard(to)
		-- On board, ways are looked for in the plan of the train (see Shared.Train).
		local isPlanned = isAboard and isTargetAboard
		if isPlanned then
			from, to = Train.toPlan(from), Train.toPlan(to)
		end
		local isShut = isAboard ~= isTargetAboard and (Train.isMoving() or not Train.isAnyDoorOpen())
		isShutOut = isShut and isTargetAboard
		local route: { Vector3 }? = nil
		if isShutOut then
			-- No use looking for a way in. It goes and stands beside the wagon.
			local train = Train.getRoot() :: BasePart
			local side = if from.Z > train.Position.Z then 1 else -1
			to = Vector3.new(to.X + siegePlace, 0.5, train.Position.Z + side * SIEGE_DISTANCE)
			if not Train.isMoving() then
				route = computePath(widePath, from, to)
			end
		elseif not isShut then
			route = findRoute(from, to)
		end
		-- With no way there, it walks straight on.
		if not route then
			route = { from, to }
			pathTime = os.clock() + 2 -- searching everywhere is slow, so not too often
		end
		if isPlanned then
			for i, point in route do
				route[i] = Train.fromPlan(point)
			end
		end
		points = route
		index = math.min(2, #route) -- the first point is where it stands
		computing = false
	end

	local function move(direction: Vector3)
		humanoid:Move(direction)
		if direction.Magnitude > 0.1 then
			if not walkTrack.IsPlaying then
				walkTrack:Play(0.2, 1, kind.MoveAnimationSpeed)
			end
			if isRunner then
				walkTrack:AdjustSpeed(kind.MoveAnimationSpeed * math.max(direction.Magnitude, 0.4))
			end
		elseif walkTrack.IsPlaying then
			walkTrack:Stop(0.2)
		end
	end

	local function hit(target: BasePart, reach: number)
		hitTrack:Play(0.1)
		task.wait(HIT_DELAY)
		local victim = target.Parent and target.Parent:FindFirstChildOfClass("Humanoid")
		-- The character may have stepped away, or shot the zombie, meanwhile.
		if
			victim
			and humanoid.Health > 0
			and zombie.Parent
			and (target.Position - root.Position).Magnitude < reach + 1.5
		then
			victim:TakeDamage(kind.HitDamage)
		end
	end

	-- True if a runner is already past a corner that it didn't quite touch.
	local function isPast(corners: { Vector3 }, i: number): boolean
		if not isRunner or i < 2 then
			return false
		end
		local rest = flat(corners[i] - root.Position)
		return rest.Magnitude < PASS_DISTANCE and rest:Dot(flat(corners[i] - corners[i - 1])) <= 0
	end

	while humanoid.Health > 0 and zombie.Parent do
		local now = os.clock()
		-- The train carries it, but not the places it remembers.
		local shift = Train.getShift()
		if shift ~= lastShift then
			local moved = shift - lastShift
			lastShift = shift
			if Train.isAboard(getFeet(humanoid, root)) then
				goal += moved
				progressPosition += moved
				for i, point in points or {} do
					(points :: { Vector3 })[i] = point + moved
				end
			end
		end
		local target, distance = getNearest(root.Position)
		if target and distance > LEFT_BEHIND then
			zombie:Destroy()
			break
		end
		local offset = if target then flat(target.Position - root.Position) else Vector3.zero
		local isClear = target ~= nil and isOpen(root.Position, target.Position)
		local arrived = points ~= nil and index > #points
		local reach = Config.StopDistance + (if arrived and not isShutOut then EXTRA_REACH else 0)
		if not target or (distance < reach and isClear) then
			-- Too slow to walk, but enough to keep turning to the character.
			move(if offset.Magnitude > 0.5 then offset.Unit * 0.001 else Vector3.zero)
			if not arrived then
				points = nil
			end
			progressTime = now
			if not target then
				nextHit = math.huge
			elseif nextHit == math.huge then
				nextHit = now + 0.3
			elseif now >= nextHit then
				nextHit = now + kind.HitInterval
				task.spawn(hit, target, reach)
			end
		elseif isClear and isBlocked(zombie, root, target, distance) then
			-- Walk around the ones in front, so they surround the character. If
			-- there is no way on either side, wait.
			nextHit = math.huge
			points = nil
			if (root.Position - progressPosition).Magnitude > 2 then
				progressPosition = root.Position
				progressTime = now
				sideTries = 0
			elseif now - progressTime > 1 and sideTries < 2 then
				side = -side
				sideTries += 1
				progressTime = now
			end
			if distance < SURROUND_DISTANCE and sideTries < 2 then
				local around = (offset.Unit:Cross(Vector3.yAxis) * side + offset.Unit * 0.2).Unit
				move(if isRunner then around * 0.4 else around)
			else
				move(offset.Unit * 0.001)
				progressTime = now
			end
		else
			if isRunner and isClear and distance < reach + FOLLOW_DISTANCE then
				-- The character walks away, but not fast enough.
				if now >= nextHit then
					nextHit = now + kind.HitInterval
					task.spawn(hit, target, reach)
				end
			else
				nextHit = math.huge
			end
			sideTries = 0
			local position = target.Position
			local moved = (position - goal).Magnitude > REPATH_DISTANCE
			local age = now - pathTime
			if not computing and (age > REPATH_TIME or (moved and age > 0.3)) then
				local targetHumanoid = (target.Parent :: Instance):FindFirstChildOfClass("Humanoid") :: Humanoid
				task.spawn(repath, getFeet(targetHumanoid, target))
			end
			local direction = Vector3.zero
			while points and index <= #points do
				local step = flat(points[index] - root.Position)
				if step.Magnitude > Movement.CornerDistance and not isPast(points, index) then
					direction = step.Unit
					break
				end
				index += 1
			end
			if isRunner and not points and isClear and distance < CROWD_DISTANCE then
				direction = offset.Unit -- straight after the character until there is a path
			end
			if isRunner and direction.Magnitude > 0.1 then
				if distance > CROWD_DISTANCE then
					direction = steerPast(zombie, root, direction)
				elseif isClear then
					direction *= math.clamp((distance - Config.StopDistance + 0.5) / BRAKE_DISTANCE, 0.2, 1)
				end
			end
			if isShutOut and arrived and offset.Magnitude > 0.5 then
				direction = offset.Unit * 0.001 -- only looks at the character
				progressTime = now
			end
			move(direction)

			if (root.Position - progressPosition).Magnitude > 2 then
				progressPosition = root.Position
				progressTime = now
			elseif now - progressTime > STUCK_TIME then
				zombie:Destroy() -- shut in somewhere; another one will come
				break
			end
		end
		task.wait(if isRunner then RUNNER_THINK_TIME else THINK_TIME)
	end

	widePath:Destroy()
	tightPath:Destroy()
end

-- The engine lets the joints go limp when a zombie dies. This gives the limbs
-- something to land on and a push away from the shooter. Clients fade the body
-- out when they see the "DeadZombie" tag.
local function onDied(zombie: Model, root: BasePart)
	zombie:RemoveTag("Zombie")
	for _, part in zombie:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanQuery = false
			part.CanCollide = part ~= root
		end
	end
	root.AssemblyLinearVelocity = Vector3.zero
	root.Anchored = true -- invisible, and no longer part of the body
	local torso = zombie:FindFirstChild("UpperTorso") :: BasePart?
	local shooter = getNearest(root.Position)
	if torso and shooter then
		local away = flat(root.Position - shooter.Position)
		if away.Magnitude > 0.1 then
			torso:ApplyImpulse(away.Unit * torso.AssemblyMass * PUSH_SPEED)
		end
	end
	zombie:AddTag("DeadZombie")
	task.delay(BODY_TIME, zombie.Destroy, zombie)
end

local function pickSpawn(): BasePart?
	local good, farthest, best = {}, nil :: BasePart?, 0
	local nearestFar, least = nil :: BasePart?, math.huge
	for _, part in spawns:GetChildren() do
		if part:IsA("BasePart") then
			local _, distance = getNearest(part.Position)
			if distance >= Config.MinSpawnDistance then
				if distance <= Config.MaxSpawnDistance then
					table.insert(good, part)
				end
				if distance < least then
					nearestFar, least = part, distance
				end
			end
			if distance > best then
				farthest, best = part, distance
			end
		end
	end
	return if #good > 0 then good[math.random(#good)] else nearestFar or farthest
end

-- A kind that has less than its share of the zombies on the map, or of the ones
-- that came lately, or else the regular one. Only counting the map isn't enough:
-- a player who kills quickly never has 4 zombies around, so 1 of 4 never came.
local function pickKind(): string
	local rest = "Zombie"
	local picked = nil :: string?
	for name, kind in Config.Types do
		local share = kind.Share
		if not share then
			rest = name
			continue
		end
		local count = aliveOf[name] or 0
		local most = math.max(1, math.floor(Config.MaxAlive * share + 0.001))
		owed[name] = math.min((owed[name] or 0) + share, 1 + share)
		local isDue = owed[name] > 0.999 and count < most
		if not picked and (isDue or count < math.floor((alive + 1) * share + 0.001)) then
			picked = name
			owed[name] = math.max(owed[name] - 1, 0)
		end
	end
	return picked or rest
end

local function spawnZombie()
	local place = pickSpawn()
	if not place then
		return
	end
	local name = pickKind()
	local kind = Config.Types[name]
	local zombie = templates[name]:Clone() :: Model
	local humanoid = zombie:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = zombie:FindFirstChild("HumanoidRootPart") :: BasePart
	humanoid.MaxHealth = kind.MaxHealth
	humanoid.Health = kind.MaxHealth
	humanoid.WalkSpeed = kind.Speed
	for _, state in { Enum.HumanoidStateType.Climbing, Enum.HumanoidStateType.Jumping } do
		humanoid:SetStateEnabled(state, false) -- or they climb over each other
	end

	local ground = place.Position - Vector3.new(0, place.Size.Y / 2, 0)
	local height = root.Size.Y / 2 + humanoid.HipHeight
	local target = getNearest(ground)
	local look = if target then flat(target.Position - ground) else Vector3.zAxis
	local goal = CFrame.lookAlong(ground + Vector3.new(0, height + 0.1, 0), look)
	zombie:PivotTo(goal * root.CFrame:ToObjectSpace(zombie:GetPivot()))

	alive += 1
	aliveOf[name] = (aliveOf[name] or 0) + 1
	zombie.Destroying:Once(function()
		alive -= 1
		aliveOf[name] -= 1
	end)
	humanoid.Died:Once(function()
		onDied(zombie, root)
	end)
	zombie:AddTag("Zombie")
	zombie.Parent = folder
	root:SetNetworkOwner(nil) -- the server walks it, whoever is near
	task.spawn(run, zombie, humanoid, root, kind)
end

local playingSince: number? = nil
local lastSpawn = -math.huge
while true do
	local now = os.clock()
	if #getTargets() == 0 then
		playingSince = nil
	else
		playingSince = playingSince or now
		if
			alive < Config.MaxAlive
			and now - playingSince >= Config.FirstSpawnDelay
			and now - lastSpawn >= Config.SpawnInterval
		then
			lastSpawn = now
			spawnZombie()
		end
	end
	task.wait(0.5)
end
