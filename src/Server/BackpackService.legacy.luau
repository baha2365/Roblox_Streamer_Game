--!strict
-- The backpack that every character wears, and the player's wishes to move things
-- in it. What is in its side spaces and below it can be seen on the model, and so
-- can weapons in quick cells if there is room, unless they are in the hand. All the
-- wood lies on top, in a bundle. The model comes off while the character sits or lies.
-- The rules are in Server.Storage, the numbers in GameConfig.Backpack.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Inventory = require(ReplicatedStorage.Shared.Inventory)
local ToolShape = require(ReplicatedStorage.Shared.ToolShape)
local WornPlaces = require(ReplicatedStorage.Shared.WornPlaces)
local Storage = require(script.Parent.Storage)
local MoveItem = ReplicatedStorage.Remotes.MoveItem
local template = ServerStorage.Backpacks.MilitaryBackpack

local STRAP_COLOR = Color3.fromRGB(70, 82, 46)
local BUCKLE_COLOR = Color3.fromRGB(34, 36, 32)
local TORSO_HEIGHT = 1.6 -- the backpack is made for a body with this upper torso
local SHOWN = { "Left", "Right", "Bottom" }
local BUNDLE = { Vector3.new(0, 0.05, 0.3), Vector3.new(0, 0.05, -0.3), Vector3.new(0, 0.56, 0) } -- one place for each wood
local LOG = 0.31 -- from the middle of a log to its bark
local BANDS = { -0.6, 0.6 } -- where the straps go around them
local BEND = math.rad(45) -- how much a strap bends from one piece to the next
local CLOTHES = 0.2 -- how thick a jacket or another layer of clothes is
local APPEARANCE_TIME = 5 -- seconds to wait for the clothes of an avatar

local function weld(part: BasePart, to: BasePart, offset: CFrame)
	local joint = Instance.new("Weld")
	joint.Part0 = to
	joint.Part1 = part
	joint.C0 = offset
	joint.Parent = part
end

local function makeLight(part: BasePart)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Anchored = false
end

-- Shoulder straps, as wide apart as this body needs them.
local function addStraps(model: Model, torso: BasePart)
	local size = torso.Size
	local function strap(name: string, partSize: Vector3, offset: CFrame, color: Color3, material: Enum.Material)
		local part = Instance.new("Part")
		part.Name = name
		part.Size = partSize
		part.Color = color
		part.Material = material
		makeLight(part)
		weld(part, torso, offset)
		part.CFrame = torso.CFrame * offset
		part.Parent = model
	end
	local layer = 0.04
	for _, child in (torso.Parent :: Instance):GetChildren() do
		if child:IsA("Accessory") and child:FindFirstChildWhichIsA("WrapLayer", true) then
			local kind = child.AccessoryType
			if kind == Enum.AccessoryType.Jacket or kind == Enum.AccessoryType.Sweater then
				layer = CLOTHES
			elseif kind == Enum.AccessoryType.Shirt or kind == Enum.AccessoryType.DressSkirt then
				layer = math.max(layer, CLOTHES / 2)
			end
		end
	end
	local width = size.X * 0.13
	local front = -size.Z / 2 - layer
	local canvas, metal = Enum.Material.SmoothPlastic, Enum.Material.Metal
	for _, side in { -1, 1 } do
		local x = side * size.X * 0.27
		local over = CFrame.new(x, size.Y / 2 - 0.02, 0.02 - layer / 4)
		strap("ShoulderStrap", Vector3.new(width, 0.08, size.Z + layer / 2), over, STRAP_COLOR, canvas)
		local down = CFrame.new(x, size.Y * 0.2, front) * CFrame.Angles(math.rad(-6), 0, 0)
		strap("ChestStrap", Vector3.new(width, size.Y * 0.62, 0.07), down, STRAP_COLOR, canvas)
		local buckle = CFrame.new(x, -size.Y * 0.05, front - 0.02)
		strap("StrapBuckle", Vector3.new(width * 1.25, 0.14, 0.09), buckle, BUCKLE_COLOR, metal)
	end
	local across = CFrame.new(0, size.Y * 0.15, front)
	strap("CrossStrap", Vector3.new(size.X * 0.54, 0.09, 0.05), across, STRAP_COLOR, canvas)
	strap("CrossBuckle", Vector3.new(0.2, 0.14, 0.08), across * CFrame.new(0, 0, -0.02), BUCKLE_COLOR, metal)
end

-- A copy of a Tool that only shows how it looks, with its middle at the place, or
-- this far from it.
local function addCopy(model: Model, body: BasePart, tool: Tool, place: string, aside: Vector3?): Model?
	local inside = WornPlaces.getHandle(body, place, tool)
	if not inside then
		return nil
	end
	inside += aside or Vector3.zero
	local copy = Instance.new("Model")
	copy.Name = tool.Name .. "Copy"
	for _, part in tool:GetDescendants() do
		if part:IsA("BasePart") then
			local inBody = inside * ToolShape.getOffset(tool, part)
			local clone = part:Clone()
			for _, child in clone:GetChildren() do
				if not child:IsA("SurfaceAppearance") and not child:IsA("DataModelMesh") then
					child:Destroy()
				end
			end
			makeLight(clone)
			weld(clone, body, inBody)
			clone.CFrame = body.CFrame * inBody
			clone.Parent = copy
		end
	end
	copy.Parent = model
	return copy
end

