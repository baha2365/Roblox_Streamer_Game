--!strict
-- Tells the story: what the characters say, what the player should do next, and
-- where the mechanic or the train is. Also the button and the click that clear the
-- rubble in front of him. The words are in GameConfig.Story, what happens is decided in
-- Server.StoryService.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BackAway = require(script.Parent.BackAway)
local ClickToMove = require(script.Parent.ClickToMove)
local Cutscene = require(script.Parent.Cutscene)
local FloorView = require(script.Parent.FloorView)
local RoundButtons = require(script.Parent.RoundButtons)
local Toast = require(script.Parent.Toast)
local TrainRide = require(script.Parent.TrainRide)
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("GameConfig")).Story
local Floors = require(Shared:WaitForChild("Floors"))
local Stage = require(Shared:WaitForChild("Story"))
local Train = require(Shared:WaitForChild("Train"))
local Work = require(Shared:WaitForChild("Work"))

local GOAL_Y, TALK_Y = 50, 126 -- pixels from the top; messages (Toast) are in between
local SMALL_SCREEN, SMALL_TALK_Y = 500, 86 -- phones are lower than this
local LETTER_TIME = 0.022 -- seconds for each letter to appear
local READ_TIME, READ_LETTER_TIME = 1.6, 0.035 -- how long a line stays after that
local FOUND_DISTANCE = 26 -- studs from the mechanic where he sees the player
local BUTTON_DISTANCE = 24 -- studs from the rubble for its button
local GUS_AWAY = 45 -- studs; farther, the marker shows him instead of the train
local EDGE = 70 -- pixels a marker keeps from the edges of the screen
local CALM_TIME, LONGEST_BREAK = 1, 45 -- seconds, before the clearing goes on
local rgb = Color3.fromRGB
local WHITE = Color3.new(1, 1, 1)
local NAME_COLORS = { You = rgb(140, 200, 255), Other = rgb(255, 196, 92) }
local BUTTON_COLOR = rgb(62, 142, 92)

local player = Players.LocalPlayer
local startedAt = os.clock()

local goalLabel: TextLabel
local talkBox: TextButton
local nameLabel: TextLabel
local wordsLabel: TextLabel
local marker: Frame
local markerText: TextLabel
local markerDistance: TextLabel
local helpButton: TextButton

local Story = {}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

---------------------------------------------------------------- what they say

local lines: { { string } } = {}
local told: { [string]: boolean } = {}
local isTalking = false
local isSkipped = false

local function wait(seconds: number)
	local finish = os.clock() + seconds
	while os.clock() < finish and not isSkipped do
		task.wait()
	end
end

local function showLines()
	isTalking = true
	while #lines > 0 do
		local line = table.remove(lines, 1) :: { string }
		local who, words = line[1], line[2]
		isSkipped = false
		nameLabel.Text = who
		nameLabel.TextColor3 = NAME_COLORS[who] or NAME_COLORS.Other
		wordsLabel.Text = words
		wordsLabel.MaxVisibleGraphemes = 0
		talkBox.Visible = true
		for i = 1, #words do
			if isSkipped then
				break
			end
			wordsLabel.MaxVisibleGraphemes = i
			task.wait(LETTER_TIME)
		end
		-- The first click shows the whole line, the next one ends it.
		isSkipped = false
		wordsLabel.MaxVisibleGraphemes = -1
		wait(READ_TIME + #words * READ_LETTER_TIME)
	end
	talkBox.Visible = false
	isTalking = false
end

-- Shows a part of the story, each only once.
local function talk(name: string)
	if told[name] or not Config.Talks[name] then
		return
	end
	told[name] = true
	for _, line in Config.Talks[name] do
		table.insert(lines, line)
	end
	if not isTalking then
		task.spawn(showLines)
	end
end

---------------------------------------------------------------- the interface

local function round(parent: Instance, radius: UDim)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = radius
	corner.Parent = parent
end

local function pad(parent: Instance, x: number, y: number)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, x)
	padding.PaddingRight = UDim.new(0, x)
	padding.PaddingTop = UDim.new(0, y)
	padding.PaddingBottom = UDim.new(0, y)
	padding.Parent = parent
end

local function label(parent: Instance, name: string, size: number, font: Enum.Font): TextLabel
	local new = Instance.new("TextLabel")
	new.Name = name
	new.BackgroundTransparency = 1
	new.BorderSizePixel = 0
	new.TextColor3 = WHITE
	new.Font = font
	new.TextSize = size
	new.Parent = parent
	return new
