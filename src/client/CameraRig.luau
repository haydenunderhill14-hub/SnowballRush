-- Scripted camera for the launch sequence: a fixed shot or a chase cam, with gentle shake and FOV kicks.
-- Shake works on "trauma" (0..1): hits add trauma, it drains steadily, and the visible shake is trauma squared,
-- eased in over a few frames. So light hits stay subtle, nothing jumps in one frame, and stacked hits can't
-- go past the caps in LaunchConfig.Camera.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)

local CameraRig = {}

local TUNE = Config.Camera
local BASE_FOV = 70
local BIND_NAME = "SnowballCameraRig"

local active = false
local mode: "Shot" | "Follow" = "Shot"
local shotCFrame = CFrame.identity
local shotSharpness = 5
local followPosition: (() -> Vector3)? = nil
local followRadius: (() -> number)? = nil
local followForward = Vector3.zAxis -- shown chase direction (flat, unit)
local followForwardTarget = Vector3.zAxis -- where it is turning to
local FORWARD_TURN = 2.5 -- how fast the chase direction swings to a new heading (per second)
local followFocus: (() -> (Vector3?, number))? = nil
local current = CFrame.identity

local trauma = 0 -- what hits have added, draining over time
local shakeLevel = 0 -- what's shown: eases toward trauma + rumble
local rumbleFrom, rumbleTo, rumbleStart, rumbleRamp = 0, 0, 0, 0
local fovKick = 0 -- target offset from BASE_FOV, wearing off
local fov = BASE_FOV -- shown field of view, easing toward BASE_FOV + fovKick
-- impact kick spring: x = right, y = up, z = back (camera space, studs); w = pitch (degrees)
local kickPos = Vector3.zero
local kickVel = Vector3.zero
local kickPitch, kickPitchVel = 0, 0

local function stepKick(dt: number)
	local omega = 2 * math.pi * TUNE.KickFrequency
	local damp = 2 * TUNE.KickDamping * omega
	-- small fixed steps keep the spring stable at low frame rates
	local steps = math.max(1, math.ceil(dt / (1 / 120)))
	local h = dt / steps
	for _ = 1, steps do
		kickVel += (-omega * omega * kickPos - damp * kickVel) * h
		kickPos += kickVel * h
		kickPitchVel += (-omega * omega * kickPitch - damp * kickPitchVel) * h
		kickPitch += kickPitchVel * h
	end
end

local function smoothing(sharpness: number, dt: number): number
	return 1 - math.exp(-sharpness * dt)
end

-- Perlin noise scaled to about -1..1.
local function wobble(n: number, seed: number): number
	return math.clamp(math.noise(n, seed) * 2, -1, 1)
end

local function rumbleAt(now: number): number
	if rumbleRamp <= 0 then return rumbleTo end
	return rumbleFrom + (rumbleTo - rumbleFrom) * math.clamp((now - rumbleStart) / rumbleRamp, 0, 1)
end

local function update(dt: number)
	local camera = workspace.CurrentCamera
	local now = os.clock()
	local desired = shotCFrame
	local sharpness = shotSharpness
	if mode == "Follow" and followPosition then
		local p = followPosition()
		local r = followRadius and followRadius() or 3
		-- swing smoothly toward a new heading (e.g. straight downhill after landing)
		local turned = followForward:Lerp(followForwardTarget, smoothing(FORWARD_TURN, dt))
		followForward = if turned.Magnitude > 0.01 then turned.Unit else followForwardTarget
		local camPos = p - followForward * (24 + r * 2.2) + Vector3.yAxis * (10 + r * 1.4)
		local look = p + followForward * 18
		if followFocus then
			-- turn part of the way toward another point (the landing spot), keeping the ball in frame
			local point, weight = followFocus()
			if point and weight > 0 then
				look = look:Lerp(point, math.clamp(weight, 0, 1))
			end
		end
		desired = CFrame.lookAt(camPos, look)
		sharpness = 9
	end
	current = current:Lerp(desired, smoothing(sharpness, dt))

	trauma = math.max(0, trauma - TUNE.ShakeDecay * dt)
	local target = math.min(1, trauma + rumbleAt(now))
	shakeLevel += (target - shakeLevel) * smoothing(TUNE.ShakeAttack, dt)
	local s = shakeLevel * shakeLevel
	local shake = CFrame.identity
	if s > 1e-4 then
		-- smooth noise, one channel per axis, so the sway rolls instead of jittering
		local n = now * TUNE.ShakeFrequency
		local offset = TUNE.ShakeMaxOffset * s
		local angle = math.rad(TUNE.ShakeMaxAngle) * s
		shake = CFrame.new(wobble(n, 0.37) * offset, wobble(n, 7.13) * offset, 0)
			* CFrame.Angles(wobble(n, 13.71) * angle, wobble(n, 19.29) * angle, wobble(n, 25.93) * angle * 0.5)
	end
	stepKick(dt)
	local kick = CFrame.new(kickPos) * CFrame.Angles(math.rad(kickPitch), 0, 0)
	camera.CFrame = current * kick * shake

	fovKick *= math.exp(-TUNE.FovDecay * dt)
	fov += (BASE_FOV + fovKick - fov) * smoothing(TUNE.FovSmoothing, dt)
	camera.FieldOfView = fov
