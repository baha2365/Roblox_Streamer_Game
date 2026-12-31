--!strict
-- What the player does with the train: the panel for driving at the right of the
-- screen, and round buttons on the doors, the coal, the wood and the fire. The
-- character always walks there first. One press on coal or wood is the whole
-- job: take it, carry it to the engine and throw it into the fire. With wood on the
-- backpack there is also a button that stores all of it in the tender.
-- A walk that leads through a closed door opens it, and it closes behind.
-- Until the mechanic is found, the train is only a shelter: just the doors have
-- buttons. While he repairs it, fuel can be loaded, and the panel shows the repair.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Config = GameConfig.Train
local RepairTime = GameConfig.Story.RepairTime
local Train = require(Shared:WaitForChild("Train"))
local Inventory = require(Shared:WaitForChild("Inventory"))
local Story = require(Shared:WaitForChild("Story"))
local Work = require(Shared:WaitForChild("Work"))
local ClickToMove = require(script.Parent.ClickToMove)
local RoundButtons = require(script.Parent.RoundButtons)
local Toast = require(script.Parent.Toast)
local TrainRide = require(script.Parent.TrainRide)
local TrainAction = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("TrainAction") :: RemoteFunction

local shape, outline, roundButton = RoundButtons.shape, RoundButtons.outline, RoundButtons.create
local countLabel, placeButton = RoundButtons.countLabel, RoundButtons.place
local COLOR = RoundButtons.COLOR
local rgb = Color3.fromRGB
local WHITE = Color3.new(1, 1, 1)
local CURRENT_COLOR = rgb(62, 142, 92)
local STOP_COLOR = rgb(166, 58, 50)
local FUEL_COLOR, LOW_COLOR = rgb(222, 146, 56), rgb(208, 66, 54)
local COAL_COLOR = rgb(20, 20, 24)

local SMALL_SCREEN = 500 -- pixels high; phones are lower than this
local DOOR_SEE = 11 -- studs from which a door shows its button
local FUEL_SEE = 24
local DOOR_AHEAD = 4 -- studs before a door where the character stops to open it
local NEAR_DOOR, NEAR_DRIVER = 5, 5

local THROTTLES = {
	{ value = 2, text = "Full speed" },
	{ value = 1, text = "Slow" },
	{ value = 0, text = "Stop" },
	{ value = -1, text = "Back" },
}

local player = Players.LocalPlayer

local TrainControls = {}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function ask(...: any): (boolean, string?)
	local called, ok, reason = pcall(TrainAction.InvokeServer, TrainAction, ...)
	return called and ok == true, if called then reason else nil
end

-- Does something on the train, or says why not.
local function try(...: any): boolean
	local ok, reason = ask(...)
	if not ok and reason then
		Toast.show(reason)
	end
	return ok
end

local function isCarrying(): boolean
	local character = player.Character
	return character ~= nil and character:GetAttribute("Carrying") ~= nil
end

local function goAndDo(place: Vector3?, action: () -> ())
	if not place or not ClickToMove.isEnabled() then
		return
	end
	task.spawn(function()
		if not ClickToMove.walkToFirst({ place }, action) then
			Toast.show(if Train.isMoving() and not TrainRide.isAboard() then "I can't get on while the train is moving" else "I can't get to that")
		end
	end)
end

---------------------------------------------------------------- fuel

local function feedFire()
	goAndDo(Train.getPlace("Engine", "FirePlace"), function()
		try("Feed")
	end)
end

local function fetchFuel(kind: string)
	if isCarrying() then
		feedFire()
		return
	end
	goAndDo(Train.getPlace("Tender", kind .. "Place"), function()
		if try("Take", kind) then
			feedFire()
		end
	end)
end

-- The wood on top of the backpack, which the button "Store wood" puts away
local function getOwnWood(): number
	return #Inventory.getSlot(player, "Top")
end

