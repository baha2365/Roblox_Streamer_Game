--!strict
-- A small health bar with the number above every living zombie, unless it sleeps.
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")

local FULL_COLOR = Color3.fromRGB(62, 142, 92)
local MIDDLE_COLOR = Color3.fromRGB(206, 140, 40)
local LOW_COLOR = Color3.fromRGB(196, 58, 58)
local BAR_COLOR = Color3.fromRGB(44, 46, 54)
local EASE = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TAG = "Zombie" -- ZombieService removes it when the zombie dies

local bars: { [Instance]: BillboardGui } = {}

local ZombieHealth = {}

local function round(gui: GuiObject)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = gui
end

local function add(zombie: Instance)
	local humanoid = zombie:WaitForChild("Humanoid", 10) :: Humanoid?
	local head = zombie:WaitForChild("Head", 10) :: BasePart?
	if not humanoid or not head or bars[zombie] or not zombie:HasTag(TAG) then
		return
	end

	local gui = Instance.new("BillboardGui")
	gui.Name = "HealthBar"
	gui.Size = UDim2.fromOffset(64, 16)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 2.4, 0)
	gui.Adornee = head

	local back = Instance.new("Frame")
	back.Name = "Back"
	back.Size = UDim2.fromScale(1, 1)
	back.BackgroundColor3 = BAR_COLOR
	back.BackgroundTransparency = 0.15
	back.BorderSizePixel = 0
	round(back)
	back.Parent = gui

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.Position = UDim2.fromOffset(2, 2)
	track.Size = UDim2.new(1, -4, 1, -4)
	track.BackgroundTransparency = 1
	track.Parent = back

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BorderSizePixel = 0
	round(fill)
	fill.Parent = track

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextSize = 12
	label.FontFace = Font.fromName("GothamSSm", Enum.FontWeight.Bold)
	label.Parent = back

	local function update()
		local share = math.clamp(humanoid.Health / math.max(humanoid.MaxHealth, 1), 0, 1)
		label.Text = tostring(math.max(math.ceil(humanoid.Health), 0))
		fill.Visible = share > 0
		fill.BackgroundColor3 = if share > 0.6 then FULL_COLOR elseif share > 0.3 then MIDDLE_COLOR else LOW_COLOR
		TweenService:Create(fill, EASE, { Size = UDim2.fromScale(share, 1) }):Play()
	end
	humanoid.HealthChanged:Connect(update)
	update()

	local function showAwake()
		back.Visible = not zombie:GetAttribute("Asleep")
	end
	zombie:GetAttributeChangedSignal("Asleep"):Connect(showAwake)
	showAwake()

	bars[zombie] = gui
	gui.Parent = head
end

local function remove(zombie: Instance)
	local gui = bars[zombie]
	if gui then
		bars[zombie] = nil
		gui:Destroy()
	end
end

function ZombieHealth.start()
	CollectionService:GetInstanceAddedSignal(TAG):Connect(add)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(remove)
	for _, zombie in CollectionService:GetTagged(TAG) do
		task.spawn(add, zombie)
	end
end

return ZombieHealth
