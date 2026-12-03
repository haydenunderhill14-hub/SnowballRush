-- Shot preview while aiming: a dotted arc for the strongest shot, and three markers on the ground:
-- a faint start mark (x1), an end mark (the full bonus, x2), and one glowing ring between them that slides to
-- wherever the current bonus would land. While aiming only the start and end marks show (end glowing); during the timing ring it follows
-- the needle (setBonus), shows its live multiplier, and grows and glows as it climbs.
-- Client-only and approximate (coarser sphere-casts than the server); the server's arc is the real one.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local CannonAim = require(ReplicatedStorage.Shared.CannonAim)
local LaunchTrajectory = require(ReplicatedStorage.Shared.LaunchTrajectory)

local TrajectoryPreview = {}
TrajectoryPreview.__index = TrajectoryPreview

local MARKERS = { "Start", "End", "Live" }
local DOTS = 26
local CAST_STEP = 1 / 15
local RECOMPUTE_INTERVAL = 1 / 15
local FOLLOW_SHARPNESS = 18 -- dots and rings glide to new spots instead of jumping
local SLIDE_SHARPNESS = 14 -- how closely the live ring follows the needle
local DARK = Color3.fromRGB(28, 32, 58)
local DOT_FADE = 0.3
local MARK_FADE = 0.6 -- the faint start and end marks
local MARK_SCALE = 0.7 -- and they're a bit smaller than the live ring
local LIVE_FADE = 0.1 -- the glowing live ring
local LIVE_LIFT = 0.12 -- studs the live ring floats above the ground marks
-- the always-on-top outline and fill (they show the ring through walls and objects)
local OUTLINE_FADE = 0.1
local FILL_FADE = 0.82
local OUTLINE_FAINT = 0.55
local FILL_FAINT = 0.94
-- PROTOTYPE reach band (Config.Markers.ReachBand)
local BAND_COLOR = Color3.fromRGB(225, 240, 255)
local BAND_FADE = 0.78 -- faint, so it shows the range without competing with the rings
local BAND_WIDTH = 0.35 -- share of the marker size at that distance
local BAND_THICKNESS = 0.1

local function smoothstep(a: number, b: number, x: number): number
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

