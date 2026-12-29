--!strict
-- The food, drinks and medicines above the guns. Press 4, 5, 7, 8 or 9, or the
-- button, and the character uses the item right away; its button is green
-- meanwhile. The number is how much hunger, thirst or health it can still fill.
-- Items the character doesn't have are not shown.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local GameConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig"))
local ItemNeeds = require(ReplicatedStorage.Shared.ItemNeeds)
local Toast = require(script.Parent.Toast)

local USED_COLOR = Color3.fromRGB(62, 142, 92)
local COLOR = Color3.fromRGB(44, 46, 54)

-- Pixels kept free on each side: the bars are on the left, except on phones.
local SIDE_SPACE, SMALL_SIDE_SPACE = 240, 20
local SMALL_SCREEN = 500 -- pixels high, as in Client.NeedsBars
local MIN_WIDTH, MIN_TEXT = 76, 12

local player = Players.LocalPlayer

local ItemBar = {}

function ItemBar.start()
	local gui = player:WaitForChild("PlayerGui"):WaitForChild("ItemHud")
	local bar = gui:WaitForChild("Bar")
	local template = gui:WaitForChild("Slot") :: TextButton
	local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("ItemContext")
	local consume = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Consume") :: RemoteEvent

	local function use(name: string)
		local character = player.Character
		local backpack = player:FindFirstChildOfClass("Backpack")
		if not character or not backpack or not backpack:FindFirstChild(name) then
			return
		end
		if character:GetAttribute("Action") then
			Toast.show("Get up first")
			return
		end
		local reason = ItemNeeds.whyNot(character, GameConfig.Items[name])
		if reason then
			Toast.show(reason)
			return
		end
		consume:FireServer(name)
	end

	local slots: { [string]: TextButton } = {}
	local keys: { [string]: string } = {}
	for i, name in GameConfig.StartingItems do
		local slot = template:Clone()
		slot.Name = name
		slot.LayoutOrder = i
		slot.Parent = bar
		slot.Activated:Connect(function()
			use(name)
		end)
		slots[name] = slot
		local action = context:FindFirstChild(`Item{i}`) :: InputAction?
		if action then
			local binding = action:WaitForChild("Keyboard") :: InputBinding
			keys[name] = UserInputService:GetStringForKeyCode(binding.KeyCode)
			action.Pressed:Connect(function()
				use(name)
			end)
		end
	end

	local left: { [string]: number } = {}
	local function updateTexts()
		local hasKeys = UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
		for name, slot in slots do
			local item = GameConfig.Items[name]
			local label = item.Label
			if item.Amount then
				label ..= ` +{math.round(left[name] or item.Amount)}%`
			elseif item.Health then
				label ..= ` +{item.Health}`
			end
			slot.Text = if hasKeys and keys[name] then `{keys[name]}  {label}` else label
		end
	end
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateTexts)
	updateTexts()

	-- Narrower buttons when they don't all fit.
	local gap = (bar:FindFirstChildOfClass("UIListLayout") :: UIListLayout).Padding.Offset
	local function updateWidths()
		local size = (gui :: ScreenGui).AbsoluteSize
		local side = if size.Y < SMALL_SCREEN then SMALL_SIDE_SPACE else SIDE_SPACE
		local count = #GameConfig.StartingItems
		local full = template.Size.X.Offset
		local width = math.clamp(math.floor((size.X - 2 * side - gap * (count - 1)) / count), MIN_WIDTH, full)
		for _, slot in slots do
			slot.Size = UDim2.new(0, width, template.Size.Y.Scale, template.Size.Y.Offset)
			slot.TextSize = math.clamp(math.floor(template.TextSize * width / (full - 10)), MIN_TEXT, template.TextSize)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateWidths)
	updateWidths()

	local function onCharacter(character: Model)
		local backpack = player:WaitForChild("Backpack")
		local function update()
			if player.Character ~= character then
				return
			end
			for name, slot in slots do
				local inHand = character:FindFirstChild(name)
				local tool = inHand or backpack:FindFirstChild(name)
				slot.Visible = tool ~= nil
				slot.BackgroundColor3 = if inHand then USED_COLOR else COLOR
				-- Only changes right before the item leaves the hand, so this sees
				-- every change.
				left[name] = if tool then tool:GetAttribute("Left") :: number else nil :: any
			end
			updateTexts()
		end
		for _, holder in { character, backpack } :: { Instance } do
			holder.ChildAdded:Connect(update)
			holder.ChildRemoved:Connect(update)
		end
		update()
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

return ItemBar