local function storeWood()
	goAndDo(Train.getPlace("Tender", "WoodPlace"), function()
		local before = getOwnWood()
		local ok, reason = ask("Store")
		if reason then
			Toast.show(reason)
		elseif ok then
			local count = before - getOwnWood()
			Toast.show(if count == 1 then "1 wood stored in the train" else `{count} woods stored in the train`)
		end
	end)
end

---------------------------------------------------------------- driving

local function setThrottle(value: number)
	local feet = ClickToMove.getFeet()
	local place = Train.getPlace("Engine", "DriverPlace")
	if not feet or not place then
		return
	elseif TrainRide.isAboard() and flat(feet - place).Magnitude < NEAR_DRIVER then
		task.spawn(try, "Throttle", value)
	else
		goAndDo(place, function()
			try("Throttle", value)
		end)
	end
end

---------------------------------------------------------------- doors

local function useDoor(door: BasePart)
	local feet = ClickToMove.getFeet()
	if not feet then
		return
	end
	local open = not door:GetAttribute("Open")
	if flat(feet - door.Position).Magnitude < NEAR_DOOR then
		task.spawn(try, "Door", door, open, false)
		return
	end
	-- To the side of the door it is already on
	local side = if door.CFrame:PointToObjectSpace(feet).Z > 0 then 1 else -1
	local isOutside = side == door:GetAttribute("Side")
	local place = door.CFrame * Vector3.new(0, -door.Size.Y / 2 - (if isOutside then 1.8 else 0), side * 2.6)
	goAndDo(place, function()
		try("Door", door, open, false)
	end)
end

-- The closed door that a walk is about to go through.
local function findDoorAhead(from: Vector3, points: { Vector3 }, index: number): BasePart?
	for _, door in Train.getDoors() do
		if door:GetAttribute("Open") or (door.Position - from).Magnitude > 12 then
			continue
		end
		local a = door.CFrame:PointToObjectSpace(from)
		local length = 0
		for i = index, #points do
			local b = door.CFrame:PointToObjectSpace(points[i])
			if a.Z * b.Z < 0 then
				local share = a.Z / (a.Z - b.Z)
				local x = a.X + (b.X - a.X) * share
				if math.abs(x) < door.Size.X / 2 + 0.5 and length + flat(b - a).Magnitude * share < DOOR_AHEAD then
					return door
				end
			end
			length += flat(b - a).Magnitude
			if length > DOOR_AHEAD then
				break
			end
			a = b
		end
	end
	return nil
end

local isAsking = false
local askedAt = 0
local function waitForDoor(from: Vector3, points: { Vector3 }, index: number): boolean
	local door = findDoorAhead(from, points, index)
	if not door then
		return false
	end
	if not isAsking and os.clock() - askedAt > 0.5 then
		isAsking = true
		askedAt = os.clock()
		task.spawn(function()
			if not try("Door", door, true, true) then
				ClickToMove.stop()
			end
			isAsking = false
		end)
	end
	return true
end

---------------------------------------------------------------- the buttons on the train

type DoorButton = { button: TextButton, door: BasePart, closed: Frame, open: Frame }
local doorButtons: { DoorButton } = {}
local fuelButtons: { [string]: { button: TextButton, count: TextLabel } } = {}
local fireButton: TextButton
local storeButton: TextButton

local function createDoorButton(gui: ScreenGui, door: BasePart)
	local button = roundButton(gui, "Door")
	outline(shape(button, 50, 50, 36, 54, COLOR, 0.08), WHITE, 2)
	local closed = shape(button, 50, 50, 34, 52, rgb(190, 142, 92), 0.08)
	shape(closed, 76, 54, 14, 9, COLOR, 0.5)
	local open = shape(button, 36, 53, 12, 56, rgb(255, 190, 84), 0.1)
	button.Activated:Connect(function()
		useDoor(door)
	end)
	table.insert(doorButtons, { button = button, door = door, closed = closed, open = open })
