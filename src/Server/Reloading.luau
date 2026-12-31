--!strict
-- Puts bullets from the backpack into the gun in the hand. ShootingService asks for it
-- when a gun is empty, and the player can ask earlier (see Client.AmmoPanel).
--
-- While it lasts, the character's "Reloading" attribute is the number of movements it
-- takes: 1 for a magazine, or one for each bullet. Client.ReloadMotions shows it.
-- Putting the gun away, sitting down or dying stops it; bullets that are in the gun by
-- then stay there, and the others stay in the backpack.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Ammo = require(ReplicatedStorage.Shared.Ammo)
local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Storage = require(script.Parent.Storage)

local Reloading = {}

local function run(player: Player, character: Model, humanoid: Humanoid, tool: Tool, weapon: GameConfig.Weapon, steps: number)
	local start = os.clock()
	local function waitUntil(time: number): boolean
		while os.clock() - start < time do
			task.wait()
			if
				tool.Parent ~= character
				or humanoid.Health <= 0
				or not character:IsDescendantOf(workspace)
				or character:GetAttribute("WeaponMotion") -- it is being put away
				or character:GetAttribute("Action") -- on furniture
			then
				return false
			end
		end
		return true
	end

	for step = 1, steps do
		if not waitUntil(Ammo.getStepTime(weapon, step)) then
			return
		end
		local loaded = Ammo.getLoaded(tool)
		local wanted = if weapon.OneByOne then 1 else (weapon.Magazine :: number) - loaded
		tool:SetAttribute("Loaded", loaded + Storage.takeBullets(player, weapon.Ammo :: string, wanted))
	end
	waitUntil(Ammo.getReloadTime(weapon, steps))
end

-- Starts to reload the gun in the hand. Returns false if it isn't possible: there is no
-- gun, it is full, there are no bullets for it, or the hands are busy.
function Reloading.start(player: Player): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local tool = character and character:FindFirstChildOfClass("Tool")
	local weapon = tool and GameConfig.Weapons[tool.Name]
	if
		not character
		or not humanoid
		or humanoid.Health <= 0
		or not tool
		or not weapon
		or not Ammo.usesBullets(weapon)
		or character:GetAttribute("Reloading")
		or character:GetAttribute("WeaponMotion")
		or character:GetAttribute("Action")
	then
		return false
	end
	local missing = (weapon.Magazine :: number) - Ammo.getLoaded(tool)
	local bullets = math.min(missing, Ammo.getReserve(player, weapon))
	if bullets <= 0 then
		return false
	end
	local steps = Ammo.getSteps(weapon, bullets)
	character:SetAttribute("Reloading", steps)
	task.spawn(function()
		local ok, message = pcall(run, player, character, humanoid, tool, weapon, steps)
		character:SetAttribute("Reloading", nil) -- also after an error, or it could never shoot again
		if not ok then
			warn(message)
		end
	end)
	return true
end

return Reloading
