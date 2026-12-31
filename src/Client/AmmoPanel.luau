--!strict
-- Shows how many bullets are in the gun in the hand and how many are left for it in the
-- backpack, with a button to reload (or the R key). An empty gun reloads by itself, see
-- Server.ShootingService. The looks are in StarterGui.BackpackHud.AmmoPanel.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Ammo = require(Shared:WaitForChild("Ammo"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Toast = require(script.Parent.Toast)

local rgb = Color3.fromRGB

local FILL_COLOR = rgb(176, 134, 52)
local LOW_COLOR = rgb(176, 58, 48)
local RELOAD_COLOR = rgb(62, 142, 92)
local BUTTON_COLOR = rgb(70, 73, 84)
local BUTTON_ON_COLOR = rgb(62, 142, 92)
local LOW_SHARE = 0.25 -- of a full gun
local GAP = 8 -- pixels to the Backpack button
local LOW_SCREEN = 500 -- pixels; on a screen this low the bars are at the top
local BARS_WIDTH = 230 -- pixels, of the bars at the left on other screens
local SMALLEST = 0.65

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Reload") :: RemoteEvent

local AmmoPanel = {}

local function getGun(): (Tool?, GameConfig.Weapon?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local tool = character and character:FindFirstChildOfClass("Tool")
	local weapon = tool and GameConfig.Weapons[tool.Name]
	if not humanoid or humanoid.Health <= 0 or not weapon or not Ammo.usesBullets(weapon) then
		return nil, nil
	end
	return tool, weapon
end

local function getLabel(name: string): string
	local item = GameConfig.Backpack.Items[name]
	return if item then item.Label else name
end

local function sayEmpty(tool: Tool)
	Toast.show(`No bullets left for the {getLabel(tool.Name)}. Take another weapon`)
end

-- True if these bullets are for the gun in the hand.
function AmmoPanel.fits(ammo: string): boolean
	local _, weapon = getGun()
	return weapon ~= nil and weapon.Ammo == ammo
end

-- Reloads the gun in the hand, or says why not.
function AmmoPanel.reload()
	local tool, weapon = getGun()
	local character = player.Character
	if not tool or not weapon or not character then
		Toast.show("Take a gun first")
	elseif character:GetAttribute("Reloading") or character:GetAttribute("WeaponMotion") then
		return
	elseif Ammo.getLoaded(tool) >= (weapon.Magazine :: number) then
		Toast.show(`The {getLabel(tool.Name)} is full`)
	elseif Ammo.getReserve(player, weapon) <= 0 then
		Toast.show(`No bullets left for the {getLabel(tool.Name)} in the backpack`)
	else
		remote:FireServer()
	end
end

function AmmoPanel.start()
	local gui = player:WaitForChild("PlayerGui"):WaitForChild("BackpackHud") :: any
	local panel = gui:WaitForChild("AmmoPanel")
	local openButton = gui:WaitForChild("OpenButton")
	local track, button = panel:WaitForChild("Track"), panel:WaitForChild("ReloadButton")
	local action = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("ItemContext"):WaitForChild("Reload") :: InputAction
	local binding = action:WaitForChild("Keyboard") :: InputBinding

	-- To the left of the Backpack button, which moves with the size of the screen
	local function place()
		local at = openButton.Position
		local aside = openButton.Size.X.Offset / 2 + GAP
		panel.Position = UDim2.new(at.X.Scale, at.X.Offset - aside, at.Y.Scale, at.Y.Offset + 4)
		local size = gui.AbsoluteSize
		local free = size.X / 2 - aside - (if size.Y < LOW_SCREEN then GAP else BARS_WIDTH)
		panel.UIScale.Scale = math.clamp(free / panel.Size.X.Offset, SMALLEST, 1)
	end
	openButton:GetPropertyChangedSignal("Position"):Connect(place)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(place)
	place()

	local function showKey()
		local hasKeys = UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
		local key = UserInputService:GetStringForKeyCode(binding.KeyCode)
		button.Text = if hasKeys then `{key}  Reload` else "Reload"
	end
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(showKey)
	showKey()

	action.Pressed:Connect(AmmoPanel.reload)
	button.Activated:Connect(AmmoPanel.reload)

	local reloadStart: number? = nil
	local warned: Tool? = nil
	RunService.Heartbeat:Connect(function()
		local tool, weapon = getGun()
		panel.Visible = tool ~= nil and openButton.Visible
		if not tool or not weapon then
			reloadStart = nil
			warned = nil
			return
		end
		local loaded, magazine = Ammo.getLoaded(tool), weapon.Magazine :: number
		local reserve = Ammo.getReserve(player, weapon)
		local steps = (player.Character :: Model):GetAttribute("Reloading") :: number?
		reloadStart = if steps then reloadStart or os.clock() else nil

		-- A magazine fills the bar slowly; single bullets fill it one by one.
		local share = loaded / magazine
		if steps and reloadStart and not weapon.OneByOne then
			share = (os.clock() - reloadStart) / Ammo.getReloadTime(weapon, steps)
		end
		track.Fill.Size = UDim2.fromScale(math.clamp(share, 0, 1), 1)
		track.Fill.BackgroundColor3 = if steps then RELOAD_COLOR elseif share <= LOW_SHARE then LOW_COLOR else FILL_COLOR
		track.Label.Text = `{loaded} / {reserve}`
		local canReload = not steps and loaded < magazine and reserve > 0
		button.BackgroundColor3 = if canReload then BUTTON_ON_COLOR else BUTTON_COLOR

		if loaded > 0 or reserve > 0 then
			warned = nil
		elseif warned ~= tool then
			warned = tool
			sayEmpty(tool)
		end
	end)
end

return AmmoPanel
