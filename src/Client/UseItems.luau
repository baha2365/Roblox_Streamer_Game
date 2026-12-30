--!strict
-- Click furniture and the character walks over and uses it: sits, lies down or
-- types. Clicking anything else makes them get up first.
local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Animations = require(Shared.GameConfig).Animations
local ItemSpots = require(Shared.ItemSpots)
local ClickToMove = require(script.Parent.ClickToMove)
local Toast = require(script.Parent.Toast)
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local FADE_TIME = 0.35

local player = Players.LocalPlayer

local UseItems = {}

local spotInUse: Attachment? = nil
local requesting = false -- the server is putting us on something
local clickId = 0 -- a newer click cancels older ones

local function isUsing(): boolean
	local character = player.Character
	return character ~= nil and character:GetAttribute("Action") ~= nil
end

local function request(spot: Attachment)
	local character = player.Character
	if not character then
		return
	end
	requesting = true
	local called, ok, reason =
		pcall(Remotes.UseItem.InvokeServer, Remotes.UseItem, spot, character:GetPivot())
	requesting = false
	if called and ok then
		spotInUse = spot
	else
		Toast.show(if called and reason then reason else "That didn't work")
	end
end

local function standUp()
	while requesting do
		task.wait()
	end
	if isUsing() then
		pcall(Remotes.StopUsing.InvokeServer, Remotes.StopUsing)
	end
	spotInUse = nil
end

local function findItem(instance: Instance?): Model?
	while instance and instance ~= workspace do
		if instance:HasTag("BuildItem") then
			return instance :: Model
		end
		instance = instance.Parent
	end
	return nil
end

-- Returns true if the click is dealt with, false to let the character walk
-- there as usual.
local function onClick(hit: RaycastResult): boolean
	clickId += 1
	local id = clickId

	local model = findItem(hit.Instance)
	local spot: Attachment? = nil
	if model then
		local hasSpots
		spot, hasSpots = ItemSpots.pick(model, hit.Position, player.UserId)
		if hasSpots and not spot then
			Toast.show("Somebody is already using that")
			return true
		end
	end
	local seat: Attachment? = nil
	if spot then
		local reason
		seat, reason = ItemSpots.getSeat(spot, player.UserId)
		if not seat then
			Toast.show(reason or "You can't use that")
			return true
		end
	end

	while requesting do
		task.wait()
	end
	if id ~= clickId then
		return true
	end
	if isUsing() then
		if spot and spot == spotInUse then
			return true -- already on it
		end
		if spot and seat and spotInUse and seat == ItemSpots.getSeat(spotInUse, player.UserId) then
			request(spot) -- same chair, other activity
			return true
		end
		standUp()
		if id ~= clickId then
			return true
		end
	end
	if not spot or not seat then
		return false
	end

	local feet = ClickToMove.getFeet()
	if not feet then
		return true
	end
	local approaches = ItemSpots.getApproaches(seat, feet)
	local reachable = ClickToMove.walkToFirst(approaches, function()
		if id == clickId then
			request(spot)
		end
	end)
	if id == clickId then
		ClickToMove.showMarker(approaches[1] or hit.Position, reachable)
		if not reachable then
			Toast.show("I can't get to that")
		end
	end
	return true
end

-- Gets up from the furniture; returns when the character stands beside it. A
-- click on something else still counts.
function UseItems.getUp()
	standUp()
end

-- Drops whatever the character is doing or about to do.
function UseItems.cancel()
	clickId += 1
	standUp()
end

-- The server says what the character does; this plays the matching animation.
-- Other players see it too, because a player's own animations replicate.
local function animate(character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local animator = humanoid:WaitForChild("Animator") :: Animator
	local tracks: { [string]: AnimationTrack } = {}
	local playing: AnimationTrack? = nil

	local function update()
		local action = character:GetAttribute("Action") :: string?
		local track: AnimationTrack? = nil
		if action and Animations[action] then
			track = tracks[action]
			if not track then
				local animation = Instance.new("Animation")
				animation.AnimationId = Animations[action]
				local loaded = animator:LoadAnimation(animation)
				loaded.Priority = Enum.AnimationPriority.Action
				loaded.Looped = true
				tracks[action] = loaded
				track = loaded
			end
		end
		if track == playing then
			return
		end
		if playing then
			playing:Stop(FADE_TIME)
		end
		if track then
			track:Play(FADE_TIME)
		end
		playing = track
	end
	character:GetAttributeChangedSignal("Action"):Connect(update)
	update()
end

function UseItems.start()
	ClickToMove.addClickHandler(onClick)

	player.CharacterAdded:Connect(function(character)
		clickId += 1
		spotInUse = nil
		animate(character)
	end)
	if player.Character then
		task.spawn(animate, player.Character)
	end

	-- Load the animations now, so the first use doesn't start in a T-pose.
	task.spawn(function()
		local list = {}
		for _, id in Animations do
			local animation = Instance.new("Animation")
			animation.AnimationId = id
			table.insert(list, animation)
		end
		ContentProvider:PreloadAsync(list)
	end)
end

return UseItems
