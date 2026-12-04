-- The landing marker: two clean white rings (a smaller inner ring with a thinner line, and a larger outer ring)
-- centred on where the snowball will come down.
--   * Before the shot TrajectoryPreview draws them (LandingMarker.newRings) at the predicted spot, a little bigger
--     than normal (Markers.Landing.HighGrow).
--   * In flight LandingMarker.show pins them on the server's exact landing point, still bigger while the ball is
--     high, shrinking smoothly to their normal size as it comes down. A small "LANDING" pointer appears only when
--     the spot is off screen.
-- Each ring is a circle of short white BoxHandleAdornments on an invisible anchor, drawn on top of everything so
-- they show through walls and objects.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)

local LandingMarker = {}

local FONT = Enum.Font.FredokaOne
local DARK = Color3.fromRGB(28, 32, 58)
local WHITE = Color3.new(1, 1, 1)
local EDGE_MARGIN = 60 -- pixels from the screen edge for the pinned label

export type Handle = { stop: () -> () }
export type Rings = {
	Anchor: BasePart,
	-- centre the rings on a ground point, flat to the surface, with this outer radius
	place: (ground: Vector3, normal: Vector3, outerRadius: number) -> (),
	setVisible: (visible: boolean) -> (),
	-- 0 = normal, 1 = fully faded out
	setFade: (fade: number) -> (),
	fadeOut: (seconds: number) -> (),
	destroy: () -> (),
}

local function smoothstep(x: number): number
	local t = math.clamp(x, 0, 1)
	return t * t * (3 - 2 * t)
end

local OUTER_SEGMENTS = 64 -- straight pieces per ring: enough that it reads as a smooth circle
local INNER_SEGMENTS = 48
local THICKNESS = 0.1 -- studs, along the ground normal

-- One ring: short white boxes laid round a circle on the anchor. Drawn on top of everything.
local function newRing(anchor: BasePart, count: number): { BoxHandleAdornment }
	local pieces = {}
	for i = 1, count do
		local box = Instance.new("BoxHandleAdornment")
		box.Adornee = anchor
		box.Color3 = WHITE
		box.Transparency = Config.Markers.Landing.Transparency
		box.AlwaysOnTop = true
		box.ZIndex = 1
		box.Parent = anchor
		pieces[i] = box
	end
	return pieces
end

-- Lay a ring's pieces round a circle of this outer radius with this line width, flat in the anchor's XY plane.
local function shapeRing(pieces: { BoxHandleAdornment }, radius: number, line: number)
	local count = #pieces
	local mid = math.max(radius - line / 2, 0.05) -- the middle of the line
	local length = 2 * mid * math.sin(math.pi / count) * 1.08 -- a little overlap so the joins don't show gaps
	local size = Vector3.new(line, length, THICKNESS)
	for i, box in pieces do
		box.CFrame = CFrame.Angles(0, 0, (i - 1) / count * 2 * math.pi) * CFrame.new(mid, 0, 0)
		box.Size = size
	end
end

-- The outer ring's normal radius for a ball of this radius seen from this far away: a bit wider than the ball,
-- and never too small to read from where the camera is.
function LandingMarker.normalRadius(ballRadius: number, cameraDistance: number): number
	return math.max(ballRadius * 2 * Config.Markers.Landing.OuterScale, Config.markerSize(cameraDistance)) / 2
end

