--!strict
-- Click (or tap) the world and the character walks there around obstacles. It
-- stays on its floor: only the buttons of FloorButtons lead to another one.
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.GameConfig).Movement
local Floors = require(ReplicatedStorage.Shared.Floors)
local PathRepair = require(ReplicatedStorage.Shared.PathRepair)
local Train = require(ReplicatedStorage.Shared.Train)
local Toast = require(script.Parent.Toast)
local TrainRide = require(script.Parent.TrainRide)
local WallCutaway = require(script.Parent.WallCutaway)
local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("GameplayContext") :: InputContext

local RAY_LENGTH = 1000
local OK_COLOR = Color3.fromRGB(120, 230, 120)
local BLOCKED_COLOR = Color3.fromRGB(235, 90, 90)
local STAIRS_HINT = "Use the stairs buttons to change floors"

local player = Players.LocalPlayer
local function createPath(radius: number): Path
	return PathfindingService:CreatePath({
		AgentRadius = radius,
		AgentHeight = Config.AgentHeight,
		AgentCanJump = false,
		-- Furniture carries an invisible NavBlocker part with this label, so nobody
		-- walks over low tables.
		Costs = { Furniture = math.huge },
		WaypointSpacing = math.huge, -- only corners
	})
end
local widePath = createPath(Config.AgentRadius)
local tightPath = createPath(Config.TightRadius)

local ClickToMove = {}

-- The walk in progress, or nil when standing still.
type Walk = {
	points: { Vector3 },
	index: number,
	bestDistance: number,
	lastProgress: number,
	retries: number,
	onArrive: (() -> ())?,
	takesStairs: boolean,
	isReturn: boolean, -- not asked for by the player (see BackAway)
}
local walk: Walk? = nil
local searching = false -- a way is being looked for
local orders = 0
local enabled = true
local requestId = 0 -- a newer click cancels older path requests
local clickHandlers: { (RaycastResult) -> boolean } = {}
local doorHandler: ((Vector3, { Vector3 }, number) -> boolean)? = nil
local lastMarker: BasePart? = nil

local function getBody(): (Humanoid?, BasePart?)
	local character = player.Character
	if not character then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil, nil
	end
	return humanoid, humanoid.RootPart
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function raycastFromScreen(screenPosition: Vector2 | Vector3): RaycastResult?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignored = WallCutaway.getHiddenParts()
	-- Railings would catch clicks meant for the floor behind them.
	for _, railing in CollectionService:GetTagged("ClickThrough") do
		table.insert(ignored, railing)
	end
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(ignored, other.Character)
		end
	end
	-- A click on a zombie means the ground behind it.
	table.insert(ignored, workspace:FindFirstChild("Zombies") :: any)
	params.FilterDescendantsInstances = ignored
	local ray = workspace.CurrentCamera:ScreenPointToRay(screenPosition.X, screenPosition.Y)
	return workspace:Raycast(ray.Origin, ray.Direction * RAY_LENGTH, params)
end

function ClickToMove.showMarker(position: Vector3, reachable: boolean)
	local marker = Instance.new("Part")
	marker.Name = "ClickMarker"
	marker.Shape = Enum.PartType.Cylinder
	marker.Size = Vector3.new(0.1, 2.4, 2.4)
	marker.CFrame = CFrame.new(position + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90))
	marker.Color = if reachable then OK_COLOR else BLOCKED_COLOR
	marker.Material = Enum.Material.Neon
	marker.Transparency = 0.3
	marker.Anchored = true
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
	marker.CastShadow = false
	marker.Parent = workspace
	lastMarker = marker
	local tween = TweenService:Create(
		marker,
		TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = Vector3.new(0.1, 0.6, 0.6), Transparency = 1 }
	)
	tween.Completed:Once(function()
		marker:Destroy()
	end)
	tween:Play()
end

-- Without takesStairs, a way that leads to another floor doesn't count.
local function computePath(path: Path, from: Vector3, to: Vector3, takesStairs: boolean): { Vector3 }?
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
	if #points == 0 or (not takesStairs and Floors.changesFloor(Floors.locate(from), points)) then
		return nil
	end
	return PathRepair.repair(points)
end

-- True if a point can only be reached by going down first, which is quicker to
-- know than to search for.
local function isBelow(from: Vector3, to: Vector3): boolean
	local here = Floors.locate(from)
	return here.building ~= nil and here.low > 1 and Floors.locate(to).building ~= here.building
end

-- True if no wall stands between two points, checked at waist height.
local function isSameRoom(a: Vector3, b: Vector3): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local walls = Floors.getSolids()
	local houseWalls = Floors.getHouseWalls()
	if houseWalls then
		table.insert(walls, houseWalls)
	end
	params.FilterDescendantsInstances = walls
	local origin = Vector3.new(a.X, b.Y + 2, a.Z)
	return workspace:Raycast(origin, b + Vector3.new(0, 2, 0) - origin, params) == nil
