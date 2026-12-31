--!strict
-- Hides things in the whole map and lets players take them. The numbers are in
-- GameConfig.Loot, the possible places in ServerStorage.LootSpots (found by
-- ServerStorage.LootSpotBuilder). Which places are used is different in every game.
-- Every morning, what was taken is replaced somewhere else.
--
-- Something that can be taken is a model in Workspace.Loot with the tag "Loot". It has
-- the name of its Tool and these attributes:
--   Building, Floor: where it is, so that clients only show it to those inside
--   Stand: where to stand to take it   Count: how many bullets
-- The Tool itself waits here until somebody takes it.
--
-- Clients ask through Remotes.TakeLoot, which answers when the character is done:
--   "Done", and a hint if something is left; "Stopped" if it was moved away, so it may
--   try again; or "No" and why, if that is worth telling
-- Remotes.LootMotion tells all clients to show it (see Client.LootMotions).
--
-- What a character had when it died lies around that place for a while.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local DayCycle = require(ReplicatedStorage.Shared.DayCycle)
local Floors = require(ReplicatedStorage.Shared.Floors)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Inventory = require(ReplicatedStorage.Shared.Inventory)
local ToolShape = require(ReplicatedStorage.Shared.ToolShape)
local Work = require(ReplicatedStorage.Shared.Work)
local Hands = require(script.Parent.Hands)
local Storage = require(script.Parent.Storage)
local Config = GameConfig.Loot
local LootMotion = ReplicatedStorage.Remotes.LootMotion

local AREAS = { "City", "Way", "Rural" }
local REACH = 6 -- studs along the ground
local MOVED = 1.5 -- studs after which the character has left its place
local GRAB = 0.4 -- share of the time after which the thing is in the hand
local KEEP_FREE = 0.7 -- seconds before the weapon comes back, if nothing else is taken
local FULL = 100 -- a new battery
local LONG = 2 -- studs; longer things need a place with more space, and lie flat

type Loot = { tool: Tool, spot: Instance?, area: string? }
local loot: { [Model]: Loot } = {}
local usedSpots: { [Instance]: boolean } = {}
local takers: { [Model]: Player } = {}
local busy: { [Player]: boolean } = {}
type Free = { token: Hands.Token, usedAt: number }
local free: { [Player]: Free } = {}

local random = Random.new()