-- A pair of rings on an invisible anchor (parented to `parent`). Hidden until placed.
-- Each ring is a circle of short BoxHandleAdornments: a CylinderHandleAdornment with an InnerRadius doesn't render,
-- and SurfaceGui / BillboardGui rings don't show in Studio's screenshots, so they couldn't be checked.
function LandingMarker.newRings(parent: Instance): Rings
	local style = Config.Markers.Landing
	local anchor = Instance.new("Part")
	anchor.Name = "LandingRings"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Size = Vector3.one * 0.2
	local outer = newRing(anchor, OUTER_SEGMENTS)
	local inner = newRing(anchor, INNER_SEGMENTS)
	local all = table.clone(outer)
	table.move(inner, 1, #inner, #all + 1, all)
	local function setVisible(visible: boolean)
		for _, box in all do
			box.Visible = visible
		end
	end
	setVisible(false)
	anchor.Parent = parent

	local lastR = -1
	return {
		Anchor = anchor,
		place = function(ground: Vector3, normal: Vector3, outerR: number)
			-- the anchor's Z axis runs along the normal, so its XY plane lies flat on the ground
			anchor.CFrame = CFrame.lookAt(ground + normal * 0.05, ground + normal * 1.05)
			if math.abs(outerR - lastR) < 0.01 then return end
			lastR = outerR
			shapeRing(outer, outerR, math.max(outerR * style.LineWidth, 0.15))
			shapeRing(inner, outerR * style.InnerShare, math.max(outerR * style.InnerLineWidth, 0.08))
		end,
		setVisible = setVisible,
		setFade = function(fade: number)
			local t = style.Transparency + (1 - style.Transparency) * math.clamp(fade, 0, 1)
			for _, box in all do
				box.Transparency = t
			end
		end,
		fadeOut = function(seconds: number)
			local info = TweenInfo.new(seconds)
			for _, box in all do
				TweenService:Create(box, info, { Transparency = 1 }):Play()
			end
			task.delay(seconds + 0.05, function()
				anchor:Destroy()
			end)
		end,
		destroy = function()
			anchor:Destroy()
		end,
	}
end

-- In flight. position: ball centre at landing; normal: surface normal; radius: ball radius;
-- getBall (optional): the ball's current position, so the rings can shrink as it comes down;
-- landAt (optional): server time of touchdown. Over the last Markers.Landing.VanishTime the rings shrink and fade
-- to nothing, so they're gone before the landing camera punch (FOV zoom + nod down) could make them look bigger.
function LandingMarker.show(
	position: Vector3,
	normal: Vector3,
	radius: number,
	getBall: (() -> Vector3?)?,
	landAt: number?
): Handle
	local style = Config.Markers.Landing
	local ground = position - normal * (radius - 0.2)
	local rings = LandingMarker.newRings(workspace)
	rings.Anchor.Name = "LandingMarker"

	local gui = Instance.new("ScreenGui")
	gui.Name = "LandingMarker"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 4
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Size = UDim2.fromOffset(96, 22)
	label.BackgroundTransparency = 1
	label.Font = FONT
	label.TextScaled = true
	label.TextColor3 = WHITE
	label.Text = "LANDING"
	label.Visible = false
	label.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = DARK
	stroke.Thickness = 1.5
	stroke.Parent = label
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local highest = 0 -- highest the ball has been above the spot so far
	local current = math.huge -- the outer radius drawn last frame
	local shownPx = math.huge -- and how wide it looked on screen, in pixels (centre to edge)
	local left = 1 -- 1 until the final VanishTime, then down to 0 at touchdown
	local function step()
		local camera = workspace.CurrentCamera
		-- bigger while the ball is high (the same size the aim preview drew), easing down to normal as it lands
		local ball = getBall and getBall()
		local height = if ball then math.max((ball - ground):Dot(normal), 0) else 0
		highest = math.max(highest, height)
		-- until the ball has reached us (streaming), hold the full starting size
		local high = if ball then (if highest > 0 then smoothstep(height / highest) else 0) else (if highest > 0 then 0 else 1)
		local scale = 1 + style.HighGrow * high
		if landAt then
			left = smoothstep((landAt - workspace:GetServerTimeNow()) / style.VanishTime)
			scale *= style.VanishTo + (1 - style.VanishTo) * left
		end
		local target = LandingMarker.normalRadius(radius, (ground - camera.CFrame.Position).Magnitude) * scale
		-- only ever shrink, in the world and on screen. The chase cam closes in on the spot faster than the rings
		-- shrink, so a ring that gets smaller in studs can still grow on screen (it looked like a bounce at landing,
		-- most on turned shots). Cap the radius so its on-screen width never goes up.
		current = math.min(current, target)
		local across = camera.CFrame.RightVector - normal * camera.CFrame.RightVector:Dot(normal) -- along the ground
		if across.Magnitude > 0.01 then
			local centre, inFront = camera:WorldToViewportPoint(ground)
			local edge = camera:WorldToViewportPoint(ground + across.Unit * current)
			local px = (Vector2.new(edge.X, edge.Y) - Vector2.new(centre.X, centre.Y)).Magnitude
			if inFront and centre.Z > 0 and px > 0 then
				if px > shownPx then
					current *= shownPx / px
					px = shownPx
				end
				shownPx = px
			end
		end
		rings.place(ground, normal, current)
		rings.setFade(1 - left)

		-- off screen: pin a small pointer to the nearest edge; on screen the rings speak for themselves
		local viewport = camera.ViewportSize
		local screen, onScreen = camera:WorldToViewportPoint(ground)
		label.Visible = not onScreen and left > 0
		if not onScreen then
			local p = Vector2.new(screen.X, screen.Y)
			if screen.Z < 0 then
				p = Vector2.new(viewport.X - p.X, viewport.Y) -- behind the camera: mirror and drop to the bottom edge
			end
			p = Vector2.new(
				math.clamp(p.X, EDGE_MARGIN, viewport.X - EDGE_MARGIN),
				math.clamp(p.Y, EDGE_MARGIN, viewport.Y - EDGE_MARGIN)
			)
			label.Position = UDim2.fromOffset(p.X, p.Y)
		end
	end
	step()
	rings.setVisible(true)
	local conn = RunService.RenderStepped:Connect(step)

	local stopped = false
	return {
		stop = function()
			if stopped then return end
			stopped = true
			conn:Disconnect()
			gui:Destroy()
			if left <= 0.01 then
				-- already shrunk and faded away at touchdown
				rings.destroy()
				return
			end
			-- ended early (respawn, cancelled run): keep shrinking as they fade
			local FADE = 0.3
			local from = if current < math.huge then current else LandingMarker.normalRadius(radius, 0)
			local start = os.clock()
			local shrink
			shrink = RunService.RenderStepped:Connect(function()
				local t = math.min((os.clock() - start) / FADE, 1)
				if t >= 1 or not rings.Anchor.Parent then
					shrink:Disconnect()
					return
				end
				rings.place(ground, normal, from * (1 - 0.5 * t))
			end)
			rings.fadeOut(FADE)
		end,
	}
end

return LandingMarker