end

-- The invisible parts around furniture. Those in buildings never move, so they
-- are sorted by place: there are hundreds, and this is asked very often. Those
-- of the train do; the ones in its plan are asked instead (see Shared.Train).
local AREA = 16 -- studs
local fixedBlockers: { [number]: { BasePart } } = {}
local otherBlockers: { [BasePart]: boolean } = {}

local function getArea(x: number, z: number): number
	return math.floor(x / AREA) * 4096 + math.floor(z / AREA)
end

local function addBlocker(blocker: Instance)
	if not blocker:IsA("BasePart") then
		return
	end
	local building = Floors.getBuildingOf(blocker)
	if Floors.isWagon(building) then
		return
	elseif not building and not blocker:FindFirstAncestor("Plan") then
		otherBlockers[blocker] = true
		return
	end
	local reach = Vector2.new(blocker.Size.X, blocker.Size.Z).Magnitude / 2 + 1.5
	local position = blocker.Position
	local areas = {}
	for x = math.floor((position.X - reach) / AREA), math.floor((position.X + reach) / AREA) do
		for z = math.floor((position.Z - reach) / AREA), math.floor((position.Z + reach) / AREA) do
			table.insert(areas, x * 4096 + z)
		end
	end
	for _, area in areas do
		local list = fixedBlockers[area] or {}
		fixedBlockers[area] = list
		-- Buildings far away are taken out of the game and come back later.
		if not table.find(list, blocker) then
			table.insert(list, blocker)
		end
	end
end
CollectionService:GetInstanceAddedSignal("NavBlocker"):Connect(addBlocker)
CollectionService:GetInstanceRemovedSignal("NavBlocker"):Connect(function(blocker)
	otherBlockers[blocker :: any] = nil
end)
for _, blocker in CollectionService:GetTagged("NavBlocker") do
	addBlocker(blocker)
end

local function isOnBlocker(blocker: BasePart, point: Vector3): boolean
	local offset = blocker.CFrame:PointToObjectSpace(point)
	local half = blocker.Size / 2
	return math.abs(offset.Y) < half.Y + 4 -- furniture on other floors doesn't count
		and math.abs(offset.X) < half.X + 1
		and math.abs(offset.Z) < half.Z + 1
end

-- True if a point is on, or almost touching, a piece of furniture. The path's
-- Costs keep routes off furniture, but not the end point, so check that here.
function ClickToMove.isOnFurniture(point: Vector3): boolean
	if Train.isAboard(point) then
		point = Train.toPlan(point)
	end
	for blocker in otherBlockers do
		if isOnBlocker(blocker, point) then
			return true
		end
	end
	for _, blocker in fixedBlockers[getArea(point.X, point.Z)] or {} do
		if isOnBlocker(blocker, point) then
			return true
		end
	end
	return false
end

-- The height the character would walk on at a point it can't stand on exactly.
local function getWalkHeight(from: Vector3): number
	return Floors.getFloorY(Floors.locate(from)) or from.Y
end

-- Path to the clicked point, or to the closest reachable spot around it.
local function findPath(path: Path, from: Vector3, clicked: Vector3, id: number, takesStairs: boolean): { Vector3 }?
	local points = if ClickToMove.isOnFurniture(clicked) then nil else computePath(path, from, clicked, takesStairs)
	if points then
		return points
	end
	if takesStairs then
		return nil -- landings are always free, so searching around them is no use
	end
	local height = getWalkHeight(from)
	for _, radius in Config.SearchRadii do
		local candidates = {}
		for i = 1, Config.SearchDirections do
			local angle = i / Config.SearchDirections * 2 * math.pi
			local offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * radius
			-- Drop to the height the character walks on.
			local candidate = Vector3.new(clicked.X, height, clicked.Z) + offset
			if isSameRoom(clicked, candidate) and not ClickToMove.isOnFurniture(candidate) then
				table.insert(candidates, candidate)
			end
		end
		-- Prefer the side the character is already on.
		table.sort(candidates, function(a, b)
			return (a - from).Magnitude < (b - from).Magnitude
		end)
		for _, candidate in candidates do
			if id ~= requestId then
				return nil
			end
			points = computePath(path, from, candidate, false)
			if points then
				return points
			end
		end
	end
	return nil
end

function ClickToMove.stop()
	requestId += 1
	walk = nil
	searching = false
	local humanoid = getBody()
	if humanoid then
		humanoid:Move(Vector3.zero)
	end
end

-- Build mode turns walking off, so clicks can pick things up instead.
function ClickToMove.setEnabled(value: boolean)
	enabled = value
	if not value then
		ClickToMove.stop()
	end
