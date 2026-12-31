-- The tools a cutscene is made with: actors that walk and play movements, camera
-- shots, words at the bottom, sounds, fades and shakes. Everything exists only on
-- this player's computer, and Stage:clean() takes all of it away again. What
-- happens in the cutscene is in Client.Opening.
local ContentProvider = game:GetService("ContentProvider")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local rgb = Color3.fromRGB
local at = CFrame.new
local v3 = Vector3.new

local BAR = 0.11 -- share of the screen each black bar takes
local STEP = "Cutscene"
local SWAY = 0.0035 -- how much the camera moves by itself, as if held by hand

local Stage = {}
Stage.__index = Stage

local Actor = {}
Actor.__index = Actor

local function smooth(share)
	share = math.clamp(share, 0, 1)
	return share * share * (3 - 2 * share)
end
Stage.smooth = smooth

---------------------------------------------------------------- actors

-- Puts the feet on this frame.
function Actor:place(frame)
	self.frame = frame
	self.path = nil
	self.follow = nil
	self.model:PivotTo(frame * self.offset)
	return self
end

function Actor:put(position, lookAt)
	local target = v3(lookAt.X, position.Y, lookAt.Z)
	return self:place(CFrame.lookAt(position, target))
end

-- Walks along the points, and stops at the last one. Returns how long it takes.
function Actor:go(points, speed)
	local path = { self.frame.Position }
	table.move(points, 1, #points, 2, path)
	local length = 0
	for i = 2, #path do
		length += (path[i] - path[i - 1]).Magnitude
	end
	self.follow = nil
	self.path = { points = path, index = 1, along = 0, speed = speed }
	return length / speed
end

-- Stays where the function says, every frame (in a car, for example).
function Actor:stick(getFrame)
	self.path = nil
	self.follow = getFrame
	return self
end

-- options: fade, speed, from (seconds), to (stops there), loop, weight, keep
function Actor:play(id, options)
	options = options or {}
	local fade = options.fade or 0.2
	if not options.keep then
		for track in self.playing do
			track:Stop(fade)
		end
		table.clear(self.playing)
	end
	local track = self.tracks[id]
	if not track then
		local animation = Instance.new("Animation")
		animation.AnimationId = `rbxassetid://{id}`
		track = self.animator:LoadAnimation(animation)
		self.tracks[id] = track
	end
	track.Priority = if options.keep then Enum.AnimationPriority.Action2 else Enum.AnimationPriority.Action
	track.Looped = options.loop == true
	track:Play(fade, options.weight or 1, options.speed or 1)
	if options.from then
		track.TimePosition = options.from
	end
	self.playing[track] = { to = options.to, loop = options.loop }
	return track
end

function Actor:stop(fade)
	for track in self.playing do
		track:Stop(fade or 0.2)
	end
	table.clear(self.playing)
end

function Actor:run(points, speed, id)
	self:play(id or self.stage.RUN, { loop = true, speed = speed / (if id then 12 else 15) })
	return self:go(points, speed)
end

-- Moves the mouth, if the face can.
function Actor:speak(seconds)
	self.speaksUntil = os.clock() + seconds
end

function Actor:face(properties)
	if self.controls then
		for name, value in properties do
			pcall(function()
				self.controls[name] = value
			end)
		end
	end
end

-- Moves up or down until the lowest part of the body touches the ground, for
-- movements that sit or lie on it.
function Actor:ground(isGrounded)
	self.isGrounded = isGrounded
	self.lift = 0
	return self
end

function Actor:settle(dt)
	local lowest = math.huge
	for _, name in { "UpperTorso", "LowerTorso", "LeftFoot", "RightFoot", "LeftLowerLeg", "RightLowerLeg" } do
		local part = self.model:FindFirstChild(name)
		if part then
			local frame, half = part.CFrame, part.Size / 2
			local down = math.abs(frame.RightVector.Y) * half.X + math.abs(frame.UpVector.Y) * half.Y + math.abs(frame.LookVector.Y) * half.Z
			lowest = math.min(lowest, frame.Y - down)
		end
	end
	if lowest < math.huge then
		self.lift += (self.frame.Y - lowest) * (1 - math.exp(-14 * dt))
	end
end

-- Holds a thing in a hand. "frame" is the place in the hand.
function Actor:hold(thing, frame, hand)
	self.held[thing] = { part = self.model:FindFirstChild(hand or "RightHand"), frame = frame }
	return self
end

function Actor:letGo(thing)
	self.held[thing] = nil
end

function Actor:destroy()
	self.stage.actors[self] = nil
	self.model:Destroy()
end

function Actor:update(dt)
	local path = self.path
	if path then
		local points = path.points
		path.along += path.speed * dt
		while path.index < #points do
			local length = (points[path.index + 1] - points[path.index]).Magnitude
			if path.along < length then
				break
			end
			path.along -= length
			path.index += 1
		end
		if path.index >= #points then
			self.path = nil
			self.frame = at(points[#points]) * self.frame.Rotation
		else
			local a, b = points[path.index], points[path.index + 1]
			local way = v3(b.X - a.X, 0, b.Z - a.Z)
			local position = a:Lerp(b, path.along / (b - a).Magnitude)
			local rotation = self.frame.Rotation
			if way.Magnitude > 0.01 then
				rotation = rotation:Lerp(CFrame.lookAt(Vector3.zero, way), 1 - math.exp(-12 * dt))
			end
			self.frame = at(position) * rotation
		end
	elseif self.follow then
		self.frame = self.follow()
	end
	if self.isGrounded then
		self:settle(dt)
	end
	self.model:PivotTo(at(0, self.lift, 0) * self.frame * self.offset)

	for track, info in self.playing do
		-- The last pose stays.
		if not info.loop and track.Length > 0 and track.TimePosition >= (info.to or track.Length - 0.06) then
			track:AdjustSpeed(0)
		end
	end
	if self.controls and self.speaksUntil then
		local now = os.clock()
		if now < self.speaksUntil then
			self.controls.JawDrop = math.abs(math.sin(now * 9) * math.sin(now * 3.7 + 1)) * 0.75
		else
			self.controls.JawDrop = 0
			self.speaksUntil = nil
		end
	end
end

function Actor:updateHeld()
	for thing, info in self.held do
		if info.part then
			thing:PivotTo(info.part.CFrame * info.frame)
		end
	end
end

---------------------------------------------------------------- the stage

local function createGui(onSkip)
	local gui = Instance.new("ScreenGui")
	gui.Name = "CutsceneScreen"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 100

	local function frame(name, anchor, position, size, color, order)
		local new = Instance.new("Frame")
		new.Name = name
		new.AnchorPoint = anchor
		new.Position = position
		new.Size = size
		new.BackgroundColor3 = color
		new.BorderSizePixel = 0
		new.ZIndex = order
		new.Parent = gui
		return new
	end
	local cover = frame("Cover", Vector2.zero, UDim2.new(), UDim2.fromScale(1, 1), Color3.new(), 5)
	frame("Top", Vector2.zero, UDim2.new(), UDim2.fromScale(1, BAR), Color3.new(), 6)
	frame("Bottom", Vector2.new(0, 1), UDim2.fromScale(0, 1), UDim2.fromScale(1, BAR), Color3.new(), 6)

	local words = Instance.new("TextLabel")
	words.Name = "Words"
	words.AnchorPoint = Vector2.new(0.5, 1)
	words.Position = UDim2.new(0.5, 0, 1 - BAR, -10)
	words.Size = UDim2.new(0.86, 0, 0, 0)
	words.AutomaticSize = Enum.AutomaticSize.Y
	words.BackgroundTransparency = 1
	words.TextColor3 = Color3.new(1, 1, 1)
	words.Font = Enum.Font.GothamMedium
	words.TextSize = 24
	words.TextWrapped = true
	words.RichText = true
	words.Text = ""
	words.ZIndex = 8
	words.Parent = gui
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(1300, math.huge)
	limit.Parent = words
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.new()
	stroke.Thickness = 2
	stroke.Transparency = 0.25
	stroke.Parent = words

	local caption = Instance.new("TextLabel")
	caption.Name = "Caption"
	caption.AnchorPoint = Vector2.new(0, 0)
	caption.Position = UDim2.new(0.05, 0, BAR, 18)
	caption.Size = UDim2.new(0.8, 0, 0, 36)
	caption.BackgroundTransparency = 1
	caption.TextColor3 = Color3.new(1, 1, 1)
	caption.TextTransparency = 1
	caption.TextXAlignment = Enum.TextXAlignment.Left
	caption.Font = Enum.Font.GothamBold
	caption.TextSize = 26
	caption.Text = ""
	caption.ZIndex = 8
	caption.Parent = gui

	local skip = Instance.new("TextButton")
	skip.Name = "Skip"
	skip.AnchorPoint = Vector2.new(1, 0.5)
	skip.Position = UDim2.new(1, -18, 1 - BAR / 2, 0)
	skip.Size = UDim2.fromOffset(104, 40)
	skip.BackgroundColor3 = rgb(44, 46, 54)
	skip.BackgroundTransparency = 0.1
	skip.BorderSizePixel = 0
	skip.TextColor3 = Color3.new(1, 1, 1)
	skip.Font = Enum.Font.GothamBold
	skip.TextSize = 17
	skip.Text = "Skip"
	skip.ZIndex = 9
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = skip
	skip.Activated:Connect(onSkip)
	skip.Parent = gui

	local function layOut()
		local height = gui.AbsoluteSize.Y
		local small = height < 500
		words.TextSize = math.clamp(math.floor(height * 0.037), 17, 40)
		caption.TextSize = math.clamp(math.floor(height * 0.042), 18, 46)
		skip.Size = if small then UDim2.fromOffset(84, 32) else UDim2.fromOffset(104, 40)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layOut)
	layOut()
	return gui, cover, words, caption
end

function Stage.new(onSkip)
	local self = setmetatable({}, Stage)
	self.RUN, self.WALK, self.IDLE, self.SIT = 913376220, 913402848, 507766388, 94613268776174
	self.folder = Instance.new("Folder")
	self.folder.Name = "Cutscene"
	self.folder.Parent = workspace
	self.actors = {}
	self.updates = {}
	self.threads = {}
	self.things = { self.folder }
	self.shake = 0
	self.view = nil
	self.shotAt = os.clock()
	self.gui, self.cover, self.words, self.captionLabel = createGui(onSkip)
	table.insert(self.things, self.gui)

	local function effect(class, properties)
		local new = Instance.new(class)
		for name, value in properties do
			new[name] = value
		end
		new.Parent = Lighting
		table.insert(self.things, new)
		return new
	end
	self.blur = effect("BlurEffect", { Size = 0 })
	self.color = effect("ColorCorrectionEffect", { Contrast = 0.08, Saturation = -0.08 })
	self.depth = effect("DepthOfFieldEffect", { Enabled = false, FarIntensity = 0.35, NearIntensity = 0.15 })

	-- All sounds go through one volume.
	self.volume = Instance.new("AudioFader")
	self.volume.Parent = SoundService
	local output = Instance.new("AudioDeviceOutput")
	output.Parent = self.volume
	self:wire(self.volume, output)
	table.insert(self.things, self.volume)

	RunService:BindToRenderStep(STEP, Enum.RenderPriority.Camera.Value + 20, function(dt)
		self:update(math.min(dt, 0.1))
	end)
	return self
end

function Stage:update(dt)
	for actor in self.actors do
		actor:update(dt)
	end
	for update in self.updates do
		update(dt)
	end
	for actor in self.actors do
		actor:updateHeld()
	end
	if self.view then
		local t = os.clock() - self.shotAt
		local frame, fieldOfView = self.view(t)
		local now = os.clock()
		local sway = SWAY * (self.sway or 1)
		self.shake = math.max(self.shake - dt * self.shake * 2.6 - dt * 0.02, 0)
		local shake = self.shake
		frame *= CFrame.Angles(
			math.noise(now * 0.7, 1) * sway * 2 + math.noise(now * 17, 4) * shake * 0.09,
			math.noise(now * 0.6, 2) * sway * 2 + math.noise(now * 19, 5) * shake * 0.09,
			math.noise(now * 0.5, 3) * sway + math.noise(now * 15, 6) * shake * 0.06
		)
		local camera = workspace.CurrentCamera
		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = frame
		camera.Focus = frame * at(0, 0, -20)
		camera.FieldOfView = fieldOfView or 50
	end
end

function Stage:actor(source, feet)
	local model = source:Clone()
	feet = feet or model:GetAttribute("Feet") or 3
	local actor = setmetatable({
		stage = self,
		model = model,
		feet = feet, -- from the soles to the middle of the root
		-- The pivot of some models is at their feet, of others in their middle.
		offset = at(0, feet, 0) * model.HumanoidRootPart.CFrame:ToObjectSpace(model:GetPivot()),
		lift = 0,
		tracks = {},
		playing = {},
		held = {},
		frame = CFrame.identity,
		controls = model:FindFirstChildWhichIsA("FaceControls", true),
	}, Actor)
	model.Parent = self.folder
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	humanoid.EvaluateStateMachine = false
	actor.animator = humanoid:FindFirstChildOfClass("Animator")
	self.actors[actor] = true
	return actor
end

-- Runs every frame until the returned function is called.
function Stage:every(update)
	self.updates[update] = true
	return function()
		self.updates[update] = nil
	end
end

-- Something that happens at the same time
function Stage:spawn(work, ...)
	local thread = task.spawn(work, ...)
	table.insert(self.threads, thread)
	return thread
end

function Stage:after(seconds, work)
	table.insert(self.threads, task.delay(seconds, work))
end

---------------------------------------------------------------- the camera

-- The view is a function of the seconds since the shot began.
function Stage:shot(view, look)
	look = look or {}
	self.view = view
	self.shotAt = os.clock()
	self.sway = look.sway or 1
	self.depth.Enabled = look.focus ~= nil
	if look.focus then
		self.depth.FocusDistance = look.focus
		self.depth.InFocusRadius = look.sharp or look.focus * 0.6
	end
end

-- A camera that goes from one place to another while it looks at a point
function Stage.dolly(from, lookFrom, to, lookTo, seconds, fov, fovTo)
	return function(t)
		local share = smooth(t / seconds)
		return CFrame.lookAt(from:Lerp(to, share), lookFrom:Lerp(lookTo, share)), fov + ((fovTo or fov) - fov) * share
	end
end

function Stage.still(from, look, fov)
	return Stage.dolly(from, look, from, look, 1, fov)
end

---------------------------------------------------------------- words

function Stage:say(who, color, text, seconds)
	local id = {}
	self.saying = id
	self.words.Text = if who then `<font color="#{color:ToHex()}"><b>{who}:</b></font> {text}` else text
	table.insert(self.threads, task.delay(seconds, function()
		if self.saying == id then
			self.words.Text = ""
		end
	end))
end

function Stage:caption(text, seconds)
	local label = self.captionLabel
	label.Text = text
	label.TextTransparency = 1
	TweenService:Create(label, TweenInfo.new(0.8), { TextTransparency = 0 }):Play()
	self:after(seconds, function()
		TweenService:Create(label, TweenInfo.new(0.8), { TextTransparency = 1 }):Play()
	end)
end

-- transparency 0 covers the screen
function Stage:fade(transparency, seconds, color)
	if color then
		self.cover.BackgroundColor3 = color
	end
	if seconds <= 0 then
		self.cover.BackgroundTransparency = transparency
		return
	end
	TweenService:Create(self.cover, TweenInfo.new(seconds, Enum.EasingStyle.Sine), { BackgroundTransparency = transparency }):Play()
end

function Stage:tween(thing, seconds, goal, style)
	local tween = TweenService:Create(thing, TweenInfo.new(seconds, style or Enum.EasingStyle.Sine), goal)
	tween:Play()
	return tween
end

---------------------------------------------------------------- sounds

function Stage:wire(source, target)
	local wire = Instance.new("Wire")
	wire.SourceInstance = source
	wire.TargetInstance = target
	wire.Parent = source
	return wire
end

-- options: volume, speed, loop, from, fade (seconds until it is loud)
function Stage:sound(id, options)
	options = options or {}
	local player = Instance.new("AudioPlayer")
	player.Asset = `rbxassetid://{id}`
	player.Looping = options.loop == true
	player.PlaybackSpeed = options.speed or 1
	local volume = options.volume or 0.6
	player.Volume = if options.fade then 0 else volume
	player.Parent = self.volume
	self:wire(player, options.through or self.volume)
	if options.from then
		player.TimePosition = options.from
	end
	player:Play()
	if options.fade then
		self:tween(player, options.fade, { Volume = volume })
	end
	if not options.loop then
		player.Ended:Once(function()
			player:Destroy()
		end)
	end
	return player
end

function Stage:silence(player, seconds)
	if not player or not player.Parent then
		return
	end
	self:tween(player, seconds, { Volume = 0 })
	task.delay(seconds + 0.1, function()
		player:Destroy()
	end)
end

---------------------------------------------------------------- loading and the end

function Stage:load(animations, things, sounds, seconds)
	local list = table.clone(things)
	for _, id in animations do
		local animation = Instance.new("Animation")
		animation.AnimationId = `rbxassetid://{id}`
		table.insert(list, animation)
	end
	for _, id in sounds do
		local player = Instance.new("AudioPlayer")
		player.Asset = `rbxassetid://{id}`
		table.insert(list, player)
	end
	local isDone = false
	self:spawn(function()
		ContentProvider:PreloadAsync(list)
		isDone = true
	end)
	local finish = os.clock() + seconds
	while not isDone and os.clock() < finish do
		task.wait()
	end
end

function Stage:clean()
	RunService:UnbindFromRenderStep(STEP)
	for _, thread in self.threads do
		if coroutine.status(thread) ~= "dead" and thread ~= coroutine.running() then
			pcall(task.cancel, thread)
		end
	end
	for _, thing in self.things do
		thing:Destroy()
	end
	table.clear(self.actors)
	table.clear(self.updates)
end

-- The body of the player, to act in the cutscene
function Stage:copyCharacter()
	local character = Players.LocalPlayer.Character
	character.Archivable = true
	local copy = character:Clone()
	copy.Name = "Hero"
	for _, thing in copy:GetDescendants() do
		if thing:IsA("LuaSourceContainer") or thing:IsA("BillboardGui") or thing:IsA("ForceField") or thing:IsA("Highlight") then
			thing:Destroy()
		end
	end
	for _, thing in copy:GetChildren() do
		if thing:IsA("Tool") or thing:IsA("Model") or thing:IsA("Folder") then
			thing:Destroy()
		end
	end
	for _, tag in copy:GetTags() do
		copy:RemoveTag(tag)
	end
	for _, part in copy:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
			part.Anchored = false
		end
	end
	local root = copy:FindFirstChild("HumanoidRootPart")
	root.Anchored = true
	copy.PrimaryPart = root
	local humanoid = copy:FindFirstChildOfClass("Humanoid")
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		animator:Destroy()
	end
	Instance.new("Animator").Parent = humanoid
	return copy, humanoid.HipHeight + root.Size.Y / 2
end

return Stage