export type Preview = typeof(setmetatable(
	{} :: {
		Rig: CannonAim.Rig,
		Cannon: Model,
		Folder: Folder,
		Dots: { BasePart },
		DotTargets: { Vector3 },
		Rings: { [string]: BasePart },
		Labels: { [string]: TextLabel },
		Outlines: { [string]: Highlight },
		Landings: { [string]: Vector3 },
		StartTarget: CFrame?,
		EndTarget: CFrame?,
		StepTargets: { CFrame }?, -- landing spot for each bonus step, 0 .. Steps (computed when the ring starts)
		Bonus: number, -- bonus the live ring shows (0..1)
		ShownBonus: number, -- where the live ring is along the steps (eased)
		LiveColor: Color3,
		Active: boolean, -- the timing ring is running, so the live ring is shown
		LiveShown: boolean, -- the live ring was drawn last frame (it snaps into place when it first appears)
		Yaw: number,
		Pitch: number,
		Dirty: boolean,
		LastCompute: number,
		Placed: boolean,
		Conn: RBXScriptConnection?,
		Band: BasePart?,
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
	local perfect = Config.Tiers.Perfect
	local self = setmetatable({
		Rig = rig,
		Cannon = cannon,
		Folder = folder,
		Dots = {},
		DotTargets = {},
		Rings = {},
		Labels = {},
		Outlines = {},
		Landings = {},
		StartTarget = nil,
		EndTarget = nil,
		StepTargets = nil,
		Bonus = 1,
		ShownBonus = 1,
		LiveColor = perfect.Color,
		Active = false,
		LiveShown = false,
		Yaw = 0,
		Pitch = 0,
		Dirty = true,
		LastCompute = -math.huge,
		Placed = false,
		Conn = nil,
	}, TrajectoryPreview)

	for i = 1, DOTS do
		local dot = newPart("Dot", folder)
		dot.Shape = Enum.PartType.Ball
		dot.Color = Color3.fromRGB(240, 246, 255)
		dot.Transparency = 1
		dot.Size = Vector3.one
		self.Dots[i] = dot
	end
	local colors = { Start = Config.Tiers.Ok.Color, End = perfect.Color, Live = perfect.Color }
	local texts = { Start = Config.bonusText(0), End = Config.bonusText(1), Live = Config.bonusText(1) }
	for _, name in MARKERS do
		local ring = newPart("Ring_" .. name, folder)
		ring.Shape = Enum.PartType.Cylinder
		ring.Color = colors[name]
		ring.Transparency = 1
		ring.Size = Vector3.new(0.4, 1, 1)
		-- an outline and a light fill drawn over everything, so the ring can be lined up with a target behind a
		-- wall or on top of an object
		local outline = Instance.new("Highlight")
		outline.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		outline.FillColor = colors[name]
		outline.OutlineColor = colors[name]
		outline.FillTransparency = 1
		outline.OutlineTransparency = 1
		outline.Parent = ring
		self.Outlines[name] = outline
		local gui = Instance.new("BillboardGui")
		gui.Size = if name == "Live" then UDim2.fromOffset(70, 30) else UDim2.fromOffset(50, 22)
		gui.StudsOffsetWorldSpace = Vector3.new(0, 5, 0)
		gui.AlwaysOnTop = true
		gui.LightInfluence = 0
		gui.Parent = ring
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Enum.Font.FredokaOne
		label.TextScaled = true
		label.Text = texts[name]
		label.TextColor3 = colors[name]
		label.TextTransparency = 1
		label.Parent = gui
		local stroke = Instance.new("UIStroke")
		stroke.Color = DARK
		stroke.Thickness = 1.5
		stroke.Transparency = 1
		stroke.Parent = label
		self.Rings[name] = ring
		self.Labels[name] = label
	end
	if Config.Markers.ReachBand then
		-- PROTOTYPE: a faint strip from the +0% landing to the +20% landing, so the whole reach shows while aiming
		local band = newPart("ReachBand", folder)
		band.Color = BAND_COLOR
		band.Transparency = 1
		band.Size = Vector3.new(1, BAND_THICKNESS, 1)
		self.Band = band
	end
	folder.Parent = workspace

	self.Conn = RunService.RenderStepped:Connect(function(dt)
		self:_step(dt)
	end)
	return self
end

-- Aim to preview, in degrees from rest. Cheap to call every frame; the arc is recomputed a few times a second.
function TrajectoryPreview.update(self: Preview, yaw: number, pitch: number)
	if math.abs(yaw - self.Yaw) > 0.02 or math.abs(pitch - self.Pitch) > 0.02 then
		self.Yaw, self.Pitch = yaw, pitch
		self.Dirty = true
		self.StepTargets = nil
	end
end

-- Slide the live ring to where this bonus (0..1) lands, in the given colour (the tier under the needle).
function TrajectoryPreview.setBonus(self: Preview, bonus: number, color: Color3)
	self.Bonus = math.clamp(bonus, 0, 1)
	if not self.Active then
		self.Active = true
		self.ShownBonus = self.Bonus -- appear at the needle, don't slide in from the end mark
	end
	self.LiveColor = color
end

-- Where the +0% ("Start") or full-bonus ("End") shot lands for the current aim, if computed yet.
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

-- Lies flat on the ground, just above the surface the ball touches.
local function groundCFrame(pos: Vector3, normal: Vector3): CFrame
	local ground = pos - normal * (Config.BallStartSize / 2 - 0.25)
	return CFrame.lookAt(ground, ground + normal) * CFrame.Angles(0, math.rad(90), 0)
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
	local gravity = Vector3.new(0, -workspace.Gravity * Config.FlightGravityScale, 0)
	for i = 1, DOTS do
		self.DotTargets[i] = LaunchTrajectory.positionAt(origin, velocity, gravity, t * i / (DOTS + 1))
	end
	self.StartTarget = groundCFrame(startPos, startNormal)
	self.EndTarget = groundCFrame(endPos, endNormal)
end

-- Every bonus step's landing, for the live ring. Only needed once the aim is locked (the timing ring).
function TrajectoryPreview._computeSteps(self: Preview)
	local params = castParams(self)
	local steps = Config.QTEBonus.Steps
	local targets = {}
	for i = 0, steps do
		local _, pos, normal = cast(self, params, i / steps)
		targets[i + 1] = groundCFrame(pos, normal)
	end
	self.StepTargets = targets
end

-- Where the live ring goes for a bonus, between the computed steps.
function TrajectoryPreview._liveTarget(self: Preview, bonus: number): CFrame?
	local targets = self.StepTargets
	if not targets then
		-- not computed yet: use the end of the range
		return self.EndTarget
	end
	local x = bonus * (#targets - 1) + 1
	local i = math.clamp(math.floor(x), 1, #targets)
	local j = math.min(i + 1, #targets)
	return targets[i]:Lerp(targets[j], x - i)
end

function TrajectoryPreview._step(self: Preview, dt: number)
	local now = os.clock()
	if self.Dirty and now - self.LastCompute >= RECOMPUTE_INTERVAL then
		self.Dirty = false
		self.LastCompute = now
		self:_compute()
	end
	if not self.DotTargets[1] then return end
	-- the timing ring is running: make sure every step is known (the aim is locked by now)
	if self.Active and not self.StepTargets then
		self:_computeSteps()
	end

	-- first placement snaps; after that everything glides
	local k = if self.Placed then 1 - math.exp(-FOLLOW_SHARPNESS * dt) else 1
	local camPos = workspace.CurrentCamera.CFrame.Position
	for i, dot in self.Dots do
		local pos = dot.Position:Lerp(self.DotTargets[i], k)
		-- grow with distance so far dots stay readable
		local size = math.clamp((pos - camPos).Magnitude * 0.01, 0.5, 2.4)
		dot.Size = Vector3.one * size
		dot.CFrame = CFrame.new(pos)
		if not self.Placed then dot.Transparency = DOT_FADE end
	end

	self.ShownBonus += (self.Bonus - self.ShownBonus) * (1 - math.exp(-SLIDE_SHARPNESS * dt))
	local live = self:_liveTarget(self.ShownBonus)
	local targets = {
		Start = self.StartTarget,
		End = self.EndTarget,
		-- a hair above the ground marks, so two rings never sit in exactly the same plane (that flickers)
		Live = if live then live * CFrame.new(LIVE_LIFT, 0, 0) else nil,
	}
	-- Only one ring is ever drawn on top of another's spot. While aiming, the end mark is the glowing ring and
	-- the live ring is hidden. Once the timing ring runs, the live ring takes over and the start or end mark
	-- fades away as the live ring slides onto it.
	local active = self.Active
	local atStart = if active then 1 - smoothstep(0.02, 0.12, self.ShownBonus) else 0
	local atEnd = if active then smoothstep(0.88, 0.98, self.ShownBonus) else 0
	-- how visible each marker is, 0 hidden to 1 fully shown
	local shown = {
		Start = 1 - atStart,
		End = 1 - atEnd,
		Live = if active then 1 else 0,
	}
	for name, ring in self.Rings do
		local target = targets[name]
		if not target then continue end
		local snap = not self.Placed or (name == "Live" and not self.LiveShown)
		ring.CFrame = if snap then target else ring.CFrame:Lerp(target, k)
		-- far rings grow so they stay readable from the cannon
		local distance = (ring.Position - camPos).Magnitude
		-- glowing: the live ring, or the end mark while aiming; the others are small and faint
		local glow = name == "Live" or (name == "End" and not active)
		local d = Config.markerSize(distance) * (if glow then 1.1 else MARK_SCALE)
		if name == "Live" then
			d *= 1 + Config.BonusFeel.LiveGrow * self.ShownBonus -- grows as the multiplier climbs
		end
		ring.Size = Vector3.new(0.4, d, d)
		local fade = if glow then LIVE_FADE else MARK_FADE
		local visible = shown[name]
		ring.Transparency = fade + (1 - fade) * (1 - visible)
		local label = self.Labels[name]
		local labelFade = if glow then 0 else 0.35
		label.TextTransparency = labelFade + (1 - labelFade) * (1 - visible)
		label:FindFirstChildOfClass("UIStroke").Transparency = label.TextTransparency
		local outline = self.Outlines[name]
		local outlineFade = if glow then OUTLINE_FADE else OUTLINE_FAINT
		local fillFade = if glow then FILL_FADE else FILL_FAINT
		if name == "Live" then
			-- the live ring glows harder as the multiplier climbs
			outlineFade *= 1 - self.ShownBonus
			fillFade -= 0.2 * self.ShownBonus
		end
		outline.OutlineTransparency = outlineFade + (1 - outlineFade) * (1 - visible)
		outline.FillTransparency = fillFade + (1 - fillFade) * (1 - visible)
		if name == "Live" then
			ring.Color = self.LiveColor
			outline.FillColor = self.LiveColor
			outline.OutlineColor = self.LiveColor
			label.TextColor3 = self.LiveColor
			label.Text = Config.bonusText(self.Bonus)
		end
	end
	local band = self.Band
	if band then
		-- lies along the ground between the start and end rings (as they glide), under the rings
		local a, b = self.Rings.Start.Position, self.Rings.End.Position
		local along = b - a
		if along.Magnitude > 0.5 then
			local normal = self.Rings.Start.CFrame.RightVector -- a ring's X axis is the ground normal
			local mid = (a + b) / 2
			local width = Config.markerSize((mid - camPos).Magnitude) * BAND_WIDTH
			band.CFrame = CFrame.lookAt(mid, mid + along, normal)
			band.Size = Vector3.new(width, BAND_THICKNESS, along.Magnitude)
			band.Transparency = BAND_FADE
		else
			band.Transparency = 1
		end
	end
	self.LiveShown = active
	self.Placed = true
end

-- Fade out and clean up.
function TrajectoryPreview.destroy(self: Preview)
	if self.Conn then
		self.Conn:Disconnect()
		self.Conn = nil
	end
	local info = TweenInfo.new(0.25, Enum.EasingStyle.Quad)
	for _, d in self.Folder:GetDescendants() do
		if d:IsA("BasePart") then
			TweenService:Create(d, info, { Transparency = 1 }):Play()
		elseif d:IsA("TextLabel") then
			TweenService:Create(d, info, { TextTransparency = 1 }):Play()
		elseif d:IsA("Highlight") then
			TweenService:Create(d, info, { OutlineTransparency = 1, FillTransparency = 1 }):Play()
		elseif d:IsA("UIStroke") then
			TweenService:Create(d, info, { Transparency = 1 }):Play()
		end
	end
	local folder = self.Folder
	task.delay(0.3, function()
		folder:Destroy()
	end)
end

return TrajectoryPreview