end

local function createHud(): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = "StoryHud"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 1

	goalLabel = label(gui, "Goal", 15, Enum.Font.GothamBold)
	goalLabel.AnchorPoint = Vector2.new(0.5, 0)
	goalLabel.Position = UDim2.new(0.5, 0, 0, GOAL_Y)
	goalLabel.AutomaticSize = Enum.AutomaticSize.X
	goalLabel.Size = UDim2.fromOffset(0, 30)
	goalLabel.BackgroundColor3 = RoundButtons.COLOR
	goalLabel.BackgroundTransparency = 0.2
	goalLabel.TextColor3 = rgb(255, 226, 160)
	goalLabel.Visible = false
	round(goalLabel, UDim.new(0.5, 0))
	pad(goalLabel, 14, 0)

	talkBox = Instance.new("TextButton")
	talkBox.Name = "Talk"
	talkBox.Text = ""
	talkBox.AutoButtonColor = false
	talkBox.AnchorPoint = Vector2.new(0.5, 0)
	talkBox.Position = UDim2.new(0.5, 0, 0, TALK_Y)
	talkBox.Size = UDim2.new(0.62, 0, 0, 0)
	talkBox.AutomaticSize = Enum.AutomaticSize.Y
	talkBox.BackgroundColor3 = rgb(24, 25, 30)
	talkBox.BackgroundTransparency = 0.12
	talkBox.BorderSizePixel = 0
	talkBox.Visible = false
	round(talkBox, UDim.new(0, 12))
	pad(talkBox, 16, 10)
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(540, math.huge)
	limit.Parent = talkBox
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 3)
	layout.Parent = talkBox
	nameLabel = label(talkBox, "Who", 14, Enum.Font.GothamBold)
	nameLabel.Size = UDim2.new(1, 0, 0, 18)
	nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	nameLabel.LayoutOrder = 1
	wordsLabel = label(talkBox, "Words", 17, Enum.Font.GothamMedium)
	wordsLabel.Size = UDim2.new(1, 0, 0, 0)
	wordsLabel.AutomaticSize = Enum.AutomaticSize.Y
	wordsLabel.TextWrapped = true
	wordsLabel.TextXAlignment = Enum.TextXAlignment.Left
	wordsLabel.LayoutOrder = 2
	talkBox.Activated:Connect(function()
		isSkipped = true
	end)
	talkBox.Parent = gui
	local function layOut()
		local small = gui.AbsoluteSize.Y < SMALL_SCREEN
		talkBox.Position = UDim2.new(0.5, 0, 0, if small then SMALL_TALK_Y else TALK_Y)
		talkBox.Size = UDim2.new(if small then 0.5 else 0.62, 0, 0, 0)
		wordsLabel.TextSize = if small then 14 else 17
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layOut)
	layOut()
	return gui
end

local function createMarkers(): ScreenGui
	local gui = RoundButtons.createGui("StoryMarkers")
	marker = Instance.new("Frame")
	marker.Name = "Marker"
	marker.AnchorPoint = Vector2.new(0.5, 1)
	marker.AutomaticSize = Enum.AutomaticSize.X
	marker.Size = UDim2.fromOffset(0, 40)
	marker.BackgroundColor3 = NAME_COLORS.Other
	marker.BorderSizePixel = 0
	marker.Visible = false
	round(marker, UDim.new(0, 10))
	pad(marker, 12, 3)
	local layout = Instance.new("UIListLayout")
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = marker
	markerText = label(marker, "Name", 16, Enum.Font.GothamBold)
	markerDistance = label(marker, "Distance", 12, Enum.Font.GothamMedium)
	for i, text in { markerText, markerDistance } do
		text.AutomaticSize = Enum.AutomaticSize.X
		text.Size = UDim2.fromOffset(0, if i == 1 then 19 else 14)
		text.LayoutOrder = i
		text.TextColor3 = rgb(40, 32, 18)
	end
	marker.Parent = gui

	helpButton = Instance.new("TextButton")
	helpButton.Name = "HelpButton"
	helpButton.AnchorPoint = Vector2.new(0.5, 0.5)
	helpButton.AutomaticSize = Enum.AutomaticSize.X
	helpButton.Size = UDim2.fromOffset(0, 42)
	helpButton.BackgroundColor3 = BUTTON_COLOR
	helpButton.BorderSizePixel = 0
	helpButton.TextColor3 = WHITE
	helpButton.Font = Enum.Font.GothamBold
	helpButton.TextSize = 17
	helpButton.Text = "Clear the rubble"
	helpButton.Visible = false
	round(helpButton, UDim.new(0.5, 0))
	pad(helpButton, 16, 0)
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = WHITE
	stroke.Thickness = 2.5
	stroke.Parent = helpButton
	helpButton.Parent = gui
	return gui
