--!strict
-- Shows how characters reload. Server.Reloading says when, with the "Reloading"
-- attribute of the character; the times come from Shared.Ammo.
--
-- A gun with a magazine: the left hand pulls the magazine out, brings a new one from the
-- belt and pushes it in. An empty magazine falls to the ground. The slide of an empty
-- pistol stays back until then and jumps forward. A gun with OneByOne gets its shells from the belt one after
-- the other, and then it is pumped.
--
-- The magazine and the slide move by their "MagazineWeld" and "SlideWeld" in the Handle.
-- This only works out where everything is; Client.TwoHandHold moves the arms there. Runs
-- on every client, for all characters.
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local FloorView = require(script.Parent.FloorView)
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Ammo = require(Shared:WaitForChild("Ammo"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))

local FADE_TIME = 0.15 -- seconds from and to the usual way to hold the gun

-- Where things are, in studs from the middle of the chest, on a body whose shoulders are
-- 0.89 studs from the middle. The arm directions are where the left forearm points.
local BELT = Vector3.new(-0.7, -1, -0.6)
local ARM_AT_GUN = Vector3.new(0.6, 0.15, -0.75)
local ARM_AT_BELT = Vector3.new(0.1, -0.8, -0.55)

-- How the gun is held meanwhile: muzzle up, and the lower side to the left hand. A pistol
-- is far enough from the chest for both hands.
type Tilt = { move: Vector3, pitch: number, roll: number }
local PISTOL: Tilt = { move = Vector3.new(-0.25, 0, -0.4), pitch = math.rad(18), roll = math.rad(-22) }
local RIFLE: Tilt = { move = Vector3.new(-0.1, 0.05, 0.1), pitch = math.rad(10), roll = math.rad(-20) }
local SHELLS: Tilt = { move = Vector3.new(-0.1, 0.1, 0.1), pitch = math.rad(12), roll = math.rad(-40) }

-- Reloading a magazine, as shares of the whole time. It is in at Ammo.MAGAZINE_IN.
local GRABBED, PULLED, AT_BELT, LEAVE_BELT, BELOW_GUN = 0.15, 0.24, 0.42, 0.46, 0.64
local IN = Ammo.MAGAZINE_IN
local LET_GO, BACK = 0.76, 0.94
local SLIDE_BACK = 0.3 -- studs
local SLIDE_FREE, SLIDE_SHUT = 0.8, 0.83

local PORT = Vector3.new(0, 0, 0.15) -- where shells go in, seen from the Handle
local PUMP_DELAY, PUMP_TIME = 0.1, 0.32 -- seconds, after the last shell

type Motion = {
	tool: Tool,
	weapon: GameConfig.Weapon,
	steps: number,
	start: number,
	length: number,
	endedAt: number?,
	wasEmpty: boolean,
	hasDropped: boolean,
	magazine: Weld?,
	magazineRest: CFrame,
	slide: Weld?,
	slideRest: CFrame,
	shell: Model?,
	shellWeld: Weld?,
}
local motions: { [Model]: Motion } = {}

local ReloadMotions = {}

local function ramp(time: number, from: number, to: number): number
	local x = math.clamp((time - from) / (to - from), 0, 1)
	return x * x * (3 - 2 * x)
end

-- 1 until the reload has ended, then down to 0
local function getRest(motion: Motion): number
	return if motion.endedAt then 1 - ramp(os.clock() - motion.endedAt, 0, FADE_TIME) else 1
end

---------------------------------------------------------------- begin and end

local function finish(character: Model)
	local motion = motions[character]
	if not motion then
		return
	end
	motions[character] = nil
	if motion.magazine then
		motion.magazine.C0 = motion.magazineRest
	end
	if motion.slide then
		motion.slide.C0 = motion.slideRest
	end
	if motion.shell then
		motion.shell:Destroy()
	end
end

local function begin(character: Model, tool: Tool, weapon: GameConfig.Weapon, steps: number)
	local magazine = tool:FindFirstChild("MagazineWeld", true) :: Weld?
	local slide = tool:FindFirstChild("SlideWeld", true) :: Weld?
	local handle = tool:FindFirstChild("Handle") :: BasePart?
	local shell, shellWeld = nil :: Model?, nil :: Weld?
	if weapon.OneByOne and handle then
		local new = ReplicatedStorage:WaitForChild("ReloadParts"):WaitForChild("Shell"):Clone() :: Model
		local body = new.PrimaryPart :: BasePart
		local weld = Instance.new("Weld")
		weld.Part0 = handle
		weld.Part1 = body
		weld.Parent = body
		new:PivotTo(handle.CFrame)
		new.Parent = character
		shell, shellWeld = new, weld
	end
	motions[character] = {
		tool = tool,
		weapon = weapon,
		steps = steps,
		start = os.clock(),
		length = Ammo.getReloadTime(weapon, steps),
		endedAt = nil,
		wasEmpty = Ammo.getLoaded(tool) <= 0,
		hasDropped = false,
		magazine = if weapon.OneByOne then nil else magazine,
		magazineRest = if magazine then magazine.C0 else CFrame.identity,
		slide = slide,
		slideRest = if slide then slide.C0 else CFrame.identity,
		shell = shell,
		shellWeld = shellWeld,
	}
