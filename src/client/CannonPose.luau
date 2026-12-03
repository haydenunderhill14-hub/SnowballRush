-- Poses the cannon on this client: aim (yaw turns the whole cannon, pitch tilts the barrel and its fuse)
-- plus the firing recoil, all eased so nothing snaps. Purely visual: the server never moves the cannon and
-- computes every launch from the rest pose with the same CannonAim maths.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local CannonAim = require(ReplicatedStorage.Shared.CannonAim)
local CannonFuse = require(ReplicatedStorage.Shared.CannonFuse)

local CannonPose = {}

local RECOIL_RISE = 0.07 -- seconds to slide back
local RECOIL_DURATION = 1.1

type State = {
	Cannon: Model,
	Rig: CannonAim.Rig,
	Barrel: Instance?,
	Fuse: Instance?,
	Parts: { BasePart },
	Rest: { CFrame },
	Tilts: { boolean }, -- part follows the barrel's pitch
	Yaw: number,
	Pitch: number,
	TargetYaw: number,
	TargetPitch: number,
	RecoilStart: number?,
	Conn: RBXScriptConnection?,
}

local states: { [Model]: State } = {}

local function addPart(s: State, part: BasePart)
	table.insert(s.Parts, part)
	table.insert(s.Rest, part.CFrame)
	local tilts = (s.Barrel ~= nil and (part == s.Barrel or part:IsDescendantOf(s.Barrel)))
		or (s.Fuse ~= nil and part:IsDescendantOf(s.Fuse))
	table.insert(s.Tilts, tilts)
end

-- Remembers the cannon's rest pose the first time it's needed (before anything has moved it).
local function capture(cannon: Model): State?
	local existing = states[cannon]
	if existing then return existing end
	local rig = CannonAim.buildRig(cannon)
	if not rig then return nil end
	local s: State = {
		Cannon = cannon,
		Rig = rig,
		Barrel = cannon:FindFirstChild(Config.partName(cannon, "Barrel")),
		Fuse = cannon:FindFirstChild(CannonFuse.ModelName),
		Parts = {},
		Rest = {},
		Tilts = {},
		Yaw = 0,
		Pitch = 0,
		TargetYaw = 0,
		TargetPitch = 0,
		RecoilStart = nil,
		Conn = nil,
	}
	for _, d in cannon:GetDescendants() do
		if d:IsA("BasePart") then addPart(s, d) end
	end
	-- parts that stream in later arrive at their (server) rest pose
	cannon.DescendantAdded:Connect(function(d)
		if d:IsA("BasePart") and not table.find(s.Parts, d) then addPart(s, d) end
	end)
	states[cannon] = s
	return s
end

-- Recoil amount over time: a quick eased slide back, then a damped spring home with one soft overshoot.
local function recoilCurve(t: number): number
	if t < RECOIL_RISE then
		return math.sin(t / RECOIL_RISE * math.pi / 2)
	end
	local u = t - RECOIL_RISE
	return math.exp(-6 * u) * math.cos(7.5 * u)
end

local function apply(s: State, now: number)
	local yawT, pitchT = CannonAim.transforms(s.Rig, s.Yaw, s.Pitch)
	local whole = yawT
	if s.RecoilStart then
		local k = recoilCurve(now - s.RecoilStart)
		local kick: number = Config.cannonSetting(s.Cannon, "RecoilKick")
		local lift = math.rad(Config.cannonSetting(s.Cannon, "RecoilPitchDeg"))
		local pivot = s.Rig.Pivot
		-- in the cannon's own space: slide back along -Z (muzzle is +Z) and lift the muzzle
		whole = yawT * pivot * CFrame.new(0, 0, -kick * k) * CFrame.Angles(-lift * k, 0, 0) * pivot:Inverse()
	end
	local barrelT = whole * pitchT
	local parts, cframes = {}, {}
	for i, part in s.Parts do
		if part.Parent then
			table.insert(parts, part)
			table.insert(cframes, (if s.Tilts[i] then barrelT else whole) * s.Rest[i])
		end
	end
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

-- Runs only while something is still moving, then stops.
local function wake(s: State)
	if s.Conn then return end
	s.Conn = RunService.RenderStepped:Connect(function(dt)
		local now = os.clock()
		local k = 1 - math.exp(-Config.Aim.PoseSmoothing * dt)
		s.Yaw += (s.TargetYaw - s.Yaw) * k
		s.Pitch += (s.TargetPitch - s.Pitch) * k
		local settled = math.abs(s.TargetYaw - s.Yaw) < 0.01 and math.abs(s.TargetPitch - s.Pitch) < 0.01
		if s.RecoilStart and now - s.RecoilStart >= RECOIL_DURATION then
			s.RecoilStart = nil
		end
		if settled and not s.RecoilStart then
			s.Yaw, s.Pitch = s.TargetYaw, s.TargetPitch
			apply(s, now)
			if s.Conn then s.Conn:Disconnect() end
			s.Conn = nil
			return
		end
		apply(s, now)
	end)
end

-- Ease the cannon toward an aim (degrees from rest, see CannonAim). `instant` skips the easing.
function CannonPose.setAim(cannon: Model, yaw: number, pitch: number, instant: boolean?)
	local s = capture(cannon)
	if not s then return end
	s.TargetYaw, s.TargetPitch = CannonAim.clamp(yaw, pitch)
	if instant then
		s.Yaw, s.Pitch = s.TargetYaw, s.TargetPitch
	end
	wake(s)
end

-- Slam the cannon back and let it settle.
function CannonPose.recoil(cannon: Model)
	local s = capture(cannon)
	if not s then return end
	s.RecoilStart = os.clock()
	wake(s)
end

-- Make sure the rest pose is recorded (call before effects that might move the cannon).
function CannonPose.prepare(cannon: Model)
	capture(cannon)
end

return CannonPose
