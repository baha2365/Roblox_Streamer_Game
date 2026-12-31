--!strict
-- Cutting down trees and picking up their wood. A click on a tree is the whole job:
-- the character walks there, takes the axe, cuts the tree down and puts the wood on
-- its backpack. When zombies interrupt that, it goes on afterwards, unless the player
-- wants something else. With the axe in the hand, the trees around have a button that
-- shows how many woods they give; wood on the ground has one too.
--
-- What happens is decided in Server.TreeService. This also shows, for everybody, the
-- strokes, the chips, and how trees fall and grow.
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local BackAway = require(script.Parent.BackAway)
local ClickToMove = require(script.Parent.ClickToMove)
local KnifeHold = require(script.Parent.KnifeHold)
local RoundButtons = require(script.Parent.RoundButtons)
local Toast = require(script.Parent.Toast)
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("GameConfig")).Trees
local Story = require(Shared:WaitForChild("Story"))
local Work = require(Shared:WaitForChild("Work"))

local STAND = 2.8 -- studs from the bark to where the character stands
local NEAR = 3.4 -- and at most, to start without walking
local PILE_STAND, PILE_NEAR = 2.2, 3.5 -- the same for wood on the ground
local WAYS = 8 -- places to stand around something
local CALM_TIME = 1 -- seconds without zombies before the work goes on
local LONGEST_BREAK = 45
local TREE_SEE, PILE_SEE = 22, 40 -- studs from which the buttons are there
local BUTTONS = 3 -- trees with a button at the same time
local LOOK_TIME = 0.25 -- seconds between looking for the nearest
local STUMP = 2.3 -- the same as in Server.TreeService
local FALL_TIME = 1.15
local FALL_ANGLE = math.rad(84)
local INSIDE = Color3.fromRGB(222, 184, 130)
local BAR_COLOR = Color3.fromRGB(222, 146, 56)

local player = Players.LocalPlayer
local jobId = 0 -- a newer click ends older work
local jobTarget: Model? = nil

local Chopping = {}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

---------------------------------------------------------------- the work

local function getRadius(tree: Model): number
	local trunk = tree:FindFirstChild("Trunk") :: BasePart?
	return if trunk then trunk.Size.Y / 2 else 0.7
end

-- True if nothing stands between the character and what it wants to work on.
local function isOpen(feet: Vector3, target: Model): boolean
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { player.Character :: Instance, target, workspace:FindFirstChild("Zombies") :: any }
	local from = feet + Vector3.new(0, 2.5, 0)
	local to = target:GetPivot().Position
	return workspace:Raycast(from, Vector3.new(to.X, from.Y, to.Z) - from, params) == nil
end

