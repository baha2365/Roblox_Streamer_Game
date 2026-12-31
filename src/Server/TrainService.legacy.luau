--!strict
-- Drives the train, burns its fuel, and opens and closes its doors. The numbers
-- are in GameConfig.Train, the model comes from ServerStorage.TrainBuilder.
--
-- What everybody can see is in attributes of Workspace.Railway.Train:
--   Throttle: what the driver chose, -1 back, 0 stop, 1 slow, 2 fast
--   Speed: studs per second   Fuel: studs it can still drive
--   Coal, Wood: loads left in the tender   Travelled: studs from the station
--   StepsOut: the steps at the doors are there, which is only while it stands
-- A character that carries fuel to the fire has the attribute "Carrying".
--
-- Clients ask through Remotes.TrainAction:
--   ("Throttle", -1..2)  ("Door", door, open, passing)  ("Take", "Coal" or "Wood")
--   ("Feed")  ("PutBack")  ("Store"): the wood on the backpack goes into the tender
-- and get back if it worked, and if not, why.
--
-- At the start of the game the train is broken: it drives only when the story is that
-- far (see Shared.Story). A survivor who gets on opens the doors with the event
-- Server.OpenTrainDoor: (door, root part of the body).
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Areas = require(ReplicatedStorage.Shared.Areas)
local Floors = require(ReplicatedStorage.Shared.Floors)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Inventory = require(ReplicatedStorage.Shared.Inventory)
local Story = require(ReplicatedStorage.Shared.Story)
local Train = require(ReplicatedStorage.Shared.Train)
local Work = require(ReplicatedStorage.Shared.Work)
local Hands = require(script.Parent.Hands)
local WoodMotion = ReplicatedStorage.Remotes.WoodMotion
local Config = GameConfig.Train
local STORE_TIME = GameConfig.Trees.StoreTime

local REACH = 9 -- studs from which a character can use something on the train
local DOOR_REACH = 12
local DOOR_WAIT = 0.6 -- seconds a door stays open behind somebody
local DOOR_LONGEST = 8 -- and at most, if nobody stands in it
local PASSED = 5.5 -- studs behind a door from which somebody is through
local FRONT, BACK = 92, -83 -- the ends of the train, from its root
local WEST, EAST = -1000, 12280 -- how far these may go
local STATION = 60 -- studs from its place that still count as at the station
local STEP = 0.2 -- seconds between updates of the attributes

local train = Train.getModel() :: Model
local root = Train.getRoot() :: BasePart
local drive = root:WaitForChild("Drive") :: LinearVelocity
local home = root:GetAttribute("Home") :: Vector3
local smoke = train:FindFirstChild("Smoke", true) :: ParticleEmitter?

local speed = 0
local throttle = 0
local fuel = Config.StartFuel
local stock = { Coal = Config.Loads, Wood = math.min(Config.StartWood, Config.Loads) }

