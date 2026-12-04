-- Cannon launch: walk up -> snap beside the cannon -> aim -> fuse + QTE -> fire -> hand the ball to SnowballRun.
-- The server is the authority: it clamps the reported aim, decides the bonus from the reported needle angle,
-- and computes the arc and landing point. The cannon never moves on the server; clients pose it for show.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local LaunchTrajectory = require(ReplicatedStorage.Shared.LaunchTrajectory)
local CannonAim = require(ReplicatedStorage.Shared.CannonAim)
local CannonFuse = require(ReplicatedStorage.Shared.CannonFuse)
local SnowballRun = require(script.Parent.SnowballRun)

type Session = {
	Token: number,
	State: "Aiming" | "Loading" | "Flying",
	BeganAt: number, -- when the current state began (os.clock)
	Yaw: number,
	Pitch: number,
	LastAimAt: number,
	Ring: { Start: number, At: number }?, -- needle start angle and when the timing ring appears (server clock)
}

local CannonLaunch = {}

-- aim updates closer together than this are dropped (the client sends at Aim.SendRate)
local MIN_AIM_INTERVAL = 0.5 / Config.Aim.SendRate

local cannon: Model
local rig: CannonAim.Rig
local fuseAttachment: Attachment

local sessions: { [Player]: Session } = {}
local cooldownUntil: { [Player]: number } = {}
local busyWith: Player? = nil
local nextToken = 0

local function isFiniteNumber(value: any): boolean
	return typeof(value) == "number" and value == value and math.abs(value) ~= math.huge
end

-- Limits how far this cannon turns so even a Perfect shot lands inside the slope, with room to spare, and
-- never reaches the side walls. Uses the mountain's HalfWidth (and CenterX, default 0) attributes.
local function fitAimToSlope()
	local mountain = workspace:FindFirstChild("Mountain")
	local halfWidth = mountain and mountain:GetAttribute("HalfWidth")
	if typeof(halfWidth) ~= "number" then
		warn("[CannonLaunch] no Mountain HalfWidth attribute; aim uses the full turn range")
		return
	end
	local centerX = mountain:GetAttribute("CenterX")
	centerX = if typeof(centerX) == "number" then centerX else 0
	local safeHalf = halfWidth - Config.Aim.EdgeMargin - Config.BallStartSize / 2
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { cannon, SnowballRun.BallFolder }
	params.RespectCanCollide = true
	CannonAim.fitYawToSlope(rig, params, function(landing: Vector3)
		return math.abs(landing.X - centerX) <= safeHalf
	end)
end

-- Muzzle and Fuse attachments on the barrel, derived from the mesh so a re-import keeps working.
local function rigCannon()
	local found = Config.findCannon()
	while not found do
		task.wait(1)
		found = Config.findCannon()
	end
	cannon = found
	local barrel = cannon:WaitForChild(Config.partName(cannon, "Barrel")) :: BasePart
	barrel:WaitForChild(Config.partName(cannon, "MuzzleSnow"))
	rig = CannonAim.buildRig(cannon) :: CannonAim.Rig
	local dir = rig.Direction
	local up = rig.Pivot.RightVector:Cross(dir).Unit
	if up.Y < 0 then up = -up end

	local function attach(name: string, worldPos: Vector3): Attachment
		local a = barrel:FindFirstChild(name) :: Attachment? or Instance.new("Attachment")
		a.Name = name
		a.Parent = barrel
		a.WorldCFrame = CFrame.lookAt(worldPos, worldPos + dir, up)
		return a
	end
	attach("Muzzle", rig.Muzzle)
	-- A cannon with a built CannonFuse lights at the fuse tip; otherwise use the old offset from the muzzle.
	local muzzleSnow = barrel:FindFirstChild(Config.partName(cannon, "MuzzleSnow")) :: BasePart
	local fuseModel = cannon:FindFirstChild(CannonFuse.ModelName) :: Model?
	fuseAttachment = attach("Fuse", if fuseModel
		then CannonFuse.tipPosition(fuseModel)
		else muzzleSnow.Position - dir * Config.FuseBack + up * Config.FuseUp)
	fitAimToSlope()
	local lowLo, lowHi = CannonAim.yawLimits(rig, Config.Aim.PitchMin)
	print(string.format("[CannonLaunch] using %s, turn %.1f..%.1f deg level, %.1f..%.1f at full tilt", cannon.Name,
		rig.YawMin or 0, rig.YawMax or 0, lowLo, lowHi))
end

local function standCFrame(player: Player): CFrame?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid then return nil end

	local spot = rig.Pivot:PointToWorldSpace(Config.cannonSetting(cannon, "StandOffset"))
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { character, cannon }
	local hit = workspace:Raycast(spot + Vector3.new(0, 10, 0), Vector3.new(0, -30, 0), params)
	local floorY = hit and hit.Position.Y or rig.Pivot.Y
	local height = humanoid.RigType == Enum.HumanoidRigType.R6 and 3 or humanoid.HipHeight + root.Size.Y / 2
	local pos = Vector3.new(spot.X, floorY + height, spot.Z)
	local fuse = fuseAttachment.WorldPosition
	return CFrame.lookAt(pos, Vector3.new(fuse.X, pos.Y, fuse.Z))
end

