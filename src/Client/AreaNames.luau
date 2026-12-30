--!strict
-- Says where the character is when it gets to another area of the map, and tells
-- those on the train when to stop for the station there. The areas and their
-- words are in GameConfig.Areas.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Areas = require(Shared:WaitForChild("Areas"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Train = require(Shared:WaitForChild("Train"))
local Toast = require(script.Parent.Toast)

local SOON = 12 -- seconds before the station when the first message comes
local REACTION = 0.8 -- seconds a player needs to press Stop

local AreaNames = {}

-- 0: nothing said yet, 1: said that the station comes, 2: said to stop
local told: { [string]: number } = {}

local function watchStations()
	local train, root = Train.getModel(), Train.getRoot()
	if not train or not root then
		return
	end
	local speed = (train:GetAttribute("Speed") or 0) :: number
	local throttle = (train:GetAttribute("Throttle") or 0) :: number
	for name, area in GameConfig.Areas do
		local left = (area.StationX - root.Position.X) * math.sign(speed)
		local pace = math.abs(speed)
		if pace < 3 or left < 0 or left > pace * SOON then
			told[name] = 0
		elseif throttle ~= 0 then
			local brakes = pace * pace / (2 * GameConfig.Train.Brake)
			if left < brakes + pace * REACTION then
				if told[name] ~= 2 then
					told[name] = 2
					Toast.show(`Press Stop now for {area.Label} station`)
				end
			elseif told[name] ~= 1 then
				told[name] = 1
				Toast.show(`{area.Label} station is near. Get ready to stop`)
			end
		end
	end
end

local function watch()
	local player = Players.LocalPlayer :: Player
	local last = nil :: string?
	while true do
		task.wait(0.25)
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root then
			continue
		end
		local isAboard = Train.isAboard(root.Position - Vector3.new(0, 2.5, 0))
		if isAboard then
			watchStations()
		end
		local train = Train.getModel()
		if isAboard and train and train:GetAttribute("Speed") ~= 0 then
			continue -- its name is said when the train has stopped
		end
		local name = Areas.get(root.Position)
		if name ~= last then
			local area = GameConfig.Areas[name]
			if area and last then
				Toast.show(`{area.Label}. {area.Hint}`)
			end
			last = name
		end
	end
end

function AreaNames.start()
	task.spawn(watch)
end

return AreaNames
