--!strict
-- The beginning of the game. A mechanic is trapped in a workshop on the third floor of
-- the warehouse, behind rubble. Players clear it away, he follows them to the train,
-- gets on and stays there for good. He repairs the train for GameConfig.Story.RepairTime
-- seconds, and only then it can drive.
--
-- The wagon he works in is safe: invisible walls in its doorways stop zombies and
-- nobody else (collision group "SafeCar"). Its name is in the attribute "SafeCar" of
-- the train.
--
-- Clients ask through Remotes.Rescue to clear the rubble, which answers when the work
-- is over: "Done", "Stopped" if it was interrupted and may go on, or "No" and why.
-- Remotes.StoryTalk tells them which of GameConfig.Story.Talks to show.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Areas = require(ReplicatedStorage.Shared.Areas)
local Floors = require(ReplicatedStorage.Shared.Floors)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Story = require(ReplicatedStorage.Shared.Story)
local Train = require(ReplicatedStorage.Shared.Train)
local Work = require(ReplicatedStorage.Shared.Work)
local Companion = require(script.Parent.Companion)
local Hands = require(script.Parent.Hands)
local OpenTrainDoor = script.Parent.OpenTrainDoor
local StoryTalk = ReplicatedStorage.Remotes.StoryTalk
local WoodMotion = ReplicatedStorage.Remotes.WoodMotion
local Config = GameConfig.Story

local THINK_TIME = 0.1
local MOVED = 1.5 -- studs after which a character has left its work
local REACH = 7 -- studs from the place in front of the rubble
local FASTER = 6 -- studs per second he runs faster when he is far behind

-- In the warehouse, seen from its middle. The door of the workshop leads to -Z.
local ROOM_PLACE = CFrame.new(11.25, 24, 6)
local DOOR = CFrame.new(11.25, 24, 1.4)
local STAND = Vector3.new(11.25, 24.2, -2.2)
local WAGON = "CargoCar"
local WORK_PLACE = CFrame.new(1.2, 0, 1.9) * CFrame.Angles(0, math.pi, 0) -- at its workbench
local GANGWAY = CFrame.new(19.2, 4, 0) -- where the next wagon begins

local ARRIVE_DISTANCE = 120 -- studs from the station of the village
local DISCOVER_DISTANCE = 45 -- studs from a zombie there

local warehouse = workspace:WaitForChild("Buildings"):WaitForChild("Warehouse") :: Model
local train = Train.getModel() :: Model

