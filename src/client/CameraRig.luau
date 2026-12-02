-- Scripted camera for the launch sequence: a fixed shot or a chase cam, with shake and FOV punches.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local CameraRig = {}

local BASE_FOV = 70
local BIND_NAME = "SnowballCameraRig"

type Shake = { Amplitude: number, Duration: number, Start: number }

local active = false
local mode: "Shot" | "Follow" = "Shot"
local shotCFrame = CFrame.identity
local shotSharpness = 5
local followPosition: (() -> Vector3)? = nil
local followRadius: (() -> number)? = nil
local followForward = Vector3.zAxis
local current = CFrame.identity
local shakes: { Shake } = {}
local fovKick = 0

local function update(dt: number)
	local camera = workspace.CurrentCamera
	local now = os.clock()
	local desired = shotCFrame
	local sharpness = shotSharpness
	if mode == "Follow" and followPosition then
		local p = followPosition()
		local r = followRadius and followRadius() or 3
		local camPos = p - followForward * (24 + r * 2.2) + Vector3.yAxis * (10 + r * 1.4)
		desired = CFrame.lookAt(camPos, p + followForward * 18)
		sharpness = 9
	end
	current = current:Lerp(desired, 1 - math.exp(-sharpness * dt))

	local amp = 0
	for i = #shakes, 1, -1 do
		local s = shakes[i]
		local k = 1 - (now - s.Start) / s.Duration
		if k <= 0 then
			table.remove(shakes, i)
		else
			amp += s.Amplitude * k * k
		end
	end
	local n = now * 30
	local shake = CFrame.new(math.noise(n, 1.3) * amp * 0.35, math.noise(2.1, n) * amp * 0.35, 0)
		* CFrame.Angles(math.noise(n, 4.7) * amp * 0.03, math.noise(5.9, n) * amp * 0.03, math.noise(n, n) * amp * 0.02)
	camera.CFrame = current * shake

	fovKick *= math.exp(-5 * dt)
	camera.FieldOfView = BASE_FOV + fovKick
end

function CameraRig.takeOver()
	if active then return end
	active = true
	local camera = workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Scriptable
	current = camera.CFrame
	shotCFrame = current
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, update)
end

function CameraRig.release()
	if not active then return end
	active = false
	RunService:UnbindFromRenderStep(BIND_NAME)
	table.clear(shakes)
	fovKick = 0
	local camera = workspace.CurrentCamera
	camera.FieldOfView = BASE_FOV
	camera.CameraType = Enum.CameraType.Custom
	local character = Players.LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		camera.CameraSubject = humanoid
	end
end

-- Glide to a fixed framing. Higher sharpness = faster glide.
function CameraRig.shot(cf: CFrame, sharpness: number?)
	mode = "Shot"
	shotCFrame = cf
	shotSharpness = sharpness or 5
end

-- Chase something along a fixed forward direction (the downhill axis).
function CameraRig.follow(getPosition: () -> Vector3, getRadius: () -> number, forward: Vector3)
	mode = "Follow"
	followPosition = getPosition
	followRadius = getRadius
	local flat = forward * Vector3.new(1, 0, 1)
	followForward = flat.Magnitude > 0.01 and flat.Unit or Vector3.zAxis
end

-- amplitude ~1 is a light rumble, ~5 a heavy slam.
function CameraRig.shake(amplitude: number, duration: number)
	table.insert(shakes, { Amplitude = amplitude, Duration = duration, Start = os.clock() })
end

function CameraRig.punchFov(amount: number)
	fovKick += amount
end

return CameraRig
