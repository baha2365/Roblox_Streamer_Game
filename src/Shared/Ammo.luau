--!strict
-- How many bullets are where. The ones in a gun are in its "Loaded" attribute, the
-- others are Tools in the backpack with a "Count" (see Shared.Inventory). Also says how
-- long reloading takes, so the server and the movement on the clients agree.
-- Only reads. Server.Reloading changes them, the numbers are in GameConfig.Weapons.
local GameConfig = require(script.Parent.GameConfig)
local Inventory = require(script.Parent.Inventory)

-- When bullets are in the gun, as a share of the time for a magazine or one bullet
local MAGAZINE_IN = 0.72
local BULLET_IN = 0.66

local Ammo = {}
Ammo.MAGAZINE_IN = MAGAZINE_IN
Ammo.BULLET_IN = BULLET_IN

-- True for a gun that needs bullets, so not for a knife.
function Ammo.usesBullets(weapon: GameConfig.Weapon?): boolean
	return weapon ~= nil and weapon.Ammo ~= nil and weapon.Magazine ~= nil and weapon.ReloadTime ~= nil
end

function Ammo.getLoaded(tool: Instance): number
	return (tool:GetAttribute("Loaded") or 0) :: number
end

-- The bullets in the backpack that fit this gun.
function Ammo.getReserve(player: Player, weapon: GameConfig.Weapon): number
	local total = 0
	for _, tool in Inventory.getTools(player) do
		if tool.Name == weapon.Ammo then
			total += Inventory.getCount(tool)
		end
	end
	return total
end

-- How many movements it takes to put this many bullets in: one for a magazine.
function Ammo.getSteps(weapon: GameConfig.Weapon, bullets: number): number
	return if weapon.OneByOne then bullets else 1
end

-- Seconds from the start until the bullets of this step are in the gun.
function Ammo.getStepTime(weapon: GameConfig.Weapon, step: number): number
	local time = weapon.ReloadTime or 0
	if weapon.OneByOne then
		return GameConfig.Reloading.OneByOneStart + (step - 1 + BULLET_IN) * time
	end
	return time * MAGAZINE_IN
end

-- Seconds for the whole reload.
function Ammo.getReloadTime(weapon: GameConfig.Weapon, steps: number): number
	local time = weapon.ReloadTime or 0
	if weapon.OneByOne then
		return GameConfig.Reloading.OneByOneStart + steps * time + GameConfig.Reloading.OneByOneEnd
	end
	return time
end

-- The gun that these bullets are for, for messages.
function Ammo.getGun(ammo: string): string?
	for name, weapon in GameConfig.Weapons do
		if weapon.Ammo == ammo then
			return name
		end
	end
	return nil
end

return Ammo
