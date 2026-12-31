--!strict
-- The buttons of the flashlight. While it is taken, there are On and Off buttons
-- (or the L key) and how long its battery still lasts. While a battery is in the
-- hand, there is a button that puts it into the flashlight. Both are taken in the
-- backpack or with their keys, see Client.ItemUse.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GameConfig")).Flashlight
local Toast = require(script.Parent.Toast)

local rgb = Color3.fromRGB

local ON_COLOR = rgb(62, 142, 92)
local OFF_COLOR = rgb(150, 62, 56)
local BUTTON_COLOR = rgb(70, 73, 84)
local FILL_COLOR = rgb(196, 146, 30)
local LOW_COLOR = rgb(176, 58, 48)
local UPDATE_TIME = 0.1

-- On phones everything is smaller and more to the right, beside the bars.
local SMALL_SCREEN = 500 -- pixels high, as in Client.NeedsBars
local SMALL_SHIFT = 44

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("FlashlightAction") :: RemoteEvent

local FlashlightPanel = {}

local function getFlashlight(): Instance?
	local backpack = player:FindFirstChildOfClass("Backpack")
	return backpack and backpack:FindFirstChild("Flashlight")
end

local function getCharge(tool: Instance?): number
	return (tool and tool:GetAttribute("Charge") or 0) :: number
end

-- Takes the flashlight or a battery, or puts it away. The slot is the place in the
-- backpack the battery comes from; without it, any place.
function FlashlightPanel.pick(name: string, slot: string?)
	local character = player.Character
	if not character then
		return
	end
	if name == "Battery" then
		if character:GetAttribute("Action") then
			Toast.show("Get up first")
			return
		end
		remote:FireServer("Battery", slot)
	else
		remote:FireServer("Take")
	end
end

local function setLight(isOn: boolean)
	if isOn and getCharge(getFlashlight()) <= 0 then
		Toast.show("The battery is empty. Put in another one")
	end
	remote:FireServer(if isOn then "On" else "Off")
end

local function switch()
	if getCharge(getFlashlight()) > 99.5 then
		Toast.show("The battery in the flashlight is full")
		return
	end
	remote:FireServer("Switch")
end

function FlashlightPanel.start()
	local gui = player:WaitForChild("PlayerGui"):WaitForChild("FlashlightHud")
	local panels = gui:WaitForChild("Panels") :: any
	local light = panels:WaitForChild("Light") :: any
	local battery = panels:WaitForChild("Battery") :: any
	local onButton = light:WaitForChild("OnButton") :: TextButton
	local offButton = light:WaitForChild("OffButton") :: TextButton
	local switchButton = battery:WaitForChild("SwitchButton") :: TextButton

	local place = panels.Position
	local function updateSizes()
		local isSmall = gui.AbsoluteSize.Y < SMALL_SCREEN
		panels.Position = if isSmall then place + UDim2.fromOffset(SMALL_SHIFT, 50) else place
		panels.UIListLayout.Padding = UDim.new(0, if isSmall then 4 else 8)
		for _, panel in { light, battery } do
			panel.Size = UDim2.fromOffset(0, if isSmall then 40 else 52)
			panel.Track.Size = UDim2.fromOffset(if isSmall then 130 else 190, if isSmall then 32 else 36)
			panel.Track.Label.TextSize = if isSmall then 12 else 16
		end
		for button, width in { [onButton] = 70, [offButton] = 70, [switchButton] = 148 } do
			button.Size = UDim2.fromOffset(if isSmall then width * 0.7 else width, if isSmall then 32 else 36)
			button.TextSize = if isSmall then 12 else 16
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateSizes)
	updateSizes()

	onButton.Activated:Connect(function()
		setLight(true)
	end)
	offButton.Activated:Connect(function()
		setLight(false)
	end)
	switchButton.Activated:Connect(switch)

	local action = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("ItemContext"):WaitForChild("Light") :: InputAction
	local binding = action:WaitForChild("Keyboard") :: InputBinding
	action.Pressed:Connect(function()
		local character = player.Character
		if character and character:GetAttribute("Flashlight") then
			setLight(not character:GetAttribute("FlashlightOn"))
		end
	end)

	local function show(panel: any, name: string, charge: number)
		local left = math.ceil(charge / 100 * Config.BatteryTime)
		panel.Track.Label.Text = string.format("%s %d%%   %d:%02d", name, math.ceil(charge), left // 60, left % 60)
		panel.Track.Fill.Size = UDim2.fromScale(charge / 100, 1)
		panel.Track.Fill.BackgroundColor3 = if charge <= Config.LowCharge then LOW_COLOR else FILL_COLOR
	end

	local before = 100
	while true do
		local character = player.Character
		local flashlight = getFlashlight()
		local charge = getCharge(flashlight)
		local isTaken = character ~= nil and flashlight ~= nil and character:GetAttribute("Flashlight") == true
		light.Visible = isTaken
		if character and isTaken then
			local isOn = character:GetAttribute("FlashlightOn") == true
			show(light, "Light", charge)
			onButton.BackgroundColor3 = if isOn then ON_COLOR else BUTTON_COLOR
			offButton.BackgroundColor3 = if isOn then BUTTON_COLOR else OFF_COLOR
			local hasKeys = UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
			local key = UserInputService:GetStringForKeyCode(binding.KeyCode)
			onButton.Text = if hasKeys and not isOn then `{key}  On` else "On"
			offButton.Text = if hasKeys and isOn then `{key}  Off` else "Off"
			if charge <= 0 and before > 0 then
				Toast.show("The flashlight battery is empty")
			elseif charge <= Config.LowCharge and before > Config.LowCharge then
				Toast.show("The flashlight battery is getting low")
			end
		end
		before = charge

		local held = character and character:FindFirstChildOfClass("Tool")
		local hasBattery = held ~= nil and held.Name == "Battery" and flashlight ~= nil
		battery.Visible = hasBattery
		if character and hasBattery then
			local isSwitching = character:GetAttribute("SwitchingBattery") == true
			show(battery, "Battery", getCharge(held))
			switchButton.Text = if isSwitching then "Switching..." else "Switch battery"
			switchButton.BackgroundColor3 = if isSwitching then BUTTON_COLOR else ON_COLOR
		end
		task.wait(UPDATE_TIME)
	end
end

return FlashlightPanel
