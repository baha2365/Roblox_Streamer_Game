--!strict
-- The backpack, opened with its button or the I key: 12 cells in the middle, wood
-- on top, a long gun on each side and an axe or a knife below. Press a thing to see
-- what it is and to use it, and press it again to let it go. Drag it to another place
-- to move it; it can also be moved by pressing it and then an empty place.
--
-- The quick cells at the bottom of the screen are always there. While the backpack is
-- closed, pressing one uses the thing in it; while it is open, they are places like
-- all others. They replace Roblox's own Backpack bar.
-- The looks are in StarterGui.BackpackHud,
-- the rules in Shared.Inventory and GameConfig.Backpack.
local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Ammo = require(Shared:WaitForChild("Ammo"))
local Inventory = require(Shared:WaitForChild("Inventory"))
local Story = require(Shared:WaitForChild("Story"))
local AmmoPanel = require(script.Parent.AmmoPanel)
local ItemIcon = require(script.Parent.ItemIcon)
local ItemUse = require(script.Parent.ItemUse)

local Config = GameConfig.Backpack
local rgb = Color3.fromRGB

local EDGE = rgb(24, 29, 16)
local HELD = rgb(98, 190, 122)
local CHOSEN = rgb(240, 206, 104)
local FITS = rgb(150, 200, 110)
local CELL = rgb(38, 45, 26)
local CELL_OVER = rgb(66, 78, 44)
local DRAG_START = 8 -- pixels the pointer moves before a press becomes a drag
local TURN_SPEED = 0.7 -- radians per second, of the big picture
local GAP = 8
local SMALL = 0.75 -- below this scale the cells show no names, and texts are bigger
-- The quick cells
local QUICK_CELL, QUICK_GAP, QUICK_EDGE = 66, 6, 10
local QUICK_SIDE = 160 -- pixels kept free on each side of them, for the Build button
local QUICK_BELOW = 58 -- pixels, for the line of text about the camera
local QUICK_BELOW_TOUCH = 12 -- phones have no such line
local LOW_SCREEN = 500 -- pixels; the quick cells are smaller on a screen this low
local LOW_SCALE = 0.85

local HINT = "Press a thing to use it.\n\nDrag it to another place to move it.\n\nThe 5 quick cells next to the backpack also work while it is closed."

type Cell = {
	slot: string,
	button: any,
	position: UDim2,
	size: UDim2,
	quick: number?, -- which one of the quick cells
	icon: ViewportFrame,
	name: string?,
	tool: Tool?,
}

local player = Players.LocalPlayer
local cells: { [string]: Cell } = {}
local chosen: string? = nil
local arrivesUntil = 0 -- until then, the chosen place may still be empty after a move
local chosenIcon: ItemIcon.Icon? = nil
local chosenTool: Tool? = nil
local keys: { [string]: InputBinding } = {}

local gui: any
local quickBar: any
local screen: any
local info: any
local moveItem: RemoteEvent

local BackpackScreen = {}

---------------------------------------------------------------- what is shown

-- How much is left in food (of 100% hunger or thirst) or a battery; nil for others
local function getLeft(tool: Tool): (number?, number)
	local item = GameConfig.Items[tool.Name]
	if tool:GetAttribute("Charge") then
		return tool:GetAttribute("Charge") :: number, 100
	elseif item and item.Amount then
		return (tool:GetAttribute("Left") or item.Amount) :: number, item.Amount
	end
	return nil, 100
end

local function isInUse(tool: Tool): boolean
	local character = player.Character
	return character ~= nil
		and (tool.Parent == character or tool.Name == "Flashlight" and character:GetAttribute("Flashlight") == true)
end

-- The fullest is used last, so the bar of a cell shows the one that is next.
local function getNext(tools: { Tool }): Tool
	local best = tools[1]
	for _, tool in tools do
		local left, bestLeft = getLeft(tool), getLeft(best)
		if isInUse(tool) then
			return tool
		elseif left and bestLeft then
			local isBetter = if tool:GetAttribute("Charge") then left > bestLeft else left < bestLeft
			if isBetter then
				best = tool
			end
		end
	end
	return best
end

local function getActionText(tool: Tool): (string, boolean)
	local item = GameConfig.Items[tool.Name]
	if item then
		if isInUse(tool) then
			return "Using it...", false
		end
		return if item.Fills == "Hunger" then "Eat" elseif item.Fills == "Thirst" then "Drink" else "Use", true
	end
	if Config.Items[tool.Name].Kind == "Bullets" then
		return "Reload", AmmoPanel.fits(tool.Name)
	elseif Config.Items[tool.Name].Kind == "Wood" then
		return if Story.hasReached("Repair") then "Fuel for the train" else "Firewood", false
	end
	return if isInUse(tool) then "Put away" else "Take in hand", true