-- angle: where the needle stopped, or nil if the player never pressed (no bonus).
local function fire(player: Player, angle: number?)
	local session = sessions[player]
	if not session or session.State ~= "Loading" then return end
	session.State = "Flying"
	local bonus = if angle then Config.bonusForAngle(angle) else 0
	local tier = if angle then Config.tierForAngle(angle) else Config.Tiers.Ok

	local origin, direction = CannonAim.launch(rig, session.Yaw, session.Pitch)
	local velocity = direction * Config.BaseLaunchSpeed * Config.multiplierForBonus(bonus) * CannonAim.power(session.Pitch)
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
		Tier = tier.Name, -- names and colours the result
		Bonus = bonus, -- 0..1, what actually set the distance
		Yaw = session.Yaw,
		Pitch = session.Pitch,
	})

	-- Land: keep the part of the impact velocity that runs along the slope.
	task.delay(flightTime, function()
		if sessions[player] ~= session then return end
		local v = LaunchTrajectory.velocityAt(velocity, gravity, flightTime)
		local along = v - landNormal * v:Dot(landNormal)
		SnowballRun.land(player, landPos, along * Config.LandingSpeedKeep)
	end)

	-- Once the recoil has settled, ease the cannon back to rest and free it for the next player.
	task.delay(1.5, function()
		Remotes.CannonFX:FireAllClients("Aim", { Player = player, Yaw = 0, Pitch = 0 })
		if busyWith == player then busyWith = nil end
	end)
end

-- Aim is locked in: light the fuse and start the timing ring.
local function light(player: Player, session: Session)
	if session.State ~= "Aiming" then return end
	session.State = "Loading"
	session.BeganAt = os.clock()
	-- The server picks where the needle starts and when the ring appears, so the client can't choose its timing.
	local startAngle = math.random(0, 40)
	session.Ring = { Start = startAngle, At = session.BeganAt + Config.FuseLeadTime }
	Remotes.CannonFX:FireAllClients("Fuse", { Player = player, Yaw = session.Yaw, Pitch = session.Pitch })
	Remotes.LaunchFuse:FireClient(player, {
		Token = session.Token,
		FuseLeadTime = Config.FuseLeadTime,
		Timeout = Config.QTETimeout,
		StartAngle = startAngle,
	})

	-- Nobody clicked: fire anyway with the smallest bonus.
	task.delay(Config.FuseLeadTime + Config.QTETimeout + 1, function()
		if sessions[player] == session and session.State == "Loading" then
			fire(player, nil)
		end
	end)
end

local function begin(player: Player)
	local cf = standCFrame(player)
	if not cf then return end
	nextToken += 1
	local session: Session = {
		Token = nextToken,
		State = "Aiming",
		BeganAt = os.clock(),
		Yaw = 0,
		Pitch = 0,
		LastAimAt = 0,
	}
	sessions[player] = session
	busyWith = player

	local root = player.Character.HumanoidRootPart :: BasePart
	root.AssemblyLinearVelocity = Vector3.zero
	root.CFrame = cf
	root.Anchored = true

	Remotes.CannonFX:FireAllClients("Aim", { Player = player, Yaw = 0, Pitch = 0 })
	Remotes.LaunchBegin:FireClient(player, {
		Token = session.Token,
		Rig = rig,
		AimTimeout = Config.Aim.Timeout,
	})

	-- Took too long to aim: light the fuse with the aim as it is.
	task.delay(Config.Aim.Timeout + 1, function()
		if sessions[player] == session then
			light(player, session)
		end
	end)
end

Remotes.LaunchAim.OnServerEvent:Connect(function(player, token, yaw, pitch, lock)
	local session = sessions[player]
	if not session or session.State ~= "Aiming" or session.Token ~= token then return end
	if not isFiniteNumber(yaw) or not isFiniteNumber(pitch) then return end
	local now = os.clock()
	local locking = lock == true
	if not locking and now - session.LastAimAt < MIN_AIM_INTERVAL then return end
	session.LastAimAt = now
	session.Yaw, session.Pitch = CannonAim.clamp(yaw, pitch, rig)
	if locking then
		light(player, session)
	else
		-- let everyone else see the cannon turn
		Remotes.CannonFX:FireAllClients("Aim", { Player = player, Yaw = session.Yaw, Pitch = session.Pitch })
	end
end)

-- Smallest difference between two angles in degrees (0..180).
local function angleGap(a: number, b: number): number
	return math.abs(((a - b + 180) % 360) - 180)
end

Remotes.LaunchResult.OnServerEvent:Connect(function(player, token, angle)
	local session = sessions[player]
	if not session or session.State ~= "Loading" or session.Token ~= token then return end
	if not isFiniteNumber(angle) then return end
	local ring = session.Ring
	if not ring then return end
	local now = os.clock()
	-- the ring can't be on screen before it appears on the server's clock
	if now < ring.At then return end
	-- Where the needle should be if the press happened now, minus the player's ping (the press reached us late).
	local ping = player:GetNetworkPing()
	local expected = Config.needleAngle(ring.Start, now - ring.At - ping)
	-- Trust the client's angle only when it's close to that estimate (ping jitter); otherwise use the estimate.
	-- So a fabricated Perfect can only be a few degrees from the real timing.
	local accepted = if angleGap(angle, expected) <= Config.QTEMaxDriftDeg then angle % 360 else expected
	fire(player, accepted)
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
	local triggerRadius: number = Config.cannonSetting(cannon, "TriggerRadius")
	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator < 0.15 or busyWith then return end
		accumulator = 0
		local center = rig.Pivot.Position
		for _, player in Players:GetPlayers() do
			if sessions[player] or SnowballRun.isRunning(player) then continue end
			if (cooldownUntil[player] or 0) > os.clock() then continue end
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if root and humanoid and humanoid.Health > 0 then
				local offset = (root.Position - center) * Vector3.new(1, 0, 1)
				if offset.Magnitude <= triggerRadius and math.abs(root.Position.Y - center.Y) < 12 then
					begin(player)
					return
				end
			end
		end
	end)
end

return CannonLaunch
