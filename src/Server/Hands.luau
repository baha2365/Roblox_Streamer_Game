--!strict
-- What a character has in its hands. It takes weapons out of the backpack and puts
-- them back one after the other, each with a movement (see Client.WeaponMotions,
-- the times are in GameConfig.WeaponMotion).
--
-- The weapon the player picked is remembered. Whatever else needs the hands asks
-- with Hands.free, which puts the weapon away and returns a token, and gives them
-- back with Hands.done; then the weapon comes out again. Picking a weapon with
-- Hands.want ends that early. On furniture the weapon is away too.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage.Shared.GameConfig)
local Inventory = require(ReplicatedStorage.Shared.Inventory)
local Times = GameConfig.WeaponMotion
local WeaponMotion = ReplicatedStorage.Remotes.WeaponMotion

export type Token = {}

type State = {
	character: Model,
	humanoid: Humanoid,
	backpack: Backpack,
	wanted: Tool?,
	holder: Token?, -- whoever needs the hands instead of the weapon
	isRunning: boolean,
}
local states: { [Player]: State } = {}

local Hands = {}

local function isAlive(state: State): boolean
	return state.humanoid.Health > 0 and state.character:IsDescendantOf(workspace)
end

local function isSeated(state: State): boolean
	return state.character:GetAttribute("Action") ~= nil
end

local function getHeld(state: State): Tool?
	return state.character:FindFirstChildOfClass("Tool")
end

local function isWeapon(tool: Tool): boolean
	return GameConfig.Weapons[tool.Name] ~= nil
end

local function getGoal(state: State): Tool?
	local wanted = state.wanted
	if not wanted or state.holder or isSeated(state) then
		return nil
	end
	return if wanted.Parent == state.backpack or wanted.Parent == state.character then wanted else nil
end

-- Where on the backpack the weapon hangs, or "Inside".
local function getPlace(player: Player, tool: Tool): string
	for place, worn in Inventory.getWornPlaces(player) do
		if worn == tool then
			return place
		end
	end
	return if GameConfig.Weapons[tool.Name].Melee then "InsideBlade" else "Inside"
end

-- Waits, unless the check fails before. Returns whether it didn't.
local function waitWhile(seconds: number, check: () -> boolean): boolean
	local finish = os.clock() + seconds
	while os.clock() < finish do
		task.wait()
		if not check() then
			return false
		end
	end
	return true
end

local function putBack(player: Player, state: State, tool: Tool)
	WeaponMotion:FireAllClients(state.character, "Put", tool.Name, getPlace(player, tool), Times.PutTime)
	waitWhile(Times.PutTime, function()
		return isAlive(state) and not isSeated(state) and tool.Parent == state.character
	end)
	if isAlive(state) and tool.Parent == state.character then
		state.humanoid:UnequipTools()
	end
end

local function takeOut(player: Player, state: State, tool: Tool)
	WeaponMotion:FireAllClients(state.character, "Take", tool.Name, getPlace(player, tool), Times.ReachTime, Times.PullTime)
	local isThere = waitWhile(Times.ReachTime, function()
		return isAlive(state) and getGoal(state) == tool
	end)
	if not isThere or getHeld(state) then
		WeaponMotion:FireAllClients(state.character, "Stop")
		return
	end
	state.humanoid:EquipTool(tool)
	waitWhile(Times.PullTime, function()
		return isAlive(state) and not isSeated(state) and tool.Parent == state.character
	end)
end

-- Goes on until the hands are as they should be. Never two at a time.
local function update(player: Player, state: State)
	if state.isRunning then
		return
	end
	state.isRunning = true
	while states[player] == state and isAlive(state) do
		local held = getHeld(state)
		local goal = getGoal(state)
		if held and not isWeapon(held) then
			if state.holder and not isSeated(state) then
				break -- it belongs to whoever needs the hands
			end
			state.humanoid:UnequipTools()
		elseif held and held ~= goal then
			state.character:SetAttribute("WeaponMotion", true)
			if isSeated(state) then
				state.humanoid:UnequipTools() -- the backpack is off already
			else
				putBack(player, state, held)
			end
		elseif goal and not held then
			state.character:SetAttribute("WeaponMotion", true)
			takeOut(player, state, goal)
		else
			break
		end
	end
	state.character:SetAttribute("WeaponMotion", nil)
	state.isRunning = false
end

-- Picks a weapon, or none with nil. Ends whatever else the hands are doing.
function Hands.want(player: Player, tool: Tool?)
	local state = states[player]
	if state then
		state.wanted = tool
		state.holder = nil
		task.spawn(update, player, state)
	end
end

-- Picks a weapon, or puts it away if it is the one that is picked already.
function Hands.toggle(player: Player, tool: Tool)
	local state = states[player]
	if state then
		Hands.want(player, if state.wanted == tool and not state.holder then nil else tool)
	end
end

-- Empties the hands for something else and waits for it. Returns nil if the player
-- wanted something different meanwhile.
function Hands.free(player: Player): Token?
	local state = states[player]
	if not state or not isAlive(state) or isSeated(state) then
		return nil
	end
	local token: Token = {}
	state.holder = token
	local held = getHeld(state)
	if held and not isWeapon(held) then
		state.humanoid:UnequipTools()
	end
	task.spawn(update, player, state)
	while state.isRunning do
		task.wait()
	end
	return if state.holder == token and isAlive(state) and not getHeld(state) then token else nil
end

-- Whether the hands still belong to whoever got this token.
function Hands.has(player: Player, token: Token): boolean
	local state = states[player]
	return state ~= nil and state.holder == token
end

-- The weapon that is picked, also while something else has the hands.
function Hands.getWanted(player: Player): Tool?
	local state = states[player]
	return if state then state.wanted else nil
end

-- The hands aren't needed any more; the weapon comes back.
function Hands.done(player: Player, token: Token)
	local state = states[player]
	if state and state.holder == token then
		state.holder = nil
		task.spawn(update, player, state)
	end
end

-- Call this for every new character. The tool is in its hand already.
function Hands.start(player: Player, character: Model, tool: Tool?)
	local state: State = {
		character = character,
		humanoid = character:WaitForChild("Humanoid") :: Humanoid,
		backpack = player:WaitForChild("Backpack") :: Backpack,
		wanted = tool,
		holder = nil,
		isRunning = false,
	}
	states[player] = state
	character:GetAttributeChangedSignal("Action"):Connect(function()
		if states[player] ~= state then
			return
		end
		if isSeated(state) then
			state.holder = nil
			state.humanoid:UnequipTools()
		end
		update(player, state)
	end)
end

Players.PlayerRemoving:Connect(function(player)
	states[player] = nil
end)

return Hands