end

function CameraRig.takeOver()
	if active then return end
	active = true
	local camera = workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Scriptable
	current = camera.CFrame
	shotCFrame = current
	fov = camera.FieldOfView
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, update)
end

function CameraRig.release()
	if not active then return end
	active = false
	RunService:UnbindFromRenderStep(BIND_NAME)
	trauma, shakeLevel, fovKick = 0, 0, 0
	kickPos, kickVel, kickPitch, kickPitchVel = Vector3.zero, Vector3.zero, 0, 0
	rumbleFrom, rumbleTo, rumbleRamp = 0, 0, 0
	local camera = workspace.CurrentCamera
	camera.FieldOfView = BASE_FOV
	camera.CameraType = Enum.CameraType.Custom
	local character = Players.LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		camera.CameraSubject = humanoid
	end
end

-- Glide to a fixed framing. Higher sharpness = faster glide. Call it every frame to follow a moving framing.
function CameraRig.shot(cf: CFrame, sharpness: number?)
	mode = "Shot"
	shotCFrame = cf
	shotSharpness = sharpness or 5
end

-- Chase something along a fixed forward direction (the downhill axis).
-- getFocus (optional) returns a point to turn toward and how far (0..1), e.g. the landing spot during a flight.
function CameraRig.follow(getPosition: () -> Vector3, getRadius: () -> number, forward: Vector3, getFocus: (() -> (Vector3?, number))?)
	mode = "Follow"
	followPosition = getPosition
	followRadius = getRadius
	followFocus = getFocus
	local flat = forward * Vector3.new(1, 0, 1)
	followForward = flat.Magnitude > 0.01 and flat.Unit or Vector3.zAxis
	followForwardTarget = followForward
end

-- Turn the chase cam to a new heading; it swings there smoothly instead of snapping.
function CameraRig.setFollowForward(forward: Vector3)
	local flat = forward * Vector3.new(1, 0, 1)
	if flat.Magnitude > 0.01 then
		followForwardTarget = flat.Unit
	end
end

-- A hit: 0.2 is a nudge, 0.5 a solid thump, 1 the most the camera will ever shake.
function CameraRig.addTrauma(amount: number)
	trauma = math.clamp(trauma + amount, 0, 1)
end

-- A steady background rumble (0..1, before squaring), reached linearly over `rampTime` seconds.
function CameraRig.setRumble(amount: number, rampTime: number?)
	local now = os.clock()
	rumbleFrom = rumbleAt(now)
	rumbleTo = amount
	rumbleStart = now
	rumbleRamp = rampTime or 0
end

-- One weighty push of the camera that springs back (see LaunchConfig.Camera.FireKick / LandKick).
-- It's applied as a burst of speed, so the camera moves there smoothly over a few frames instead of snapping.
function CameraRig.kick(k: { Back: number?, Up: number?, Right: number?, Pitch: number? })
	local omega = 2 * math.pi * TUNE.KickFrequency
	-- with KickDamping around 0.5, a start speed of 1.9 * omega * distance peaks at about that distance
	local boost = omega * 1.9
	kickVel += Vector3.new(k.Right or 0, k.Up or 0, k.Back or 0) * boost
	kickPitchVel += (k.Pitch or 0) * boost
end

-- Kick the field of view; it eases there over a few frames and then wears off.
function CameraRig.punchFov(amount: number)
	fovKick = math.clamp(fovKick + amount, -TUNE.MaxFovKick, TUNE.MaxFovKick)
end

return CameraRig
