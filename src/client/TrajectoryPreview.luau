-- Shot preview while aiming: a dotted arc for the strongest shot, and the landing marker (two white rings, drawn
-- by LandingMarker.newRings) on the ground where the shot would land.
-- The rings sit on the x2 (full bonus) landing and stay there through the timing ring (no sliding, no multiplier
-- label). On fire the flight marker moves them to the real landing spot.
-- They're drawn a little bigger than normal (Markers.Landing.HighGrow): that's the size the in-flight marker starts
-- at, so on fire the rings carry on and shrink to normal as the ball comes down.
-- Client-only and approximate (coarser sphere-casts than the server); the server's arc is the real one.
-- Smoothness: the arc is recomputed every frame the aim moves (a landing search is ~0.03 ms), and the dots and
-- rings sit exactly on the live arc. Only the arc's length (landing time) and the ground tilt are eased, which
-- hides the small steps of the coarse ground search. (Was: recompute 15x a second and let each dot chase its new
-- spot, which moved in pulses: 19 14 10 8 6 then jump again, studs/s.)
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local CannonAim = require(ReplicatedStorage.Shared.CannonAim)
local LaunchTrajectory = require(ReplicatedStorage.Shared.LaunchTrajectory)
local LandingMarker = require(script.Parent.LandingMarker)

local TrajectoryPreview = {}
TrajectoryPreview.__index = TrajectoryPreview

local DOTS = 26
local CAST_STEP = 1 / 30 -- seconds of flight per sphere-cast in the ground search
local LENGTH_SHARPNESS = 20 -- how fast the arc's length and the ground tilt ease to new values (per second)
-- the preview's place in each frame: after the aim (CannonAimer, Camera - 10), before the camera shot and camera
local PRIORITY = Enum.RenderPriority.Camera.Value - 9
local bindCount = 0
local DOT_FADE = 0.3
-- PROTOTYPE reach band (Config.Markers.ReachBand)
local BAND_COLOR = Color3.fromRGB(225, 240, 255)
local BAND_FADE = 0.78 -- faint, so it shows the range without competing with the rings
local BAND_WIDTH = 0.35 -- share of the marker size at that distance
local BAND_THICKNESS = 0.1

export type Preview = typeof(setmetatable(
	{} :: {
		Rig: CannonAim.Rig,
		Cannon: Model,
		Folder: Folder,
		Dots: { BasePart },
		Rings: LandingMarker.Rings,
		Landings: { [string]: Vector3 },
		StartTarget: CFrame?,
		EndTarget: CFrame?,
		Shown: { [string]: CFrame }, -- where the band ends and the rings are drawn (eased toward their targets)
		Yaw: number,
		Pitch: number,
		Dirty: boolean,
		Placed: boolean,
		BindName: string?,
		Band: BasePart?,
		-- the full-bonus arc for the current aim, and its eased length and landing tilt
		ArcOrigin: Vector3?,
		ArcVelocity: Vector3?,
		EndTime: number,
		EndNormal: Vector3,
		ShownTime: number,
		ShownNormal: Vector3,
	},
	TrajectoryPreview
))