end

local function createButtons(gui: ScreenGui)
	local coal = roundButton(gui, "Coal")
	for _, at in { { 36, 60, 34 }, { 64, 60, 34 }, { 50, 38, 36 } } do
		outline(shape(coal, at[1], at[2], at[3], at[3] * 0.9, COAL_COLOR, 0.3, at[1]), rgb(150, 152, 162), 1.5)
	end
	fuelButtons.Coal = { button = coal, count = countLabel(coal) }
	local wood = roundButton(gui, "Wood")
	RoundButtons.drawWood(wood)
	fuelButtons.Wood = { button = wood, count = countLabel(wood) }
	for kind, data in fuelButtons do
		data.button.Activated:Connect(function()
			fetchFuel(kind)
		end)
	end
	fireButton = roundButton(gui, "Fire")
	shape(fireButton, 50, 60, 46, 46, rgb(232, 92, 40), 0.5)
	shape(fireButton, 50, 41, 33, 33, rgb(232, 92, 40), 0.12, 45)
	shape(fireButton, 50, 65, 26, 26, rgb(255, 206, 92), 0.5)
	shape(fireButton, 50, 54, 18, 18, rgb(255, 206, 92), 0.12, 45)
	fireButton.Activated:Connect(feedFire)

	storeButton = Instance.new("TextButton")
	storeButton.Name = "StoreWood"
	storeButton.AnchorPoint = Vector2.new(0.5, 1)
	storeButton.Size = UDim2.fromOffset(0, 40)
	storeButton.AutomaticSize = Enum.AutomaticSize.X
	storeButton.BackgroundColor3 = CURRENT_COLOR
	storeButton.BorderSizePixel = 0
	storeButton.TextColor3 = WHITE
	storeButton.Font = Enum.Font.GothamBold
	storeButton.TextSize = 17
	storeButton.Visible = false
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 16)
	padding.PaddingRight = UDim.new(0, 16)
	padding.Parent = storeButton
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = storeButton
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = WHITE
	stroke.Thickness = 2.5
	stroke.Parent = storeButton
	storeButton.Parent = gui
	storeButton.Activated:Connect(storeWood)
end

-- Above the button of the wood, which may be hidden if there is none in the tender
local function updateStoreButton(isClose: boolean)
	local character = player.Character
	local count = if isClose then getOwnWood() else 0
	local place = Train.getPlace("Tender", "WoodIcon")
	storeButton.Visible = false
	if count == 0 or not place or not character or Work.getTarget(character) then
		return
	end
	local screen, visible = workspace.CurrentCamera:WorldToViewportPoint(place)
	storeButton.Visible = visible
	storeButton.Text = `Store wood ({count})`
	storeButton.Position = UDim2.fromOffset(screen.X, screen.Y - 42)
end

local function updateButtons(feet: Vector3?)
	local aboard = TrainRide.isAboard()
	local knowsTrain = Story.hasReached("Repair")
	local canUse = feet ~= nil and not Train.isMoving()
	for _, data in doorButtons do
		local door = data.door
		local isClose = canUse and feet ~= nil and flat(door.Position - feet).Magnitude < DOOR_SEE
		placeButton(data.button, if isClose then door.Position else nil)
		local open = door:GetAttribute("Open") == true
		data.closed.Visible = not open
		data.open.Visible = open
	end
	local train = Train.getModel()
	local carrying = isCarrying()
	for kind, data in fuelButtons do
		local place = Train.getPlace("Tender", kind .. "Icon")
		local left = if train then (train:GetAttribute(kind) or 0) :: number else 0
		local isClose = knowsTrain and aboard and feet ~= nil and place ~= nil and flat(place - feet).Magnitude < FUEL_SEE
		placeButton(data.button, if isClose and not carrying and left > 0 then place else nil)
		if kind == "Wood" then
			updateStoreButton(isClose and not carrying)
		end
		data.count.Text = tostring(left)
	end
	placeButton(fireButton, if aboard and feet and carrying then Train.getPlace("Engine", "FireIcon") else nil)
