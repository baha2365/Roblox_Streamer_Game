--!strict
-- The food and drinks above the guns. Press 4 or 5, or the button, and the
-- character uses the item right away; its button is green meanwhile. The number
-- is how much hunger or thirst it can still fill. Items the character doesn't
-- have are not shown.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local GameConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig"))
local Toast = require(script.Parent.Toast)

local USED_COLOR = Color3.fromRGB(62, 142, 92)
local COLOR = Color3.fromRGB(44, 46, 54)

local FULL_MESSAGES: { [string]: string } = {
	Hunger = "I'm not hungry",
	Thirst = "I'm not thirsty",
}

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
		local need = GameConfig.Items[name].Fills
		if (character:GetAttribute(need) or 0) :: number > GameConfig.FullEnough then
			Toast.show(FULL_MESSAGES[need])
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
			local label = `{item.Label}  +{math.round(left[name] or item.Amount)}%`
			slot.Text = if hasKeys and keys[name] then `{keys[name]}  {label}` else label
		end
	end
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateTexts)
	updateTexts()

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
