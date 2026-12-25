--!strict
-- Draws people getting on and off furniture, and chairs sliding to the desk.
-- The server only says where things end up; every client moves them there
-- smoothly, for its own character and everybody else's.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.GameConfig).Interactions
local HouseRenderer = require(Shared.House.HouseRenderer)
local HouseClient = require(script.Parent.HouseClient)

local FurnitureMotion = {}

local map = workspace:WaitForChild("TestMap") :: Model

local function watchWeld(weld: Instance)
	local function move()
		local goal = weld:GetAttribute("Goal")
		if goal then
			local info = TweenInfo.new(Config.MoveTime, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
			TweenService:Create(weld, info, { C0 = goal }):Play()
		end
	end
	weld:GetAttributeChangedSignal("Goal"):Connect(move)
	move()
end

local function watchItem(item: Instance)
	if not item:IsA("Model") or not item:GetAttribute("DeskChair") then
		return
	end
	local slideId = 0 -- a new slide stops the old one
	item:GetAttributeChangedSignal("Slide"):Connect(function()
		slideId += 1
		local id = slideId
		local from = item:GetPivot()
		local elapsed = 0
		while elapsed < Config.SlideTime do
			elapsed += RunService.PreSimulation:Wait()
			local goal = HouseRenderer.getItemPivot(map:GetPivot(), HouseClient.getState(), item)
			if id ~= slideId or not goal then
				return
			end
			local alpha = TweenService:GetValue(
				math.min(elapsed / Config.SlideTime, 1),
				Enum.EasingStyle.Quad,
				Enum.EasingDirection.InOut
			)
			item:PivotTo(from:Lerp(goal, alpha))
		end
	end)
end

function FurnitureMotion.start()
	CollectionService:GetInstanceAddedSignal("FurnitureWeld"):Connect(watchWeld)
	for _, weld in CollectionService:GetTagged("FurnitureWeld") do
		watchWeld(weld)
	end
	CollectionService:GetInstanceAddedSignal("BuildItem"):Connect(watchItem)
	for _, item in CollectionService:GetTagged("BuildItem") do
		watchItem(item)
	end
end

return FurnitureMotion