end

---------------------------------------------------------------- the panel

local panel: Frame
local fuelFill: Frame
local fuelText: TextLabel
local speedText: TextLabel
local wayText: TextLabel
local throttleButtons: { [number]: TextButton } = {}

local function text(parent: Instance, name: string, size: number, order: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.TextColor3 = WHITE
	label.Font = Enum.Font.GothamBold
	label.TextSize = size
	label.Size = UDim2.new(1, 0, 0, size + 4)
	label.LayoutOrder = order
	label.Parent = parent
	return label
end

local function createPanel(gui: ScreenGui)
	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(1, 0.5)
	panel.Position = UDim2.new(1, -20, 0.5, -60)
	panel.Size = UDim2.fromOffset(150, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.BackgroundColor3 = COLOR
	panel.BackgroundTransparency = 0.15
	panel.BorderSizePixel = 0
	panel.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 12)
	corner.Parent = panel
	local padding = Instance.new("UIPadding")
	for _, side in { "PaddingTop", "PaddingBottom", "PaddingLeft", "PaddingRight" } do
		(padding :: any)[side] = UDim.new(0, 8)
	end
	padding.Parent = panel
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 5)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = panel

	speedText = text(panel, "Speed", 17, 1)
	wayText = text(panel, "Way", 12, 2)
	wayText.Font = Enum.Font.GothamMedium
	wayText.TextColor3 = rgb(206, 208, 216)

	local bar = Instance.new("Frame")
	bar.Name = "Fuel"
	bar.Size = UDim2.new(1, 0, 0, 24)
	bar.LayoutOrder = 3
	bar.BackgroundColor3 = rgb(24, 25, 30)
	bar.BorderSizePixel = 0
	bar.ClipsDescendants = true
	bar.Parent = panel
	fuelFill = Instance.new("Frame")
	fuelFill.Name = "Fill"
	fuelFill.BorderSizePixel = 0
	fuelFill.BackgroundColor3 = FUEL_COLOR
	fuelFill.Parent = bar
	for _, frame in { bar, fuelFill } do
		local round = Instance.new("UICorner")
		round.CornerRadius = UDim.new(0, 7)
		round.Parent = frame
	end
	fuelText = text(bar, "Label", 13, 1)
	fuelText.Size = UDim2.fromScale(1, 1)
	fuelText.ZIndex = 2

	for i, throttle in THROTTLES do
		local button = Instance.new("TextButton")
		button.Name = throttle.text
		button.Text = throttle.text
		button.Size = UDim2.new(1, 0, 0, 38)
		button.LayoutOrder = 3 + i
		button.BackgroundColor3 = rgb(70, 73, 84)
		button.BorderSizePixel = 0
		button.TextColor3 = WHITE
		button.Font = Enum.Font.GothamBold
		button.TextSize = 16
		local round = Instance.new("UICorner")
		round.CornerRadius = UDim.new(0, 9)
		round.Parent = button
		button.Parent = panel
		button.Activated:Connect(function()
			setThrottle(throttle.value)
		end)
		throttleButtons[throttle.value] = button
	end
	local function layOut()
		local small = gui.AbsoluteSize.Y < SMALL_SCREEN
		for _, button in throttleButtons do
			button.Size = UDim2.new(1, 0, 0, if small then 30 else 38)
			button.TextSize = if small then 14 else 16
		end
		layout.Padding = UDim.new(0, if small then 3 else 5)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layOut)
	layOut()
	panel.Parent = gui
end