end

---------------------------------------------------------------- clearing the rubble

local jobId = 0 -- a newer click ends older work
local isWorking = false

local function getRubble(): Model?
	return CollectionService:GetTagged("Rubble")[1] :: Model?
end

local function isDisturbed(): boolean
	local character = player.Character
	return character ~= nil and Work.getEnemy(character) ~= nil or BackAway.getThreat() ~= nil
end

-- Walks to the rubble. Returns false if there is no way, or nil if the player wants
-- something else.
local function goThere(place: Vector3): boolean?
	local feet = ClickToMove.getFeet()
	if feet and (feet - place).Magnitude < 2.5 then
		ClickToMove.stop()
		return true
	end
	local arrived = false
	if not ClickToMove.walkToFirst({ place }, function()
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

-- After zombies interrupted it. Returns whether the work should go on.
local function waitForCalm(id: number, orders: number): boolean
	local start, calmSince = os.clock(), os.clock()
	while os.clock() - calmSince < CALM_TIME do
		task.wait(0.1)
		if id ~= jobId or ClickToMove.getOrders() ~= orders or os.clock() - start > LONGEST_BREAK then
			return false
		elseif not ClickToMove.getFeet() or not ClickToMove.isEnabled() then
			return false
		elseif isDisturbed() then
			calmSince = os.clock()
		end
	end
	return true
end

local function clearRubble()
	if isWorking or not ClickToMove.isEnabled() then
		return
	end
	jobId += 1
	local id = jobId
	isWorking = true
	task.spawn(function()
		local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Rescue") :: RemoteFunction
		while id == jobId do
			local rubble = getRubble()
			if not rubble then
				break
			end
			local isThere = goThere(rubble:GetAttribute("Stand") :: Vector3)
			if isThere == false and id == jobId then
				Toast.show("I can't get to that")
			end
			if not isThere or id ~= jobId then
				break
			end
			task.wait(0.15) -- to stand still
			local orders = ClickToMove.getOrders()
			local called, result, reason = pcall(remote.InvokeServer, remote)
			if not called or result ~= "Stopped" then
				if called and reason then
					Toast.show(reason)
				end
				break
			elseif not waitForCalm(id, orders) then
				break
			end
		end
		isWorking = false
	end)
end

local function onClick(hit: RaycastResult): boolean
	local model = hit.Instance:FindFirstAncestorOfClass("Model")
	if model and model:HasTag("Rubble") then
		clearRubble()
		return true
	end
	jobId += 1 -- the player wants something else now
	return false
end

---------------------------------------------------------------- goal and marker

local isStarted = false -- the first words are said
local inCity = false -- the player has come from the airport

local function getMechanic(): BasePart?
	for _, model in CollectionService:GetTagged("Survivor") do
		if model.Name == Config.Mechanic then
			return model:FindFirstChild("HumanoidRootPart") :: BasePart?
		end
	end
	return nil
end

local function updateGoal()
	local stage = Stage.getStage()
	local text = if isStarted then Config.Goals[if stage == "Search" and not inCity then "City" else stage] else nil
	goalLabel.Visible = text ~= nil
	if text then
		goalLabel.Text = string.gsub(text, "{time}", Stage.formatTime(Stage.getRepairLeft()))
	end
end

-- What the marker shows and where, if anything.
local function getMarked(feet: Vector3): (string?, Vector3?)
	local stage = Stage.getStage()
	local gus = getMechanic()
	if stage == "Search" and not inCity then
		return if isStarted then "City" else nil, Config.CityEntrance + Vector3.new(0, 8, 0)
	elseif stage == "Search" and gus and isStarted then
		local distance = (gus.Position - feet).Magnitude
		if distance < Config.HearDistance or os.clock() - startedAt > Config.HintTime then
			talk("Hint")
			return "Help!", gus.Position + Vector3.new(0, 4, 0)
		end
	elseif stage == "Follow" and gus then
		if (gus.Position - feet).Magnitude > GUS_AWAY then
			return Config.Mechanic, gus.Position + Vector3.new(0, 4, 0)
		end
		local train = Train.getRoot()
		return "Train", if train then train.Position + Vector3.new(0, 14, 0) else nil
	elseif stage == "Ready" and not TrainRide.isAboard() then
		local place = Train.getPlace("Engine", "DriverPlace")
		return "Train", if place then place + Vector3.new(0, 12, 0) else nil
	end
	return nil, nil
end

local function placeMarker(name: string?, position: Vector3?, feet: Vector3?)
	marker.Visible = false
	if not name or not position or not feet then
		return
	end
	local camera = workspace.CurrentCamera
	local size = camera.ViewportSize
	local at = camera.CFrame:PointToObjectSpace(position)
	local screen = camera:WorldToViewportPoint(position)
	local point = Vector2.new(screen.X, screen.Y)
	local low, high = Vector2.new(EDGE, EDGE + 90), size - Vector2.new(EDGE, math.max(size.Y * 0.27, 130))
	local isOutside = at.Z > -1 or point:Max(low):Min(high) ~= point
	if isOutside then
		-- On the edge, in the direction where it is
		local direction = Vector2.new(at.X, -at.Y)
		if at.Z <= -1 then
			direction = point - size / 2
		elseif direction.Magnitude < 0.01 then
			direction = Vector2.yAxis
		end
		local middle = (low + high) / 2
		local half = (high - low) / 2
		local scale = math.min(half.X / math.max(math.abs(direction.X), 0.01), half.Y / math.max(math.abs(direction.Y), 0.01))
		point = middle + direction * scale
	end
	markerText.Text = name
	markerDistance.Text = `{math.round((position - feet).Magnitude)} studs`
	marker.Position = UDim2.fromOffset(point.X, point.Y)
	marker.Visible = true
end

local function updateHelpButton(feet: Vector3?)
	helpButton.Visible = false
	local rubble = getRubble()
	if not feet or not rubble or isWorking then
		return
	end
	local place = rubble:GetPivot().Position
	if (place - feet).Magnitude > BUTTON_DISTANCE or not Floors.isSameFloor(Floors.locate(feet), Floors.locate(rubble:GetAttribute("Stand") :: Vector3)) then
		return
	end
	local screen, visible = workspace.CurrentCamera:WorldToViewportPoint(place + Vector3.new(0, 1, 0))
	helpButton.Visible = visible
	helpButton.Position = UDim2.fromOffset(screen.X, screen.Y)
end

local function update()
	local feet = ClickToMove.getFeet()
	updateGoal()
	updateHelpButton(if ClickToMove.isEnabled() then feet else nil)
	local name, position = nil :: string?, nil :: Vector3?
	if feet then
		name, position = getMarked(feet)
		if name == "Help!" and (isWorking or helpButton.Visible or told.Found) and (position :: Vector3 - feet).Magnitude < 40 then
			name = nil
		end
	end
	placeMarker(name, position, feet)

	if not feet or not isStarted or Stage.getStage() ~= "Search" then
		return
	end
	if not inCity then
		if feet.X < Config.CityEntrance.X then
			return
		end
		inCity = true
		startedAt = os.clock()
		talk("City")
	end
	if TrainRide.isAboard() then
		talk("Shelter")
	end
	local gus = getMechanic()
	if gus and (gus.Position - feet).Magnitude < FOUND_DISTANCE then
		local body = gus.Parent :: Model
		if not FloorView.isBodyHidden(body) and Floors.isSameFloor(Floors.locate(feet), Floors.locate(gus.Position - Vector3.new(0, 3, 0))) then
			talk("Found")
		end
	end
end

function Story.start()
	local playerGui = player:WaitForChild("PlayerGui")
	createHud().Parent = playerGui
	createMarkers().Parent = playerGui
	helpButton.Activated:Connect(clearRubble)
	ClickToMove.addClickHandler(onClick)
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("StoryTalk") :: RemoteEvent
	remote.OnClientEvent:Connect(talk)

	task.spawn(function()
		while (player :: any).Presence ~= Enum.PlayerPresence.Connected or not ClickToMove.getFeet() do
			task.wait(0.2)
		end
		Cutscene.waitForEnd()
		task.wait(1)
		startedAt = os.clock()
		if Stage.getStage() == "Search" then
			talk("Start")
		end
		isStarted = true
	end)
	-- After the camera.
	RunService:BindToRenderStep("Story", Enum.RenderPriority.Camera.Value + 4, update)
end

return Story
