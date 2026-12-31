--!strict
-- Uses the things in the backpack: weapons are taken in the hand or put away, food,
-- drinks and medicines are used, the flashlight and batteries are taken, and bullets go
-- into the gun in the hand. Comes
-- from the quick cells with the keys 1 to 5, from the backpack screen (see
-- Client.BackpackScreen), and from the actions in Inputs.ItemContext that have the
-- name of a thing, such as "Knife". Says why, if it isn't possible now.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Inventory = require(Shared:WaitForChild("Inventory"))
local ItemNeeds = require(Shared:WaitForChild("ItemNeeds"))
local Story = require(Shared:WaitForChild("Story"))
local Ammo = require(Shared:WaitForChild("Ammo"))
local AmmoPanel = require(script.Parent.AmmoPanel)
local FlashlightPanel = require(script.Parent.FlashlightPanel)
local Toast = require(script.Parent.Toast)

local player = Players.LocalPlayer

local ItemUse = {}

local function pickWeapon(character: Model, slot: string)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	elseif character:GetAttribute("Action") then
		Toast.show("Get up first")
		return
	end
	local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("PickWeapon") :: RemoteEvent
	remote:FireServer(slot)
end

-- The slot is the place in the backpack to take it from; without it, any place.
function ItemUse.use(name: string, slot: string?)
	local character = player.Character
	if not character then
		return
	end
	local held = character:FindFirstChildOfClass("Tool")
	local isHeld = held ~= nil and held.Name == name
	local tool = if isHeld and held then held else Inventory.pick(player, name, slot)
	if not tool then
		Toast.show(`{GameConfig.Backpack.Items[name].Label}: I have none left`)
		return
	end
	if GameConfig.Backpack.Items[name].Kind == "Wood" then
		Toast.show(if Story.hasReached("Repair") then "Store it in the train, in the wagon behind the engine" else "I can't use that now")
		return
	elseif GameConfig.Backpack.Items[name].Kind == "Bullets" then
		if AmmoPanel.fits(name) then
			AmmoPanel.reload()
		else
			local gun = Ammo.getGun(name)
			Toast.show(if gun then `Take the {GameConfig.Backpack.Items[gun].Label} first` else "There is no gun for these")
		end
		return
	end
	if GameConfig.Weapons[name] then
		pickWeapon(character, slot or tool:GetAttribute("Slot") :: string)
		return
	end
	local item = GameConfig.Items[name]
	if not item then
		FlashlightPanel.pick(name, slot)
		return
	end
	if character:GetAttribute("Action") then
		Toast.show("Get up first")
		return
	end
	if held and GameConfig.Items[held.Name] then
		return -- still using one
	end
	local reason = ItemNeeds.whyNot(character, item)
	if reason then
		Toast.show(reason)
		return
	end
	local consume = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Consume") :: RemoteEvent
	consume:FireServer(name, slot)
end

-- Uses what is in this place, if there is something.
function ItemUse.useSlot(slot: string)
	local tool = Inventory.getSlot(player, slot)[1]
	if tool then
		ItemUse.use(tool.Name, slot)
	end
end

function ItemUse.start()
	local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("ItemContext")
	for i = 1, GameConfig.Backpack.Quick do
		local action = context:WaitForChild(`Quick{i}`) :: InputAction
		action.Pressed:Connect(function()
			ItemUse.useSlot(`Quick{i}`)
		end)
	end
	for name in GameConfig.Backpack.Items do
		local action = context:FindFirstChild(name) :: InputAction?
		if action then
			action.Pressed:Connect(function()
				ItemUse.use(name)
			end)
		end
	end
end

return ItemUse