end

local function getAbout(tool: Tool): string
	local about = Config.Items[tool.Name].Hint
	local item = GameConfig.Items[tool.Name]
	if item and item.Health then
		about ..= ` +{item.Health} health.`
	end
	local weapon = GameConfig.Weapons[tool.Name]
	if weapon and Ammo.usesBullets(weapon) then
		about ..= ` {Ammo.getLoaded(tool)} of {weapon.Magazine} bullets inside.`
	end
	return about
end

local function updateInfo()
	local tools = if chosen then Inventory.getSlot(player, chosen) else {}
	if #tools == 0 and os.clock() < arrivesUntil then
		return
	elseif #tools == 0 then
		chosen = nil
		chosenTool = nil
		chosenIcon = nil
		ItemIcon.clear(info.Chosen.Icon)
	end
	info.Chosen.Visible = chosen ~= nil
	info.Hint.Visible = chosen == nil
	if not chosen then
		return
	end

	local tool = getNext(tools)
	local item = Config.Items[tool.Name]
	if chosenTool ~= tool then
		chosenTool = tool
		chosenIcon = ItemIcon.draw(info.Chosen.Icon, tool)
	end
	local total = Inventory.getTotal(tools)
	info.Chosen.ItemName.Text = if item.Stack > 1 then `{item.Label}  {total} / {item.Stack}` else item.Label
	info.Chosen.About.Text = getAbout(tool)
	table.sort(tools, function(a, b)
		return (getLeft(a) or 0) < (getLeft(b) or 0)
	end)
	for i = 1, 3 do
		local bar = info.Chosen.Bars[`Bar{i}`]
		local each = tools[i]
		local left, full = nil :: number?, 100
		if each then
			left, full = getLeft(each)
		end
		bar.Visible = left ~= nil
		if left then
			bar.Fill.Size = UDim2.fromScale(math.clamp(left / full, 0, 1), 1)
			bar.Text.Text = if each:GetAttribute("Charge")
				then `{math.ceil(left)}%`
				else `+{math.round(left)}% {if GameConfig.Items[each.Name].Fills == "Hunger" then "hunger" else "thirst"}`
		end
	end
	local text, isPossible = getActionText(tool)
	info.Chosen.ActionButton.Text = text
	info.Chosen.ActionButton.BackgroundColor3 = if isPossible then rgb(62, 142, 92) else rgb(80, 84, 70)
end

local function updateCells()
	local hasKeys = UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
	local isSmall = screen.UIScale.Scale < SMALL
	local layout = Inventory.getLayout(player)
	for slot, cell in cells do
		if not cell.quick and not screen.Visible then
			continue
		end
		-- A big thing makes its first cell bigger, over the others it covers.
		cell.button.Visible = layout[slot] == nil or layout[slot] == slot
		if string.find(slot, "^Cell") then
			local last = cell
			for covered, by in layout do
				if by == slot then
					local other = cells[covered]
					if
						other.position.X.Offset > last.position.X.Offset
						or other.position.Y.Offset > last.position.Y.Offset
					then
						last = other
					end
				end
			end
			local size = last.position - cell.position + cell.size
			if cell.button.Size ~= size then
				cell.button.Size = size
				cell.name = nil
			end
		end
		local tools = Inventory.getSlot(player, slot)
		local button = cell.button
		local isEmpty = #tools == 0
		button.Empty.Visible = isEmpty
		button.Label.Visible = not isEmpty and not isSmall and not cell.quick
		button.Left.Visible = false
		button.Count.Visible = false
		button.Key.Text = if cell.quick and hasKeys then tostring(cell.quick) else ""
		local edge = if chosen == slot then CHOSEN else EDGE
		if isEmpty then
			if cell.tool then
				cell.name, cell.tool = nil, nil
				ItemIcon.clear(cell.icon)
			end
		else
			local tool = getNext(tools)
			local item = Config.Items[tool.Name]
			if cell.name ~= tool.Name then
				ItemIcon.draw(cell.icon, tool)
			end
			cell.name, cell.tool = tool.Name, tool
			button.Label.Text = item.Label
			local total = Inventory.getTotal(tools)
			button.Count.Visible = total > 1
			button.Count.Text = `x{total}`
			local weapon = GameConfig.Weapons[tool.Name]
			if weapon and Ammo.usesBullets(weapon) then
				button.Count.Visible = true
				button.Count.Text = tostring(Ammo.getLoaded(tool))
			end
			if hasKeys and not cell.quick and keys[tool.Name] then
				button.Key.Text = UserInputService:GetStringForKeyCode(keys[tool.Name].KeyCode)
			end
			local left, full = getLeft(tool)
			if left then
				button.Left.Visible = true
				button.Left.Fill.Size = UDim2.fromScale(math.clamp(left / full, 0, 1), 1)
			end
			if chosen ~= slot and isInUse(tool) then
				edge = HELD
			end
		end
		button.Edge.Color = edge
		button.Edge.Thickness = if edge == EDGE then 2 else 3
	end
