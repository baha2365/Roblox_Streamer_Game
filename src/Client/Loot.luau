--!strict
-- Things that lie around and can be taken. They have a white outline. Whoever comes
-- close to one sees its picture on the screen; a click on the picture, or on the thing
-- itself, and the character puts it in its backpack. Several clicks are done one after
-- the other.
--
-- What lies in a building is only visible on the floor this player is on, like the
-- furniture there (see FloorView). What happens is decided in Server.LootService, the
-- movement is in LootMotions, the numbers are in GameConfig.Loot and the looks in
-- StarterGui.LootHud.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BackAway = require(script.Parent.BackAway)
local ClickToMove = require(script.Parent.ClickToMove)
local FloorView = require(script.Parent.FloorView)
local ItemIcon = require(script.Parent.ItemIcon)
local Toast = require(script.Parent.Toast)
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Floors = require(Shared:WaitForChild("Floors"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Work = require(Shared:WaitForChild("Work"))
local Config = GameConfig.Loot

local TAG = "Loot"
local NEAR = 3.9 -- studs from which a character takes something without walking
local OUTLINES = 24 -- at the same time; Roblox draws only so many
local LOOK_TIME = 0.12 -- seconds between looking for what is near
local CLICK_SIZE = 0.75 -- studs around a thing where a click means it
-- Seconds an empty place between the pictures stays, so that the others don't move away
-- under the mouse while several things are taken
local EMPTY_TIME = 1.6
local WAITING = 0.45 -- how transparent the picture of something is that is taken next
local CALM_TIME = 1 -- seconds without zombies before it goes on
local LONGEST_BREAK = 30
local GAP = 12 -- pixels to what is below the pictures
local SMALL_SCREEN, SMALL_SCALE = 500, 0.72 -- pixels high, for phones

local player = Players.LocalPlayer

type Thing = { model: Model, parts: { BasePart }, isShown: boolean?, building: Model? }
local things: { [Model]: Thing } = {}
local queue: { Model } = {} -- what the player clicked, the first one is being taken
local isWorking = false
local outlines: { Highlight } = {}
type Card = { button: TextButton, model: Model?, emptySince: number }
local cards: { Card } = {}
local lookedAt = 0

local Loot = {}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

---------------------------------------------------------------- seeing them

local function setShown(thing: Thing, isShown: boolean)
	if thing.isShown == isShown then
		return
	end
	thing.isShown = isShown
	for _, part in thing.parts do
		part.LocalTransparencyModifier = if isShown then 0 else 1
	end
end

local function add(instance: Instance)
	if not instance:IsA("Model") or not instance:IsDescendantOf(workspace) or things[instance] then
		return
	end
	local parts = {}
	for _, part in instance:GetDescendants() do
		if part:IsA("BasePart") then
			table.insert(parts, part)
		end
	end
	local thing: Thing = { model = instance, parts = parts, isShown = nil, building = nil }
	things[instance] = thing
	if instance:GetAttribute("Building") then
		setShown(thing, false) -- until the player is there
	end
end

local function getBuilding(thing: Thing, name: string): Model?
	if not thing.building or not thing.building.Parent then
		thing.building = nil
		for _, building in Floors.getBuildings() do
			if building.Name == name and building:IsDescendantOf(workspace) then
				thing.building = building
			end
		end
	end
	return thing.building
end

-- Only what is on the floor that this player sees
local function isVisible(thing: Thing): boolean
	local name = thing.model:GetAttribute("Building") :: string?
	if not name then
		return true
	end
	local building = getBuilding(thing, name)
	return building ~= nil and FloorView.isShown(building, thing.model:GetAttribute("Floor") :: number)
end

-- True if no wall is in between.
local function isInRoom(feet: Vector3, position: Vector3): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local walls = Floors.getSolids()
	local house = Floors.getHouseWalls()
	if house then
		table.insert(walls, house)
	end
	params.FilterDescendantsInstances = walls
	local eye = feet + Vector3.new(0, 4.4, 0)
	return workspace:Raycast(eye, position + Vector3.new(0, 0.2, 0) - eye, params) == nil
end

---------------------------------------------------------------- taking them

-- True if the character can take it from where it stands.
local function isInReach(feet: Vector3, model: Model): boolean
	local position = model:GetPivot().Position
	if flat(position - feet).Magnitude > NEAR then
		return false
	end
	local params = RaycastParams.new()
	local ignored: { Instance } = { player.Character :: Instance, workspace:FindFirstChild("Zombies") :: any }
	params.FilterDescendantsInstances = ignored
	local eye = feet + Vector3.new(0, 4.4, 0)
	return workspace:Raycast(eye, position + Vector3.new(0, 0.3, 0) - eye, params) == nil
end

-- Walks to the thing. Returns false if there is no way, or nil if the player wants
-- something else.
local function goTo(model: Model): boolean?
	local feet = ClickToMove.getFeet()
	if not feet then
		return nil
	elseif isInReach(feet, model) then
		ClickToMove.stop()
		return true
	end
	local arrived = false
	local stand = model:GetAttribute("Stand") :: Vector3
	if not ClickToMove.walkToFirst({ stand + Vector3.new(0, 0.2, 0) }, function()
		arrived = true
	end) then
		return false
	end
	local idleSince = os.clock()
	while not arrived do
		if ClickToMove.getWalk() or ClickToMove.isSearching() then
			idleSince = os.clock()
		elseif os.clock() - idleSince > 0.4 then
			return nil
		end
		task.wait()
	end
	return true
end

-- After an interruption by zombies. Returns whether it should go on.
local function waitForCalm(orders: number): boolean
	local start, calmSince = os.clock(), os.clock()
	while os.clock() - calmSince < CALM_TIME do
		task.wait(0.1)
		local character = player.Character
		if ClickToMove.getOrders() ~= orders or os.clock() - start > LONGEST_BREAK or #queue == 0 then
			return false
		elseif not character or not ClickToMove.getFeet() or not ClickToMove.isEnabled() then
			return false
		elseif Work.getEnemy(character) ~= nil or BackAway.getThreat() ~= nil then
			calmSince = os.clock()
		end
	end
	return true
end

-- Returns false if the player wants something else now.
local function take(model: Model): boolean
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("TakeLoot") :: RemoteFunction
	while model.Parent do
		local isThere = goTo(model)
		if isThere == nil then
			return false
		elseif not isThere then
			Toast.show("I can't get to that")
			return true
		end
		local orders = ClickToMove.getOrders()
		local called, result, hint = pcall(remote.InvokeServer, remote, model)
		if not called then
			warn(result)
			return false
		elseif hint then
			Toast.show(hint)
		end
		if result == "Stopped" then
			if not waitForCalm(orders) then
				return false
			end
		else
			return ClickToMove.getOrders() == orders
		end
	end
	return true
end

local function work()
	if isWorking then
		return
	end
	isWorking = true
	while queue[1] do
		local model = queue[1]
		local ok, goesOn = pcall(take, model)
		if not ok then
			warn(goesOn)
		end
		if not ok or not goesOn then
			-- Something clicked after that is still wanted.
			local at = table.find(queue, model)
			if at then
				table.clear(queue)
			end
		elseif queue[1] == model then
			table.remove(queue, 1)
		end
	end
	isWorking = false
end

local function want(model: Model)
	if not ClickToMove.isEnabled() or table.find(queue, model) then
		return
	end
	table.insert(queue, model)
	task.spawn(work)
end

-- The thing that is on the line from the camera to the click
local function onClick(hit: RaycastResult): boolean
	local character = player.Character
	if not character or character:GetAttribute("Action") then
		return false -- it gets up first
	end
	local eye = workspace.CurrentCamera.CFrame.Position
	local line = hit.Position - eye
	local best, bestDistance = nil :: Model?, CLICK_SIZE
	for model, thing in things do
		if thing.isShown then
			local position = model:GetPivot().Position
			local share = math.clamp((position - eye):Dot(line) / line:Dot(line), 0, 1)
			local distance = (eye + line * share - position).Magnitude
			if distance < bestDistance then
				best, bestDistance = model, distance
			end
		end
	end
	if best then
		want(best)
		return true
	end
	table.clear(queue) -- the player wants something else now
	return false
end

---------------------------------------------------------------- the pictures

local function setCard(card: Card, model: Model?)
	if card.model == model then
		return
	end
	card.model = model
	local button = card.button :: any
	button.Edge.Enabled = model ~= nil
	if not model then
		card.emptySince = os.clock()
		ItemIcon.clear(button.Icon)
		button.Label.Text = ""
		button.Count.Visible = false
		return
	end
	button.Visible = true
	local item = GameConfig.Backpack.Items[model.Name]
	button.Label.Text = if item then item.Label else model.Name
	local count = model:GetAttribute("Count") :: number?
	button.Count.Visible = count ~= nil
	button.Count.Text = tostring(count or "")
	ItemIcon.draw(button.Icon, model :: any)
end

local function look()
	local feet = ClickToMove.getFeet()
	local seen: { { model: Model, distance: number } } = {}
	local near: { { model: Model, distance: number } } = {}
	for model, thing in things do
		local shown = isVisible(thing)
		setShown(thing, shown)
		if shown and feet then
			local position = model:GetPivot().Position
			local distance = (position - feet).Magnitude
			if distance < Config.OutlineDistance then
				table.insert(seen, { model = model, distance = distance })
			end
			if
				distance < Config.PictureDistance + 3
				and flat(position - feet).Magnitude < Config.PictureDistance
				and isInRoom(feet, position)
			then
				table.insert(near, { model = model, distance = distance })
			end
		end
	end
	local function isNearer(a: any, b: any): boolean
		return a.distance < b.distance
	end
	table.sort(seen, isNearer)
	table.sort(near, isNearer)
	for i, outline in outlines do
		local entry = seen[i]
		outline.Adornee = if entry then entry.model else nil
		outline.Enabled = entry ~= nil
	end

	-- A picture keeps its place while its thing is near.
	local character = player.Character
	local canTake = ClickToMove.isEnabled() and character ~= nil and not character:GetAttribute("Action")
	local wanted: { Model } = {}
	for i = 1, if canTake then math.min(#near, #cards) else 0 do
		table.insert(wanted, near[i].model)
	end
	for _, card in cards do
		local at = card.model and table.find(wanted, card.model)
		if at then
			table.remove(wanted, at)
		else
			setCard(card, nil)
		end
	end
	-- First into the gaps
	for _, isGap in { true, false } do
		for _, card in cards do
			if not card.model and wanted[1] and card.button.Visible == isGap then
				setCard(card, table.remove(wanted, 1))
			end
		end
	end
	local lastChange = 0
	for _, card in cards do
		if not card.model then
			lastChange = math.max(lastChange, card.emptySince)
		end
	end
	local closesGaps = #queue == 0 and os.clock() - lastChange > EMPTY_TIME
	for _, card in cards do
		if not card.model then
			card.button.BackgroundTransparency = 1
			if closesGaps or #near == 0 then
				card.button.Visible = false
			end
			continue
		end
		local isWaiting = card.model ~= nil and table.find(queue, card.model) ~= nil
		card.button.BackgroundTransparency = if isWaiting then WAITING else 0.08
		local icon = card.button:FindFirstChild("Icon") :: ViewportFrame
		icon.ImageTransparency = if isWaiting then WAITING else 0
	end
end

function Loot.start()
	for _ = 1, OUTLINES do
		local outline = Instance.new("Highlight")
		outline.Name = "LootOutline"
		outline.FillTransparency = 1
		outline.OutlineColor = Color3.new(1, 1, 1)
		outline.OutlineTransparency = 0
		outline.DepthMode = Enum.HighlightDepthMode.Occluded -- not through walls and shelves
		outline.Enabled = false
		outline.Parent = script
		table.insert(outlines, outline)
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local gui = playerGui:WaitForChild("LootHud") :: any
	local row, template = gui:WaitForChild("Row"), gui:WaitForChild("Card")
	for i = 1, Config.Pictures do
		local button = template:Clone()
		button.Name = `Card{i}`
		button.LayoutOrder = i
		button.Parent = row
		local card: Card = { button = button, model = nil, emptySince = 0 }
		button.Activated:Connect(function()
			if card.model then
				want(card.model)
			end
		end)
		table.insert(cards, card)
	end

	-- Above the Backpack button, and above the buttons of the flashlight if they are there
	local openButton = playerGui:WaitForChild("BackpackHud"):WaitForChild("OpenButton") :: GuiObject
	local panels = playerGui:WaitForChild("FlashlightHud"):WaitForChild("Panels") :: GuiObject
	local function place()
		local top = openButton.AbsolutePosition.Y
		for _, panel in panels:GetChildren() do
			if panel:IsA("GuiObject") and panel.Visible then
				top = math.min(top, panel.AbsolutePosition.Y)
			end
		end
		row.Position = UDim2.new(0.5, 0, 0, top - gui.AbsolutePosition.Y - GAP)
		row.UIScale.Scale = if gui.AbsoluteSize.Y < SMALL_SCREEN then SMALL_SCALE else 1
		row.Visible = openButton.Visible
	end

	CollectionService:GetInstanceAddedSignal(TAG):Connect(add)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(model)
		things[model :: Model] = nil
	end)
	for _, model in CollectionService:GetTagged(TAG) do
		add(model)
	end

	ClickToMove.addClickHandler(onClick)
	player.CharacterAdded:Connect(function()
		table.clear(queue)
	end)
	RunService.Heartbeat:Connect(function()
		if os.clock() - lookedAt > LOOK_TIME then
			lookedAt = os.clock()
			look()
			place()
		end
	end)
end

return Loot