-- The wood on top, with straps that hold it.
local function addBundle(model: Model, body: BasePart, woods: { Tool }): Model
	local bundle = Instance.new("Model")
	bundle.Name = "WoodBundle"
	bundle.Parent = model
	for i, wood in woods do
		if BUNDLE[i] then
			addCopy(bundle, body, wood, "Top", BUNDLE[i])
		end
	end
	local top = (body:FindFirstChild("Top") :: Attachment).CFrame
	local function addPiece(x: number, from: Vector3, to: Vector3)
		local part = Instance.new("Part")
		part.Name = "BundleStrap"
		part.Size = Vector3.new(0.14, 0.05, (to - from).Magnitude + 0.03)
		part.Color = STRAP_COLOR
		part.Material = Enum.Material.SmoothPlastic
		makeLight(part)
		local offset = top * CFrame.new(x, 0, 0) * CFrame.lookAt((from + to) / 2, to, Vector3.xAxis:Cross(to - from))
		weld(part, body, offset)
		part.CFrame = body.CFrame * offset
		part.Parent = bundle
	end
	-- Each strap follows the outside of the logs: straight between two of them, and in
	-- short pieces around each one.
	local count = math.min(#woods, #BUNDLE)
	local points: { Vector3 } = {}
	for i = 1, count do
		local here = BUNDLE[i]
		local before = BUNDLE[if i == 1 then count else i - 1]
		local after = BUNDLE[i % count + 1]
		local first, last = 0, -2 * math.pi
		if count > 1 then
			local way = here - before
			first = math.atan2(way.Y, way.Z) + math.pi / 2
			way = after - here
			last = math.atan2(way.Y, way.Z) + math.pi / 2
			last = first - (first - last) % (2 * math.pi)
		end
		local steps = math.ceil((first - last) / BEND)
		for step = 0, steps do
			local angle = first + (last - first) * step / steps
			table.insert(points, here + Vector3.new(0, math.sin(angle), math.cos(angle)) * LOG)
		end
	end
	for _, x in BANDS do
		for i, point in points do
			local to = points[i % #points + 1]
			if (to - point).Magnitude > 0.02 then
				addPiece(x, point, to)
			end
		end
	end
	return bundle
end

local function onCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local torso = character:WaitForChild("UpperTorso", 10) :: BasePart?
	local backpack = player:WaitForChild("Backpack")
	local giveUp = os.clock() + APPEARANCE_TIME
	while not player:HasAppearanceLoaded() and os.clock() < giveUp and character.Parent do
		task.wait()
	end
	if not torso or not character:IsDescendantOf(workspace) then
		return
	end

	local model = template:Clone()
	model.Name = "WornBackpack"
	model:ScaleTo(math.clamp(torso.Size.Y / TORSO_HEIGHT, 0.6, 1.3))
	local body = model.PrimaryPart :: BasePart
	local offset = CFrame.new(0, 0, torso.Size.Z / 2 + body.Size.Z / 2 - 0.1) * CFrame.Angles(0, math.pi, 0)
	model:PivotTo(torso.CFrame * offset * body.CFrame:ToObjectSpace(model:GetPivot()))
	weld(body, torso, offset)
	addStraps(model, torso)

	-- What the avatar has on its back would stick through the backpack.
	local function clearBack(child: Instance)
		if child:IsA("Accessory") and child.AccessoryType == Enum.AccessoryType.Back then
			task.defer(child.Destroy, child)
		end
	end
	character.ChildAdded:Connect(clearBack)
	for _, child in character:GetChildren() do
		clearBack(child)
	end

	local shown: { [string]: Tool } = {}
	local copies: { [string]: Model } = {}
	local bundle: Model? = nil
	local woodCount = 0
	local isWaiting = false
	local function update()
		isWaiting = false
		if not character:IsDescendantOf(workspace) then
			return
		end
		local worn = Inventory.getWornPlaces(player)
		for _, slot in SHOWN do
			local tool = worn[slot]
			if tool and tool.Parent == character then
				tool = nil :: any -- in the hand
			end
			if shown[slot] ~= tool then
				shown[slot] = tool
				if copies[slot] then
					copies[slot]:Destroy()
					copies[slot] = nil
				end
				if tool then
					copies[slot] = addCopy(model, body, tool, slot) :: any
				end
			end
		end
		local woods = Inventory.getSlot(player, "Top")
		if #woods ~= woodCount then
			woodCount = #woods
			if bundle then
				bundle:Destroy()
			end
			bundle = if woodCount > 0 then addBundle(model, body, woods) else nil
		end
	end
	local function updateSoon()
		if not isWaiting then
			isWaiting = true
			task.defer(update)
		end
	end

	local watched: { [Instance]: boolean } = {}
	local function watch(child: Instance)
		if child:IsA("Tool") then
			if not watched[child] then
				watched[child] = true
				child:GetAttributeChangedSignal("Slot"):Connect(updateSoon)
			end
			updateSoon()
		end
	end
	for _, holder in { backpack, character } :: { Instance } do
		holder.ChildAdded:Connect(watch)
		holder.ChildRemoved:Connect(updateSoon)
		for _, child in holder:GetChildren() do
			watch(child)
		end
	end

	local function wear()
		local isOff = character:GetAttribute("Action") ~= nil and humanoid.Health > 0
		model.Parent = if isOff then nil else character
	end
	character:GetAttributeChangedSignal("Action"):Connect(wear)
	character.Destroying:Once(function()
		model:Destroy()
	end)
	wear()
end

MoveItem.OnServerEvent:Connect(function(player, from: any, to: any)
	if Inventory.isSlot(from) and Inventory.isSlot(to) then
		Storage.move(player, from, to)
	end
end)

local function onPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	if player.Character then
		onCharacter(player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end