end

-- Call this every frame, before the others. True while the character reloads.
function ReloadMotions.update(character: Model, tool: Tool?): boolean
	local steps = character:GetAttribute("Reloading") :: number?
	local weapon = tool and GameConfig.Weapons[tool.Name]
	local motion = motions[character]
	if motion and (motion.tool ~= tool or steps and motion.endedAt) then
		finish(character)
		motion = nil :: any
	end
	if not motion and steps and tool and weapon and weapon.Magazine then
		begin(character, tool, weapon, steps)
	elseif motion and not steps then
		motion.endedAt = motion.endedAt or os.clock()
		if getRest(motion) <= 0 then
			finish(character)
		end
	end
	return motions[character] ~= nil
end

-- How much the arms belong to the reload, 0 to 1, for a gun that is usually held in one
-- hand.
function ReloadMotions.getWeight(character: Model): number
	local motion = motions[character]
	return if motion then ramp(os.clock() - motion.start, 0, FADE_TIME) * getRest(motion) else 0
end

-- How far the pump is back, 0 to 1.
function ReloadMotions.getPump(character: Model): number
	local motion = motions[character]
	if not motion or not motion.weapon.OneByOne or motion.endedAt then
		return 0
	end
	local since = os.clock() - motion.start - (motion.length - GameConfig.Reloading.OneByOneEnd)
	return math.sin(math.pi * math.clamp((since - PUMP_DELAY) / PUMP_TIME, 0, 1))
end

---------------------------------------------------------------- the movement

-- An empty magazine falls out of the gun and lies on the ground for a moment.
local function drop(character: Model, magazine: BasePart)
	if FloorView.isBodyHidden(character) then
		return
	end
	local old = magazine:Clone()
	for _, child in old:GetChildren() do
		if not child:IsA("SurfaceAppearance") and not child:IsA("DataModelMesh") then
			child:Destroy()
		end
	end
	old.Name = "OldMagazine"
	old.Anchored = true
	old.CanCollide = false
	old.CanQuery = false
	old.CanTouch = false
	old.CFrame = magazine.CFrame
	old.Parent = workspace
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { character }
	params.RespectCanCollide = true
	local hit = workspace:Raycast(old.Position, Vector3.new(0, -12, 0), params)
	local ground = if hit then hit.Position else old.Position - Vector3.new(0, 3, 0)
	local lying = CFrame.new(ground + Vector3.new(0, old.Size.X / 2, 0))
		* CFrame.Angles(0, math.random() * 2 * math.pi, 0)
		* CFrame.Angles(0, 0, math.pi / 2)
	local time = math.sqrt(2 * (old.Position - ground).Magnitude / 60)
	TweenService:Create(old, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { CFrame = lying }):Play()
	TweenService:Create(old, TweenInfo.new(0.5, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, 2.5), { Transparency = 1 })
		:Play()
	Debris:AddItem(old, 3.2)
end

-- The left hand at this point, with the forearm in this direction of the body
local function reachTo(body: CFrame, point: Vector3, arm: Vector3): CFrame
	return CFrame.lookAlong(point, body:VectorToWorldSpace(arm))
end

local function tiltGun(hand: CFrame, tilt: Tilt, scale: number, amount: number, push: number): CFrame
	return hand
		* CFrame.new(tilt.move * scale * amount + Vector3.new(0, 0.08 * push, 0))
		* CFrame.Angles(tilt.pitch * amount, 0, tilt.roll * amount)
end