end

local isWaiting = false
local function update()
	if not isWaiting then
		isWaiting = true
		task.defer(function()
			isWaiting = false
			if screen.Visible then
				updateInfo()
			end
			updateCells()
		end)
	end
end

---------------------------------------------------------------- opening

-- Puts the quick cells in a row, or below each other.
local function layOutQuickCells(isUpright: boolean)
	local long = Config.Quick * QUICK_CELL + (Config.Quick - 1) * QUICK_GAP + 2 * QUICK_EDGE
	local wide = QUICK_CELL + 2 * QUICK_EDGE
	quickBar.Size = if isUpright then UDim2.fromOffset(wide, long) else UDim2.fromOffset(long, wide)
	for i = 1, Config.Quick do
		local along = QUICK_EDGE + (i - 1) * (QUICK_CELL + QUICK_GAP)
		cells[`Quick{i}`].button.Position = if isUpright
			then UDim2.fromOffset(QUICK_EDGE, along)
			else UDim2.fromOffset(along, QUICK_EDGE)
	end
end

local function updateSize()
	local size = gui.AbsoluteSize
	local isLow = size.Y < LOW_SCREEN
	local whole = screen.Size
	-- On a phone the open backpack needs the whole height, so the quick cells go to
	-- its right side.
	local isBeside = isLow and screen.Visible
	layOutQuickCells(isBeside)
	local bar = quickBar.Size
	local scale
	if isBeside then
		local quickScale = math.min(1, (size.Y - 16) / bar.Y.Offset)
		local wide = bar.X.Offset * quickScale
		scale = math.min(1, (size.X - wide - 32) / whole.X.Offset, (size.Y - 16) / (whole.Y.Offset + 12))
		local left = (size.X - whole.X.Offset * scale - wide - 12) / 2
		screen.Position = UDim2.new(0, left + whole.X.Offset * scale / 2, 0.5, 0)
		quickBar.UIScale.Scale = quickScale
		quickBar.Position = UDim2.new(0, size.X - left - wide / 2, 0.5, bar.Y.Offset * quickScale / 2)
	else
		local quickScale = math.min(if isLow then LOW_SCALE else 1, (size.X - 2 * QUICK_SIDE) / bar.X.Offset)
		local isTouch = UserInputService.PreferredInput == Enum.PreferredInput.Touch
		local below = if isTouch then QUICK_BELOW_TOUCH else QUICK_BELOW
		quickBar.UIScale.Scale = quickScale
		quickBar.Position = UDim2.new(0.5, 0, 1, -below)
		below += bar.Y.Offset * quickScale
		gui.OpenButton.Position = UDim2.new(0.5, 0, 1, -below - 8)
		-- The backpack is in the middle of the space above the quick cells.
		local high = size.Y - below
		scale = math.min(1, (size.X - 16) / whole.X.Offset, (high - 12) / (whole.Y.Offset + 12))
		screen.Position = UDim2.new(0.5, 0, 0, high / 2)
	end
	screen.UIScale.Scale = scale
	-- Texts stay readable on phones.
	local bigger = math.clamp(SMALL / scale, 1, 1.4)
	info.Chosen.MoveHint.Visible = scale >= SMALL
	local texts = { [info.Hint] = 16, [info.Chosen.About] = 15, [info.Chosen.ActionButton] = 19 }
	for label, textSize in texts do
		label.TextSize = textSize * bigger
	end
	for _, cell in cells do
		cell.button.Empty.TextSize = 13 * bigger
		cell.button.Count.TextSize = 13 * bigger
		cell.button.Count.Size = UDim2.fromOffset(0, 18 * bigger)
	end
	-- The pictures are laid out for the size of their frames.
	for _, cell in cells do
		cell.name = nil
	end
	chosenTool = nil
end

function BackpackScreen.setOpen(isOpen: boolean)
	screen.Visible = isOpen
	gui.OpenButton.Visible = not isOpen
	chosen = nil
	updateSize()
	update()
end

---------------------------------------------------------------- pressing and dragging

