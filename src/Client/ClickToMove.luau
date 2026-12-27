--!strict
-- Click (or tap) the world and the character walks there around obstacles.
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.GameConfig).Movement
local Floors = require(ReplicatedStorage.Shared.Floors)
local WallCutaway = require(script.Parent.WallCutaway)
local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("GameplayContext") :: InputContext

local RAY_LENGTH = 1000
local OK_COLOR = Color3.fromRGB(120, 230, 120)
local BLOCKED_COLOR = Color3.fromRGB(235, 90, 90)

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
}
local walk: Walk? = nil
local enabled = true
local requestId = 0 -- a newer click cancels older path requests
local clickHandler: ((RaycastResult) -> boolean)? = nil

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
	-- Railings in front of the stairs would catch clicks meant for the stairs.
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
	return if #points > 0 then points else nil
end

-- True if no wall stands between two points, checked at waist height.
local function isSameRoom(a: Vector3, b: Vector3): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = CollectionService:GetTagged("CutawayWall")
	local origin = Vector3.new(a.X, b.Y + 2, a.Z)
	return workspace:Raycast(origin, b + Vector3.new(0, 2, 0) - origin, params) == nil
end

-- True if a point is on, or almost touching, a piece of furniture. The path's
-- Costs keep routes off furniture, but not the end point, so check that here.
local function isOnFurniture(point: Vector3): boolean
	for _, blocker in CollectionService:GetTagged("NavBlocker") do
		if blocker:IsA("BasePart") then
			local offset = blocker.CFrame:PointToObjectSpace(point)
			local half = blocker.Size / 2
			-- Furniture on other floors doesn't count.
			local isNear = math.abs(offset.Y) < half.Y + 4
			if isNear and math.abs(offset.X) < half.X + 1 and math.abs(offset.Z) < half.Z + 1 then
				return true
			end
		end
	end
	return false
end

-- The height the character would walk on at a point it can't stand on exactly.
local function getWalkHeight(from: Vector3, clicked: Vector3): number
	local here = Floors.locate(from)
	local floorY = Floors.getFloorY(here)
	if not floorY or not here.building then
		return from.Y
	end
	local there = Floors.locate(clicked)
	-- From inside a building to outside means down on the ground.
	return if there.building == here.building then floorY else here.building:GetPivot().Y
end

-- Path to the clicked point, or to the closest reachable spot around it.
local function findPath(path: Path, from: Vector3, clicked: Vector3, id: number): { Vector3 }?
	local points = if isOnFurniture(clicked) then nil else computePath(path, from, clicked)
	if points then
		return points
	end
	local height = getWalkHeight(from, clicked)
	for _, radius in Config.SearchRadii do
		local candidates = {}
		for i = 1, Config.SearchDirections do
			local angle = i / Config.SearchDirections * 2 * math.pi
			local offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * radius
			-- Drop to the height the character walks on.
			local candidate = Vector3.new(clicked.X, height, clicked.Z) + offset
			if isSameRoom(clicked, candidate) and not isOnFurniture(candidate) then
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
			points = computePath(path, from, candidate)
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

-- Gets every click on the world before the character walks. If it returns true,
-- the click is dealt with.
function ClickToMove.setClickHandler(handler: (RaycastResult) -> boolean)
	clickHandler = handler
end

-- Where the character touches the ground, or nil without a living character.
function ClickToMove.getFeet(): Vector3?
	local humanoid, root = getBody()
	if not humanoid or not root then
		return nil
	end
	return root.Position - Vector3.new(0, root.Size.Y / 2 + humanoid.HipHeight - 0.2, 0)
end

local function follow(points: { Vector3 }, retries: number, onArrive: (() -> ())?)
	walk = {
		points = points,
		index = math.min(2, #points), -- the first point is where we stand
		bestDistance = math.huge,
		lastProgress = os.clock(),
		retries = retries,
		onArrive = onArrive,
	}
end

-- Walks to the first of these places that can be reached, then calls onArrive.
-- Any other walk or stop cancels that. Returns false if there is no way.
function ClickToMove.walkToFirst(places: { Vector3 }, onArrive: () -> ()): boolean
	requestId += 1
	local id = requestId
	local feet = ClickToMove.getFeet()
	if not feet or not enabled then
		return false
	end
	for _, place in places do
		local points = computePath(widePath, feet, place) or computePath(tightPath, feet, place)
		if id ~= requestId then
			return true -- replaced by a newer click
		end
		if points then
			follow(points, 0, onArrive)
			return true
		end
	end
	ClickToMove.stop()
	return false
end

-- Walks to a world position. Returns whether there is a way to get there, and
-- the spot where the character will stop.
function ClickToMove.walkTo(position: Vector3, retries: number?, onArrive: (() -> ())?): (boolean, Vector3)
	requestId += 1
	local id = requestId
	local feet = ClickToMove.getFeet()
	if not feet then
		return false, position
	end
	local points = findPath(widePath, feet, position, id)
	if not points and id == requestId then
		points = findPath(tightPath, feet, position, id)
	end
	if id ~= requestId then
		return true, position -- replaced by a newer click
	end
	if not points then
		ClickToMove.stop()
		return false, position
	end
	follow(points, retries or 0, onArrive)
	local last = points[#points]
	return true, last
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
			task.spawn(ClickToMove.walkTo, active.points[#active.points], active.retries + 1, active.onArrive)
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
	if clickHandler and clickHandler(hit) or not enabled then
		return -- used an item, or build mode opened meanwhile
	end
	-- A click on stairs means to the other floor.
	local feet = ClickToMove.getFeet()
	local here = if feet then Floors.locate(feet) else nil
	local stairsEnd = here and Floors.getOtherEndOf(hit.Instance, here)
	local reachable, destination = ClickToMove.walkTo(stairsEnd or hit.Position + hit.Normal * 0.2)
	if here and reachable and not stairsEnd then
		-- A click on the wall behind the stairs can end halfway up. Nobody wants to
		-- stop there, so walk on to the end.
		stairsEnd = Floors.getOtherEndAt(destination, here)
		if stairsEnd then
			reachable, destination = ClickToMove.walkTo(stairsEnd)
		end
	end
	ClickToMove.showMarker(destination, reachable)
end

function ClickToMove.start()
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
	end)
	RunService:BindToRenderStep("ClickToMove", Enum.RenderPriority.Character.Value + 1, step)
end

return ClickToMove