end

function ClickToMove.isEnabled(): boolean
	return enabled
end

-- What the character walks for: the player's "Order", a "Return", or nil.
function ClickToMove.getWalk(): string?
	return if not walk then nil elseif walk.isReturn then "Return" else "Order"
end

function ClickToMove.isSearching(): boolean
	return searching
end

-- The corners of the walk in progress, and which one is next. The list is a new
-- one for every walk.
function ClickToMove.getRoute(): ({ Vector3 }?, number)
	if walk then
		return walk.points, walk.index
	end
	return nil, 0
end

-- Seconds without getting closer to the next corner.
function ClickToMove.getStuckTime(): number
	return if walk then os.clock() - walk.lastProgress else 0
end

-- Call this while something else moves the character, so the walk doesn't count
-- as stuck. With a corner, the walk goes on from there.
function ClickToMove.hold(index: number?)
	if walk then
		walk.index = index or walk.index
		walk.bestDistance = math.huge
		walk.lastProgress = os.clock()
	end
end

-- Looks for a new way from here to where the walk leads.
function ClickToMove.repath()
	local active = walk
	if active then
		task.spawn(
			ClickToMove.walkTo,
			active.points[#active.points],
			active.retries,
			active.onArrive,
			active.takesStairs,
			active.isReturn
		)
	end
end

-- Goes up with every walk the player asked for.
function ClickToMove.getOrders(): number
	return orders
end

-- Gets every click on the world before the character walks. If it returns true,
-- the click is dealt with, and the handlers that came later don't get it.
function ClickToMove.addClickHandler(handler: (RaycastResult) -> boolean)
	table.insert(clickHandlers, handler)
end

-- Asked before every step of a walk, with the place of the body, the corners and
-- the next one of them. While it returns true, the character waits.
function ClickToMove.setDoorHandler(handler: (Vector3, { Vector3 }, number) -> boolean)
	doorHandler = handler
end

-- Where the character touches the ground, or nil without a living character.
function ClickToMove.getFeet(): Vector3?
	local humanoid, root = getBody()
	if not humanoid or not root then
		return nil
	end
	return root.Position - Vector3.new(0, root.Size.Y / 2 + humanoid.HipHeight - 0.2, 0)
end

local function follow(
	points: { Vector3 },
	retries: number,
	onArrive: (() -> ())?,
	takesStairs: boolean,
	isReturn: boolean
)
	searching = false
	if not isReturn then
		orders += 1
	end
	walk = {
		points = points,
		index = math.min(2, #points), -- the first point is where we stand
		bestDistance = math.huge,
		lastProgress = os.clock(),
		retries = retries,
		onArrive = onArrive,
		takesStairs = takesStairs,
		isReturn = isReturn,
	}
end

-- On board, ways are looked for in the plan of the train (see Shared.Train).
-- Returns both places there, or nil for a way on the ground.
local function getPlanned(feet: Vector3, position: Vector3): (Vector3?, Vector3?)
	if Train.isAboard(feet) and Train.isAboard(position) then
		return Train.toPlan(feet), Train.toPlan(position)
	end
	return nil, nil
end

local function fromPlan(points: { Vector3 }?): { Vector3 }?
	for i, point in points or {} do
		(points :: { Vector3 })[i] = Train.fromPlan(point)
	end
	return points
end

-- Nobody gets on or off while the train drives.
local function isTooLate(feet: Vector3, position: Vector3): boolean
	return Train.isMoving() and Train.isAboard(feet) ~= Train.isAboard(position)
end

-- Walks to the first of these places that can be reached, then calls onArrive.
-- Any other walk or stop cancels that. Returns false if there is no way.
function ClickToMove.walkToFirst(places: { Vector3 }, onArrive: () -> ()): boolean
	requestId += 1
	local id = requestId
	local feet = ClickToMove.getFeet()
	searching = feet ~= nil and enabled
	if not feet or not enabled then
		return false
	end
	for _, place in places do
		local from, to = getPlanned(feet, place)
		local points = nil
		if from and to then
			points = fromPlan(computePath(widePath, from, to, false) or computePath(tightPath, from, to, false))
		elseif not isBelow(feet, place) and not isTooLate(feet, place) then
			points = computePath(widePath, feet, place, false) or computePath(tightPath, feet, place, false)
		end
		if id ~= requestId then
			return true -- replaced by a newer click
		end
		if points then
			follow(points, 0, onArrive, false, false)
			return true
		end
	end
	ClickToMove.stop()
	return false
end

-- Walks to a world position. Returns whether there is a way to get there, and
-- the spot where the character will stop. Only with takesStairs may the way lead
-- to another floor. isReturn is for walks the player didn't ask for.
function ClickToMove.walkTo(
	position: Vector3,
	retries: number?,
	onArrive: (() -> ())?,
	takesStairs: boolean?,
	isReturn: boolean?
): (boolean, Vector3)
	local stairs = takesStairs == true
	requestId += 1
	local id = requestId
	local feet = ClickToMove.getFeet()
	searching = feet ~= nil
	if not feet then
		return false, position
	end
	local points = nil
	local from, to = getPlanned(feet, position)
	if from and to then
		points = findPath(widePath, from, to, id, false)
		if not points and id == requestId then
			points = findPath(tightPath, from, to, id, false)
		end
		points = fromPlan(points)
	elseif (stairs or not isBelow(feet, position)) and not isTooLate(feet, position) then
		points = findPath(widePath, feet, position, id, stairs)
		if not points and id == requestId then
			points = findPath(tightPath, feet, position, id, stairs)
		end
	end
	if id ~= requestId then
		return true, position -- replaced by a newer click
	end
	if not points then
		ClickToMove.stop()
		return false, position
	end
	follow(points, retries or 0, onArrive, stairs, isReturn == true)
	return true, points[#points]
end

local function step()
	local active = walk
	if not active then
		return
	end
	local humanoid, root = getBody()
	if not humanoid or not root then
		walk = nil
		return
	end

	if doorHandler and doorHandler(root.Position, active.points, active.index) then
		if walk == active then
			ClickToMove.hold()
			humanoid:Move(Vector3.zero)
		end
		return
	end

	local isLast = active.index == #active.points
	local offset = flat(active.points[active.index] - root.Position)
	local distance = offset.Magnitude

	if distance < (if isLast then Config.ArriveDistance else Config.CornerDistance) then
		if isLast then
			ClickToMove.stop()
			if active.onArrive then
				task.spawn(active.onArrive)
			end
			return
		end
		active.index += 1
		active.bestDistance = math.huge
		active.lastProgress = os.clock()
		return
	end

	if distance < active.bestDistance - 0.1 then
		active.bestDistance = distance
		active.lastProgress = os.clock()
	elseif os.clock() - active.lastProgress > Config.StuckTime then
		-- Something is in the way (another player, moved furniture).
		if active.retries >= Config.MaxRetries then
			ClickToMove.stop()
		else
			walk = nil
			task.spawn(
				ClickToMove.walkTo,
				active.points[#active.points],
				active.retries + 1,
				active.onArrive,
				active.takesStairs,
				active.isReturn
			)
		end
		return
	end

	humanoid:Move(offset.Unit)
end

local function onPointer(screenPosition: Vector2 | Vector3)
	if not enabled or not context.Enabled then
		return -- a menu or another mode owns the pointer
	end
	local hit = raycastFromScreen(screenPosition)
	if not hit then
		return
	end
	for _, handler in clickHandlers do
		if handler(hit) then
			return -- used an item
		end
	end
	if not enabled then
		return -- build mode opened meanwhile
	end
	if Floors.isStairs(hit.Instance) then
		Toast.show(STAIRS_HINT)
		return
	end
	local feet = ClickToMove.getFeet()
	-- A click on the train from outside means: get on.
	local boarding = feet and Floors.getBoarding(feet, hit.Instance, hit.Position)
	if feet and isTooLate(feet, boarding or hit.Position) then
		Toast.show(if boarding then "I can't get on while the train is moving" else "The train has to stop first")
		return
	end
	local reachable, destination = ClickToMove.walkTo(boarding or hit.Position + hit.Normal * 0.2)
	ClickToMove.showMarker(if boarding then hit.Position else destination, reachable)
	if not reachable and feet and isBelow(feet, hit.Position) then
		Toast.show(STAIRS_HINT)
	end
end

-- The train has carried the character on, so its way goes with it.
local function onCarried(moved: Vector3)
	if lastMarker and lastMarker.Parent then
		lastMarker.CFrame += moved
	end
	local active = walk
	if not active then
		return
	elseif not Train.isAboard(active.points[#active.points] + moved) then
		if Train.isMoving() then
			ClickToMove.stop() -- it was about to get off
		end
		return
	end
	for i, point in active.points do
		active.points[i] = point + moved
	end
end

function ClickToMove.start()
	TrainRide.onMoved(onCarried)
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.UserInputType == Enum.UserInputType.MouseButton1 then
			onPointer(input.Position)
		end
	end)
	UserInputService.TouchTap:Connect(function(positions, processed)
		if not processed and #positions == 1 then
			onPointer(positions[1])
		end
	end)
	player.CharacterAdded:Connect(function()
		requestId += 1
		walk = nil
		searching = false
	end)
	RunService:BindToRenderStep("ClickToMove", Enum.RenderPriority.Character.Value + 1, step)
end

return ClickToMove
