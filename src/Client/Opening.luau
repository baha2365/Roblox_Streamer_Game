-- The cutscene at the beginning: a man comes home from work and takes his wife
-- and his daughter to the airport. They get away, he doesn't. He hides in the cargo
-- office, and there the game begins.
--
-- It is played on the computer of each player who joins, with actors and places
-- that only exist there (ReplicatedStorage.Opening, made by
-- ServerStorage.OpeningBuilder). The airport itself is real: Workspace.Airport.
-- The scenes are the functions below, in their order. To look at one of them, set
-- the attribute OpeningScene of Workspace to its number before playing; 0 leaves
-- the cutscene out.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local ClickToMove = require(script.Parent.ClickToMove)
local Cutscene = require(script.Parent.Cutscene)
local Stage = require(script.Parent.Stage)
local DayCycle = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("DayCycle"))

local player = Players.LocalPlayer
local rgb = Color3.fromRGB
local at = CFrame.new
local turn = CFrame.Angles
local v3 = Vector3.new
local PI = math.pi
local dolly, still, smooth = Stage.dolly, Stage.still, Stage.smooth

-- Movements made for this cutscene
local TALK, BLAST, WAKE = 101352857679688, 104750956905634, 100593892252211
local WRESTLE, GRAB, SCAN = 128653433494595, 138605210875505, 118975647353185
local SLIDE, PANIC, ZOMBIE_BITE = 82519241684405, 86515246569501, 131248105069254
-- Movements of Roblox, and those the game uses for zombies
local WAVE, ZOMBIE_WALK, ZOMBIE_IDLE, ZOMBIE_HIT, ZOMBIE_RUN = 507770239, 616168032, 616158929, 522635514, 1083216690

-- Sounds: Pro Sound Effects and APM, which Roblox lets every game use
local SOUND = {
	evening = 1838461736, chase = 1847683623, sad = 1838635360, -- music
	door = 9120838740, tuning = 9118028719, static = 9118026602,
	carDoor = 9113204855, carStart = 9112952489, engine = 9118765433, skid = 9120399077,
	hit = 9113525391, fall = 9113480915, kick = 9117969687,
	growl = 9114628818, snarl = 9125476001, attack = 9125629454,
	scream1 = 9125905021, scream2 = 9125904961, scream3 = 9125905929, crowd = 9114360476,
	siren = 9118781307, scan = 9118777437,
	explosion = 9117876706, rubble = 9113223786, heart = 9119855896,
	plane = 9113226821, planeStart = 9117405036,
	shot = 9117399110,
}

local YOU, WIFE, DAUGHTER, SOLDIER, RADIO = rgb(140, 200, 255), rgb(255, 196, 92), rgb(255, 160, 190), rgb(158, 206, 130), rgb(230, 214, 180)

-- What the radio says. Each part is also shown as text.
local NEWS = {
	"Attention. Something bad is happening in the country.",
	"People are going crazy. They attack and eat each other.",
	"We are evacuating everyone.",
	"If you are alive, please come to the airport.",
}

local HOME = at(40, 0.4, -690)
local LANE_Z = -645 -- of the village street, for cars that go west
local GATE = v3(-560, 0.1, 54) -- the lane of the checkpoint
local FALL = v3(-576, 0.1, 53) -- where the blast throws him
local RUNWAY_X = -760
local PLANE_Z = 20

local Opening = {}

local stage
local wait = task.wait
local set -- the folder in ReplicatedStorage
local world = {} -- what is on the stage now
local music

local function home(x, y, z)
	return (HOME * at(x, y, z)).Position
end

-- The time of the day, which goes on slowly
local function setClock(from, to, seconds)
	if world.stopClock then
		world.stopClock()
		world.stopClock = nil
	end
	Cutscene.clock = from % 24
	if to then
		local start = os.clock()
		world.stopClock = stage:every(function()
			local share = math.min((os.clock() - start) / seconds, 1)
			Cutscene.clock = (from + (to - from) * share) % 24
		end)
	end
end

local function setMusic(id, volume, from)
	stage:silence(music, 1.5)
	music = if id then stage:sound(id, { volume = volume, loop = true, fade = 1.5, from = from }) else nil
end

---------------------------------------------------------------- the jeep and the plane

-- A vehicle whose frame is the ground below its middle
local function newVehicle(source)
	local model = source:Clone()
	local ground = at(model:GetPivot().Position) * at(0, -model:GetExtentsSize().Y / 2, 0)
	local parts, wheels = {}, {}
	local vehicle = { model = model, frame = CFrame.identity, spin = 0, speed = 0 }
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			local place = ground:ToObjectSpace(part.CFrame)
			if string.find(part.Name, "Wheel") then
				wheels[part] = place
			else
				parts[part] = place
			end
		end
	end
	function vehicle.add(part, place)
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Parent = model
		parts[part] = place
	end
	function vehicle.place(frame)
		vehicle.frame = frame
		for part, place in parts do
			part.CFrame = frame * place
		end
		for part, place in wheels do
			part.CFrame = frame * place * turn(-vehicle.spin, 0, 0)
		end
	end
	-- Goes along the points, turning into the way. "slow" is the share of the way
	-- on which it stops at the end.
	function vehicle.drive(points, speed, slow)
		local lengths, whole = {}, 0
		for i = 2, #points do
			lengths[i] = (points[i] - points[i - 1]).Magnitude
			whole += lengths[i]
		end
		local along = 0
		local rotation = CFrame.lookAt(points[1], points[2]).Rotation
		vehicle.place(at(points[1]) * rotation)
		vehicle.update = function(dt)
			local left = whole - along
			local now = speed
			if slow then
				now = speed * math.clamp(math.sqrt(math.max(left, 0) / (whole * slow)), 0.02, 1)
			end
			vehicle.speed = now
			along = math.min(along + now * dt, whole)
			vehicle.spin += now * dt / 1.9
			local rest = along
			for i = 2, #points do
				if rest <= lengths[i] or i == #points then
					local position = points[i - 1]:Lerp(points[i], math.min(rest / lengths[i], 1))
					rotation = rotation:Lerp(CFrame.lookAt(points[i - 1], points[i]).Rotation, 1 - math.exp(-6 * dt))
					local bump = math.noise(os.clock() * 5) * 0.12 * math.min(now / 30, 1)
					vehicle.place(at(position + v3(0, bump, 0)) * rotation * turn(math.noise(os.clock() * 4, 3) * 0.012, 0, 0))
					break
				end
				rest -= lengths[i]
			end
			if along >= whole then
				vehicle.speed = 0
				vehicle.update = nil
			end
		end
	end
	stage:every(function(dt)
		if vehicle.update then
			vehicle.update(dt)
		end
	end)
	-- Dark below it, or it seems to fly at night
	local shade = Instance.new("Part")
	shade.Size = v3(model:GetExtentsSize().X * 0.8, 0.04, model:GetExtentsSize().Z * 0.9)
	shade.Color = Color3.new()
	shade.Material = Enum.Material.SmoothPlastic
	shade.Transparency = 0.45
	shade.CastShadow = false
	if source.Name == "Jeep" then
		vehicle.add(shade, at(0, 0, 0))
	end
	model.Parent = stage.folder
	return vehicle
end

local function glow(size, color, shape)
	local part = Instance.new("Part")
	part.Size = size
	part.Color = color
	part.Material = Enum.Material.Neon
	part.Shape = shape or Enum.PartType.Block
	part.CastShadow = false
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	return part
end

