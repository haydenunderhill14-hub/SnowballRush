-- Owns a player's snowball from the moment it leaves the cannon until the player respawns.
-- States: Flying (anchored, clients animate the arc) -> Rolling (physics, owned by the player) -> Ending.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

type Run = {
	Player: Player,
	Ball: Part,
	State: "Flying" | "Rolling" | "Ending",
	StartPosition: Vector3,
	StartedAt: number,
	StallFor: number,
	Hidden: { [Instance]: number },
}

local SnowballRun = {}
local runs: { [Player]: Run } = {}
local endedCallbacks: { (Player) -> () } = {}

local ballFolder = workspace:FindFirstChild("Snowballs") or Instance.new("Folder")
ballFolder.Name = "Snowballs"
ballFolder.Parent = workspace
SnowballRun.BallFolder = ballFolder

local function getRoot(player: Player): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- Welds the voxel snowball mesh onto the physics ball and hides the ball. The ball keeps doing all the
-- physics: the mesh has no collision or mass, so its blocky surface can't make the roll wobble.
local function attachMesh(ball: Part)
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local template = assets and assets:FindFirstChild(Config.BallMeshName)
	if not (template and template:IsA("MeshPart")) then
		return
	end
	local mesh = template:Clone()
	mesh.Name = "Mesh"
	mesh.Size = Vector3.one * ball.Size.X
	mesh.Anchored = false
	mesh.CanCollide = false
	mesh.CanTouch = false
	mesh.CanQuery = false
	mesh.Massless = true
	mesh.CFrame = ball.CFrame
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = ball
	weld.Part1 = mesh
	weld.Parent = mesh
	mesh.Parent = ball
	ball.Transparency = 1
end

local function hideCharacter(run: Run)
	local character = run.Player.Character
	if not character then return end
	for _, d in character:GetDescendants() do
		if (d:IsA("BasePart") or d:IsA("Decal")) and d.Transparency < 1 then
			run.Hidden[d] = d.Transparency
			d.Transparency = 1
		end
	end
end

local function showCharacter(run: Run)
	for inst, transparency in run.Hidden do
		if inst.Parent then
			(inst :: any).Transparency = transparency
		end
	end
	table.clear(run.Hidden)
end

function SnowballRun.isRunning(player: Player): boolean
	return runs[player] ~= nil
end

function SnowballRun.onEnded(callback: (Player) -> ())
	table.insert(endedCallbacks, callback)
end

-- Creates the anchored ball at the muzzle and hides the player (they "ride" the snowball).
function SnowballRun.begin(player: Player, origin: Vector3): Part
	local ball = Instance.new("Part")
	ball.Name = "Snowball_" .. player.UserId
	ball.Shape = Enum.PartType.Ball
	ball.Size = Vector3.one * Config.BallStartSize
	ball.Color = Config.BallColor
	ball.Material = Enum.Material.SmoothPlastic
	ball.TopSurface = Enum.SurfaceType.Smooth
	ball.BottomSurface = Enum.SurfaceType.Smooth
	ball.CustomPhysicalProperties = PhysicalProperties.new(Config.BallDensity, Config.BallFriction, Config.BallElasticity)
	ball.Anchored = true
	ball.CanCollide = false
	ball.CFrame = CFrame.new(origin)
	ball:SetAttribute("OwnerUserId", player.UserId)
	attachMesh(ball)
	ball.Parent = ballFolder

	local run: Run = {
		Player = player,
		Ball = ball,
		State = "Flying",
		StartPosition = origin,
		StartedAt = os.clock(),
		StallFor = 0,
		Hidden = {},
	}
	runs[player] = run
	hideCharacter(run)
	-- StreamingEnabled: load the world around the ball, not the parked character
	player.ReplicationFocus = ball
	return ball
end

-- Hands the ball to physics at the landing point, keeping the along-slope part of its speed.
function SnowballRun.land(player: Player, position: Vector3, velocity: Vector3)
	local run = runs[player]
	if not run or run.State ~= "Flying" then return end
	local ball = run.Ball
	run.State = "Rolling"
	ball.CFrame = CFrame.new(position)
	ball.Anchored = false
	ball.CanCollide = true
	ball.AssemblyLinearVelocity = velocity
	if player.Parent then
		ball:SetNetworkOwner(player)
	end
