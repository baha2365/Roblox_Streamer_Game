--!strict
-- The train carries the character by itself, but not the places that scripts
-- remember, such as the way of a walk. While the character rides, this tells
-- them every frame how far the train has moved.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Floors = require(Shared:WaitForChild("Floors"))
local Train = require(Shared:WaitForChild("Train"))

local TrainRide = {}

local listeners: { (Vector3) -> () } = {}
local lastShift = Vector3.zero
local aboard = false

-- Calls a function with the way the train has made, in studs.
function TrainRide.onMoved(listener: (Vector3) -> ())
	table.insert(listeners, listener)
end

-- True while this player's character is on the train.
function TrainRide.isAboard(): boolean
	return aboard
end

local function step()
	local character = Players.LocalPlayer.Character
	local feet = character and Floors.getFeet(character)
	aboard = feet ~= nil and Train.isAboard(feet)
	local shift = Train.getShift()
	local moved = shift - lastShift
	lastShift = shift
	if aboard and moved ~= Vector3.zero then
		for _, listener in listeners do
			listener(moved)
		end
	end
end

function TrainRide.start()
	lastShift = Train.getShift()
	-- Before the camera and everything that walks.
	RunService:BindToRenderStep("TrainRide", Enum.RenderPriority.Input.Value + 1, step)
end

return TrainRide
