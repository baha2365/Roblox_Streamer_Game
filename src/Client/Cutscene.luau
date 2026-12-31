--!strict
-- Tells the other client systems whether a cutscene is playing. While it is, the
-- camera, the cutaway view of buildings and the light leave the screen to
-- Client.Opening, and Client.Story waits with the first words.
local Cutscene = {
	isPlaying = false,
	clock = nil :: number?, -- the hour that is shown instead of the one of the game
}

function Cutscene.waitForEnd()
	while Cutscene.isPlaying do
		task.wait(0.1)
	end
end

return Cutscene