local function newPart(name: string, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Parent = parent
	return p
end

function TrajectoryPreview.new(cannon: Model, rig: CannonAim.Rig): Preview
	local folder = Instance.new("Folder")
	folder.Name = "ShotPreview"
	local rings = LandingMarker.newRings(folder)

	local self = setmetatable({
		Rig = rig,
		Cannon = cannon,
		Folder = folder,
		Dots = {},
		Rings = rings,
		Landings = {},
		StartTarget = nil,
		EndTarget = nil,
		Shown = {},
		Yaw = 0,
		Pitch = 0,
		Dirty = true,
		Placed = false,
		BindName = nil,
		ArcOrigin = nil,
		ArcVelocity = nil,
		EndTime = 0,
		EndNormal = Vector3.yAxis,
		ShownTime = 0,
		ShownNormal = Vector3.yAxis,
	}, TrajectoryPreview)

	for i = 1, DOTS do
		local dot = newPart("Dot", folder)
		dot.Shape = Enum.PartType.Ball
		dot.Color = Color3.fromRGB(240, 246, 255)
		dot.Transparency = 1
		dot.Size = Vector3.one
		self.Dots[i] = dot
	end
	if Config.Markers.ReachBand then
		-- PROTOTYPE: a faint strip from the x1 landing to the x2 landing, so the whole reach shows while aiming
		local band = newPart("ReachBand", folder)
		band.Color = BAND_COLOR
		band.Transparency = 1
		band.Size = Vector3.new(1, BAND_THICKNESS, 1)
		self.Band = band
	end
	folder.Parent = workspace

	bindCount += 1
	local bindName = "ShotPreview" .. bindCount
	self.BindName = bindName
	RunService:BindToRenderStep(bindName, PRIORITY, function(dt: number)
		self:_step(dt)
	end)
	return self
end

-- Aim to preview, in degrees from rest. Call every frame; the arc is recomputed on frames the aim moved.
function TrajectoryPreview.update(self: Preview, yaw: number, pitch: number)
	if yaw ~= self.Yaw or pitch ~= self.Pitch then
		self.Yaw, self.Pitch = yaw, pitch
		self.Dirty = true
	end
end

-- Where the x1 ("Start") or full-bonus ("End") shot lands for the current aim, if computed yet.
function TrajectoryPreview.landing(self: Preview, name: string): Vector3?
	return self.Landings[name]
end

-- A camera framing that looks down on the landing range from above and behind, however far away it is.
function TrajectoryPreview.scoutShot(self: Preview): CFrame?
	local near, far = self.Landings.Start, self.Landings.End
	if not near or not far then return nil end
	local center = (near + far) / 2
	local along = (far - near) * Vector3.new(1, 0, 1)
	local forward = if along.Magnitude > 1 then along.Unit else -self.Rig.Pivot.LookVector
	-- far enough back and high enough that the whole range fits on screen
	local span = math.max((far - near).Magnitude, 60)
	local camPos = center - forward * span * 0.95 + Vector3.yAxis * span * 0.6
	return CFrame.lookAt(camPos, center - forward * span * 0.08)
end

local function castParams(self: Preview): RaycastParams
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { self.Cannon, self.Folder }
	params.RespectCanCollide = true
	local balls = workspace:FindFirstChild("Snowballs")
	if balls then params:AddToFilter(balls) end
	for _, p in Players:GetPlayers() do
		if p.Character then params:AddToFilter(p.Character) end
	end
	return params
end

-- A spot on the ground: position just under the ball's landing point, LookVector along the surface normal.
local function groundCFrame(pos: Vector3, normal: Vector3): CFrame
	local ground = pos - normal * (Config.BallStartSize / 2 - 0.2)
	return CFrame.lookAt(ground, ground + normal)
end

local function cast(self: Preview, params: RaycastParams, bonus: number): (number, Vector3, Vector3, Vector3, Vector3)
	local origin, direction = CannonAim.launch(self.Rig, self.Yaw, self.Pitch)
	local gravity = Vector3.new(0, -workspace.Gravity * Config.FlightGravityScale, 0)
	local velocity = direction * Config.BaseLaunchSpeed * Config.multiplierForBonus(bonus) * CannonAim.power(self.Pitch)
	local t, pos, normal =
		LaunchTrajectory.findLanding(origin, velocity, gravity, Config.BallStartSize / 2, params, Config.MaxFlightTime, CAST_STEP)
	return t, pos, normal, origin, velocity
end

-- Start and end of the range plus the dotted arc; cheap enough to redo while the aim moves.
function TrajectoryPreview._compute(self: Preview)
	local params = castParams(self)
	local _, startPos, startNormal = cast(self, params, 0)
	self.Landings.Start = startPos
	local t, endPos, endNormal, origin, velocity = cast(self, params, 1)
	self.Landings.End = endPos
	self.ArcOrigin, self.ArcVelocity = origin, velocity
	self.EndTime, self.EndNormal = t, endNormal
	self.StartTarget = groundCFrame(startPos, startNormal)
	self.EndTarget = groundCFrame(endPos, endNormal)
end

function TrajectoryPreview._step(self: Preview, dt: number)
	if self.Dirty then
		self.Dirty = false
		self:_compute()
	end
	local origin, velocity = self.ArcOrigin, self.ArcVelocity
	if not (origin and velocity) then return end

	-- first placement snaps; after that the arc's length and the landing tilt ease (the aim itself is never eased)
	local k = if self.Placed then 1 - math.exp(-LENGTH_SHARPNESS * dt) else 1
	self.ShownTime += (self.EndTime - self.ShownTime) * k
	local normal = self.ShownNormal:Lerp(self.EndNormal, k)
	self.ShownNormal = if normal.Magnitude > 1e-3 then normal.Unit else self.EndNormal

	local gravity = Vector3.new(0, -workspace.Gravity * Config.FlightGravityScale, 0)
	local camPos = workspace.CurrentCamera.CFrame.Position
	for i, dot in self.Dots do
		local pos = LaunchTrajectory.positionAt(origin, velocity, gravity, self.ShownTime * i / (DOTS + 1))
		-- grow with distance so far dots stay readable
		local size = math.clamp((pos - camPos).Magnitude * 0.01, 0.5, 2.4)
		dot.Size = Vector3.one * size
		dot.CFrame = CFrame.new(pos)
		if not self.Placed then dot.Transparency = DOT_FADE end
	end

	local shown = self.Shown
	-- the rings sit at the end of the drawn arc, on the x2 landing (through the timing ring too: no sliding)
	local landing = groundCFrame(LaunchTrajectory.positionAt(origin, velocity, gravity, self.ShownTime), self.ShownNormal)
	shown.Rings = landing
	shown.End = landing
	local start = self.StartTarget
	if start then
		local current = shown.Start
		shown.Start = if current then current:Lerp(start, k) else start
	end

	local spot = shown.Rings
	if spot then
		local ground = spot.Position
		local radius = LandingMarker.normalRadius(Config.BallStartSize / 2, (ground - camPos).Magnitude)
		-- drawn a little bigger than normal: the in-flight marker starts at this size and shrinks as the ball lands
		self.Rings.place(ground, spot.LookVector, radius * (1 + Config.Markers.Landing.HighGrow))
		self.Rings.setVisible(true)
	end

	local band = self.Band
	local a, b = shown.Start, shown.End
	if band and a and b then
		-- lies along the ground between the x1 and x2 landings (as they glide), under the rings
		local along = b.Position - a.Position
		if along.Magnitude > 0.5 then
			local mid = (a.Position + b.Position) / 2
			local width = Config.markerSize((mid - camPos).Magnitude) * BAND_WIDTH
			band.CFrame = CFrame.lookAt(mid, mid + along, a.LookVector)
			band.Size = Vector3.new(width, BAND_THICKNESS, along.Magnitude)
			band.Transparency = BAND_FADE
		else
			band.Transparency = 1
		end
	end
	self.Placed = true
end

-- Clean up. The rings go at once (on fire the in-flight marker takes over at the same spot and size); the arc and
-- band fade out.
function TrajectoryPreview.destroy(self: Preview)
	if self.BindName then
		RunService:UnbindFromRenderStep(self.BindName)
		self.BindName = nil
	end
	self.Rings.destroy()
	local info = TweenInfo.new(0.25, Enum.EasingStyle.Quad)
	for _, d in self.Folder:GetDescendants() do
		if d:IsA("BasePart") then
			TweenService:Create(d, info, { Transparency = 1 }):Play()
		end
	end
	local folder = self.Folder
	task.delay(0.3, function()
		folder:Destroy()
	end)
end

return TrajectoryPreview
