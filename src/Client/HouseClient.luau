--!strict
-- The client's copy of the house. Previews change parts on this screen only;
-- commits ask the server and fall back to the real house if it says no.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local House = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("House")
local HousePlan = require(House.HousePlan)
local HouseRenderer = require(House.HouseRenderer)
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local HouseClient = {}

local map = workspace:WaitForChild("TestMap")
local state: HousePlan.State
local previewing = false

function HouseClient.getState(): HousePlan.State
	return state
end

-- Only the owner may change the house. The server checks this again.
function HouseClient.isOwner(): boolean
	return map:GetAttribute("OwnerId") == Players.LocalPlayer.UserId
end

function HouseClient.preview(preview: HousePlan.State)
	previewing = true
	HouseRenderer.render(map, preview)
end

function HouseClient.cancelPreview()
	previewing = false
	HouseRenderer.render(map, state)
end

-- Keeps the preview on screen while the server decides.
function HouseClient.commit(preview: HousePlan.State, action: string, ...: any): (boolean, string?)
	state = preview
	previewing = false
	local called, ok, reason = pcall(Remotes.EditHouse.InvokeServer, Remotes.EditHouse, action, ...)
	if not called or not ok then
		state = Remotes.GetHouse:InvokeServer()
		if not previewing then
			HouseRenderer.render(map, state)
		end
		return false, if called then reason else "The server didn't answer"
	end
	return true
end

function HouseClient.start()
	Remotes.HouseChanged.OnClientEvent:Connect(function(newState)
		state = newState
		if not previewing then
			HouseRenderer.render(map, state)
		end
	end)
	state = Remotes.GetHouse:InvokeServer()
end

return HouseClient