type Load = { kind: string, model: Model, token: Hands.Token, connections: { RBXScriptConnection } }
local loads: { [Player]: Load } = {}
local storing: { [Player]: boolean } = {}
type Passing = { getRoot: () -> BasePart?, since: number, throughSince: number? }
local passing: { [BasePart]: Passing } = {}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getBody(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 or not humanoid.RootPart then
		return nil, nil, nil
	end
	return character, humanoid, humanoid.RootPart
end

local function isNear(body: BasePart, wagon: string, place: string): boolean
	local at = Train.getPlace(wagon, place)
	return at ~= nil and flat(body.Position - at).Magnitude < REACH and math.abs(body.Position.Y - at.Y) < 8
end

---------------------------------------------------------------- doors

local function setOpen(door: BasePart, open: boolean)
	if not open then
		passing[door] = nil
	end
	door.CanCollide = not open
	door.CanQuery = not open
	local modifier = door:FindFirstChildOfClass("PathfindingModifier") :: PathfindingModifier
	modifier.Label = if open then "" else "TrainDoor"
	door:SetAttribute("Open", open)
end

-- True if somebody stands in the doorway, where a closing door would catch them.
local function isInDoorway(door: BasePart): boolean
	local bodies: { Instance } = {}
	for _, tag in { "Zombie", "Dog", "Survivor" } do
		for _, body in CollectionService:GetTagged(tag) do
			table.insert(bodies, body)
		end
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(bodies, player.Character)
		end
	end
	for _, body in bodies do
		local part = body:FindFirstChild("HumanoidRootPart") :: BasePart?
		if part then
			local at = door.CFrame:PointToObjectSpace(part.Position)
			if math.abs(at.X) < door.Size.X / 2 + 0.5 and math.abs(at.Z) < 1.6 and math.abs(at.Y) < 7 then
				return true
			end
		end
	end
	return false
end

local function useDoor(player: Player, door: any, open: any, isPassing: any): (boolean, string?)
	local _, _, body = getBody(player)
	if not body or typeof(door) ~= "Instance" or not table.find(Train.getDoors(), door) then
		return false, nil
	elseif flat(body.Position - door.Position).Magnitude > DOOR_REACH then
		return false, "That door is too far away"
	end
	if open == true then
		if speed ~= 0 then
			return false, "Not while the train is moving"
		end
		if isPassing == true and not door:GetAttribute("Open") then
			passing[door] = {
				getRoot = function()
					local _, _, root = getBody(player)
					return root
				end,
				since = os.clock(),
			}
		end
		setOpen(door, true)
	else
		if isInDoorway(door) then
			return false, "Something is in the doorway"
		end
		setOpen(door, false)
	end
	return true, nil
end

-- Closes the doors that somebody only walked through.
local function closeBehind()
	local now = os.clock()
	for door, pass in passing do
		local body = pass.getRoot()
		local isThrough = not body or flat(body.Position - door.Position).Magnitude > PASSED
		if not isThrough then
			pass.throughSince = nil
		else
			pass.throughSince = pass.throughSince or now
		end
		local since = pass.throughSince
		if ((since and now - since > DOOR_WAIT) or now - pass.since > DOOR_LONGEST) and not isInDoorway(door) then
			setOpen(door, false)
		end
	end
end

-- The steps are only there while the train stands. Client.TrainView fades them.
local stepsOut: boolean? = nil
local function setStepsOut(out: boolean)
	if stepsOut == out then
		return
	end
	stepsOut = out
	for _, part in CollectionService:GetTagged("TrainStep") do
		if part.Name == "Ramp" or part.Name == "StepGuard" then
			part.CanCollide = out
			part.CanQuery = out
		end
	end
	train:SetAttribute("StepsOut", out)
end

---------------------------------------------------------------- fuel

local function showStock(kind: string)
	local left = (stock :: any)[kind]
	train:SetAttribute(kind, left)
	local tender = train:FindFirstChild("Tender") :: Model
	for _, part in (tender:FindFirstChild(kind, true) :: Instance):GetChildren() do
		if part:IsA("BasePart") then
			part.Transparency = if (part:GetAttribute("Load") :: number) <= left then 0 else 1
		end
	end
end

local function makePart(model: Model, size: Vector3, frame: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
	local part = Instance.new("Part")
	part.Name = "Piece"
	if shape then
		part.Shape = shape
	end
	part.Size = size
	part.CFrame = frame
	part.Color = color
	part.Material = material
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Parent = model
	return part
end

-- An armful of logs, or a bucket of coal, in front of the chest. The arms reach
-- for it by themselves.
local function createLoad(character: Model, humanoid: Humanoid, kind: string): Model?
	local torso = character:FindFirstChild("UpperTorso") :: BasePart?
	if not torso then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = "FuelLoad"
	local middle = torso.CFrame * CFrame.new(0, -0.35, -1.45)
	local center = makePart(model, Vector3.new(0.3, 0.3, 0.3), middle, Color3.new(), Enum.Material.SmoothPlastic)
	center.Transparency = 1
	local grips
	if kind == "Wood" then
		for i, place in { Vector3.new(0, -0.3, -0.35), Vector3.new(0, -0.3, 0.35), Vector3.new(0.1, 0.25, 0) } do
			local shade = 0.9 + i * 0.07
			makePart(model, Vector3.new(2.6, 0.7, 0.7), middle * CFrame.new(place), Color3.new(0.44 * shade, 0.29 * shade, 0.19 * shade), Enum.Material.Wood, Enum.PartType.Cylinder)
		end
		grips = { Left = CFrame.new(-0.85, -0.55, 0), Right = CFrame.new(0.85, -0.55, 0) }
	else
		local up = CFrame.Angles(0, 0, math.pi / 2)
		makePart(model, Vector3.new(1.2, 1.6, 1.6), middle * CFrame.new(0, -0.2, 0) * up, Color3.fromRGB(96, 98, 104), Enum.Material.Metal, Enum.PartType.Cylinder)
		makePart(model, Vector3.new(0.15, 1.75, 1.75), middle * CFrame.new(0, 0.35, 0) * up, Color3.fromRGB(62, 64, 70), Enum.Material.Metal, Enum.PartType.Cylinder)
		local random = Random.new(2)
		for i = 1, 6 do
			local angle = i / 6 * 2 * math.pi
			local size = random:NextNumber(0.5, 0.75)
			makePart(model, Vector3.new(size, size, size), middle * CFrame.new(math.cos(angle) * 0.4, 0.45, math.sin(angle) * 0.4) * CFrame.Angles(i, i * 2, 0), Color3.fromRGB(30, 30, 34), Enum.Material.Slate)
		end
		makePart(model, Vector3.new(0.7, 0.7, 0.7), middle * CFrame.new(0, 0.65, 0) * CFrame.Angles(0.5, 0.6, 0), Color3.fromRGB(38, 38, 42), Enum.Material.Slate)
		grips = { Left = CFrame.new(-0.85, -0.2, 0.1), Right = CFrame.new(0.85, -0.2, 0.1) }
	end
	for _, part in model:GetChildren() do
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = torso
		weld.Part1 = part :: BasePart
		weld.Parent = part
	end
	for side, grip in grips do
		local hand = character:FindFirstChild(side .. "Hand")
		local arm = character:FindFirstChild(side .. "UpperArm")
		if hand and arm then
			local target = Instance.new("Attachment")
			target.Name = side .. "Grip"
			target.CFrame = grip
			target.Parent = center
			local reach = Instance.new("IKControl")
			reach.Name = "Reach" .. side
			reach.Type = Enum.IKControlType.Position
			reach.ChainRoot = arm
			reach.EndEffector = hand
			reach.Target = target
			reach.SmoothTime = 0.08
			reach.Parent = humanoid
			model.Destroying:Once(function()
				reach:Destroy()
			end)
		end
	end
	model.PrimaryPart = center
	model.Parent = character
	return model
end

-- Ends the carrying. The weapon comes back into the hand.
local function drop(player: Player, putBack: boolean)
	local load = loads[player]
	if not load then
		return
	end
	loads[player] = nil
	for _, connection in load.connections do
		connection:Disconnect()
	end
	load.model:Destroy()
	if putBack then
		local kind = load.kind
		;(stock :: any)[kind] = math.min((stock :: any)[kind] + 1, Config.Loads)
		showStock(kind)
	end
	local character = getBody(player)
	if character then
		character:SetAttribute("Carrying", nil)
	end
	Hands.done(player, load.token)
end

local function take(player: Player, kind: any): (boolean, string?)
	local character, humanoid, body = getBody(player)
	if not character or not humanoid or not body or (kind ~= "Coal" and kind ~= "Wood") then
		return false, nil
	elseif not Story.hasReached("Repair") then
		return false, nil
	elseif loads[player] then
		return false, "I already carry something"
	elseif character:GetAttribute("Action") then
		return false, nil
	elseif not isNear(body, "Tender", kind .. "Place") then
		return false, "That's too far away"
	elseif stock[kind] <= 0 then
		return false, if kind == "Coal" then "There is no coal left" else "There is no wood left"
	elseif fuel > Config.FuelMax * 0.97 then
		return false, "The fire has enough fuel"
	end
	local token = Hands.free(player) -- takes a moment, so some things may be different now
	if not token then
		return false, nil
	end
	local model = if not loads[player] and stock[kind] > 0 then createLoad(character, humanoid, kind) else nil
	if not model then
		Hands.done(player, token)
		return false, nil
	end
	stock[kind] -= 1
	showStock(kind)
	local load: Load = {
		kind = kind,
		model = model,
		token = token,
		connections = {},
	}
	loads[player] = load
	character:SetAttribute("Carrying", kind)
	table.insert(load.connections, humanoid.Died:Connect(function()
		drop(player, true)
	end))
	-- Whoever takes a weapon or food needs both hands.
	table.insert(load.connections, character.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			task.defer(drop, player, true)
		end
	end))
	return true, nil
end

local function feed(player: Player): (boolean, string?)
	local _, _, body = getBody(player)
	local load = loads[player]
	if not body or not load then
		return false, "I need coal or wood first"
	elseif not isNear(body, "Engine", "FirePlace") then
		return false, "That's too far away"
	end
	local distance = if load.kind == "Coal" then Config.CoalDistance else Config.WoodDistance
	fuel = math.min(fuel + distance, Config.FuelMax)
	train:SetAttribute("Fuel", math.floor(fuel))
	train:SetAttribute("Fed", ((train:GetAttribute("Fed") or 0) :: number) + 1) -- opens the fire door
	drop(player, false)
	return true, nil
end

-- The box in the tender where the wood lies
local function getWoodBox(): BasePart?
	for _, part in (train:FindFirstChild("Tender") :: Model):GetDescendants() do
		if part:IsA("BasePart") and part:GetAttribute("Fuel") == "Wood" then
			return part
		end
	end
	return nil
end

local function getWood(player: Player): Tool?
	return Inventory.getSlot(player, "Top")[1]
end

-- Throws the wood on the backpack into the tender, one after the other. The movement
-- is in Client.WoodMotions.
local function storeAll(player: Player, character: Model): (boolean, string?)
	local token = Hands.free(player)
	if not token then
		return false, nil
	end
	local box = getWoodBox()
	Work.setTarget(character, box)
	task.wait(0.25) -- to turn around
	local count = 0
	while true do
		local _, _, body = getBody(player)
		local wood = getWood(player)
		if
			not wood
			or stock.Wood >= Config.Loads
			or not Hands.has(player, token)
			or character:GetAttribute("Action")
			or not body
			or not isNear(body, "Tender", "WoodPlace")
		then
			break
		end
		WoodMotion:FireAllClients(character, "Store", box)
		task.wait(STORE_TIME * 0.3)
		if not wood.Parent then
			break -- lost meanwhile
		end
		wood:Destroy()
		stock.Wood += 1
		count += 1
		task.wait(STORE_TIME * 0.6)
		showStock("Wood")
		task.wait(STORE_TIME * 0.1)
	end
	Work.setTarget(character, nil)
	Hands.done(player, token)
	if getWood(player) and stock.Wood >= Config.Loads then
		return count > 0, "The wood storage is full"
	end
	return count > 0, nil
end

local function store(player: Player): (boolean, string?)
	local character, _, body = getBody(player)
	if not character or not body or storing[player] or character:GetAttribute("Action") or not Story.hasReached("Repair") then
		return false, nil
	elseif loads[player] then
		return false, "My hands are full"
	elseif not isNear(body, "Tender", "WoodPlace") then
		return false, "That's too far away"
	elseif not getWood(player) then
		return false, "I have no wood. I can cut down a tree with the axe"
	elseif stock.Wood >= Config.Loads then
		return false, "The wood storage is full"
	end
	storing[player] = true
	local called, ok, reason = pcall(storeAll, player, character)
	storing[player] = nil
	if not called then
		warn(ok)
		return false, nil
	end
	return ok, reason
end

---------------------------------------------------------------- driving

local function setThrottle(player: Player, value: any): (boolean, string?)
	local _, _, body = getBody(player)
	if not body or typeof(value) ~= "number" or not table.find({ -1, 0, 1, 2 }, value) then
		return false, nil
	elseif not Story.hasReached("Ready") then
		return false, if Story.hasReached("Repair") then "The train isn't repaired yet" else nil
	elseif not isNear(body, "Engine", "DriverPlace") then
		return false, "Only the driver can do that"
	elseif value ~= 0 and fuel <= 0 then
		return false, "The fire is out. It needs coal or wood"
	end
	if value ~= 0 then
		for _, door in Train.getDoors() do
			if door:GetAttribute("Open") then
				if isInDoorway(door) then
					return false, "Something is in a doorway"
				end
				setOpen(door, false)
			end
		end
	end
	throttle = value
	train:SetAttribute("Throttle", value)
	return true, nil
end

-- The fastest it may go in a direction and still stop before the end.
local function getLimit(direction: number): number
	local x = root.Position.X
	local space = if direction > 0 then EAST - (x + FRONT) else (x + BACK) - WEST
	return math.sqrt(2 * Config.Brake * 0.8 * math.max(space, 0))
end

local function getWanted(): number
	if fuel <= 0 or throttle == 0 then
		return 0
	elseif throttle < 0 then
		return -math.min(Config.BackSpeed, getLimit(-1))
	end
	return math.min(if throttle == 1 then Config.SlowSpeed else Config.FullSpeed, getLimit(1))
end

-- Zombies on the track in front of a fast train.
local function hitZombies()
	if math.abs(speed) < Config.HitSpeed then
		return
	end
	local from = if speed > 0 then FRONT - 14 else BACK - 4
	local to = if speed > 0 then FRONT + 3 else BACK + 8
	for _, zombie in CollectionService:GetTagged("Zombie") do
		local part = zombie:FindFirstChild("HumanoidRootPart") :: BasePart?
		local humanoid = zombie:FindFirstChildOfClass("Humanoid")
		if part and humanoid and humanoid.Health > 0 then
			local at = part.Position - root.Position
			local isInWay = at.X > from and at.X < to and math.abs(at.Z) < 6.5 and at.Y < 4
			if isInWay and speed < 0 then
				isInWay = not Train.isAboard(Floors.getFeet(zombie :: Model) or part.Position)
			end
			-- Some run up the front and would ride along on the boiler.
			local isOnEngine = at.X > FRONT - 30 and at.X < FRONT + 3 and math.abs(at.Z) < 6.5 and at.Y >= 4
			if isInWay or isOnEngine then
				humanoid.Health = 0
			end
		end
	end
end

local parkedX: number? = nil -- where it stands, so that zombies can't push it away

local function move(deltaTime: number)
	local wanted = getWanted()
	local rate = Config.Acceleration
	if math.abs(wanted) < math.abs(speed) or wanted * speed < 0 then
		rate = if fuel <= 0 and throttle ~= 0 then Config.Coast else Config.Brake
	end
	if speed < wanted then
		speed = math.min(speed + rate * deltaTime, wanted)
	else
		speed = math.max(speed - rate * deltaTime, wanted)
	end
	if math.abs(speed) < 0.02 and math.abs(wanted) < 0.02 then
		speed = 0
	end
	local position = root.Position
	-- The rest keeps it exactly on the rails.
	parkedX = if speed == 0 then parkedX or position.X else nil
	local along = if parkedX then (parkedX - position.X) * 4 else speed
	drive.VectorVelocity = Vector3.new(along, (home.Y - position.Y) * 4, (home.Z - position.Z) * 4)
	if speed ~= 0 then
		fuel = math.max(fuel - math.abs(speed) * deltaTime, 0)
	end
end

-- The station has coal, but no wood.
local function fill()
	if stock.Coal < Config.Loads then
		stock.Coal = Config.Loads
		showStock("Coal")
	end
end

-- Back to the station at once, for when nobody is there to see it.
local function returnHome()
	speed, throttle = 0, 0
	parkedX = home.X
	drive.VectorVelocity = Vector3.zero
	for _, zombie in CollectionService:GetTagged("Zombie") do
		local feet = Floors.getFeet(zombie :: Model)
		if feet and Train.isAboard(feet) then
			zombie:Destroy()
		end
	end
	for _, door in Train.getDoors() do
		setOpen(door, false)
	end
	root.CFrame = CFrame.new(home)
	root.AssemblyLinearVelocity = Vector3.zero
	fuel = math.max(fuel, Config.StartFuel)
	fill()
	train:SetAttribute("Throttle", 0)
end

-- Also true for somebody who looks around in the area where the train waits.
local function isAnybodyNear(): boolean
	local here = Areas.get(root.Position)
	for _, player in Players:GetPlayers() do
		local _, _, body = getBody(player)
		if body then
			local x = body.Position.X - root.Position.X
			local away = math.max(x - FRONT, BACK - x, 0)
			if here ~= "City" and Areas.get(body.Position) == here then
				return true
			end
			if Vector2.new(away, body.Position.Z - root.Position.Z).Magnitude < Config.ReturnDistance then
				return true
			end
		end
	end
	return false
end

----------------------------------------------------------------

local actions: { [string]: (Player, ...any) -> (boolean, string?) } = {
	Throttle = setThrottle,
	Door = useDoor,
	Take = take,
	Feed = feed,
	Store = store,
	PutBack = function(player)
		drop(player, true)
		return true, nil
	end,
}
ReplicatedStorage.Remotes.TrainAction.OnServerInvoke = function(player: Player, name: any, ...: any)
	local action = if typeof(name) == "string" then actions[name] else nil
	if not action then
		return false, nil
	end
	return action(player, ...)
end
Players.PlayerRemoving:Connect(function(player)
	drop(player, true)
end)
script.Parent.OpenTrainDoor.Event:Connect(function(door: BasePart, body: BasePart)
	if speed == 0 and not door:GetAttribute("Open") then
		passing[door] = {
			getRoot = function()
				return if body.Parent then body else nil
			end,
			since = os.clock(),
		}
		setOpen(door, true)
	end
end)

root:SetNetworkOwner(nil) -- the server drives it, whoever is on board
for _, door in Train.getDoors() do
	setOpen(door, false)
end
showStock("Coal")
showStock("Wood")
setStepsOut(true)
train:SetAttribute("FuelMax", Config.FuelMax)
train:SetAttribute("Fuel", fuel)
train:SetAttribute("Throttle", 0)
train:SetAttribute("Speed", 0)
train:SetAttribute("Travelled", 0)

RunService.PreSimulation:Connect(move)

local aloneSince: number? = nil
while true do
	task.wait(STEP)
	hitZombies()
	closeBehind()
	setStepsOut(speed == 0)
	if fuel <= 0 and speed == 0 and throttle ~= 0 then
		throttle = 0
		train:SetAttribute("Throttle", 0)
	end
	local travelled = root.Position.X - home.X
	-- Never 0 while it still rolls, because 0 means that the doors may open.
	local shown = math.round(speed * 10) / 10
	train:SetAttribute("Speed", if speed ~= 0 and shown == 0 then math.sign(speed) * 0.1 else shown)
	train:SetAttribute("Fuel", math.floor(fuel))
	train:SetAttribute("Travelled", math.round(travelled))
	if smoke then
		smoke.Rate = if fuel <= 0 or not Story.hasReached("Ready") then 0 elseif speed ~= 0 then 8 + math.abs(speed) * 0.4 else 3
	end
	if speed == 0 and math.abs(travelled) < STATION then
		fill()
	end
	if math.abs(travelled) > STATION and not isAnybodyNear() then
		aloneSince = aloneSince or os.clock()
		if os.clock() - (aloneSince :: number) > Config.ReturnTime then
			aloneSince = nil
			returnHome()
		end
	else
		aloneSince = nil
	end
end
