--!strict
-- How far the story is. All players of a server share it. Server.StoryService moves
-- it on; it is kept in attributes of Workspace, so everybody knows it. The words and
-- numbers are in GameConfig.Story.
--   Search: the player looks for other survivors and knows nothing about the train
--   Follow: the mechanic is free and walks behind the player
--   Repair: he works in the train, which can't drive yet
--   Ready: the train can drive
--   Arrived: it has stopped in the village
local STAGES = { "Search", "Follow", "Repair", "Ready", "Arrived" }
local STAGE, REPAIRED_AT = "StoryStage", "TrainRepairedAt"

local Story = {}

function Story.getStage(): string
	return (workspace:GetAttribute(STAGE) or STAGES[1]) :: string
end

-- True from the beginning of a stage on.
function Story.hasReached(stage: string): boolean
	return (table.find(STAGES, Story.getStage()) or 1) >= (table.find(STAGES, stage) or math.huge)
end

function Story.onChanged(listener: () -> ())
	workspace:GetAttributeChangedSignal(STAGE):Connect(listener)
end

-- Seconds until the train is repaired.
function Story.getRepairLeft(): number
	local at = workspace:GetAttribute(REPAIRED_AT) :: number?
	return if at then math.max(at - workspace:GetServerTimeNow(), 0) else 0
end

-- Such as 9:05.
function Story.formatTime(seconds: number): string
	local whole = math.ceil(seconds)
	return string.format("%d:%02d", whole // 60, whole % 60)
end

-- Only for the server.
function Story.setStage(stage: string)
	workspace:SetAttribute(STAGE, stage)
end

-- Only for the server.
function Story.setRepairLeft(seconds: number)
	workspace:SetAttribute(REPAIRED_AT, workspace:GetServerTimeNow() + seconds)
end

return Story