local function light(parent, class, properties)
	local new = Instance.new(class)
	for name, value in properties do
		new[name] = value
	end
	new.Parent = parent
	return new
end

local function newJeep()
	local jeep = newVehicle(set.Jeep)
	jeep.lamps = {}
	jeep.model.Windows.Transparency = 0.82
	-- Lights reach only 60 studs, so there is another one farther ahead.
	local beam = glow(v3(0.2, 0.2, 0.2), rgb(255, 244, 214))
	beam.Transparency = 1
	jeep.add(beam, at(0, 8, -26) * turn(-0.12, 0, 0))
	jeep.lamps[1] = light(beam, "SpotLight", { Face = Enum.NormalId.Front, Angle = 70, Range = 60, Brightness = 2.4, Color = rgb(255, 240, 206) })
	for _, x in { -2.35, 2.35 } do
		local lamp = glow(v3(0.3, 1, 1), rgb(255, 244, 214), Enum.PartType.Cylinder)
		jeep.add(lamp, at(x, 5.2, -5.08) * turn(0, PI / 2, 0))
		jeep.lamps[#jeep.lamps + 1] = light(lamp, "SpotLight", { Face = Enum.NormalId.Right, Angle = 52, Range = 60, Brightness = 3, Color = rgb(255, 240, 206), Shadows = x < 0 })
		local back = glow(v3(0.7, 0.9, 0.2), rgb(255, 40, 30))
		jeep.add(back, at(x * 1.45, 4.7, 5.0))
	end
	local cabin = glow(v3(0.2, 0.2, 0.2), rgb(255, 220, 170))
	cabin.Transparency = 1
	jeep.add(cabin, at(0, 8.6, -1.6))
	light(cabin, "PointLight", { Range = 9, Brightness = 1.3, Color = rgb(255, 214, 160) })
	return jeep
end

-- Puts the family on the seats.
local function board(jeep)
	local seats = { [world.hero] = v3(-1.3, 6, -0.4), [world.wife] = v3(1.3, 6.15, -0.5), [world.daughter] = v3(0, 6.75, 1.1) }
	for actor, seat in seats do
		actor:play(stage.SIT, { fade = 0, to = 0 }) -- the first pose, looking ahead
		actor:stick(function()
			return jeep.frame * at(seat.X, seat.Y - actor.feet, seat.Z)
		end)
	end
end

local function newPlane()
	local plane = newVehicle(set.Plane)
	for i = 0, 6 do
		plane.add(glow(v3(0.2, 1.5, 1.3), rgb(255, 222, 160)), at(8.1, 27, -26 + i * 5))
	end
	local red = glow(v3(1, 1, 1), rgb(255, 50, 40), Enum.PartType.Ball)
	plane.add(red, at(0, 60, 41))
	light(red, "PointLight", { Range = 24, Brightness = 2, Color = rgb(255, 60, 50) })
	local white = glow(v3(1.2, 1.2, 0.4), rgb(240, 246, 255))
	plane.add(white, at(0, 12, -38))
	light(white, "SpotLight", { Face = Enum.NormalId.Front, Range = 60, Angle = 60, Brightness = 5, Color = rgb(230, 240, 255) })
	return plane
end

---------------------------------------------------------------- places

local function bringHome()
	if not world.home then
		world.home = set.Home:Clone()
		world.home.Parent = stage.folder
		world.door = world.home.Door
	end
end

local function openDoor(degrees, seconds)
	local pivot = world.door:GetPivot()
	local start = os.clock()
	local stop
	stop = stage:every(function()
		local share = smooth((os.clock() - start) / seconds)
		world.door:PivotTo(pivot * turn(0, math.rad(degrees) * share, 0))
		if share >= 1 then
			stop()
		end
	end)
end

-- The burnt truck of the real airport, which isn't burnt yet
local function showWreck(isShown)
	local airport = workspace:FindFirstChild("Airport")
	local wreck = airport and airport:FindFirstChild("Wreck")
	if wreck then
		for _, part in wreck:GetDescendants() do
			if part:IsA("BasePart") then
				part.LocalTransparencyModifier = if isShown then 0 else 1
			end
		end
	end
end

local function newPerson(kind)
	return stage:actor(set.Cast[kind])
end

local function bringAirport()
	if world.night then
		return
	end
	if world.home then
		world.home:Destroy()
		world.home = nil
	end
	world.night = set.Night:Clone()
	world.night.Parent = stage.folder
	world.fire = set.Fire:Clone()
	showWreck(false)
	world.truck = set.Truck:Clone()
	world.truck:PivotTo(at(-512, 7.6, 72) * turn(0, PI / 2 + 0.12, 0))
	world.truck.Parent = stage.folder
	world.plane = newPlane()
	world.plane.place(at(RUNWAY_X, 0.1, PLANE_Z))
	world.stairs = world.night.BoardingStairs
	world.stairs:PivotTo(at(RUNWAY_X + 9, 0.1, PLANE_Z - 24))

	-- The people in front of the gate
	world.crowd = {}
	local random = Random.new(5)
	local many = if UserInputService.TouchEnabled then 10 else 18
	for i = 1, many do
		local person = newPerson(`Civilian{(i - 1) % 5 + 1}`)
		local x = -541 + ((i - 1) % 9) * 6.4 + random:NextNumber(-1.5, 1.5)
		local z = if i % 2 == 0 then random:NextNumber(44, 48) else random:NextNumber(58, 63)
		person:put(v3(x, 0.1, z), v3(-600, 0, 50 + random:NextNumber(-20, 20)))
		person:play(PANIC, { loop = true, from = random:NextNumber(0, 5), speed = random:NextNumber(0.9, 1.3), fade = 0 })
		person:face({ EyesLookDown = 0, JawDrop = 0.3, LeftBrowLowerer = 0.4, RightBrowLowerer = 0.4 })
		table.insert(world.crowd, person)
	end
	-- Soldiers: one checks the family, one the other lane, one stands at the plane
	world.checker = newPerson("Soldier"):put(v3(-560.6, 0.1, 50.9), v3(-556, 0, 54))
	world.checker:play(stage.IDLE, { loop = true })
	world.guard = newPerson("Soldier"):put(v3(-561, 0.1, 46), v3(-500, 0, 46))
	world.guard:play(WAVE, { loop = true })
	world.steward = newPerson("Soldier"):put(v3(RUNWAY_X + 27, 0.1, PLANE_Z - 15), v3(-560, 0, 50))
	world.steward:play(WAVE, { loop = true })
	-- The scanner in the hand of the first one
	local scanner = Instance.new("Model")
	local grip = glow(v3(0.3, 0.9, 0.35), rgb(40, 42, 48))
	grip.Material = Enum.Material.SmoothPlastic
	grip.Parent = scanner
	local head = glow(v3(0.5, 0.45, 1), rgb(228, 230, 232))
	head.Material = Enum.Material.SmoothPlastic
	head.CFrame = at(0, 0.6, -0.25)
	head.Parent = scanner
	local lens = glow(v3(0.34, 0.3, 0.1), rgb(90, 200, 255))
	lens.CFrame = at(0, 0.6, -0.8)
	lens.Parent = scanner
	scanner.PrimaryPart = grip
	scanner:ScaleTo(0.8)
	scanner.Parent = stage.folder
	world.lens = lens
	world.lensLight = light(lens, "SpotLight", { Face = Enum.NormalId.Front, Range = 8, Angle = 40, Brightness = 0, Color = rgb(90, 200, 255) })
	world.checker:hold(scanner, at(0, -0.35, 0) * turn(-PI / 2, 0, 0))
end

---------------------------------------------------------------- 1: home from work

local function sceneHome()
	bringHome()
	setClock(17.75, 18.05, 30)
	setMusic(SOUND.evening, 0.5)
	local hero, wife, daughter = world.hero, world.wife, world.daughter
	wife:put(home(-1, 0, -0.6), home(-1, 0, 9)):play(stage.IDLE, { loop = true })
	daughter:put(home(-7.6, 0.05, 4), home(-2, 0, 6)):play(stage.IDLE, { loop = true })

	-- He runs along the street, to the house.
	hero:put(v3(-34, 0.15, -652), v3(40, 0, -652))
	hero:run({ v3(30, 0.15, -652), v3(37.5, 0.15, -656), v3(38, 0.15, -674), v3(38, 0.4, -676.6) }, 17)
	stage:shot(function(t)
		local share = smooth(t / 5)
		local eye = v3(-16, 5, -636):Lerp(v3(26, 8, -634), share)
		local look = (hero.frame.Position + v3(4, 4, 0)):Lerp(v3(38, 7, -680), share * 0.7)
		return CFrame.lookAt(eye, look), 48
	end)
	stage:fade(0, 0)
	stage:fade(1, 1.4)
	stage:caption("A village near the city, 6 in the evening", 3.6)
	wait(5.4)

	-- Inside. The door flies open.
	hero:put(home(-2, 0, 15), home(-2, 0, 0))
	stage:shot(dolly(home(-9.6, 5.6, -5.4), home(-1.6, 4.4, 8), home(-8.6, 5.4, -4.4), home(-1.6, 4.4, 7), 4, 52))
	wait(0.5)
	stage:sound(SOUND.door, { volume = 0.8, speed = 1.8 })
	openDoor(105, 0.35)
	hero:run({ home(-2, 0, 6) }, 13)
	wait(0.75)
	hero:put(home(-2, 0, 6), home(-1, 0, 0))
	hero:play(TALK, { from = 2 })
	hero:speak(3)
	stage:say("You", YOU, "We need to get out of here, right now!", 2.8)
	wait(1)
	stage:shot(dolly(home(1.4, 6, -4.2), home(-1.9, 4.9, 6), home(1.1, 5.9, -3.6), home(-1.9, 4.9, 6), 4, 40), { focus = 8 })
	wait(1.9)

	stage:shot(dolly(home(-4.8, 5.4, 6.4), home(-1.1, 4.7, -0.6), home(-4.4, 5.3, 5.6), home(-1.1, 4.7, -0.6), 3, 40), { focus = 7 })
	wife:play(PANIC, { from = 1, speed = 0.8 })
	wife:speak(2)
	stage:say("Wife", WIFE, "What? What is going on?", 2.2)
	wait(2.2)

	stage:shot(dolly(home(1.6, 5.2, -0.6), home(-1.9, 5, 6), home(1.1, 5.1, 0.2), home(-1.9, 5, 6), 4, 38), { focus = 6 })
	hero:play(TALK, { from = 1.2 })
	hero:speak(4)
	stage:say("You", YOU, "I don't know! Some kind of disaster. I saw people attacking each other!", 4)
	wait(4)
end

---------------------------------------------------------------- 2: the radio

local function sceneRadio()
	bringHome()
	setClock(18.05, 18.2, 30)
	local hero, wife, daughter = world.hero, world.wife, world.daughter
	local set0 = home(2.6, 3.9, -5)
	hero:put(home(-2.6, 0, 1.6), set0):play(stage.IDLE, { loop = true })
	wife:put(home(-0.6, 0, -0.6), set0):play(stage.IDLE, { loop = true })
	daughter:put(home(-4.9, 0.05, 1.4), set0):play(stage.IDLE, { loop = true })

	stage:shot(dolly(home(-2.2, 5, -3.2), set0, home(-0.4, 4.4, -4.6), set0, 6, 44, 38))
	stage:sound(SOUND.tuning, { volume = 0.5 })
	local static = stage:sound(SOUND.static, { volume = 0.12, loop = true })
	wait(1.8)

	-- The voice was made while loading. Without it there are only the words.
	local voice = world.voice
	local length = 13
	if voice and voice.IsLoaded then
		if voice.TimeLength > 2 then
			length = math.clamp(voice.TimeLength + 0.4, 8, 20)
		end
		voice:Play()
	end
	local letters = 0
	for _, part in NEWS do
		letters += #part
	end
	local shots = {
		nil,
		dolly(home(3.4, 5.8, -8.8), home(-2.2, 3.7, 1), home(2.8, 5.7, -9.2), home(-2.4, 3.7, 1), 5, 48),
		dolly(home(-5.4, 3.8, -4.2), home(-4.7, 2.7, 1.4), home(-5.3, 3.5, -3.4), home(-4.7, 2.7, 1.4), 4, 40),
		dolly(home(0.6, 5.6, -6.6), home(-1.7, 4.7, 0.6), home(0.3, 5.5, -6), home(-1.7, 4.7, 0.6), 4, 42),
	}
	for i, part in NEWS do
		local seconds = length * #part / letters
		if shots[i] then
			stage:shot(shots[i])
		end
		if i == 2 then
			wife:play(PANIC, { from = 2.5, speed = 0.5 })
		end
		stage:say("Radio", RADIO, part, seconds)
		wait(seconds)
	end
	stage:silence(static, 0.6)

	daughter:put(home(-4.9, 0.05, 1.4), home(-2.6, 0, 1.6))
	daughter:speak(1.6)
	stage:shot(dolly(home(-2.7, 4.2, 4.2), home(-4.9, 3, 1.4), home(-2.9, 4, 3.8), home(-4.9, 3, 1.4), 2, 40), { focus = 4 })
	stage:say("Daughter", DAUGHTER, "Dad, I'm scared.", 1.9)
	wait(1.9)
	stage:shot(still(home(-1.6, 5.4, -5), home(-2.4, 4.9, 1.6), 42))
	hero:put(home(-2.6, 0, 1.6), home(-1, 0, -1))
	hero:play(TALK, { from = 3 })
	hero:speak(2)
	stage:say("You", YOU, "The airport. Everybody in the car. Go!", 2.2)
	wait(2.2)
end

---------------------------------------------------------------- 3: the road

-- A zombie that walks on the road
local function newZombie(position, target, id)
	local zombie = newPerson("Zombie")
	zombie:put(position, target)
	zombie:play(id or ZOMBIE_WALK, { loop = true, fade = 0, from = math.random() })
	return zombie
end

-- Throws an actor: up, away and over itself.
local function throw(actor, velocity, spin, ground)
	local position = actor.frame.Position
	local rotation = actor.frame.Rotation
	local angle = 0
	local stop
	actor.path = nil
	stop = stage:every(function(dt)
		velocity += v3(0, -70 * dt, 0)
		position += velocity * dt
		angle = math.clamp(angle + spin * dt, -math.abs(ground), math.abs(ground))
		if position.Y <= 0.3 and velocity.Y < 0 then
			position = v3(position.X, 0.3, position.Z)
			velocity = v3(velocity.X * 0.6, 0, velocity.Z * 0.6)
			angle = if spin < 0 then -PI / 2 else PI / 2
			if velocity.Magnitude < 1 then
				stop()
			end
		end
		actor.follow = nil
		actor.frame = at(position + v3(0, math.abs(math.sin(angle)) * 0.5, 0)) * rotation * turn(angle, 0, 0)
	end)
end

local function sceneRoad()
	bringHome()
	setClock(18.15, 18.7, 24)
	setMusic(SOUND.chase, 0.45)
	local hero, wife, daughter = world.hero, world.wife, world.daughter
	local jeep = newJeep()
	world.jeep = jeep
	jeep.place(at(65, 0.15, -664) * turn(0, PI, 0))
	world.door:PivotTo(HOME * at(-4.9, 0, 12.5) * turn(0, math.rad(105), 0))

	-- Out of the house, to the car
	local function out(actor, x, late)
		actor:put(v3(38 + x, 0.4, -678 - late), v3(38, 0, -660))
		actor:run({ v3(38.5 + x, 0.15, -672), v3(59.5, 0.15, -665 + x) }, 16)
	end
	out(wife, 0, 1)
	out(daughter, -0.6, 5)
	out(hero, 0.8, 9)
	stage:shot(dolly(v3(49, 5, -646), v3(41, 3.4, -674), v3(47, 5.4, -648), v3(58, 3.8, -667), 2.4, 54))
	stage:fade(0, 0)
	stage:fade(1, 0.3)
	wait(2.1)
	stage:sound(SOUND.carDoor, { volume = 0.7 })

	-- The jeep comes out of the drive.
	board(jeep)
	stage:sound(SOUND.carStart, { volume = 0.45, from = 1 })
	local engine = stage:sound(SOUND.engine, { volume = 0.35, loop = true, fade = 1 })
	world.engine = engine
	stage:shot(function(t)
		return CFrame.lookAt(v3(40, 3.2, -634):Lerp(v3(30, 3, -635), smooth(t / 3)), jeep.frame.Position + v3(0, 4, 0)), 50
	end)
	jeep.drive({ v3(65, 0.15, -664), v3(65, 0.15, -655), v3(63.5, 0.15, -650), v3(60, 0.15, -646.6), v3(54, 0.15, LANE_Z), v3(-60, 0.15, LANE_Z) }, 26)
	wait(3)

	-- On the road, in the dark
	jeep.drive({ v3(-120, 0.15, LANE_Z), v3(-600, 0.15, LANE_Z) }, 52)
	stage:shot(function()
		return jeep.frame * at(-0.8, 8.6, -12.5) * CFrame.lookAt(Vector3.zero, v3(0.8, -1.2, 12)), 32
	end, { sway = 2 })
	wait(0.8)
	wife:speak(2)
	stage:say("Wife", WIFE, "Look! There are people on the road!", 2.1)
	wait(2.1)

	-- They are zombies.
	local HIT_X = -395
	local zombies = {}
	for i, place in { { HIT_X, LANE_Z, 0 }, { -366, -633, 1 }, { -440, -656, -1 }, { -352, -656, -1 }, { -455, -657, -1 }, { -480, -640, 0 } } do
		local position = v3(place[1], 0.15, place[2])
		local zombie = newZombie(position, if i == 1 then v3(-200, 0, LANE_Z) else position + v3(12, 0, -place[3] * 8))
		zombie:go({ zombie.frame.Position + zombie.frame.LookVector * 12 }, 2)
		zombies[i] = zombie
	end
	jeep.drive({ v3(HIT_X + 118, 0.15, LANE_Z), v3(-640, 0.15, LANE_Z) }, 42)
	stage:shot(function()
		return jeep.frame * at(1.5, 15, 15) * CFrame.lookAt(Vector3.zero, v3(-1, -6.4, -30)), 54
	end, { sway = 2.5 })
	stage:sound(SOUND.growl, { volume = 0.5 })
	hero:speak(1.6)
	stage:say("You", YOU, "Those are not people anymore. Hold on!", 2.3)
	wait(1.7)
	stage:sound(SOUND.skid, { volume = 0.5 })
	local look, isHit = v3(HIT_X + 8, 4, LANE_Z), false
	stage:shot(function()
		if isHit then
			look = look:Lerp(zombies[1].frame.Position + v3(0, 1.5, 0), 0.14)
		end
		return CFrame.lookAt(v3(HIT_X - 38, 4.2, -629.5), look), 46
	end)
	-- The hit
	while jeep.frame.Position.X - 7 > zombies[1].frame.Position.X do
		wait()
	end
	stage:sound(SOUND.hit, { volume = 1 })
	stage.shake = 1.4
	isHit = true
	throw(zombies[1], v3(-46, 27, 13), -9, 7)
	wait(1.1)
	stage:sound(SOUND.scream1, { volume = 0.35 })
	stage:shot(function()
		return jeep.frame * at(1, 8.6, -12) * CFrame.lookAt(Vector3.zero, v3(-1.1, -1.2, 12)), 30
	end, { sway = 3 })
	daughter:speak(1.4)
	stage:say("Daughter", DAUGHTER, "Dad!", 1.2)
	wait(1.2)
	hero:speak(1.6)
	stage:say("You", YOU, "Don't look back. We are almost there.", 2.2)
	wait(1)
	-- And away, into the dark
	stage:shot(function(t)
		return CFrame.lookAt(jeep.frame.Position + v3(26 + t * 14, 7, 6), jeep.frame.Position + v3(-20, 5, 0)), 46
	end)
	stage:after(0.7, function()
		stage:fade(0, 0.6)
	end)
	wait(1.4)
	for _, zombie in zombies do
		zombie:destroy()
	end
end

---------------------------------------------------------------- 4: the airport

local function sceneAirport()
	bringAirport()
	setClock(19.3, 19.7, 60)
	if not music then
		setMusic(SOUND.chase, 0.45, 26)
	end
	local hero, wife, daughter = world.hero, world.wife, world.daughter
	if not world.jeep then
		world.jeep = newJeep()
	end
	local jeep = world.jeep
	board(jeep)
	world.siren = stage:sound(SOUND.siren, { volume = 0.12, loop = true, fade = 1 })
	world.voices = stage:sound(SOUND.crowd, { volume = 0.3, loop = true, fade = 1 })

	-- From above: the gate, the people, the plane
	jeep.drive({ v3(-330, 0.15, 50), v3(-426, 0.15, 50) }, 30, 0.35)
	stage:shot(dolly(v3(-452, 46, 6), v3(-590, 6, 48), v3(-470, 30, 14), v3(-600, 8, 46), 6, 56, 52))
	stage:fade(1, 0.7)
	stage:caption("The airport", 2.6)
	wait(3.8)
	stage:silence(world.engine, 0.5)
	for _, lamp in jeep.lamps do
		lamp.Brightness *= 0.12
	end

	-- The family runs through the people.
	stage:sound(SOUND.carDoor, { volume = 0.6 })
	local runners = {}
	for i = 1, 4 do
		local runner = newPerson(`Civilian{i}`)
		runner:put(v3(-455 - i * 5, 0.1, if i % 2 == 0 then 46 else 58), v3(-600, 0, 50))
		runner:run({ v3(-536 - i, 0.1, if i % 2 == 0 then 48 else 57) }, 12 + i)
		runners[i] = runner
	end
	daughter:put(v3(-458, 0.1, 52.4), v3(-600, 0, 52)):run({ v3(-520, 0.1, 53) }, 15)
	wife:put(v3(-455, 0.1, 50.6), v3(-600, 0, 52)):run({ v3(-516, 0.1, 52.6) }, 15)
	hero:put(v3(-451, 0.1, 52.8), v3(-600, 0, 52)):run({ v3(-512, 0.1, 53.4) }, 15)
	stage:shot(function()
		local middle = wife.frame.Position
		return CFrame.lookAt(middle + v3(-15, 5.4, 4.5), middle + v3(3, 3.4, 0)), 50
	end, { sway = 3 })
	stage:sound(SOUND.scream2, { volume = 0.35 })
	wait(1.2)
	stage:say("Soldier", SOLDIER, "One by one! Nobody gets on the plane without a health check!", 3)
	wait(1.9)
	stage:shot(dolly(v3(-533, 7.4, 43.4), v3(-560, 6.4, 52), v3(-538, 6.8, 45), v3(-561, 6, 52), 2.4, 52))
	stage:sound(SOUND.scream3, { volume = 0.3 })
	wait(1.8)
	for _, runner in runners do
		runner:play(PANIC, { loop = true })
		table.insert(world.crowd, runner)
	end
end

---------------------------------------------------------------- 5: the health check

local function scan(actor, lean)
	world.checker:put(v3(-560.6, 0.1, 50.9), actor.frame.Position)
	world.checker.frame *= turn(-(lean or 0), 0, 0)
	world.checker:play(SCAN, { speed = 1.15 })
	stage:after(0.9, function()
		world.lens.Color = rgb(90, 200, 255)
		world.lensLight.Brightness = 6
	end)
	stage:after(1.7, function()
		stage:sound(SOUND.scan, { volume = 0.7 })
		world.lens.Color = rgb(90, 255, 120)
		world.lensLight.Color = rgb(90, 255, 120)
	end)
	stage:after(2.6, function()
		world.lensLight.Brightness = 0
		world.lensLight.Color = rgb(90, 200, 255)
	end)
end

local function sceneCheck()
	bringAirport()
	setClock(19.6, 19.8, 60)
	local hero, wife, daughter, checker = world.hero, world.wife, world.daughter, world.checker
	local spot = v3(-556.8, 0.1, 54)
	wife:put(spot, v3(-560.6, 0, 51.2)):play(stage.IDLE, { loop = true })
	daughter:put(v3(-553.4, 0.1, 54.6), v3(-560, 0, 54)):play(stage.IDLE, { loop = true })
	hero:put(v3(-550, 0.1, 53.8), v3(-560, 0, 54)):play(stage.IDLE, { loop = true })

	stage:shot(dolly(v3(-563.6, 6.4, 57.4), v3(-557.6, 4.9, 53), v3(-562.8, 6, 57), v3(-557.4, 5, 53.2), 3, 44))
	scan(wife)
	wait(2)
	checker:speak(1)
	stage:say("Soldier", SOLDIER, "Clear. Next!", 1.3)
	wait(1.1)

	wife:run({ v3(-563, 0.1, 55.4), v3(-568, 0.1, 56) }, 9)
	daughter:run({ v3(-556.6, 0.1, 54) }, 7, stage.WALK)
	wait(0.5)
	daughter:put(v3(-556.6, 0.1, 54), v3(-560.6, 0, 51.2)):play(stage.IDLE, { loop = true })
	stage:shot(dolly(v3(-560.6, 4.4, 57.6), v3(-557.4, 3.4, 53), v3(-560.2, 4, 57), v3(-557.4, 3.4, 53.2), 3, 40))
	scan(daughter, 0.32)
	wait(1.9)
	checker:speak(1.6)
	stage:say("Soldier", SOLDIER, "Clear. Go to the plane, quickly!", 1.8)
	wait(0.9)
	daughter:run({ v3(-563, 0.1, 55.4), v3(-570, 0.1, 56.4), v3(-640, 0.1, 40) }, 15)
	wife:put(v3(-568, 0.1, 56), v3(-556, 0, 54))
	stage:shot(dolly(v3(-566, 6, 61), v3(-567.4, 4.4, 55.6), v3(-566, 6, 61), v3(-568, 4.4, 55.4), 2, 46))
	wife:play(TALK, { from = 3 })
	wife:speak(2)
	stage:say("Wife", WIFE, "We will wait for you at the door! Hurry!", 2.3)
	wait(1.3)
	wife:run({ v3(-576, 0.1, 55), v3(-640, 0.1, 40) }, 15)
	wait(0.8)

	-- Up the stairs of the plane
	local foot = v3(RUNWAY_X + 24, 0.1, PLANE_Z - 24)
	local top = v3(RUNWAY_X + 9, 14.1, PLANE_Z - 24)
	daughter:put(foot + v3(3, 0, 0), foot + v3(-9, 0, 0)):run({ foot, top, top + v3(-5, 0, 0) }, 10)
	wife:put(foot + v3(8, 0, 0), foot):run({ foot, top }, 10)
	stage:shot(dolly(foot + v3(22, 7, 20), foot + v3(-8, 9, 0), foot + v3(17, 8, 18), foot + v3(-10, 11, 0), 3, 50))
	stage:sound(SOUND.planeStart, { volume = 0.4 })
	wait(2.7)
	daughter.model.Parent = nil
	wife:put(top, v3(-560, 0, 54)):play(WAVE, { loop = true })

	-- His turn
	hero:put(v3(-556.8, 0.1, 54), v3(-560.6, 0, 51.2)):play(stage.IDLE, { loop = true })
	stage:shot(dolly(v3(-563.4, 6.2, 57), v3(-557.4, 4.9, 53), v3(-562, 6, 57), v3(-557.2, 5, 53.4), 3, 42))
	scan(hero)
	wait(1.9)
	checker:speak(1.6)
	stage:say("Soldier", SOLDIER, "Clear. Go, go! The plane is leaving!", 2)
	wait(1.1)
end

---------------------------------------------------------------- 6: the explosion

local function burst(center)
	local random = Random.new()
	-- Balls of fire
	for i = 1, 16 do
		local ball = glow(Vector3.one * 2, if i % 3 == 0 then rgb(255, 236, 170) else rgb(255, 132, 44), Enum.PartType.Ball)
		ball.Position = center
		ball.Parent = stage.folder
		local target = center + v3(random:NextNumber(-17, 17), random:NextNumber(-2, 24), random:NextNumber(-17, 17))
		local size = random:NextNumber(11, 21)
		stage:tween(ball, 0.5, { Position = target, Size = Vector3.one * size }, Enum.EasingStyle.Quart)
		stage:after(0.3, function()
			stage:tween(ball, random:NextNumber(0.5, 1), { Transparency = 1, Color = rgb(90, 50, 36), Position = target + v3(0, 9, 0) })
		end)
	end
	-- Pieces that fly around
	for i = 1, 34 do
		local piece = glow(v3(random:NextNumber(0.4, 2.4), 0.3, random:NextNumber(0.4, 1.8)), if i % 3 == 0 then rgb(255, 150, 60) else rgb(52, 48, 46))
		if i % 3 ~= 0 then
			piece.Material = Enum.Material.CorrodedMetal
		end
		piece.Position = center
		piece.Parent = stage.folder
		local velocity = v3(random:NextNumber(-60, 60), random:NextNumber(20, 75), random:NextNumber(-60, 60))
		local spin = v3(random:NextNumber(-9, 9), random:NextNumber(-9, 9), random:NextNumber(-9, 9))
		local stop
		stop = stage:every(function(dt)
			velocity += v3(0, -80 * dt, 0)
			piece.CFrame = at(piece.Position + velocity * dt) * piece.CFrame.Rotation * turn(spin.X * dt, spin.Y * dt, spin.Z * dt)
			if piece.Position.Y < 0.3 then
				piece.Position = v3(piece.Position.X, 0.3, piece.Position.Z)
				stop()
			end
		end)
	end
	local flash = glow(Vector3.one, rgb(255, 200, 120), Enum.PartType.Ball)
	flash.Position = center + v3(0, 6, 0)
	flash.Transparency = 1
	flash.Parent = stage.folder
	local lamp = light(flash, "PointLight", { Range = 60, Brightness = 30, Color = rgb(255, 170, 90) })
	stage:tween(lamp, 1.4, { Brightness = 0 })
end

-- After the explosion: who still stands there, and who doesn't
local function ruin()
	if world.truck then
		world.truck:Destroy()
		world.truck = nil
	end
	showWreck(true)
	world.fire.Parent = stage.folder
end

local function clearGate()
	for i, person in world.crowd do
		if i % 4 == 0 then
			person:put(v3(-545 + i * 2.6, 0.1, if i % 8 == 0 then 45 else 60), v3(-600, 0, 90 - i * 6))
			person:play(BLAST, { from = 3.8, fade = 0 })
		else
			person:destroy()
		end
	end
	world.crowd = {}
	for _, name in { "checker", "guard", "steward" } do
		if world[name] then
			world[name]:destroy()
			world[name] = nil
		end
	end
	world.lens.Parent:Destroy()
	world.stairs:Destroy()
end

local function sceneExplosion()
	bringAirport()
	setClock(19.8, 19.9, 30)
	local hero = world.hero
	hero:put(v3(-559, 0.1, 54), v3(-600, 0, 53))
	hero:run({ v3(-575, 0.1, 53.4) }, 8, stage.WALK)
	stage:shot(dolly(v3(-581, 4.4, 49.6), v3(-560, 5, 55), v3(-583, 4.2, 49.4), v3(-564, 5, 55), 2, 46), { focus = 16, sharp = 26 })
	wait(1.35)

	stage:sound(SOUND.explosion, { volume = 1.6 })
	stage:sound(SOUND.rubble, { volume = 0.6 })
	stage:silence(music, 0.2)
	music = nil
	stage:silence(world.siren, 0.3)
	stage:silence(world.voices, 0.3)
	stage.shake = 3
	burst(v3(-512, 6, 72))
	ruin()
	stage:fade(0.15, 0, rgb(255, 236, 200))
	stage:fade(1, 0.5)
	local from = hero.frame.Position
	hero:put(from, v3(-600, 0, 53))
	hero:play(BLAST, { fade = 0.05, speed = 1.5 })
	local start = os.clock()
	local stop
	stop = stage:every(function()
		local share = math.min((os.clock() - start) / 0.7, 1)
		hero.frame = at(from:Lerp(FALL, share) + v3(0, math.sin(share * PI) * 1.6, 0)) * hero.frame.Rotation
		if share >= 1 then
			stop()
		end
	end)
	for i, person in world.crowd do
		person:play(BLAST, { fade = 0.1, speed = 1.3 + (i % 3) * 0.2 })
	end
	for _, soldier in { world.checker, world.guard } do
		soldier:put(soldier.frame.Position, v3(-600, 0, 50)):play(BLAST, { fade = 0.1, speed = 1.4 })
	end
	wait(0.8)
	stage:sound(SOUND.fall, { volume = 0.8 })
	stage:tween(stage.blur, 0.8, { Size = 24 })
	wait(0.5)
	stage:fade(0, 0.7, Color3.new())
	wait(0.9)
	stage:sound(SOUND.heart, { volume = 0.7 })
	wait(2.4)
	clearGate()
end

---------------------------------------------------------------- 7: the plane leaves

local function takeOff()
	local plane = world.plane
	local start = os.clock()
	plane.update = function()
		local t = os.clock() - start
		local z = PLANE_Z - 7.5 * t * t
		local air = math.max(t - 5.2, 0)
		plane.place(at(RUNWAY_X, 0.1 + 5.5 * air * air, z) * turn(math.min(air * 0.13, 0.26), 0, 0))
	end
	world.planeSound = stage:sound(SOUND.plane, { volume = 0.8, loop = true, fade = 1.5 })
end

local function sceneWake()
	bringAirport()
	if world.truck then -- when the cutscene begins here
		ruin()
		clearGate()
	end
	setClock(20, 20.2, 40)
	local hero = world.hero
	local west = v3(-760, 0, -60)
	-- The soldier who doesn't get up again, with his pistol
	local soldier = newPerson("Soldier")
	soldier:put(v3(-573.6, 0.1, 58.4), v3(-590, 0, 62))
	soldier:play(BLAST, { from = 3.8, fade = 0 })
	world.soldier = soldier
	world.pistol = set.Cast.Pistol:Clone()
	world.pistol.Parent = stage.folder
	world.pistol:PivotTo(at(-574.6, 0.35, 55.6) * turn(0, 0.7, PI / 2))

	hero:put(FALL, west)
	hero:play(WAKE, { fade = 0 })
	stage.blur.Size = 26
	stage:shot(dolly(v3(-581.6, 1.6, 48.4), v3(-576, 1.4, 53), v3(-581, 2.6, 47.8), v3(-576, 3, 53), 5, 46))
	stage:fade(0.35, 1.2)
	wait(1.3)
	stage:fade(0.9, 0.4)
	stage:tween(stage.blur, 2.6, { Size = 0 })
	wait(0.5)
	stage:fade(1, 1)
	setMusic(SOUND.sad, 0.6)
	wait(3)

	-- He sees the plane.
	takeOff()
	hero:put(FALL, west)
	hero:play(WAKE, { from = 5.6 })
	stage:shot(function(t)
		local plane = world.plane.frame.Position
		local eye = v3(-567.6, 6.6, 58.6):Lerp(v3(-568.6, 6.4, 57.4), smooth(t / 5))
		return CFrame.lookAt(eye, (plane + v3(0, 20, -20)):Lerp(v3(-600, 6, 40), 0.35)), 52
	end)
	wait(1.4)
	hero:run({ v3(-590, 0.1, 44) }, 13)
	hero:speak(2)
	stage:say("You", YOU, "No! Wait! My family is in there!", 2.6)
	wait(1.1)
	hero:play(PANIC, { from = 1.5 })
	hero:put(v3(-590, 0.1, 44), west)
	wait(1.8)
	stage:shot(function()
		return CFrame.lookAt(v3(-716, 5, -330), world.plane.frame.Position + v3(0, 26, 0)), 58
	end, { sway = 3 })
	stage.shake = 0.6
	wait(3.2)

	-- And stays behind.
	hero:play(stage.IDLE, { loop = true })
	hero:face({ JawDrop = 0.2 })
	stage:shot(dolly(v3(-598.6, 6, 40), v3(-590, 4.8, 44), v3(-597, 5.8, 40.8), v3(-590, 4.9, 44), 4, 42), { focus = 9, sharp = 7 })
	stage:say("You", YOU, "They got away... I have to find them.", 2.8)
	hero:speak(2.2)
	local zombie = newZombie(v3(-560, 0.1, 53), v3(-590, 0, 44), ZOMBIE_RUN)
	world.zombie = zombie
	zombie:go({ v3(-588.2, 0.1, 44.6) }, 13)
	wait(1.6)
	stage:sound(SOUND.snarl, { volume = 0.8 })
	wait(0.7)
end

---------------------------------------------------------------- 8: the zombie

-- The hand holds the pistol the way the game does it.
local function takePistol(hero)
	local pistol = world.pistol
	local handle = pistol:FindFirstChild("Handle")
	local hand = hero.model:FindFirstChild("RightHand")
	local grip = hand and hand:FindFirstChild("RightGripAttachment")
	local place = (if grip then grip.CFrame else at(0, -0.2, 0)) * pistol.Grip:Inverse()
	hero:hold(pistol, place * handle.CFrame:ToObjectSpace(pistol:GetPivot()))
end

local function fire(target)
	local muzzle = world.pistol.Handle:FindFirstChild("Muzzle") or world.pistol:FindFirstChild("Muzzle", true)
	local flash = glow(v3(1.3, 1.3, 1.3), rgb(255, 220, 130), Enum.PartType.Ball)
	flash.Position = muzzle.WorldPosition
	flash.Parent = stage.folder
	light(flash, "PointLight", { Range = 24, Brightness = 3, Color = rgb(255, 200, 110) })
	stage:after(0.11, function()
		flash:Destroy()
	end)
	stage:sound(SOUND.shot, { volume = 0.9 })
	stage.shake = 0.7
end

local function sceneFight()
	bringAirport()
	if world.truck then
		ruin()
		clearGate()
	end
	if not world.pistol then
		world.pistol = set.Cast.Pistol:Clone()
		world.pistol.Parent = stage.folder
	end
	if not world.soldier then
		world.soldier = newPerson("Soldier")
	end
	setClock(20.2, 20.3, 40)
	setMusic(SOUND.chase, 0.5, 10)
	local hero = world.hero
	local zombie = world.zombie or newZombie(v3(-588, 0.1, 44.6), v3(-590, 0, 44))
	local ground = v3(-590, 0.1, 46)
	-- The soldier lies where he can be reached.
	world.soldier:put(ground + v3(-1, 0, 5), ground + v3(-9, 0, 8)):play(BLAST, { from = 3.8, fade = 0 })
	world.pistol:PivotTo(at(ground + v3(0.6, 0.25, 2.7)) * turn(0, 0.7, PI / 2))

	-- On his back, its teeth above him. His feet are to the east.
	hero:put(ground, ground + v3(10, 0, 0))
	hero:play(WRESTLE, { fade = 0, to = 4.1, speed = 1.1 })
	hero:face({ JawDrop = 0.5 })
	zombie:place(CFrame.lookAt(ground + v3(1.3, 1.7, 0), ground + v3(-9, 1.7, 0)) * turn(-0.12, 0, 0))
	zombie:play(ZOMBIE_BITE, { loop = true, fade = 0, speed = 1.3 })
	stage:sound(SOUND.fall, { volume = 0.9 })
	stage:sound(SOUND.attack, { volume = 0.6 })
	stage.shake = 1.2
	stage:shot(dolly(ground + v3(1, 3.6, -9.5), ground + v3(-0.6, 1.8, 0), ground + v3(-1.5, 3.2, -8.2), ground + v3(-0.8, 1.8, 0), 3, 46), { sway = 5 })
	wait(1.8)
	stage:sound(SOUND.snarl, { volume = 0.8 })
	stage:shot(dolly(ground + v3(-6.6, 1.5, 2.2), ground + v3(0, 2.4, 0), ground + v3(-6, 1.4, 1.8), ground + v3(0, 2.4, 0), 2, 44), { sway = 6 })
	wait(1.5)

	-- The kick
	hero:play(WRESTLE, { from = 4.75, fade = 0.1, speed = 1.7 })
	stage:shot(dolly(ground + v3(5, 3.2, -14), ground + v3(3, 2.4, 0), ground + v3(6, 3.4, -14), ground + v3(5, 2.4, 0), 1.6, 48), { sway = 3 })
	wait(0.35)
	stage:sound(SOUND.kick, { volume = 1 })
	stage.shake = 1
	zombie:place(CFrame.lookAt(ground + v3(2.4, 0.6, 0), ground + v3(-9, 0.6, 0)))
	zombie:play(ZOMBIE_IDLE, { loop = true })
	throw(zombie, v3(24, 15, 0), 6, PI / 2)
	wait(0.8)
	stage:sound(SOUND.fall, { volume = 0.8 })
	wait(0.4)

	-- The pistol of the soldier
	hero:play(GRAB, { from = 2.2, fade = 0.15, speed = 1.7 })
	stage:shot(dolly(ground + v3(6, 3, 8.4), ground + v3(-0.2, 1.2, 1.8), ground + v3(5, 2.8, 7.4), ground + v3(-0.2, 1.8, 1), 1.6, 42), { sway = 3 })
	wait(0.75)
	takePistol(hero)
	wait(0.55)

	-- It comes back. He is on his feet, bent forward, and aims.
	hero:place(CFrame.lookAt(ground, ground + v3(10, 0, 0)) * turn(-math.rad(46), 0, 0)):ground(true)
	local far = zombie.frame.Position
	zombie:put(v3(far.X, 0.1, ground.Z), ground)
	zombie:play(ZOMBIE_RUN, { loop = true, fade = 0 })
	zombie:go({ ground + v3(6, 0, 0) }, 7)
	stage:sound(SOUND.growl, { volume = 0.8 })
	stage:shot(function()
		return CFrame.lookAt(ground + v3(-6.4, 4.6, -2.6), ground + v3(6, 3.2, 0)), 50
	end, { sway = 4 })
	wait(0.6)
	for i = 1, 3 do
		fire()
		zombie:play(ZOMBIE_HIT, { fade = 0.05, keep = true })
		zombie.path = nil
		if i == 3 then
			throw(zombie, v3(13, 9, 0), 5, PI / 2)
		end
		wait(if i == 3 then 0.8 else 0.38)
	end
	stage:sound(SOUND.fall, { volume = 0.8 })
	stage:silence(music, 1.5)
	music = nil
	stage:shot(dolly(ground + v3(8, 3.4, -5), ground + v3(0, 2.6, 0), ground + v3(7, 3.2, -4.4), ground + v3(0, 2.6, 0), 2.4, 40), { focus = 8 })
	wait(1.8)
end

---------------------------------------------------------------- 9: until the morning

local function sceneHide()
	bringAirport()
	if world.truck then
		ruin()
		clearGate()
	end
	setClock(20.4)
	setMusic(SOUND.evening, 0.5, 20)
	local hero = world.hero
	hero:stop(0)
	hero:ground(false)
	hero:face({ JawDrop = 0 })
	hero:put(v3(-594, 0.1, 52), v3(-606, 0, 84))
	hero:run({ v3(-604, 0.1, 74), v3(-606, 0.4, 82), v3(-606, 0.4, 93) }, 16)
	stage:shot(dolly(v3(-586, 9, 57), v3(-604, 4, 78), v3(-590, 8, 58), v3(-606, 5, 82), 3, 50))
	stage:say("You", YOU, "I need to hide.", 1.8)
	wait(2.6)

	-- He sits down by the wall.
	local seat = v3(-593.7, 0.4, 96.5)
	hero:put(seat, seat + v3(-10, 0, 0))
	hero:play(SLIDE, { fade = 0 })
	hero:ground(true)
	if world.pistol then
		hero:letGo(world.pistol)
		world.pistol:PivotTo(at(seat + v3(-2.2, 0.2, -1.8)) * turn(0, 0.4, PI / 2))
	end
	local lamp = glow(v3(0.2, 0.2, 0.2), rgb(120, 150, 220))
	lamp.Transparency = 1
	lamp.Position = v3(-600, 8.5, 95)
	lamp.Parent = stage.folder
	local shine = light(lamp, "PointLight", { Range = 24, Brightness = 1.1, Color = rgb(130, 160, 230) })
	stage:shot(dolly(v3(-605, 5.6, 91), v3(-592.6, 3, 96.5), v3(-601.5, 4.4, 92.6), v3(-592.6, 2.2, 96.5), 5, 46))
	wait(4.6)

	-- The night goes by. The lights of the airport go out one after the other.
	setClock(20.6, 30.6, 6)
	shine.Enabled = false -- it would be seen through the walls
	local lamps = {}
	for _, thing in world.night:GetDescendants() do
		if thing:IsA("BasePart") and thing.Material == Enum.Material.Neon then
			table.insert(lamps, thing)
		end
	end
	for i, thing in lamps do
		stage:after(0.4 + 2.6 * i / #lamps, function()
			thing.Material = Enum.Material.SmoothPlastic
			thing.Color = rgb(70, 72, 76)
			for _, source in thing:GetChildren() do
				if source:IsA("Light") then
					source.Enabled = false
				end
			end
		end)
	end
	for _, thing in world.fire:GetDescendants() do
		if thing:IsA("PointLight") then
			stage:tween(thing, 4, { Brightness = 0 })
		elseif thing.Name == "Flame" then
			stage:after(2.5, function()
				thing.Enabled = false
			end)
		end
	end
	stage:shot(dolly(v3(-668, 34, 4), v3(-560, 8, 62), v3(-652, 26, 12), v3(-566, 8, 62), 6, 58))
	stage:silence(world.planeSound, 1)
	wait(5.8)

	-- Morning
	setClock(30.8, 32, 3.2)
	shine.Enabled = true
	shine.Color = rgb(255, 214, 164)
	shine.Brightness = 1.5
	stage:caption("The next morning", 2.2)
	stage:shot(dolly(v3(-601.5, 4.4, 92.6), v3(-592.6, 2.2, 96.5), v3(-604, 5.2, 91.4), v3(-592.6, 2.8, 96.5), 4, 46))
	wait(3)
	stage:fade(0, 0.9, Color3.new())
	wait(1)
end

---------------------------------------------------------------- all of it

local SCENES = { sceneHome, sceneRadio, sceneRoad, sceneAirport, sceneCheck, sceneExplosion, sceneWake, sceneFight, sceneHide }

local function loadVoice()
	local voice = Instance.new("AudioTextToSpeech")
	voice.Text = table.concat(NEWS, " ")
	voice.VoiceId = "3"
	voice.Volume = 1.4
	voice.Parent = stage.volume
	-- Thin, as from a small radio
	local tone = Instance.new("AudioEqualizer")
	tone.LowGain = -40
	tone.MidGain = 4
	tone.HighGain = -24
	tone.Parent = voice
	stage:wire(voice, tone)
	stage:wire(tone, stage.volume)
	world.voice = voice
	stage:spawn(function()
		pcall(function()
			voice:LoadAsync()
		end)
	end)
end

-- Nothing else is on the screen, and the real character isn't seen.
local function hideGame()
	local hidden = {}
	local playerGui = player:WaitForChild("PlayerGui")
	local core = {}
	for _, kind in { Enum.CoreGuiType.Chat, Enum.CoreGuiType.PlayerList, Enum.CoreGuiType.Backpack, Enum.CoreGuiType.EmotesMenu, Enum.CoreGuiType.Health } do
		if StarterGui:GetCoreGuiEnabled(kind) then
			core[kind] = true
			StarterGui:SetCoreGuiEnabled(kind, false)
		end
	end
	local function setBodies(modifier)
		local bodies = { player.Character }
		for _, tag in { "Dog" } do
			table.move(CollectionService:GetTagged(tag), 1, 50, #bodies + 1, bodies)
		end
		for _, body in bodies do
			for _, part in body:GetDescendants() do
				if part:IsA("BasePart") or part:IsA("Decal") then
					part.LocalTransparencyModifier = modifier
				end
			end
		end
	end
	local connection = RunService.PreRender:Connect(function()
		for _, gui in playerGui:GetChildren() do
			if gui:IsA("ScreenGui") and gui.Enabled and gui ~= stage.gui then
				hidden[gui] = true
				gui.Enabled = false
			end
		end
		setBodies(1)
	end)
	return function()
		connection:Disconnect()
		setBodies(0)
		for gui in hidden do
			gui.Enabled = true
		end
		for kind in core do
			StarterGui:SetCoreGuiEnabled(kind, true)
		end
	end
end

local function play(first)
	-- The character with its clothes
	local finish = os.clock() + 12
	while (player.Presence ~= Enum.PlayerPresence.Connected or not ClickToMove.getFeet() or not player:HasAppearanceLoaded()) and os.clock() < finish do
		wait(0.1)
	end
	local airport = workspace:WaitForChild("Airport", 10)
	if not airport then
		return
	end
	airport:WaitForChild("CargoOffice", 10)
	loadVoice()
	local copy, feet = stage:copyCharacter()
	world.hero = stage:actor(copy, feet)
	world.wife = newPerson("Wife")
	world.daughter = newPerson("Daughter")
	local sounds = {}
	for _, id in SOUND do
		table.insert(sounds, id)
	end
	stage:load({
		TALK, BLAST, WAKE, WRESTLE, GRAB, SCAN, SLIDE, PANIC, ZOMBIE_BITE, WAVE, ZOMBIE_WALK, ZOMBIE_IDLE, ZOMBIE_HIT, ZOMBIE_RUN,
		stage.RUN, stage.WALK, stage.IDLE, stage.SIT,
	}, { set.Cast, set.Jeep, set.Plane, set.Truck }, sounds, 12)
	for i = first, #SCENES do
		SCENES[i]()
	end
end

local function run()
	local first = workspace:GetAttribute("OpeningScene") or 1
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("OpeningDone")
	if first == 0 then
		remote:FireServer()
		Cutscene.isPlaying = false
		return
	end
	local isOver = false
	stage = Stage.new(function()
		isOver = true
	end)
	stage.gui.Parent = player:WaitForChild("PlayerGui")
	stage.cover.BackgroundTransparency = 0
	set = ReplicatedStorage:WaitForChild("Opening")
	local showGame = hideGame()
	ClickToMove.setEnabled(false)

	local thread = task.spawn(function()
		local ok, message = xpcall(play, debug.traceback, first)
		if not ok then
			warn("The opening stopped: " .. tostring(message))
		end
		isOver = true
	end)
	while not isOver do
		wait()
	end
	if coroutine.status(thread) ~= "dead" then
		pcall(task.cancel, thread)
	end

	-- Black, until the game stands in its place
	local gui, cover = stage.gui, stage.cover
	table.remove(stage.things, table.find(stage.things, gui))
	cover.BackgroundColor3 = Color3.new()
	cover.BackgroundTransparency = 0
	stage.words.Text = ""
	stage.captionLabel.Text = ""
	gui.Skip.Visible = false
	remote:FireServer()
	showWreck(true)
	stage:clean()
	table.clear(world)
	music = nil
	Cutscene.clock = nil
	Cutscene.isPlaying = false
	ClickToMove.setEnabled(true)
	showGame()
	wait(0.5)
	stage:fade(1, 1.2)
	stage:tween(gui.Top, 1.2, { Size = UDim2.fromScale(1, 0) })
	stage:tween(gui.Bottom, 1.2, { Size = UDim2.fromScale(1, 0) })
	wait(1.3)
	gui:Destroy()
end

-- Must be called before the systems that ask Client.Cutscene.
function Opening.start()
	Cutscene.isPlaying = true
	Cutscene.clock = DayCycle.getClock()
	task.spawn(run)
end

return Opening
