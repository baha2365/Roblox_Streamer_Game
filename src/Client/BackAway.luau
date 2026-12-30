--!strict
-- While the player's character stands somewhere and a zombie comes too close, it
-- walks backwards slowly to the safest place around, still facing the zombie.
-- When the zombies are dead it walks back to where it stood. If it sits or lies,
-- it gets up first. Sleeping zombies don't bother it. Anything the player clicks goes first. The numbers are in GameConfig.BackAway.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("GameConfig")).BackAway
local Floors = require(Shared:WaitForChild("Floors"))
local ClickToMove = require(script.Parent.ClickToMove)
local GoAround = require(script.Parent.GoAround)
local Surroundings = require(script.Parent.Surroundings)
local TrainRide = require(script.Parent.TrainRide)
local UseItems = require(script.Parent.UseItems)

local CHOOSE_TIME = 0.25 -- seconds between choosing where to go
local RETURN_TRIES = 3
local AT_POST = 1 -- studs from its place that still count as there
local TURN_SPEED = 8 -- how quickly it changes direction; higher is quicker

-- What makes a place good. All in studs.
local FAR_ENOUGH = 24 -- farther from the zombies than this is no better
local WAY_COST = 0.35 -- for each stud of the way
local OPEN_BONUS = 14 -- for free space all around, so it stays out of corners
local REACH = 6 -- a zombie this close can hit
local REACH_COST = 12 -- so it slips past rather than stay in a corner
local POST_COST = 0.05 -- for each stud from where it stood
local KEEP_BONUS = 2 -- for the place it is already going to

local player = Players.LocalPlayer

local BackAway = {}

-- Where it stood before the first step back. Kept until the player clicks
-- something, so many small walks back don't add up to another place.
local post: Vector3? = nil
local retreating = false
local retreats = 0 -- counted, to notice that one has ended
local choosing = false
local gettingUp = false
local orders = 0
local choseAt = 0
local dangerAt = 0 -- when a zombie was last around
local returnTries = 0
local goalKey: number? = nil
local aim: Vector3? = nil -- the point it walks straight to
local heading = Vector3.zero

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

---------------------------------------------------------------- choosing

-- Picks the safest place around and the point to walk to on the way there. Takes
-- a few frames, so that phones don't stutter; the last choice counts meanwhile.
local function choose(feet: Vector3)
	local retreat = retreats
	Surroundings.prepare(feet)
	local middle = Surroundings.toCell(feet)
	local getFree = Surroundings.countFree(middle)
	task.wait()
	local costs, cells, previous = Surroundings.flood({ feet }, middle, Surroundings.getPrice)
	task.wait()

	-- Zombies walk around things too, so a place behind a wall is safer.
	local inside, outside = {}, {}
	for _, zombie in Surroundings.getZombies() do
		if zombie.isAsleep then
			continue
		end
		local position = zombie.position
		local cell = Surroundings.toCell(position)
		local isInside = math.max(math.abs(cell.x - middle.x), math.abs(cell.z - middle.z)) <= Surroundings.RADIUS
		table.insert(if isInside then inside else outside, position)
	end
	local zombieWays = Surroundings.flood(inside, middle)
	task.wait()
	if retreat ~= retreats or not retreating then
		return
	end

	local best, bestScore = nil :: number?, -math.huge
	for key, cost in costs do
		local cell = cells[key]
		local point = Surroundings.toPoint(cell.x, cell.z)
		local gap = math.min(zombieWays[key] or math.huge, FAR_ENOUGH)
		for _, position in outside do
			gap = math.min(gap, flat(position - point).Magnitude)
		end
		local score = gap - WAY_COST * cost + OPEN_BONUS * getFree(cell) / (2 * Surroundings.OPEN_RADIUS + 1) ^ 2
		if gap < REACH then
			score -= REACH_COST
		end
		if post then
			score -= POST_COST * flat(point - post).Magnitude
		end
		if key == goalKey then
			score += KEEP_BONUS
		end
		if score > bestScore then
			best, bestScore = key, score
		end
	end
	goalKey = best
	aim = if best then Surroundings.getFirstPoint(feet, best, cells, previous) else nil
end

---------------------------------------------------------------- walking

local function stopRetreat()
	retreating = false
	goalKey = nil
	aim = nil
	heading = Vector3.zero
end

local function forget()
	stopRetreat()
	post = nil
	returnTries = 0
end