local folder = Instance.new("Folder")
folder.Name = "Loot"
folder.Parent = workspace

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getBody(player: Player): (Model?, BasePart?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 or not character:IsDescendantOf(workspace) then
		return nil, nil
	end
	return character, humanoid.RootPart
end

---------------------------------------------------------------- the things

local function getTemplate(name: string): Tool?
	return (ServerStorage.Weapons:FindFirstChild(name) or ServerStorage.Items:FindFirstChild(name)) :: Tool?
end

local function createTool(name: string): Tool?
	local template = getTemplate(name)
	if not template then
		warn(`There is nothing named {name} in ServerStorage.Weapons or Items`)
		return nil
	end
	local tool = template:Clone()
	local weapon, item = GameConfig.Weapons[name], GameConfig.Items[name]
	local bullets = Config.Items[name].Bullets
	if weapon then
		tool:SetAttribute("Loaded", weapon.Magazine)
	elseif item then
		tool:SetAttribute("Left", item.Amount)
	elseif bullets then
		tool:SetAttribute("Count", random:NextInteger(bullets[1], bullets[2]))
	else
		tool:SetAttribute("Charge", FULL)
	end
	ToolShape.remember(tool)
	return tool
end

-- The size of what is seen of a Tool, and its middle, as it would stand upright
local function measure(model: Model): (Vector3, Vector3)
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") then
			local frame, half = part.CFrame, part.Size / 2
			local reach = frame.XVector:Abs() * half.X + frame.YVector:Abs() * half.Y + frame.ZVector:Abs() * half.Z
			low = low:Min(frame.Position - reach)
			high = high:Max(frame.Position + reach)
		end
	end
	return high - low, (low + high) / 2
end

-- What a Tool looks like, without anything that works. Its bottom is on the place.
local function createModel(tool: Tool, place: CFrame): Model
	local model = Instance.new("Model")
	model.Name = tool.Name
	local can = tool:FindFirstChild("Can") :: BasePart? -- its spoon stays out of sight, as in Client.ItemIcon
	local origin = if can then ToolShape.getOffset(tool, can) else CFrame.identity
	for _, part in tool:GetDescendants() do
		if not part:IsA("BasePart") or part.Transparency >= 1 then
			continue
		elseif can and (part.Name == "Handle" or part.Name == "SpoonBowl" or part.Name == "Bite") then
			continue
		end
		local clone = part:Clone()
		for _, child in clone:GetDescendants() do
			if child:IsA("JointInstance") or child:IsA("Constraint") or child:IsA("WeldConstraint") or child:IsA("BasePart") then
				child:Destroy()
			end
		end
		clone.CFrame = origin:ToObjectSpace(ToolShape.getOffset(tool, part))
		clone.Anchored = true
		clone.CanCollide = false
		clone.CanQuery = false
		clone.CanTouch = false
		clone.CastShadow = false
		clone.Parent = model
	end

	local size, middle = measure(model)
	local turn = CFrame.identity
	if GameConfig.Weapons[tool.Name] or math.max(size.X, size.Y, size.Z) > LONG then
		-- Lies on its flat side, the long way along Z
		if size.X <= size.Z then
			turn = CFrame.Angles(0, 0, math.pi / 2)
		else
			turn = CFrame.Angles(math.pi / 2, 0, 0)
		end
		local lying = (turn * size):Abs()
		if lying.X > lying.Z then
			turn = CFrame.Angles(0, math.pi / 2, 0) * turn
		end
	end
	local height = (turn * size):Abs().Y
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") then
			part.CFrame = place * CFrame.new(0, height / 2 + 0.01, 0) * turn * CFrame.new(-middle) * part.CFrame
		end
	end
	model.WorldPivot = place * CFrame.new(0, height / 2, 0)
	return model
end

local function addLoot(tool: Tool, place: CFrame, stand: Vector3, spot: Instance?, area: string?): Model
	tool.Parent = nil
	local model = createModel(tool, place)
	local here = Floors.locate(stand)
	if here.building then
		model:SetAttribute("Building", here.building.Name)
		model:SetAttribute("Floor", here.floor)
	end
	model:SetAttribute("Stand", stand)
	model:SetAttribute("Count", tool:GetAttribute("Count"))
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:AddTag("Loot")
	loot[model] = { tool = tool, spot = spot, area = area }
	if spot then
		usedSpots[spot] = true
	end
	model.Parent = folder
	return model
end

local function forget(model: Model)
	local entry = loot[model]
	if entry and entry.spot then
		usedSpots[entry.spot] = nil
	end
	loot[model] = nil
	model:Destroy()
end

---------------------------------------------------------------- hiding them

local function isFar(position: Vector3): boolean
	for _, player in Players:GetPlayers() do
		local _, root = getBody(player)
		if root and (root.Position - position).Magnitude < Config.RestockDistance then
			return false
		end
	end
	return true
end

-- Bigger than most tables have room for
local function isLong(name: string): boolean
	local template = getTemplate(name)
	return template ~= nil and GameConfig.Weapons[name] ~= nil and name ~= "Pistol"
end

local function chooseSpot(name: string, area: string, always: string?): BasePart?
	local line = Config.Items[name]
	local needsLong = isLong(name)
	-- How many of these a building already has, and how much there is on each floor: they
	-- shouldn't all be together.
	local there: { [string]: number } = {}
	for _, entry in loot do
		local building = entry.spot and entry.spot:GetAttribute("Building") :: string?
		if entry.spot and building then
			local floor = building .. tostring(entry.spot:GetAttribute("Floor"))
			there[floor] = (there[floor] or 0) + 0.5
			if entry.tool.Name == name then
				there[building] = (there[building] or 0) + 1
			end
		end
	end

	local kinds: { [string]: { { spot: BasePart, weight: number } } } = {}
	for _, spot in ServerStorage.LootSpots[area]:GetChildren() do
		local kind = spot:GetAttribute("Kind") :: string
		local building = spot:GetAttribute("Building") :: string?
		if
			not usedSpots[spot]
			and (if always then building == always else line.Kinds[kind])
			and (not needsLong or spot:GetAttribute("Long"))
			and isFar(spot.Position)
		then
			kinds[kind] = kinds[kind] or {}
			local crowd = 0
			if building then
				crowd = (there[building] or 0) + (there[building .. tostring(spot:GetAttribute("Floor"))] or 0)
			end
			table.insert(kinds[kind], { spot = spot, weight = 1 / (1 + crowd) })
		end
	end

	local function pick<T>(choices: { { value: T, weight: number } }): T?
		local total = 0
		for _, choice in choices do
			total += choice.weight
		end
		local at = random:NextNumber(0, total)
		for _, choice in choices do
			at -= choice.weight
			if at <= 0 then
				return choice.value
			end
		end
		return nil
	end
	local ofKind = {}
	for kind in kinds do
		table.insert(ofKind, { value = kind, weight = line.Kinds[kind] or 1 })
	end
	local kind = pick(ofKind)
	if not kind then
		return nil
	end
	local spots = {}
	for _, choice in kinds[kind] do
		table.insert(spots, { value = choice.spot, weight = choice.weight })
	end
	return pick(spots)
end

local function hide(name: string, area: string, always: string?): boolean
	local spot = chooseSpot(name, area, always)
	local tool = if spot then createTool(name) else nil
	if not spot or not tool then
		return false
	end
	local place = spot.CFrame * CFrame.new(0, -spot.Size.Y / 2, 0)
	if GameConfig.Weapons[name] then
		place *= CFrame.Angles(0, (if random:NextInteger(0, 1) == 0 then 0 else math.pi) + random:NextNumber(-0.12, 0.12), 0)
	else
		place *= CFrame.Angles(0, random:NextNumber(-math.pi, math.pi), 0)
	end
	addLoot(tool, place, spot:GetAttribute("Stand") :: Vector3, spot, area)
	return true
end

-- Adds what is missing. What nobody has taken stays where it is.
local function stock()
	local more = 1 + math.max(0, #Players:GetPlayers() - 1) * Config.PerPlayer
	local counts: { [string]: number } = {}
	local atHome: { [string]: boolean } = {} -- those with an Always place that are there
	for _, entry in loot do
		if entry.spot and entry.area then
			local name = entry.tool.Name
			local key = name .. entry.area
			counts[key] = (counts[key] or 0) + 1
			if entry.spot:GetAttribute("Building") == Config.Items[name].Always then
				atHome[name] = true
			end
		end
	end
	-- Long things first, because they have fewer places.
	local names = {}
	for name in Config.Items do
		table.insert(names, name)
	end
	table.sort(names, function(a, b)
		if isLong(a) ~= isLong(b) then
			return isLong(a)
		end
		return a < b
	end)
	for _, area in AREAS do
		for _, name in names do
			local line = Config.Items[name]
			local missing = math.floor((line :: any)[area] * more + 0.5) - (counts[name .. area] or 0)
			if area == "City" and line.Always and not atHome[name] and missing > 0 and hide(name, area, line.Always) then
				missing -= 1
			end
			for _ = 1, missing do
				if not hide(name, area) then
					break -- no free place
				end
			end
		end
		task.wait()
	end
end

---------------------------------------------------------------- taking them

local function hasRoom(player: Player, tool: Tool): boolean
	local item = GameConfig.Backpack.Items[tool.Name]
	for _, slot in Inventory.SLOTS do
		if Inventory.getRoom(player, slot, tool.Name) > 0 then
			return true
		end
	end
	return Inventory.findFree(player, tool.Name, item.Place) ~= nil
end

-- The weapon comes back, but not between two things that are taken one after another.
local function freeLater(player: Player, token: Hands.Token)
	local entry: Free = { token = token, usedAt = os.clock() }
	free[player] = entry
	task.delay(KEEP_FREE, function()
		if free[player] == entry then
			free[player] = nil
			Hands.done(player, token)
		end
	end)
end

local function take(player: Player, model: any): (string, string?)
	local character, root = getBody(player)
	local entry = if typeof(model) == "Instance" then loot[model :: any] else nil
	if not character or not root or not entry then
		return "No", nil
	elseif character:GetAttribute("Action") then
		return "No", "Get up first"
	elseif character:GetAttribute("Carrying") then
		return "No", "My hands are full"
	elseif takers[model] then
		return "No", "Somebody is taking that already"
	end
	local position = model:GetPivot().Position
	local start = root.Position
	local feet = Floors.getFeet(character) or start
	if
		flat(position - start).Magnitude > REACH
		or math.abs(position.Y - start.Y) > 7
		or not Floors.isSameFloor(Floors.locate(feet), Floors.locate(model:GetAttribute("Stand")))
	then
		return "No", "That is too far away"
	elseif not hasRoom(player, entry.tool) then
		return "No", if entry.tool.Name == "Wood" then "There is no room for more wood" else "There is no room for that in my backpack"
	end

	local function isStill(): boolean
		local now, body = getBody(player)
		return now == character
			and body ~= nil
			and flat(body.Position - start).Magnitude < MOVED
			and not character:GetAttribute("Action")
	end

	takers[model] = player
	Work.setTarget(character, model)
	local before = free[player]
	free[player] = nil
	local token = if before and Hands.has(player, before.token) then before.token else Hands.free(player)
	if not token then
		return "No", nil
	end

	-- Waits, and says whether the character still does this.
	local function waitUntil(finish: number): boolean
		while os.clock() < finish do
			task.wait()
			if not isStill() or not Hands.has(player, token) then
				return false
			end
		end
		return true
	end

	local began = os.clock()
	LootMotion:FireAllClients(character, "Take", model, position)
	if not waitUntil(began + Config.TakeTime * GRAB) or loot[model] ~= entry then
		LootMotion:FireAllClients(character, "Stop")
		local isOver = not Hands.has(player, token)
		freeLater(player, token)
		return if isOver or loot[model] ~= entry then "No" else "Stopped", nil
	end

	-- From here on it is in the hand, and goes into the backpack whatever happens.
	local place, stand = model:GetPivot(), model:GetAttribute("Stand") :: Vector3
	local tool = entry.tool
	forget(model)
	while os.clock() < began + Config.TakeTime do
		task.wait()
	end
	local hint = nil
	if player.Parent and getBody(player) == character and Storage.give(player, tool) then
		-- in the backpack
	else
		-- The bullets that didn't fit, or all of it if the character is dead
		local ground = CFrame.new(place.X, place.Y - 0.1, place.Z)
		local left = addLoot(tool, ground, stand)
		task.delay(Config.DropTime, forget, left)
		hint = "There is no room for all of them in my backpack"
	end
	freeLater(player, token)
	return "Done", hint
end

-- A character that has just arrived still moves a little here.
local function waitForStop(player: Player)
	local _, root = getBody(player)
	local deadline = os.clock() + 0.6
	local last = Vector3.zero
	while root and (root.Position - last).Magnitude > 0.08 and os.clock() < deadline do
		last = root.Position
		task.wait(0.08)
	end
end

ReplicatedStorage.Remotes.TakeLoot.OnServerInvoke = function(player: Player, model: any): (string, string?)
	if busy[player] then
		return "No", nil
	end
	busy[player] = true
	local character = player.Character
	waitForStop(player)
	local called, result, info = pcall(take, player, model)
	busy[player] = nil
	for taken, taker in takers do
		if taker == player then
			takers[taken] = nil
		end
	end
	if character then
		Work.setTarget(character, nil)
	end
	if not called then
		warn(result)
		return "No", nil
	end
	return result, info
end

---------------------------------------------------------------- after dying

-- Free ground around a place, for this many things
local function findPlaces(middle: Vector3, count: number): { CFrame }
	local params = RaycastParams.new()
	local ignored: { Instance } = { workspace.Zombies, folder }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignored, player.Character)
		end
	end
	params.FilterDescendantsInstances = ignored
	params.RespectCanCollide = true
	local places = {}
	for i = 1, count do
		local angle = i * 2.4 -- like the seeds of a sunflower
		local offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * (1 + 0.75 * math.sqrt(i))
		local from = middle + Vector3.new(0, 1.5, 0)
		local wall = workspace:Raycast(from, offset + offset.Unit * 0.6, params)
		if wall then
			offset = offset.Unit * math.max(0, wall.Distance - 0.7)
		end
		local ground = workspace:Raycast(from + offset, Vector3.new(0, -6, 0), params)
		local at = if ground then ground.Position else middle + offset
		table.insert(places, CFrame.new(at) * CFrame.Angles(0, random:NextNumber(-math.pi, math.pi), 0))
	end
	return places
end

local function dropAll(player: Player, character: Model)
	local feet = Floors.getFeet(character)
	local starting: { [string]: boolean } = {}
	for _, name in GameConfig.StartingWeapons do
		starting[name] = true -- the next character gets a new one
	end
	local tools = {}
	for _, tool in Inventory.getTools(player) do
		if not starting[tool.Name] then
			table.insert(tools, tool)
		end
	end
	if not feet or #tools == 0 then
		return
	end
	-- The train may drive away, so its dead lose their things next to the track.
	local building = Floors.locate(feet).building
	if Floors.isWagon(building) then
		feet = (building :: Model):GetPivot() * Vector3.new(0, 0, 13)
		local ground = workspace:Raycast(feet :: Vector3, Vector3.new(0, -20, 0))
		feet = if ground then ground.Position else feet
	end
	local places = findPlaces(feet :: Vector3, #tools)
	for i, tool in tools do
		ToolShape.remember(tool)
		tool:SetAttribute("Slot", nil)
		tool:SetAttribute("Upright", nil)
		local model = addLoot(tool, places[i], feet :: Vector3)
		task.delay(Config.DropTime, forget, model)
	end
end

local function onCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	humanoid.Died:Once(function()
		dropAll(player, character)
	end)
end

local function onPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	if player.Character then
		onCharacter(player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
Players.PlayerRemoving:Connect(function(player)
	free[player] = nil
end)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end

stock()
local wasNight = DayCycle.isNight()
while true do
	task.wait(2)
	local isNight = DayCycle.isNight()
	if wasNight and not isNight then
		stock()
	end
	wasNight = isNight
end