local function choose(slot: string)
	if slot == chosen then
		chosen = nil
		update()
		return
	end
	local isEmpty = #Inventory.getSlot(player, slot) == 0
	if chosen and isEmpty then
		local plan = Inventory.planMove(player, chosen, slot)
		if plan then
			moveItem:FireServer(chosen, slot)
			chosen = plan.place.slot
			arrivesUntil = os.clock() + 1
			task.delay(1.1, update)
			return
		end
	end
	chosen = if isEmpty then nil else slot
	update()
end

local function act()
	local slot, tool = chosen, chosenTool
	if not slot or not tool then
		return
	end
	local _, isPossible = getActionText(tool)
	if not isPossible then
		return
	end
	ItemUse.use(tool.Name, slot)
	BackpackScreen.setOpen(false)
end

local function getSlotAt(position: Vector3): string?
	for slot, cell in cells do
		local from = cell.button.AbsolutePosition
		local size = cell.button.AbsoluteSize
		if
			cell.button.Visible
			and position.X >= from.X
			and position.Y >= from.Y
			and position.X <= from.X + size.X
			and position.Y <= from.Y + size.Y
		then
			return slot
		end
	end
	return nil
end

local function connectDragging()
	local from: string? = nil
	local input: InputObject? = nil
	local start = Vector3.zero
	local ghost: ViewportFrame? = nil

	local function stop()
		from, input = nil, nil
		if ghost then
			ghost:Destroy()
			ghost = nil
		end
		for _, cell in cells do
			cell.button.BackgroundColor3 = CELL
			cell.icon.ImageTransparency = 0
		end
		update()
	end

	local function showPlaces(over: string?)
		local plan = if from and over then Inventory.planMove(player, from, over) else nil
		for slot, cell in cells do
			local isTarget = plan ~= nil and (slot == over or table.find(plan.place.cells, slot) ~= nil)
			local fits = isTarget or from ~= nil and Inventory.planMove(player, from, slot) ~= nil
			cell.button.BackgroundColor3 = if isTarget then FITS elseif fits then CELL_OVER else CELL
		end
	end

	for slot, cell in cells do
		cell.button.InputBegan:Connect(function(began: InputObject)
			local kind = began.UserInputType
			if from or (kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch) then
				return
			end
			from, input, start = slot, began, began.Position
		end)
	end

	UserInputService.InputChanged:Connect(function(changed)
		if not from or not input or not screen.Visible then
			return
		end
		local isSame = changed == input
			or input.UserInputType == Enum.UserInputType.MouseButton1
				and changed.UserInputType == Enum.UserInputType.MouseMovement
		if not isSame then
			return
		end
		local cell = cells[from]
		if not ghost then
			if (changed.Position - start).Magnitude < DRAG_START or not cell.tool then
				return
			end
			local size = 84 * screen.UIScale.Scale
			local new = cell.icon:Clone()
			new.Name = "Ghost"
			new.AnchorPoint = Vector2.new(0.5, 0.5)
			new.Size = UDim2.fromOffset(size, size)
			new.ZIndex = 20
			new.Parent = gui
			ItemIcon.draw(new, cell.tool)
			cell.icon.ImageTransparency = 0.7
			ghost = new
		end
		if ghost and cell.tool then
			ghost.Position = UDim2.fromOffset(changed.Position.X, changed.Position.Y)
			showPlaces(getSlotAt(changed.Position))
		end
	end)

	UserInputService.InputEnded:Connect(function(ended)
		if not from or not input or ended.UserInputType ~= input.UserInputType then
			return
		elseif input.UserInputType == Enum.UserInputType.Touch and ended ~= input then
			return -- another finger
		end
		local source, wasDragged = from, ghost ~= nil
		local over = getSlotAt(ended.Position)
		stop()
		if not screen.Visible then
			if over == source and cells[source].quick then
				ItemUse.useSlot(source)
			end
			return
		end
		if not wasDragged then
			if over == source then
				choose(source)
			end
		elseif over and over ~= source then
			moveItem:FireServer(source, over)
			chosen = nil
			update()
		end
	end)
end

---------------------------------------------------------------- start

local function createCell(slot: string, parent: Instance, position: UDim2, size: UDim2)
	local button = gui:WaitForChild("Cell"):Clone()
	button.Name = slot
	button.Position = position
	button.Size = size
	button.Visible = true
	button.Parent = parent
	local space = Config.Spaces[slot]
	button.Empty.Text = if space then space.Label else ""
	cells[slot] = { slot = slot, button = button, icon = button.Icon, position = position, size = size }
end

