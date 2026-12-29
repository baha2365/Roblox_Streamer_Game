--!strict
-- Shows this player's health and how long vitamins still make it grow faster,
-- flashes red when a zombie hits, and brings the
-- camera back to the character after a restart.
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")

local CameraController = require(script.Parent.CameraController)
local Toast = require(script.Parent.Toast)

local FULL_COLOR = Color3.fromRGB(62, 142, 92)
local MIDDLE_COLOR = Color3.fromRGB(206, 140, 40)
local LOW_COLOR = Color3.fromRGB(196, 58, 58)
local BAR_COLOR = Color3.fromRGB(44, 46, 54)
local HIT_COLOR = Color3.fromRGB(230, 60, 60)
local HIT_SIZE = 1 -- losing less than this at once is hunger or thirst, not a hit
local EASE = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local player = Players.LocalPlayer

local HealthBar = {}

function HealthBar.start()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false) -- this one replaces it

	local bar = player:WaitForChild("PlayerGui"):WaitForChild("HealthHud"):WaitForChild("Bar") :: Frame
	local fill = bar:WaitForChild("Track"):WaitForChild("Fill") :: Frame
	local label = bar:WaitForChild("Label") :: TextLabel

	local function onCharacter(character: Model)
		local humanoid = character:WaitForChild("Humanoid") :: Humanoid
		local last = humanoid.Health

		local function updateText()
			local text = `Health {math.ceil(humanoid.Health)} / {math.ceil(humanoid.MaxHealth)}`
			local finish = (character:GetAttribute("HealthGrowthUntil") or 0) :: number
			local left = math.ceil(finish - workspace:GetServerTimeNow())
			if left > 0 then
				local growth = character:GetAttribute("HealthGrowth")
				text ..= string.format("   x%s  %d:%02d", tostring(growth), left // 60, left % 60)
			end
			label.Text = text
			return left > 0
		end

		local function update()
			local health = humanoid.Health
			local share = math.clamp(health / math.max(humanoid.MaxHealth, 1), 0, 1)
			updateText()
			fill.Visible = share > 0
			TweenService:Create(fill, EASE, {
				Size = UDim2.fromScale(share, 1),
				BackgroundColor3 = if share > 0.6 then FULL_COLOR elseif share > 0.3 then MIDDLE_COLOR else LOW_COLOR,
			}):Play()
			if last - health >= HIT_SIZE then
				bar.BackgroundColor3 = HIT_COLOR
				TweenService:Create(bar, EASE, { BackgroundColor3 = BAR_COLOR }):Play()
				local flash = Instance.new("Highlight")
				flash.Name = "HitFlash"
				flash.FillColor = HIT_COLOR
				flash.FillTransparency = 0.4
				flash.OutlineTransparency = 1
				flash.DepthMode = Enum.HighlightDepthMode.Occluded
				flash.Parent = character
				Debris:AddItem(flash, 0.15)
			end
			last = health
		end
		humanoid.HealthChanged:Connect(update)
		humanoid:GetPropertyChangedSignal("MaxHealth"):Connect(update)
		local counting = false
		character:GetAttributeChangedSignal("HealthGrowthUntil"):Connect(function()
			if counting then
				return
			end
			counting = true
			while player.Character == character and updateText() do
				task.wait(0.25)
			end
			counting = false
		end)
		humanoid.Died:Once(function()
			local need = character:GetAttribute("DiedOf")
			Toast.show(if need then `You died of {need}!` else "The zombies got you!")
		end)
		update()
	end

	player.CharacterAdded:Connect(function(character)
		CameraController.center()
		onCharacter(character)
	end)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

return HealthBar