local function updatePanel(train: Model)
	local speed = math.abs((train:GetAttribute("Speed") or 0) :: number)
	local throttle = (train:GetAttribute("Throttle") or 0) :: number
	local fuel = (train:GetAttribute("Fuel") or 0) :: number
	local way = math.abs((train:GetAttribute("Travelled") or 0) :: number)
	speedText.Text = if speed == 0 then "Standing" else `Speed {math.ceil(speed)}`
	wayText.Text = if way < 30 then "At the station" else `{way} studs from city`
	fuelFill.Size = UDim2.fromScale(math.clamp(fuel / Config.FuelMax, 0, 1), 1)
	fuelFill.BackgroundColor3 = if fuel < Config.LowFuel then LOW_COLOR else FUEL_COLOR
	fuelText.Text = if fuel <= 0 then "Fire is out" else `Fuel {math.ceil(fuel / Config.FuelMax * 100)}%`
	local isRepaired = Story.hasReached("Ready")
	if not isRepaired then
		local left = Story.getRepairLeft()
		speedText.Text = `Repair {math.floor((1 - left / RepairTime) * 100)}%`
		wayText.Text = `{Story.formatTime(left)} left`
	end
	for value, button in throttleButtons do
		button.Visible = isRepaired
		local isCurrent = value == throttle
		button.BackgroundColor3 = if not isCurrent then rgb(70, 73, 84) elseif value == 0 then STOP_COLOR else CURRENT_COLOR
	end
end

-- Messages for everybody on board.
local function watch(train: Model)
	local lastFuel = (train:GetAttribute("Fuel") or 0) :: number
	train:GetAttributeChangedSignal("Fuel"):Connect(function()
		local fuel = train:GetAttribute("Fuel") :: number
		if TrainRide.isAboard() then
			if fuel <= 0 and lastFuel > 0 then
				Toast.show("The fire is out. It needs coal or wood")
			elseif fuel < Config.LowFuel and lastFuel >= Config.LowFuel then
				Toast.show("The fuel is running low")
			end
		end
		lastFuel = fuel
	end)
	train:GetAttributeChangedSignal("Speed"):Connect(function()
		local isEnd = train:GetAttribute("Speed") == 0 and train:GetAttribute("Throttle") ~= 0
		if isEnd and (train:GetAttribute("Fuel") :: number) > 0 and TrainRide.isAboard() then
			Toast.show("The railway ends here")
		end
	end)
end

----------------------------------------------------------------

local function onClick(hit: RaycastResult): boolean
	local part = hit.Instance
	local kind = part:GetAttribute("Fuel") :: string?
	if not Story.hasReached("Repair") then
		return false
	elseif kind and not (Train.isMoving() and not TrainRide.isAboard()) then
		fetchFuel(kind)
		return true
	elseif part:GetAttribute("Fire") and isCarrying() then
		feedFire()
		return true
	end
	return false
end

local function update()
	local train = Train.getModel()
	local feet = if ClickToMove.isEnabled() then ClickToMove.getFeet() else nil
	panel.Visible = train ~= nil and feet ~= nil and TrainRide.isAboard() and Story.hasReached("Repair")
	if train and panel.Visible then
		updatePanel(train)
	end
	updateButtons(feet)
end

function TrainControls.start()
	ClickToMove.addClickHandler(onClick)
	ClickToMove.setDoorHandler(waitForDoor)

	local playerGui = player:WaitForChild("PlayerGui")
	local hud = Instance.new("ScreenGui")
	hud.Name = "TrainHud"
	hud.ResetOnSpawn = false
	createPanel(hud)
	hud.Parent = playerGui
	local gui = RoundButtons.createGui("TrainButtons")
	createButtons(gui)
	gui.Parent = playerGui
	task.spawn(function()
		for _, door in workspace:WaitForChild("TrainDoors"):GetChildren() do
			createDoorButton(gui, door :: BasePart)
		end
		watch(workspace:WaitForChild("Railway"):WaitForChild("Train") :: Model)
	end)

	-- After the camera.
	RunService:BindToRenderStep("TrainControls", Enum.RenderPriority.Camera.Value + 4, update)
end

return TrainControls