local function goBack(target: Vector3)
	returnTries += 1
	dangerAt = os.clock() + 1 -- not again right away if there is no way
	ClickToMove.walkTo(target, nil, nil, false, true)
	if returnTries >= RETURN_TRIES and not ClickToMove.getWalk() and post == target then
		forget() -- something stands there now, so it stays here
	end
end

-- True if a zombie is about to reach the character. A runner needs less time for
-- the same distance, so it counts from farther away.
local function isComing(): boolean
	for _, zombie in Surroundings.getZombies() do
		local model = zombie.root.Parent
		local humanoid = model and model:FindFirstChildOfClass("Humanoid")
		local speed = if humanoid then humanoid.WalkSpeed else 0
		if zombie.isOpen and not zombie.isAsleep and zombie.distance < math.max(Config.GetUpDistance, speed * Config.GetUpTime) then
			return true
		end
	end
	return false
end

-- On furniture: gets up when a zombie comes too close.
local function watch(root: BasePart, feet: Vector3)
	if gettingUp or not ClickToMove.isEnabled() then
		return
	end
	Surroundings.look(root, feet)
	if isComing() then
		gettingUp = true
		task.spawn(function()
			pcall(UseItems.getUp)
			gettingUp = false
		end)
	end
end

local function step(deltaTime: number)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	local feet = ClickToMove.getFeet()
	if not character or not humanoid or not root or not feet then
		forget() -- dead
		return
	end
	if character:GetAttribute("Action") then
		forget()
		watch(root, feet)
		return
	end
	if gettingUp or root:FindFirstChild("FurnitureWeld") then
		forget() -- not standing on the ground yet
		return
	end
	if orders ~= ClickToMove.getOrders() then
		orders = ClickToMove.getOrders()
		forget()
	end
	local activity = ClickToMove.getWalk()
	local isOrder = activity == "Order"
	if isOrder and not GoAround.isBlocked() or not ClickToMove.isEnabled() then
		stopRetreat()
		return
	end

	local now = os.clock()
	Surroundings.look(root, feet)
	local nearest = Surroundings.getNearest()
	local distance = if nearest then nearest.distance else math.huge
	local target = character:FindFirstChild("AimTarget") :: ObjectValue?
	if distance < Config.SafeDistance or target and target.Value then
		dangerAt = math.max(dangerAt, now)
	end

	if not retreating then
		local place = Floors.locate(feet)
		-- On the stairs there is nowhere to go.
		if distance < Config.StartDistance and place.low == place.high then
			if activity == "Return" then
				ClickToMove.stop()
			elseif ClickToMove.isSearching() then
				return -- about to walk somewhere
			end
			-- On its way somewhere, it goes on from wherever it is.
			post = if isOrder then nil else post or feet
			returnTries = 0
			retreating = true
			retreats += 1
			choseAt = 0
		elseif post and not activity and not ClickToMove.isSearching() then
			if flat(feet - post).Magnitude < AT_POST then
				returnTries = 0
			elseif now - dangerAt > Config.ReturnDelay then
				task.spawn(goBack, post)
			end
			return
		else
			return
		end
	elseif distance > Config.SafeDistance then
		stopRetreat()
		humanoid:Move(Vector3.zero)
		return
	end

	if not choosing and now - choseAt >= CHOOSE_TIME then
		choseAt = now
		choosing = true
		task.spawn(function()
			local ok, problem = pcall(choose, feet)
			choosing = false -- also after an error, or it would never move again
			if not ok then
				warn(problem)
			end
		end)
	end
	local wanted = Vector3.zero
	if aim then
		local offset = flat(aim - root.Position)
		if offset.Magnitude > 0.5 then
			wanted = offset.Unit
		end
	end
	local isStarting = heading.Magnitude < 0.1
	heading = if isStarting then wanted else heading:Lerp(wanted, math.min(1, deltaTime * TURN_SPEED))
	-- A part of the walking speed, which the server changes with the energy.
	humanoid:Move(heading * math.min(1, Config.Speed / math.max(humanoid.WalkSpeed, 0.1)))
end

-- The zombie it backs away from, to face it even without a gun in the hand.
function BackAway.getThreat(): BasePart?
	local nearest = Surroundings.getNearest()
	return if retreating and nearest then nearest.root else nil
end

function BackAway.start()
	TrainRide.onMoved(function(moved)
		post = if post then post + moved else nil
		aim = if aim then aim + moved else nil
	end)
	-- After ClickToMove and GoAround, so this has the last word.
	RunService:BindToRenderStep("BackAway", Enum.RenderPriority.Character.Value + 3, step)
end

return BackAway