-- Walks to a place around the target. Returns false if there is no way, or nil if the
-- player wants something else.
local function goTo(target: Model, stand: number, near: number): boolean?
	local feet = ClickToMove.getFeet()
	if not feet then
		return nil
	end
	local middle = target:GetPivot().Position
	local offset = flat(feet - middle)
	local distance = offset.Magnitude
	if distance <= near and distance > stand - 0.8 and isOpen(feet, target) then
		ClickToMove.stop()
		return true
	end
	local first = if distance > 0.1 then offset.Unit else Vector3.zAxis
	local places = {}
	for i = 0, WAYS - 1 do
		local angle = math.ceil(i / 2) * (if i % 2 == 0 then 1 else -1) * 2 * math.pi / WAYS
		local place = middle + CFrame.Angles(0, angle, 0):VectorToWorldSpace(first) * stand
		place = Vector3.new(place.X, middle.Y + 0.2, place.Z)
		if not ClickToMove.isOnFurniture(place) then
			table.insert(places, place)
		end
	end
	local arrived = false
	if not ClickToMove.walkToFirst(places, function()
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

local function isDisturbed(): boolean
	local character = player.Character
	return character ~= nil and Work.getEnemy(character) ~= nil or BackAway.getThreat() ~= nil
end

-- After an interruption. Returns whether the work should go on.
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

local function invoke(action: string, target: Model): (string, any)
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("TreeAction") :: RemoteFunction
	local called, result, info = pcall(remote.InvokeServer, remote, action, target)
	return if called then result else "No", if called then info else nil
end

-- Does the work, again after each interruption. Returns the answer of the server, or
-- nil if it isn't done.
local function work(id: number, action: string, target: Model, stand: number, near: number): any
	while id == jobId and target.Parent do
		local isThere = goTo(target, stand, near)
		if isThere == false and id == jobId then
			Toast.show("I can't get to that")
		end
		if not isThere or id ~= jobId then
			return nil
		end
		local orders = ClickToMove.getOrders()
		local result, info = invoke(action, target)
		if result == "Done" then
			return if ClickToMove.getOrders() == orders then info else nil
		elseif result ~= "Stopped" then
			if info then
				Toast.show(info)
			end
			return nil
		elseif not waitForCalm(id, orders) then
			return nil
		end
	end
	return nil
end

local function gather(id: number, pile: Model)
	local isAll = work(id, "Gather", pile, PILE_STAND, PILE_NEAR)
	if isAll == false then
		Toast.show(if Story.hasReached("Repair") then "There is no room for more wood. The train can store it" else "There is no room for more wood")
	end
end

local function start(target: Model, run: (number) -> ())
	if not ClickToMove.isEnabled() or jobTarget == target then
		return
	end
	jobId += 1
	local id = jobId
	jobTarget = target
	task.spawn(function()
		local ok, problem = pcall(run, id)
		if id == jobId then
			jobTarget = nil
		end
		if not ok then
			warn(problem)
		end
	end)
end

local function startChopping(tree: Model)
	start(tree, function(id)
		local radius = getRadius(tree)
		local name = work(id, "Chop", tree, radius + STAND, radius + NEAR)
		local piles = workspace:FindFirstChild("WoodPiles")
		local pile = if name and piles then piles:WaitForChild(name, 3) else nil
		if pile and id == jobId then
			gather(id, pile :: Model)
		end
	end)
end

local function startGathering(pile: Model)
	start(pile, function(id)
		gather(id, pile)
	end)
end

local function onClick(hit: RaycastResult): boolean
	local model = hit.Instance:FindFirstAncestorOfClass("Model")
	if model and model:HasTag("Tree") and not model:GetAttribute("Cut") then
		startChopping(model)
		return true
	elseif model and model:HasTag("WoodPile") then
		startGathering(model)
		return true
	end
	-- The player wants something else now.
	jobId += 1
	jobTarget = nil
	return false
end

---------------------------------------------------------------- buttons

type Marker = { button: TextButton, count: TextLabel, target: Model? }
local treeButtons: { Marker } = {}
local pileButtons: { Marker } = {}
local bar: Frame
local barFill: Frame
local barTree: Model? = nil
local barUntil = 0
local lookedAt = 0

local function createButtons(gui: ScreenGui)
	for _ = 1, BUTTONS do
		for kind, list in { Tree = treeButtons, Pile = pileButtons } do
			local button = RoundButtons.create(gui, kind)
			if kind == "Tree" then
				RoundButtons.drawAxe(button)
			else
				RoundButtons.drawWood(button)
			end
			local marker: Marker = { button = button, count = RoundButtons.countLabel(button), target = nil }
			button.Activated:Connect(function()
				local target = marker.target
				if target and kind == "Tree" then
					startChopping(target)
				elseif target then
					startGathering(target)
				end
			end)
			table.insert(list, marker)
		end
	end

	bar = Instance.new("Frame")
	bar.Name = "Progress"
	bar.AnchorPoint = Vector2.new(0.5, 0.5)
	bar.Size = UDim2.fromOffset(96, 14)
	bar.BackgroundColor3 = RoundButtons.COLOR
	bar.BorderSizePixel = 0
	bar.Visible = false
	RoundButtons.outline(bar, Color3.new(1, 1, 1), 2)
	bar.Parent = gui
	barFill = Instance.new("Frame")
	barFill.Name = "Fill"
	barFill.BackgroundColor3 = BAR_COLOR
	barFill.BorderSizePixel = 0
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.Parent = bar
	for _, frame in { bar, barFill } do
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = frame
	end
end

-- The nearest things with this tag
local function choose(markers: { Marker }, tag: string, feet: Vector3?, reach: number)
	local found: { { target: Model, distance: number } } = {}
	for _, target in if feet then CollectionService:GetTagged(tag) else {} do
		if target:IsA("Model") and target:IsDescendantOf(workspace) and not target:GetAttribute("Cut") then
			local distance = (target:GetPivot().Position - (feet :: Vector3)).Magnitude
			if distance < reach then
				table.insert(found, { target = target, distance = distance })
			end
		end
	end
	table.sort(found, function(a, b)
		return a.distance < b.distance
	end)
	for i, marker in markers do
		marker.target = if found[i] then found[i].target else nil
	end
end

local function update()
	local character = player.Character
	local feet = if ClickToMove.isEnabled() then ClickToMove.getFeet() else nil
	local isWorking = character ~= nil and Work.getTarget(character) ~= nil
	local now = os.clock()
	if now - lookedAt > LOOK_TIME then
		lookedAt = now
		local hasAxe = character ~= nil and character:FindFirstChild("Axe") ~= nil
		choose(treeButtons, "Tree", if hasAxe then feet else nil, TREE_SEE)
		choose(pileButtons, "WoodPile", feet, PILE_SEE)
	end
	for list, height in { [treeButtons] = 3.2, [pileButtons] = 1.6 } :: { [{ Marker }]: number } do
		for _, marker in list do
			local target = marker.target
			local isShown = target and target.Parent and feet and not isWorking and target ~= jobTarget
			RoundButtons.place(
				marker.button,
				if isShown and target then target:GetPivot().Position + Vector3.new(0, height, 0) else nil
			)
			marker.count.Text = tostring(target and target:GetAttribute("Woods") or "")
		end
	end

	local position = if barTree and now < barUntil and isWorking then barTree:GetPivot().Position else nil
	bar.Visible = false
	if position then
		local screen, visible = workspace.CurrentCamera:WorldToViewportPoint(position + Vector3.new(0, 5, 0))
		bar.Visible = visible
		bar.Position = UDim2.fromOffset(screen.X, screen.Y)
	end
end

---------------------------------------------------------------- what everybody sees

local function createChips(at: Vector3, towards: Vector3)
	for _ = 1, 6 do
		local chip = Instance.new("Part")
		chip.Name = "WoodChip"
		chip.Size = Vector3.new(0.12 + math.random() * 0.15, 0.06, 0.12 + math.random() * 0.15)
		chip.CFrame = CFrame.new(at) * CFrame.Angles(math.random() * 6, math.random() * 6, 0)
		chip.Color = INSIDE
		chip.Material = Enum.Material.Wood
		chip.CanCollide = false
		chip.CanQuery = false
		chip.CanTouch = false
		chip.CastShadow = false
		chip.AssemblyLinearVelocity = towards * (4 + math.random() * 5)
			+ Vector3.new(math.random() * 8 - 4, 10 + math.random() * 9, math.random() * 8 - 4)
		chip.AssemblyAngularVelocity = Vector3.new(math.random() * 20, math.random() * 20, 0)
		chip.Parent = workspace
		Debris:AddItem(chip, 0.55)
	end
end

-- The leaves tremble when the axe hits.
local function shake(tree: Model, away: Vector3)
	for _, part in tree:GetChildren() do
		if part:IsA("BasePart") and part.Name ~= "Trunk" and not part:GetAttribute("Added") then
			local rest = part:GetAttribute("Rest") or part.CFrame
			part:SetAttribute("Rest", rest)
			part.CFrame = (rest :: CFrame) + away * 0.3
			TweenService:Create(part, TweenInfo.new(0.5, Enum.EasingStyle.Elastic), { CFrame = rest }):Play()
		end
	end
end

local function onSwing(tree: Model?, character: Model?, length: number, hits: number)
	if not character then
		return
	end
	KnifeHold.chop(character, length)
	if not tree then
		return -- too far away to be there
	end
	if character == player.Character then
		barTree = tree
		barUntil = os.clock() + length + 0.5
		barFill.Size = UDim2.fromScale(hits / Config.Swings, 1)
		TweenService:Create(
			barFill,
			TweenInfo.new(length, Enum.EasingStyle.Linear),
			{ Size = UDim2.fromScale((hits + 1) / Config.Swings, 1) }
		):Play()
	end
	task.wait(length)
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root or not tree.Parent or not Work.getTarget(character) then
		return
	end
	local foot = tree:GetPivot().Position
	local towards = flat(root.Position - foot).Unit
	createChips(foot + towards * getRadius(tree) + Vector3.new(0, STUMP, 0), towards)
	if not tree:GetAttribute("Cut") then
		shake(tree, -towards)
	end
end

-- A copy of the tree that only this client has, without the stump
local function copyTree(tree: Model): Model
	local copy = Instance.new("Model")
	copy.Name = "TreeCopy"
	for _, part in tree:GetChildren() do
		if part:IsA("BasePart") and not part:GetAttribute("Added") then
			local piece = part:Clone()
			piece.Transparency = 0
			piece.Anchored = true
			piece.CanCollide = false
			piece.CanQuery = false
			piece.CanTouch = false
			piece.Parent = copy
		end
	end
	return copy
end

local function onFall(tree: Model?, direction: Vector3)
	if not tree then
		return
	end
	local copy = copyTree(tree)
	local trunk = copy:FindFirstChild("Trunk") :: BasePart?
	if trunk then
		trunk.Size -= Vector3.new(STUMP, 0, 0)
		trunk.CFrame *= CFrame.new(STUMP / 2, 0, 0)
	end
	local hinge = CFrame.new(tree:GetPivot().Position + Vector3.new(0, STUMP, 0) + direction * getRadius(tree))
	copy.WorldPivot = hinge
	copy.Parent = workspace
	local axis = Vector3.yAxis:Cross(direction)
	local began = os.clock()
	while true do
		local x = (os.clock() - began) / FALL_TIME
		-- Slowly at first, and once it lies it bounces a little.
		local angle = if x < 1 then x ^ 2.6 else 1 - 0.05 * math.max(0, math.sin((x - 1) * 12)) * math.exp(-(x - 1) * 6)
		copy:PivotTo(hinge * CFrame.fromAxisAngle(axis, angle * FALL_ANGLE))
		if x > 1.35 then
			break
		end
		RunService.RenderStepped:Wait()
	end
	for _, part in copy:GetChildren() do
		TweenService:Create(part, TweenInfo.new(0.5), { Transparency = 1 }):Play()
	end
	Debris:AddItem(copy, 0.6)
end

local function onGrow(tree: Model?)
	if not tree then
		return
	end
	local copy = copyTree(tree)
	copy.WorldPivot = CFrame.new(tree:GetPivot().Position)
	local parts = {}
	for _, part in tree:GetChildren() do
		if part:IsA("BasePart") and not part:GetAttribute("Added") then
			part.LocalTransparencyModifier = 1
			table.insert(parts, part)
		end
	end
	copy.Parent = workspace
	local began = os.clock()
	while os.clock() - began < 1.5 do
		local x = (os.clock() - began) / 1.5
		copy:ScaleTo(0.1 + 0.9 * x * (2 - x))
		RunService.RenderStepped:Wait()
	end
	copy:Destroy()
	for _, part in parts do
		part.LocalTransparencyModifier = 0
	end
end

local EVENTS: { [string]: (...any) -> () } = { Swing = onSwing, Fall = onFall, Grow = onGrow }

function Chopping.start()
	ClickToMove.addClickHandler(onClick)
	local gui = RoundButtons.createGui("TreeButtons")
	createButtons(gui)
	gui.Parent = player:WaitForChild("PlayerGui")
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("TreeEvent") :: RemoteEvent
	remote.OnClientEvent:Connect(function(kind: string, ...)
		local show = EVENTS[kind]
		if show then
			show(...)
		end
	end)
	-- After the camera.
	RunService:BindToRenderStep("Chopping", Enum.RenderPriority.Camera.Value + 4, update)
end

return Chopping
