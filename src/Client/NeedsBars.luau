--!strict
-- The hunger, thirst and energy bars above the health bar. A bar turns red when it
-- gets low. The values are attributes of the character, see NeedsService.
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local FULL = 100
local LOW = 20
local LOW_COLOR = Color3.fromRGB(196, 58, 58)
local COLORS: { [string]: Color3 } = {
	Hunger = Color3.fromRGB(196, 104, 44),
	Thirst = Color3.fromRGB(52, 120, 190),
	Energy = Color3.fromRGB(160, 130, 28),
}
local EASE = TweenInfo.new(0.5, Enum.EasingStyle.Linear)

-- From top to bottom; Bar is the health.
local ORDER = { "Hunger", "Thirst", "Energy", "Bar" }
local HEIGHT, SPACING = 36, 42 -- pixels; spacing is from one bar to the next
local SMALL_HEIGHT, SMALL_SPACING = 26, 28
local SMALL_SCREEN = 500 -- pixels high; phones are lower than this

local player = Players.LocalPlayer

local NeedsBars = {}

function NeedsBars.start()
	local gui = player:WaitForChild("PlayerGui"):WaitForChild("HealthHud") :: ScreenGui

	-- At the bottom left, but at the top left on a phone, where the guns and items
	-- need the bottom.
	local function place()
		local small = gui.AbsoluteSize.Y < SMALL_SCREEN
		for i, name in ORDER do
			local bar = gui:WaitForChild(name) :: Frame
			bar.Size = UDim2.fromOffset(bar.Size.X.Offset, if small then SMALL_HEIGHT else HEIGHT)
			bar.Position = if small
				then UDim2.fromOffset(20, 2 + SMALL_SPACING * i)
				else UDim2.new(0, 20, 1, -64 - SPACING * (#ORDER - i))
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(place)
	place()

	local function onCharacter(character: Model)
		for need, color in COLORS do
			local bar = gui:WaitForChild(need)
			local fill = bar:WaitForChild("Track"):WaitForChild("Fill") :: Frame
			local label = bar:WaitForChild("Label") :: TextLabel
			local function update()
				local value = (character:GetAttribute(need) or FULL) :: number
				label.Text = `{need} {math.ceil(value)}%`
				fill.Visible = value > 0
				fill.BackgroundColor3 = if value > LOW then color else LOW_COLOR
				TweenService:Create(fill, EASE, { Size = UDim2.fromScale(value / FULL, 1) }):Play()
			end
			character:GetAttributeChangedSignal(need):Connect(update)
			update()
		end
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

return NeedsBars
