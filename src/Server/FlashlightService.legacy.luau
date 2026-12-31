--!strict
-- Gives every character a flashlight and spare batteries, and decides what happens
-- with them. Both are Tools in the Backpack. How full a battery is, from 100 to 0,
-- is in the "Charge" attribute: on the Battery, and on the Flashlight for the one
-- inside it.
--
-- The flashlight never takes the place of a weapon, so its Tool stays in the
-- Backpack. The character's "Flashlight" attribute says that it is taken,
-- "FlashlightOn" that it shines and "SwitchingBattery" that the battery is being
-- switched; Client.FlashlightHold draws all of that. The battery is taken in the
-- hand like any other Tool. The numbers are in GameConfig.Flashlight.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Inventory = require(ReplicatedStorage.Shared.Inventory)
local Hands = require(script.Parent.Hands)
local Storage = require(script.Parent.Storage)
local Config = GameConfig.Flashlight
local FlashlightAction = ReplicatedStorage.Remotes.FlashlightAction
local templates = ServerStorage.Items

local FULL = 100
local MINIMUM = 0.5 -- a battery with less than this is thrown away
local DRAIN_STEP = 0.25 -- seconds

-- The player switched the light on and not off again. Still true after the battery
-- ran out, so that the light comes back with the next one.
local wantsLight: { [Player]: boolean } = {}
-- Whoever has a battery in the hand; the weapon comes back afterwards
local tokens: { [Player]: Hands.Token } = {}

type Actor = {
	player: Player,
	character: Model,
	humanoid: Humanoid,
	backpack: Backpack,
}

local function getActor(player: Player): Actor?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not character or not humanoid or humanoid.Health <= 0 or not backpack then
		return nil
	end
	return { player = player, character = character, humanoid = humanoid, backpack = backpack }
end

local function getCharge(tool: Instance): number
	return (tool:GetAttribute("Charge") or 0) :: number
end

-- Lets the light shine if the player wants it and nothing is in the way.
local function updateLight(actor: Actor)
	local flashlight = actor.backpack:FindFirstChild("Flashlight")
	local isOn = flashlight ~= nil
		and getCharge(flashlight) > 0
		and wantsLight[actor.player] == true
		and actor.character:GetAttribute("Flashlight") == true
		and not actor.character:GetAttribute("SwitchingBattery")
	actor.character:SetAttribute("FlashlightOn", if isOn then true else nil)
end

local function putBatteryAway(actor: Actor)
	local token = tokens[actor.player]
	tokens[actor.player] = nil :: any
	actor.humanoid:UnequipTools()
	if token then
		Hands.done(actor.player, token)
	end
end

local actions: { [string]: (Actor, string?) -> () } = {}

-- Takes the flashlight, or puts it away.
function actions.Take(actor)
	if actor.character:GetAttribute("SwitchingBattery") then
		return
	end
	local isTaken = actor.character:GetAttribute("Flashlight") == true
	if not isTaken and not actor.backpack:FindFirstChild("Flashlight") then
		return
	end
	wantsLight[actor.player] = nil :: any
	actor.character:SetAttribute("Flashlight", if isTaken then nil else true)
	updateLight(actor)
end

function actions.On(actor)
	if actor.character:GetAttribute("Flashlight") then
		wantsLight[actor.player] = true
		updateLight(actor)
	end
end

function actions.Off(actor)
	wantsLight[actor.player] = nil :: any
	updateLight(actor)
end

-- Takes a battery in the hand, or puts it away. It is the one with the most power,
-- in the whole backpack or in one place there.
function actions.Battery(actor, slot)
	local held = actor.character:FindFirstChildOfClass("Tool")
	if held and held.Name == "Battery" then
		putBatteryAway(actor)
		return
	end
	local battery = Inventory.pick(actor.player, "Battery", slot)
	if not battery or actor.character:GetAttribute("Action") then
		return -- there is none, or the character is on furniture
	end
	local token = Hands.free(actor.player)
	if not token then
		return
	elseif battery.Parent ~= actor.backpack then
		Hands.done(actor.player, token)
		return
	end
	tokens[actor.player] = token
	actor.humanoid:EquipTool(battery)
end

-- Puts the battery that is in the hand into the flashlight. The one that was
-- inside goes to the Backpack with what is left in it, or away if it is empty.
function actions.Switch(actor)
	local character = actor.character
	local battery = character:FindFirstChildOfClass("Tool")
	local flashlight = actor.backpack:FindFirstChild("Flashlight")
	if
		not battery
		or battery.Name ~= "Battery"
		or not flashlight
		or character:GetAttribute("SwitchingBattery")
	then
		return
	end

	character:SetAttribute("SwitchingBattery", true)
	updateLight(actor)
	local finish = os.clock() + Config.SwitchTime
	local isDone = true
	while os.clock() < finish do
		task.wait()
		if battery.Parent ~= character or actor.humanoid.Health <= 0 then
			isDone = false -- the hand was needed for something else
			break
		end
	end

	if isDone then
		local old = getCharge(flashlight)
		flashlight:SetAttribute("Charge", getCharge(battery))
		battery:SetAttribute("Charge", old)
		putBatteryAway(actor)
		if old < MINIMUM then
			battery:Destroy()
		end
	end
	character:SetAttribute("SwitchingBattery", nil)
	if actor.humanoid.Health > 0 then
		updateLight(actor)
	end
end

FlashlightAction.OnServerEvent:Connect(function(player, name: any, slot: any)
	local action = if type(name) == "string" then actions[name] else nil
	local actor = getActor(player)
	if action and actor and (slot == nil or Inventory.isSlot(slot)) then
		action(actor, slot)
	end
end)

local function onCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	player:WaitForChild("Backpack")
	if not character:IsDescendantOf(workspace) then
		return -- replaced by a newer character meanwhile
	end
	wantsLight[player] = nil :: any
	tokens[player] = nil :: any
	for _, name in GameConfig.StartingGear do
		local template = templates:FindFirstChild(name)
		if template then
			for _ = 1, GameConfig.StartingCounts[name] or 1 do
				local tool = template:Clone()
				tool:SetAttribute("Charge", FULL)
				if not Storage.give(player, tool) then
					warn(`There is no room for {name} in the backpack`)
					tool:Destroy()
				end
			end
		else
			warn(`There is no item named {name} in ServerStorage.Items`)
		end
	end
	humanoid.Died:Once(function()
		character:SetAttribute("FlashlightOn", nil)
		character:SetAttribute("Flashlight", nil)
	end)
end

local function onPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	if player.Character then
		onCharacter(player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
Players.PlayerRemoving:Connect(function(player)
	wantsLight[player] = nil :: any
	tokens[player] = nil :: any
end)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end

while true do
	local passed = task.wait(DRAIN_STEP)
	for _, player in Players:GetPlayers() do
		local actor = getActor(player)
		local flashlight = actor and actor.backpack:FindFirstChild("Flashlight")
		if actor and flashlight and actor.character:GetAttribute("FlashlightOn") then
			local used = passed / Config.BatteryTime * FULL
			flashlight:SetAttribute("Charge", math.max(getCharge(flashlight) - used, 0))
			updateLight(actor)
		end
	end
end