local folder = Instance.new("Folder")
folder.Name = "Survivors"
folder.Parent = workspace

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getBody(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 or not character:IsDescendantOf(workspace) then
		return nil, nil, nil
	end
	return character, humanoid, humanoid.RootPart
end

local function talk(name: string)
	StoryTalk:FireAllClients(name)
end

---------------------------------------------------------------- players

-- Survivors walk through players, so nobody can block them in a doorway.
local function onCharacter(character: Model)
	local function add(part: Instance)
		if part:IsA("BasePart") and part.Parent == character then
			part.CollisionGroup = "Player"
		end
	end
	character.DescendantAdded:Connect(add)
	for _, part in character:GetDescendants() do
		add(part)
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
	onPlayer(player)
end

---------------------------------------------------------------- the rubble

local WOOD = { Color3.fromRGB(116, 82, 54), Color3.fromRGB(98, 70, 48), Color3.fromRGB(134, 98, 66) }
local STONE = { Color3.fromRGB(142, 138, 132), Color3.fromRGB(120, 117, 113), Color3.fromRGB(156, 151, 144) }

-- Size, place in the doorway and tilt in degrees. They are cleared in this order.
local PIECES = {
	{ size = Vector3.new(8, 0.9, 0.9), at = Vector3.new(0, 6.7, -0.9), tilt = 17, turn = 4 },
	{ size = Vector3.new(6.5, 0.35, 1.3), at = Vector3.new(0.4, 5.6, -1.3), tilt = -33, turn = -6 },
	{ size = Vector3.new(8, 0.9, 0.9), at = Vector3.new(0, 4.7, -0.6), tilt = -22, turn = 5 },
	{ size = Vector3.new(7.4, 0.8, 0.8), at = Vector3.new(-0.4, 3.4, -1.2), tilt = 11, turn = -8 },
	{ size = Vector3.new(2.6, 1.9, 1.7), at = Vector3.new(-1.7, 2.5, -0.5), tilt = 14, turn = 20 },
	{ size = Vector3.new(2.3, 1.7, 1.8), at = Vector3.new(1.5, 2.3, -0.7), tilt = -20, turn = -15 },
	{ size = Vector3.new(6, 0.8, 0.8), at = Vector3.new(0.2, 0.9, -2.1), tilt = 6, turn = 12 },
	{ size = Vector3.new(3, 1.9, 2.1), at = Vector3.new(-1.6, 0.8, -0.7), tilt = -8, turn = 28 },
	{ size = Vector3.new(2.8, 1.7, 2), at = Vector3.new(1.6, 0.7, -0.6), tilt = 9, turn = -24 },
}

local rubble = Instance.new("Model")
rubble.Name = "Rubble"
local pieces: { BasePart } = {}

local function createRubble()
	local door = warehouse:GetPivot() * DOOR
	for i, piece in PIECES do
		local isStone = piece.size.Y > 1.2
		local part = Instance.new("Part")
		part.Name = if isStone then "Stone" else "Beam"
		part.Size = piece.size
		part.CFrame = door * CFrame.new(piece.at) * CFrame.Angles(0, math.rad(piece.turn), math.rad(piece.tilt))
		part.Color = (if isStone then STONE else WOOD)[i % 3 + 1]
		part.Material = if isStone then Enum.Material.Concrete else Enum.Material.WoodPlanks
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Anchored = true
		part.CanCollide = false -- the wall below keeps everybody out
		part.Parent = rubble
		table.insert(pieces, part)
	end
	local wall = Instance.new("Part")
	wall.Name = "Blocker"
	wall.Size = Vector3.new(6.6, 8, 2)
	wall.CFrame = door * CFrame.new(0, 4, -0.4)
	wall.Transparency = 1
	wall.Anchored = true
	wall.CanQuery = false
	wall.CanTouch = false
	wall.CastShadow = false
	wall.Parent = rubble
	rubble.WorldPivot = door * CFrame.new(0, 3, -0.7)
	rubble:SetAttribute("Stand", warehouse:GetPivot() * STAND)
	rubble:AddTag("Rubble")
	rubble.Parent = (warehouse:FindFirstChild("Floor3") :: Instance):FindFirstChild("Props")
end

local saved = Instance.new("BindableEvent")
local busy: { [Player]: boolean } = {}

local function clear(player: Player): (string, string?)
	local character, humanoid, root = getBody(player)
	if not character or not humanoid or not root or #pieces == 0 then
		return "No", nil
	elseif character:GetAttribute("Action") then
		return "No", "Get up first"
	elseif character:GetAttribute("Carrying") then
		return "No", "My hands are full"
	elseif (root.Position - rubble:GetAttribute("Stand") :: Vector3).Magnitude > REACH then
		return "No", "That's too far away"
	end
	Work.setTarget(character, rubble)
	local token = Hands.free(player)
	if not token then
		return "No", nil
	end
	local start = root.Position
	local health = humanoid.Health
	local result = "Done"
	while #pieces > 0 do
		local now, _, body = getBody(player)
		if now ~= character or not body or not Hands.has(player, token) then
			result = "No"
			break
		elseif flat(body.Position - start).Magnitude > MOVED or humanoid.Health < health - 0.5 or Work.getEnemy(character) then
			result = "Stopped"
			break
		end
		health = humanoid.Health
		local piece = table.remove(pieces, 1) :: BasePart
		WoodMotion:FireAllClients(character, "Clear", piece, piece.Position)
		task.wait(Config.PieceTime * 0.35)
		piece:Destroy()
		task.wait(Config.PieceTime * 0.65)
	end
	Hands.done(player, token)
	if #pieces == 0 and rubble.Parent then
		rubble:Destroy()
		saved:Fire(player)
	end
	return result, nil
end

ReplicatedStorage.Remotes.Rescue.OnServerInvoke = function(player: Player): (string, string?)
	if busy[player] then
		return "No", nil
	end
	busy[player] = true
	local character = player.Character
	local called, result, reason = pcall(clear, player)
	busy[player] = nil
	if character then
		Work.setTarget(character, nil)
	end
	if not called then
		warn(result)
		return "No", nil
	end
	return result, reason
end
Players.PlayerRemoving:Connect(function(player)
	busy[player] = nil
end)

---------------------------------------------------------------- the way to the train

local function getNearestPlayer(position: Vector3): (Model?, BasePart?, number)
	local nearest, nearestRoot, distance = nil :: Model?, nil :: BasePart?, math.huge
	for _, player in Players:GetPlayers() do
		local character, _, root = getBody(player)
		local new = if root then (root.Position - position).Magnitude else math.huge
		if new < distance then
			nearest, nearestRoot, distance = character, root, new
		end
	end
	return nearest, nearestRoot, distance
end

-- The door of his wagon that is closest, and the side of it that is outside.
local function getDoor(from: Vector3): (BasePart, number)
	local best, least = nil :: BasePart?, math.huge
	for _, door in Train.getDoors() do
		if door:GetAttribute("Wagon") == WAGON and (door.Position - from).Magnitude < least then
			best, least = door, (door.Position - from).Magnitude
		end
	end
	local door = best :: BasePart
	return door, door:GetAttribute("Side") :: number
end

local function getPlaceBefore(door: BasePart, side: number): Vector3
	local place = door.CFrame * Vector3.new(0, 0, side * 7.5)
	return Vector3.new(place.X, 0.5, place.Z)
end

local function isNearTrain(feet: Vector3): boolean
	local root = Train.getRoot() :: BasePart
	local x = feet.X - root.Position.X
	return math.max(x - 92, -83 - x, 0) < Config.TrainDistance and math.abs(feet.Z - root.Position.Z) < Config.TrainDistance + 5
end

local function follow(gus: Companion.Companion)
	local walking = false
	while not isNearTrain(gus:getFeet()) do
		task.wait(THINK_TIME)
		local feet = gus:getFeet()
		local character, root, distance = getNearestPlayer(gus.root.Position)
		if not character or not root or distance > Config.LostDistance then
			if walking then
				walking = false
				gus:stop()
			end
			continue
		end
		local goal = Floors.getFeet(character) or root.Position
		if Train.isAboard(goal) then
			goal = getPlaceBefore(getDoor(feet))
		end
		local away = flat(goal - feet).Magnitude
		if walking or away > Config.FollowDistance or math.abs(goal.Y - feet.Y) > 3 then
			walking = true
			gus.humanoid.WalkSpeed = Config.Speed + math.clamp((away - 14) / 2, 0, FASTER)
			if gus:step(goal, Config.StopDistance) then
				walking = false
			end
		else
			gus:face(root.Position)
		end
	end
	gus.humanoid.WalkSpeed = Config.Speed
end

local function getOn(gus: Companion.Companion)
	local door, side = getDoor(gus:getFeet())
	gus:walkTo(getPlaceBefore(door, side), 25)
	-- First up the steps: a door closes behind anybody who is not close to it.
	local floor = -door.Size.Y / 2
	gus:walkLine({ door.CFrame * Vector3.new(0, floor, side * 2.6) }, 4)
	OpenTrainDoor:Fire(door, gus.root)
	task.wait(0.4)
	gus:walkLine({ door.CFrame * Vector3.new(0, floor, -side * 3) }, 6)
	local wagon = train:FindFirstChild(WAGON) :: Model
	gus:walkTo((wagon:GetPivot() * WORK_PLACE).Position, 10)
	gus:ride(wagon:GetPivot() * WORK_PLACE)
end

---------------------------------------------------------------- the safe wagon

local function createBarrier(frame: CFrame, size: Vector3)
	local root = Train.getRoot() :: BasePart
	for _, isPlan in { false, true } do
		local part = Instance.new("Part")
		part.Name = "SafeBarrier"
		part.Size = size
		part.CFrame = if isPlan then frame.Rotation + Train.toPlan(frame.Position) else frame
		part.Transparency = 1
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.CollisionGroup = "SafeCar"
		part.Massless = true
		part.Anchored = isPlan
		local modifier = Instance.new("PathfindingModifier")
		modifier.Label = "SafeCar" -- zombies look for no way through it
		modifier.PassThrough = true
		modifier.Parent = part
		if not isPlan then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = root
			weld.Part1 = part
			weld.Parent = part
		end
		part.Parent = if isPlan then workspace.Railway.Plan else root
	end
end

local function removeZombiesInside()
	for _, zombie in CollectionService:GetTagged("Zombie") do
		local feet = Floors.getFeet(zombie :: Model)
		if feet and Train.isInSafeCar(feet) then
			zombie:Destroy()
		end
	end
end

local function makeSafe()
	for _, door in Train.getDoors() do
		if door:GetAttribute("Wagon") == WAGON then
			createBarrier(door.CFrame, Vector3.new(door.Size.X + 0.4, door.Size.Y + 0.4, 0.8))
		end
	end
	local wagon = train:FindFirstChild(WAGON) :: Model
	createBarrier(wagon:GetPivot() * GANGWAY, Vector3.new(0.8, 8, 7))
	train:SetAttribute("SafeCar", WAGON)
	task.spawn(function()
		while true do
			removeZombiesInside() -- those that are in it already, and should one ever get in
			task.wait(1)
		end
	end)
end

---------------------------------------------------------------- the work

local function giveHammer(gus: Companion.Companion)
	local hand = gus.model:FindFirstChild("RightHand") :: BasePart?
	local grip = hand and hand:FindFirstChild("RightGripAttachment") :: Attachment?
	if not hand then
		return
	end
	local hammer = Instance.new("Model")
	hammer.Name = "Hammer"
	local frame = hand.CFrame * (if grip then grip.CFrame else CFrame.Angles(-math.pi / 2, 0, 0))
	for _, piece in
		{
			{ name = "Handle", size = Vector3.new(0.2, 1.7, 0.2), at = Vector3.new(0, 0.45, 0), color = Color3.fromRGB(150, 102, 62), material = Enum.Material.Wood },
			{ name = "Head", size = Vector3.new(0.4, 0.4, 1), at = Vector3.new(0, 1.35, 0), color = Color3.fromRGB(92, 96, 104), material = Enum.Material.Metal },
		}
	do
		local part = Instance.new("Part")
		part.Name = piece.name
		part.Size = piece.size
		part.CFrame = frame * CFrame.new(piece.at)
		part.Color = piece.color
		part.Material = piece.material
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Massless = true
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = hand
		weld.Part1 = part
		weld.Parent = part
		part.Parent = hammer
	end
	hammer.Parent = gus.model
end

local function repair(gus: Companion.Companion)
	Story.setRepairLeft(Config.RepairTime)
	Story.setStage("Repair")
	giveHammer(gus)
	gus.model:SetAttribute("Motion", "Repair") -- see Client.SurvivorMotions
	talk("Repair")
	local isHalf = false
	while Story.getRepairLeft() > 0 do
		task.wait(0.5)
		if not isHalf and Story.getRepairLeft() < Config.RepairTime / 2 then
			isHalf = true
			talk("Half")
		end
	end
	gus.model:SetAttribute("Motion", nil)
	Story.setStage("Ready")
	talk("Ready")
end

---------------------------------------------------------------- the village

local function waitForArrival()
	local station = (GameConfig.Areas :: any).Rural.StationX :: number
	while true do
		local root = Train.getRoot()
		if root and not Train.isMoving() and math.abs(root.Position.X - station) < ARRIVE_DISTANCE then
			break
		end
		task.wait(0.5)
	end
	Story.setStage("Arrived")
	talk("Arrive")
end

local function seesZombie(): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = Floors.getSolids()
	for _, player in Players:GetPlayers() do
		local _, _, body = getBody(player)
		if body and Areas.get(body.Position) == "Rural" then
			for _, zombie in CollectionService:GetTagged("Zombie") do
				local root = zombie:FindFirstChild("HumanoidRootPart") :: BasePart?
				local offset = if root then root.Position - body.Position else nil
				if offset and offset.Magnitude < DISCOVER_DISTANCE and not workspace:Raycast(body.Position, offset, params) then
					return true
				end
			end
		end
	end
	return false
end

----------------------------------------------------------------

Story.setStage("Search")
createRubble()
local gus = Companion.create("Mechanic", Config.Mechanic, warehouse:GetPivot() * ROOM_PLACE)
gus:play("Wave")

saved.Event:Wait()
gus:play("Idle")
Story.setStage("Follow")
talk("Saved")
follow(gus)
getOn(gus)
makeSafe()
repair(gus)
waitForArrival()
while not seesZombie() do
	task.wait(0.5)
end
talk("Discover")