local function poseMagazine(
	character: Model,
	motion: Motion,
	hand: CFrame,
	reach: CFrame?,
	body: CFrame,
	scale: number
): (CFrame, CFrame)
	local x = math.clamp((os.clock() - motion.start) / motion.length, 0, 1)
	local amount = ramp(x, 0, GRABBED) * (1 - ramp(x, 0.8, 0.98))
	local push = ramp(x, IN - 0.03, IN) * (1 - ramp(x, IN, IN + 0.08))
	local gun = tiltGun(hand, if reach then RIFLE else PISTOL, scale, amount, push)
	local handle = gun * motion.tool.Grip:Inverse()

	-- The slide stays back while the gun is empty.
	if motion.slide and motion.wasEmpty then
		local back = (1 - ramp(x, SLIDE_FREE, SLIDE_SHUT)) * getRest(motion)
		motion.slide.C0 = CFrame.new(0, 0, SLIDE_BACK * back) * motion.slideRest
	end

	local weld = motion.magazine
	local magazine = weld and weld.Part1
	if not weld or not magazine then
		return gun, gun * (reach or CFrame.identity)
	end
	local height = magazine.Size.Y
	local inside = handle * motion.magazineRest
	local below = inside * CFrame.new(0, -height * 0.8, 0)
	local belt = body * CFrame.new(BELT * scale)
	local place
	if x < PULLED then
		place = inside:Lerp(below, ramp(x, GRABBED, PULLED))
	elseif x < AT_BELT then
		-- An empty one falls, and the new one waits at the belt.
		place = if motion.wasEmpty then belt else below:Lerp(belt, ramp(x, PULLED, AT_BELT))
		if motion.wasEmpty and not motion.hasDropped then
			motion.hasDropped = true
			drop(character, magazine)
		end
	else
		place = belt:Lerp(below, ramp(x, LEAVE_BELT, BELOW_GUN)):Lerp(inside, ramp(x, BELOW_GUN, IN))
	end
	weld.C0 = motion.magazineRest:Lerp(handle:ToObjectSpace(place), getRest(motion))

	local function hold(at: CFrame, arm: Vector3): CFrame
		return reachTo(body, (at * CFrame.new(0, -height * 0.3, 0)).Position, arm)
	end
	-- Before and after, the left hand is at its usual place, or stays at the magazine.
	local atGun = hold(inside, ARM_AT_GUN)
	local rest = if reach then gun * reach else atGun
	local left
	if x < GRABBED then
		left = rest:Lerp(atGun, ramp(x, 0, GRABBED))
	elseif x < PULLED then
		left = hold(place, ARM_AT_GUN)
	elseif x < AT_BELT then
		left = hold(below, ARM_AT_GUN):Lerp(hold(belt, ARM_AT_BELT), ramp(x, PULLED, AT_BELT))
	elseif x < LET_GO then
		left = hold(place, ARM_AT_BELT:Lerp(ARM_AT_GUN, ramp(x, LEAVE_BELT, BELOW_GUN)))
	else
		left = atGun:Lerp(rest, ramp(x, LET_GO, BACK))
	end
	return gun, left
end

local function poseShells(motion: Motion, hand: CFrame, reach: CFrame, body: CFrame, scale: number): (CFrame, CFrame)
	local time = os.clock() - motion.start
	local first = GameConfig.Reloading.OneByOneStart
	local each = motion.weapon.ReloadTime :: number
	local last = first + motion.steps * each
	local step = math.floor((time - first) / each) + 1
	local x = (time - first) / each - (step - 1)
	local push = if step >= 1 and step <= motion.steps then ramp(x, 0.5, Ammo.BULLET_IN) * (1 - ramp(x, Ammo.BULLET_IN, 0.95)) else 0
	local amount = ramp(time, 0, first) * (1 - ramp(time, last - each * 0.2, last + PUMP_DELAY))
	local gun = tiltGun(hand, SHELLS, scale, amount, push * 0.6)
	local handle = gun * motion.tool.Grip:Inverse()

	local rest = gun * reach
	local belt = body * CFrame.new(BELT * scale)
	local atBelt = reachTo(body, belt.Position, ARM_AT_BELT)
	-- The shell lies along the barrel, its metal end to the back.
	local inside = handle * CFrame.new(PORT) * CFrame.Angles(0, math.pi / 2, 0)
	local below = handle * CFrame.new(PORT + Vector3.new(0, -0.4, 0.12)) * CFrame.Angles(0, math.pi / 2, 0)
	local function hold(at: CFrame, arm: Vector3): CFrame
		return reachTo(body, at.Position - handle.UpVector * 0.12, arm)
	end

	local left = rest
	local shell = nil :: CFrame?
	if time < first then
		left = rest:Lerp(atBelt, ramp(time, 0, first))
	elseif step <= motion.steps then
		if x < Ammo.BULLET_IN then
			local up = ramp(x, 0, 0.42)
			local turned = belt.Position
			local at = (inside.Rotation + turned):Lerp(below, up):Lerp(inside, ramp(x, 0.42, Ammo.BULLET_IN))
			shell = at
			left = hold(at, ARM_AT_BELT:Lerp(ARM_AT_GUN, up))
		else
			left = hold(inside, ARM_AT_GUN):Lerp(if step < motion.steps then atBelt else rest, ramp(x, Ammo.BULLET_IN, 1))
		end
	end

	if motion.shell and motion.shellWeld then
		local isShown = shell ~= nil and not motion.endedAt
		if shell then
			motion.shellWeld.C0 = handle:ToObjectSpace(shell)
		end
		for _, part in motion.shell:GetChildren() do
			if part:IsA("BasePart") then
				part.Transparency = if isShown then 0 else 1
			end
		end
	end
	return gun, left
end

-- Where the right hand with the gun and the left hand are now. All places are seen from
-- the chest: hand is where the gun usually is, reach the usual place of the left hand on
-- it (nil if it has none), and body the direction the body faces.
function ReloadMotions.pose(character: Model, hand: CFrame, reach: CFrame?, body: CFrame, scale: number): (CFrame, CFrame)
	local motion = motions[character]
	if not motion then
		return hand, hand * (reach or CFrame.identity)
	end
	local gun, left
	if motion.weapon.OneByOne then
		gun, left = poseShells(motion, hand, reach or CFrame.identity, body, scale)
	else
		gun, left = poseMagazine(character, motion, hand, reach, body, scale)
	end
	if motion.endedAt and reach then
		local rest = getRest(motion)
		return hand:Lerp(gun, rest), (hand * reach):Lerp(left, rest)
	end
	return gun, left
end

return ReloadMotions
