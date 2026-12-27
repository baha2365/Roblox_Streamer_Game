--!strict
-- The weapons at the bottom of the screen. Pick one with its key (1, 2, 3, and 6
-- for the knife, because 4 and 5 are food and drinks) or by pressing its button; the one in the hand is green. Pick that one again to put it away and go
-- with empty hands. Replaces Roblox's own Backpack bar.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local GameConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig"))

local HELD_COLOR = Color3.fromRGB(62, 142, 92)
local COLOR = Color3.fromRGB(44, 46, 54)
local SIDE_SPACE = 160 -- pixels kept free on each side, for the Build button
local MIN_WIDTH = 76 -- of a button; still fits the longest name

local player = Players.LocalPlayer

local GunBar = {}

local function pick(name: string)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		return
	end
	local held = character:FindFirstChildOfClass("Tool")
	if held and held.Name == name then
		humanoid:UnequipTools()
		return
	end
	local backpack = player:FindFirstChildOfClass("Backpack")
	local tool = backpack and backpack:FindFirstChild(name)
	if tool and tool:IsA("Tool") then
		humanoid:EquipTool(tool)
	end
end

function GunBar.start()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)

	local gui = player:WaitForChild("PlayerGui"):WaitForChild("GunHud")
	local bar = gui:WaitForChild("Bar")
	local template = gui:WaitForChild("Slot") :: TextButton
	local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("GunContext")

	local slots: { [string]: TextButton } = {}
	local keys: { [string]: string } = {}
	for i, name in GameConfig.StartingWeapons do
		local slot = template:Clone()
		slot.Name = name
		slot.LayoutOrder = i
		slot.Visible = true
		slot.Parent = bar
		slot.Activated:Connect(function()
			pick(name)
		end)
		slots[name] = slot
		local action = context:FindFirstChild(`Gun{i}`) :: InputAction?
		if action then
			local binding = action:WaitForChild("Keyboard") :: InputBinding
			keys[name] = UserInputService:GetStringForKeyCode(binding.KeyCode)
			action.Pressed:Connect(function()
				pick(name)
			end)
		end
	end

	local function updateKeys()
		local hasKeys = UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
		for name, slot in slots do
			slot.Text = if hasKeys and keys[name] then `{keys[name]}  {name}` else name
		end
	end
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateKeys)
	updateKeys()

	-- Narrower buttons on phones, so they don't cover the Build button.
	local gap = (bar:FindFirstChildOfClass("UIListLayout") :: UIListLayout).Padding.Offset
	local function updateWidths()
		local count = #GameConfig.StartingWeapons
		local space = (gui :: ScreenGui).AbsoluteSize.X - 2 * SIDE_SPACE - gap * (count - 1)
		local width = math.clamp(math.floor(space / count), MIN_WIDTH, template.Size.X.Offset)
		for _, slot in slots do
			slot.Size = UDim2.new(0, width, template.Size.Y.Scale, template.Size.Y.Offset)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateWidths)
	updateWidths()

	local function onCharacter(character: Model)
		local function update()
			local tool = character:FindFirstChildOfClass("Tool")
			for name, slot in slots do
				slot.BackgroundColor3 = if tool and tool.Name == name then HELD_COLOR else COLOR
			end
		end
		character.ChildAdded:Connect(update)
		character.ChildRemoved:Connect(update)
		update()
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		onCharacter(player.Character)
	end
end

return GunBar