local function createQuickCells()
	for i = 1, Config.Quick do
		local slot = `Quick{i}`
		createCell(slot, quickBar, UDim2.new(), UDim2.fromOffset(QUICK_CELL, QUICK_CELL))
		local cell = cells[slot]
		cell.quick = i
		cell.icon.Position = UDim2.fromOffset(4, 4) -- the picture is as big as the cell
		cell.icon.Size = UDim2.new(1, -8, 1, -12)
	end
end

local function createCells()
	local main = screen:WaitForChild("Cells")
	local rows = math.ceil(Config.Cells / Config.Columns)
	local width = (main.Size.X.Offset - 24 - GAP * (Config.Columns - 1)) / Config.Columns
	local height = (main.Size.Y.Offset - 24 - GAP * (rows - 1)) / rows
	for i = 1, Config.Cells do
		local column, row = (i - 1) % Config.Columns, (i - 1) // Config.Columns
		createCell(
			`Cell{i}`,
			main,
			UDim2.fromOffset(12 + column * (width + GAP), 12 + row * (height + GAP)),
			UDim2.fromOffset(width, height)
		)
	end
	for slot in Config.Spaces do
		createCell(slot, screen:WaitForChild(slot .. "Space"), UDim2.fromOffset(12, 12), UDim2.new(1, -24, 1, -24))
	end
end

local function onCharacter(character: Model)
	local backpack = player:WaitForChild("Backpack")
	BackpackScreen.setOpen(false)
	local watched: { [Instance]: boolean } = {}
	local function watch(child: Instance)
		if child:IsA("Tool") and not watched[child] then
			watched[child] = true
			child.AttributeChanged:Connect(update)
			-- Its parts can arrive after the Tool itself; then the picture is drawn again.
			child.DescendantAdded:Connect(function(part)
				if part:IsA("BasePart") then
					for _, cell in cells do
						if cell.tool == child then
							cell.name = nil
						end
					end
					if chosenTool == child then
						chosenTool = nil
					end
					update()
				end
			end)
		end
		update()
	end
	for _, holder in { character, backpack } :: { Instance } do
		holder.ChildAdded:Connect(watch)
		holder.ChildRemoved:Connect(update)
		for _, child in holder:GetChildren() do
			watch(child)
		end
	end
	character:GetAttributeChangedSignal("Flashlight"):Connect(update)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	humanoid.Died:Once(function()
		BackpackScreen.setOpen(false)
	end)
end

function BackpackScreen.start()
	gui = player:WaitForChild("PlayerGui"):WaitForChild("BackpackHud")
	screen = gui:WaitForChild("Screen")
	quickBar = gui:WaitForChild("QuickBar")
	info = screen:WaitForChild("Info")
	moveItem = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MoveItem") :: RemoteEvent
	local inputs = ReplicatedStorage:WaitForChild("Inputs")
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	createCells()
	createQuickCells()
	info.Hint.Text = HINT

	for name in Config.Items do
		local action = inputs:WaitForChild("ItemContext"):FindFirstChild(name)
		if action then
			keys[name] = action:WaitForChild("Keyboard") :: InputBinding
		end
	end

	local toggle = inputs:WaitForChild("ItemContext"):WaitForChild("Backpack") :: InputAction
	local binding = toggle:WaitForChild("Keyboard") :: InputBinding
	toggle.Pressed:Connect(function()
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if screen.Visible or humanoid and humanoid.Health > 0 then
			BackpackScreen.setOpen(not screen.Visible)
		end
	end)
	gui.OpenButton.Activated:Connect(function()
		BackpackScreen.setOpen(true)
	end)
	info.CloseButton.Activated:Connect(function()
		BackpackScreen.setOpen(false)
	end)
	info.Chosen.ActionButton.Activated:Connect(act)
	connectDragging()

	local function updateKeys()
		local hasKeys = UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
		local key = UserInputService:GetStringForKeyCode(binding.KeyCode)
		gui.OpenButton.Text = if hasKeys then `{key}  Backpack` else "Backpack"
		updateSize()
		update()
	end
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateKeys)
	updateKeys()
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		updateSize()
		update()
	end)

	-- On phones, the buttons for carried furniture are in the same place.
	local carryBar = (player:WaitForChild("PlayerGui"):WaitForChild("BuildHud") :: any):WaitForChild("CarryBar")
	carryBar:GetPropertyChangedSignal("Visible"):Connect(function()
		quickBar.Visible = not carryBar.Visible
	end)

	RunService.RenderStepped:Connect(function()
		if screen.Visible and chosenIcon and chosenTool then
			ItemIcon.turn(chosenIcon, os.clock() * TURN_SPEED)
		end
	end)

	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

return BackpackScreen
