-- Cannon launch: walk up -> snap beside the cannon -> fuse + QTE -> fire -> hand the ball to SnowballRun.
-- The server decides the bonus from the reported needle angle and computes the arc and landing point.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local LaunchTrajectory = require(ReplicatedStorage.Shared.LaunchTrajectory)
local SnowballRun = require(script.Parent.SnowballRun)

type Session = {
	Token: number,
	State: "Loading" | "Flying",
	BeganAt: number,
}

local CannonLaunch = {}

local cannon: Model
local barrel: BasePart
local muzzleAttachment: Attachment
local fuseAttachment: Attachment

local sessions: { [Player]: Session } = {}
local cooldownUntil: { [Player]: number } = {}
local busyWith: Player? = nil
local nextToken = 0

local function launchDirection(): Vector3
	local pivot = cannon:GetPivot()
	local pitch = math.rad(Config.LaunchPitchDeg)
	-- The cannon mesh's muzzle points along the pivot's +Z (opposite Roblox's LookVector).
	local forward = -pivot.LookVector
	return (forward * math.cos(pitch) + pivot.UpVector * math.sin(pitch)).Unit
end

-- Muzzle and Fuse attachments on the barrel, derived from the mesh so a re-import keeps working.
local function rigCannon()
	cannon = workspace:WaitForChild(Config.CannonName) :: Model
	barrel = cannon:WaitForChild(Config.BarrelName) :: BasePart
	local muzzleSnow = barrel:WaitForChild(Config.MuzzleName) :: BasePart
	local dir = launchDirection()
	local up = cannon:GetPivot().RightVector:Cross(dir).Unit
	if up.Y < 0 then up = -up end

	local function attach(name: string, worldPos: Vector3): Attachment
		local a = barrel:FindFirstChild(name) :: Attachment? or Instance.new("Attachment")
		a.Name = name
		a.Parent = barrel
		a.WorldCFrame = CFrame.lookAt(worldPos, worldPos + dir, up)
		return a
	end
	muzzleAttachment = attach("Muzzle", muzzleSnow.Position + dir * Config.MuzzleForward)
	fuseAttachment = attach("Fuse", muzzleSnow.Position - dir * Config.FuseBack + up * Config.FuseUp)
end

local function standCFrame(player: Player): CFrame?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid then return nil end

	local spot = cannon:GetPivot():PointToWorldSpace(Config.StandOffset)
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { character, cannon }
	local hit = workspace:Raycast(spot + Vector3.new(0, 10, 0), Vector3.new(0, -30, 0), params)
	local floorY = hit and hit.Position.Y or cannon:GetPivot().Y
	local height = humanoid.RigType == Enum.HumanoidRigType.R6 and 3 or humanoid.HipHeight + root.Size.Y / 2
	local pos = Vector3.new(spot.X, floorY + height, spot.Z)
	local fuse = fuseAttachment.WorldPosition
	return CFrame.lookAt(pos, Vector3.new(fuse.X, pos.Y, fuse.Z))
end

local function fire(player: Player, tierName: string)
	local session = sessions[player]
	if not session or session.State ~= "Loading" then return end
	session.State = "Flying"
	local tier = Config.Tiers[tierName] or Config.Tiers.Ok

	local origin = muzzleAttachment.WorldPosition
	local velocity = launchDirection() * Config.BaseLaunchSpeed * tier.Multiplier
	local gravity = Vector3.new(0, -workspace.Gravity * Config.FlightGravityScale, 0)
	local radius = Config.BallStartSize / 2

	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { cannon, SnowballRun.BallFolder }
	params.RespectCanCollide = true
	for _, p in Players:GetPlayers() do
		if p.Character then params:AddToFilter(p.Character) end
	end
	local flightTime, landPos, landNormal =
		LaunchTrajectory.findLanding(origin, velocity, gravity, radius, params, Config.MaxFlightTime)

	local ball = SnowballRun.begin(player, origin)
	Remotes.CannonFX:FireAllClients("Fire", {
		Player = player,
		Ball = ball, -- may arrive as nil under streaming; clients fall back to BallName
		BallName = ball.Name,
		Origin = origin,
		Velocity = velocity,
		Gravity = gravity,
		LaunchTime = workspace:GetServerTimeNow(),
		FlightTime = flightTime,
		LandPosition = landPos,
		LandNormal = landNormal,
		Tier = tier.Name,
	})

	-- Land: keep the part of the impact velocity that runs along the slope.
	task.delay(flightTime, function()
		if sessions[player] ~= session then return end
		local v = LaunchTrajectory.velocityAt(velocity, gravity, flightTime)
		local along = v - landNormal * v:Dot(landNormal)
		SnowballRun.land(player, landPos, along * Config.LandingSpeedKeep)
	end)

	-- Free the cannon for the next player once the recoil has settled.
	task.delay(1.5, function()
		if busyWith == player then busyWith = nil end
	end)
end

local function begin(player: Player)
	local cf = standCFrame(player)
	if not cf then return end
	nextToken += 1
	local session: Session = { Token = nextToken, State = "Loading", BeganAt = os.clock() }
	sessions[player] = session
	busyWith = player

	local root = player.Character.HumanoidRootPart :: BasePart
	root.AssemblyLinearVelocity = Vector3.zero
	root.CFrame = cf
	root.Anchored = true

	Remotes.CannonFX:FireAllClients("Fuse", { Player = player })
	Remotes.LaunchBegin:FireClient(player, {
		Token = session.Token,
		FuseLeadTime = Config.FuseLeadTime,
		Timeout = Config.QTETimeout,
	})

	-- Nobody clicked: fire anyway with the smallest bonus.
	task.delay(Config.FuseLeadTime + Config.QTETimeout + 1, function()
		if sessions[player] == session and session.State == "Loading" then
			fire(player, "Ok")
		end
	end)
end

Remotes.LaunchResult.OnServerEvent:Connect(function(player, token, angle)
	local session = sessions[player]
	if not session or session.State ~= "Loading" or session.Token ~= token then return end
	if typeof(angle) ~= "number" or angle ~= angle or math.abs(angle) == math.huge then return end
	-- the ring is not even on screen before the fuse lead time
	if os.clock() - session.BeganAt < Config.FuseLeadTime * 0.5 then return end
	fire(player, Config.tierForAngle(angle).Name)
end)

SnowballRun.onEnded(function(player)
	sessions[player] = nil
	cooldownUntil[player] = os.clock() + Config.RetriggerCooldown
	if busyWith == player then busyWith = nil end
end)

Players.PlayerRemoving:Connect(function(player)
	sessions[player] = nil
	cooldownUntil[player] = nil
	if busyWith == player then busyWith = nil end
end)

function CannonLaunch.start()
	rigCannon()
	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator < 0.15 or busyWith then return end
		accumulator = 0
		local center = cannon:GetPivot().Position
		for _, player in Players:GetPlayers() do
			if sessions[player] or SnowballRun.isRunning(player) then continue end
			if (cooldownUntil[player] or 0) > os.clock() then continue end
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if root and humanoid and humanoid.Health > 0 then
				local offset = (root.Position - center) * Vector3.new(1, 0, 1)
				if offset.Magnitude <= Config.TriggerRadius and math.abs(root.Position.Y - center.Y) < 12 then
					begin(player)
					return
				end
			end
		end
	end)
end

return CannonLaunch