end

function SnowballRun.endRun(player: Player, reason: string)
	local run = runs[player]
	if not run or run.State == "Ending" then return end
	run.State = "Ending"
	local ball = run.Ball
	local flat = (ball.Position - run.StartPosition) * Vector3.new(1, 0, 1)
	if player.Parent then
		Remotes.RunEnded:FireClient(player, { Reason = reason, Distance = math.floor(flat.Magnitude) })
	end
	if not ball.Anchored then
		ball.Anchored = true -- freeze where it stopped while the screen fades
	end

	task.delay(Config.EndFadeTime, function()
		ball:Destroy()
		player.ReplicationFocus = nil
		showCharacter(run)
		local root = getRoot(player)
		if root then
			local launch = workspace:FindFirstChild("Mountain") and workspace.Mountain:FindFirstChild("Launch")
			local spawn = launch and launch:FindFirstChild("LaunchSpawn") :: BasePart?
			if spawn then
				root.CFrame = spawn.CFrame + Vector3.new(0, 4, 0)
			end
			root.Anchored = false
		end
		runs[player] = nil
		for _, callback in endedCallbacks do
			task.spawn(callback, player)
		end
	end)
end

-- Z of the finish arch built by MountainBuilder (nil if the map has none).
local function finishZ(): number?
	local mountain = workspace:FindFirstChild("Mountain")
	local finish = mountain and mountain:FindFirstChild("Finish")
	local gate = finish and finish:FindFirstChild("Gate")
	return gate and (gate :: Model):GetPivot().Position.Z or nil
end
local FINISH_Z = finishZ()

-- Ends rolling runs at the finish, or when the ball stalls, falls off, or takes too long.
local accumulator = 0
RunService.Heartbeat:Connect(function(dt)
	accumulator += dt
	if accumulator < 0.1 then return end
	local step = accumulator
	accumulator = 0
	for player, run in runs do
		if run.State == "Ending" then continue end
		local ball = run.Ball
		if not ball.Parent or not player.Parent then
			SnowballRun.endRun(player, "Lost")
		elseif run.State == "Rolling" then
			if FINISH_Z and ball.Position.Z > FINISH_Z + Config.FinishOvershoot then
				SnowballRun.endRun(player, "Finished")
			elseif ball.Position.Y < Config.KillY then
				SnowballRun.endRun(player, "Fell")
			elseif os.clock() - run.StartedAt > Config.MaxRunTime then
				SnowballRun.endRun(player, "Timeout")
			else
				if ball.AssemblyLinearVelocity.Magnitude < Config.StallSpeed then
					run.StallFor += step
				else
					run.StallFor = 0
				end
				if run.StallFor >= Config.StallTime then
					SnowballRun.endRun(player, "Stopped")
				end
			end
		end
	end
end)

Remotes.RequestReset.OnServerEvent:Connect(function(player)
	local run = runs[player]
	if run and run.State == "Rolling" then
		SnowballRun.endRun(player, "Reset")
	end
end)

-- Drops a run that's cancelled outright (respawn, leaving). The client is told the run ended so it can release
-- the scripted camera. A run already ending keeps its own cleanup, which fires RunEnded and runs the callbacks.
local function cleanup(player: Player)
	local run = runs[player]
	if not run or run.State == "Ending" then return end
	run.Ball:Destroy()
	player.ReplicationFocus = nil
	runs[player] = nil
	if player.Parent then
		Remotes.RunEnded:FireClient(player, { Reason = "Cancelled", Distance = 0 })
	end
	for _, callback in endedCallbacks do
		task.spawn(callback, player)
	end
end

local function watchPlayer(player: Player)
	player.CharacterAdded:Connect(function()
		-- a respawn mid-run (death, manual reset) cancels the run
		cleanup(player)
	end)
end

Players.PlayerRemoving:Connect(cleanup)
Players.PlayerAdded:Connect(watchPlayer)
for _, player in Players:GetPlayers() do
	watchPlayer(player)
end

return SnowballRun
