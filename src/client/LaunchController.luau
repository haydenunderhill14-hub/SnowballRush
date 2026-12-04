-- Glues the launch sequence together on the client:
-- LaunchBegin -> aim (cannon turns, arc preview) -> LaunchFuse -> QTE -> Fire (blast, chase cam, arc)
-- -> Impact -> rolling control -> RunEnded.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local LaunchTrajectory = require(ReplicatedStorage.Shared.LaunchTrajectory)
local CameraRig = require(script.Parent.CameraRig)
local CannonAimer = require(script.Parent.CannonAimer)
local CannonPose = require(script.Parent.CannonPose)
local CannonQTE = require(script.Parent.CannonQTE)
local LandingMarker = require(script.Parent.LandingMarker)
local LaunchFX = require(script.Parent.LaunchFX)
local ScoutView = require(script.Parent.ScoutView)
local TrajectoryPreview = require(script.Parent.TrajectoryPreview)
local SmoothBall = require(script.Parent.SmoothBall)
local WindRings = require(script.Parent.WindRings)

local LaunchController = {}

local CAMERA = Config.Camera

local player = Players.LocalPlayer
local fuses: { [Player]: () -> () } = {}
local rollConn: RBXScriptConnection? = nil
local controls: any = nil
local aiming: CannonAimer.Handle? = nil
local preview: TrajectoryPreview.Preview? = nil
local scout: ScoutView.Handle? = nil
local marker: LandingMarker.Handle? = nil
local flightCount = 0

local function getCannon(): Model?
	return Config.findCannon()
end

-- Ends everything that belongs to standing at the cannon: arc preview and the aim / look camera.
local function clearPreview()
	if scout then
		scout.stop()
		scout = nil
	end
	if preview then
		preview:destroy()
		preview = nil
	end
end

local function clearMarker()
	if marker then
		marker.stop()
		marker = nil
	end
end

local function smoothstep(a: number, b: number, x: number): number
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

-- Sideways input in -1..1. Uses Roblox's PlayerModule (covers the mobile thumbstick) when the game has it,
-- otherwise reads keyboard and gamepad directly. Never yields: it runs every frame.
local function getSteer(): number
	if controls == nil then
		local scripts = player:FindFirstChild("PlayerScripts")
		local module = scripts and scripts:FindFirstChild("PlayerModule")
		if module then
			local ok, result = pcall(function()
				return (require(module :: ModuleScript) :: any):GetControls()
			end)
			controls = ok and result or false
		end
	end
	if controls then
		return controls:GetMoveVector().X
	end
	local x = 0
	if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then x += 1 end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then x -= 1 end
	for _, state in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
		if state.KeyCode == Enum.KeyCode.Thumbstick1 and math.abs(state.Position.X) > 0.15 then
			x = state.Position.X
		end
	end
	return math.clamp(x, -1, 1)
end

-- Full-screen white fade used to hide the respawn.
local fadeGui: ScreenGui? = nil
local function fade(target: number, time: number)
	if not fadeGui then
		local gui = Instance.new("ScreenGui")
		gui.Name = "LaunchFade"
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		gui.DisplayOrder = 10
		local frame = Instance.new("Frame")
		frame.Name = "Fade"
		frame.Size = UDim2.fromScale(1, 1)
		frame.BackgroundColor3 = Color3.fromRGB(235, 245, 255)
		frame.BackgroundTransparency = 1
		frame.Parent = gui
		local text = Instance.new("TextLabel")
		text.Name = "Distance"
		text.AnchorPoint = Vector2.new(0.5, 0.5)
		text.Position = UDim2.fromScale(0.5, 0.42)
		text.Size = UDim2.fromScale(0.6, 0.12)
		text.BackgroundTransparency = 1
		text.Font = Enum.Font.FredokaOne
		text.TextScaled = true
		text.TextColor3 = Color3.new(1, 1, 1)
		text.TextTransparency = 1
		text.Parent = gui
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(28, 32, 58)
		stroke.Thickness = 5
		stroke.Transparency = 1
		stroke.Parent = text
		gui.Parent = player:WaitForChild("PlayerGui")
		fadeGui = gui
	end
	local gui = fadeGui :: ScreenGui
	local info = TweenInfo.new(time, Enum.EasingStyle.Quad)
	TweenService:Create(gui.Fade, info, { BackgroundTransparency = 1 - target * 0.85 }):Play()
end

local function showDistance(distance: number)
	fade(0, 0)
	local text = (fadeGui :: ScreenGui).Distance :: TextLabel
	local stroke = text:FindFirstChildOfClass("UIStroke") :: UIStroke
	text.Text = string.format("%d STUDS!", distance)
	text.TextTransparency = 0
	stroke.Transparency = 0
	local scale = text:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = text
	scale.Scale = 0.4
	TweenService:Create(scale, TweenInfo.new(0.35, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	task.delay(Config.EndFadeTime + 0.6, function()
		TweenService:Create(text, TweenInfo.new(0.3), { TextTransparency = 1 }):Play()
		TweenService:Create(stroke, TweenInfo.new(0.3), { Transparency = 1 }):Play()
	end)
end

local rollParams = RaycastParams.new()
rollParams.FilterType = Enum.RaycastFilterType.Exclude

-- Steering and a speed cap while our ball rolls. We own its physics once it lands.
local function startRolling(ball: BasePart)
	if rollConn then rollConn:Disconnect() end
	rollParams.FilterDescendantsInstances = { ball.Parent or ball, player.Character or ball }
	rollConn = RunService.Heartbeat:Connect(function(dt)
		if not ball.Parent then
			if rollConn then rollConn:Disconnect() end
			rollConn = nil
			return
		end
		if ball.Anchored then return end -- still waiting for the server hand-off
		local v = ball.AssemblyLinearVelocity
		local steer = getSteer()
		local right = workspace.CurrentCamera.CFrame.RightVector * Vector3.new(1, 0, 1)
		if right.Magnitude > 0.01 then
			-- split into sideways (along the camera's right) and everything else; only the sideways part changes
			right = right.Unit
			local side = v:Dot(right)
			local forward = (v - right * side).Magnitude
			local target, rate
			if math.abs(steer) > 0.05 then
				local reach = math.min(Config.SteerSpeed + forward * Config.SteerSpeedPerForward, Config.SteerSpeedMax)
				target = steer * reach
				rate = Config.SteerResponse
				if target * side < 0 then
					rate *= Config.SteerReverseBoost -- turning back the other way
				end
			else
				target, rate = 0, Config.SteerRelease
			end
			local newSide = side + (target - side) * (1 - math.exp(-rate * dt))
			v += right * (newSide - side)
		end
		if v.Magnitude > Config.RollMaxSpeed then
			v = v.Unit * (v.Magnitude + (Config.RollMaxSpeed - v.Magnitude) * math.min(1, 4 * dt))
		end
		ball.AssemblyLinearVelocity = v

		-- Spin to match the movement (rolling without slipping). Steering changes the speed directly, so
		-- without this the old spin lingers and only friction slowly drags it round: the ball spirals and
		-- lags when switching A/D. In the air the spin is left alone.
		local radius = ball.Size.X / 2
		local hit = workspace:Raycast(ball.Position, Vector3.yAxis * -(radius + Config.SpinGroundCheck), rollParams)
		if hit then
			local n = hit.Normal
			local along = v - n * v:Dot(n)
			local target = n:Cross(along) / radius
			local w = ball.AssemblyAngularVelocity
			ball.AssemblyAngularVelocity = w + (target - w) * (1 - math.exp(-Config.SpinMatchRate * dt))
		end
	end)
end

local function onFire(data)
	local cannon = getCannon()
	local shooter: Player = data.Player
	local stop = fuses[shooter]
	if stop then
		stop()
		fuses[shooter] = nil
	end
	local isMine = shooter == player
	if cannon then
		-- everyone ends up with the barrel exactly where the server fired it
		if data.Yaw then
			CannonPose.setAim(cannon, data.Yaw, data.Pitch)
		end
		local feel = Config.BonusFeel
		LaunchFX.fire(cannon, feel.BlastAtMin + (feel.BlastAtMax - feel.BlastAtMin) * math.clamp(data.Bonus or 0, 0, 1))
	end
	if isMine then
		clearPreview()
	end

	local ball: BasePart? = data.Ball
	local landed = false
	local radius = Config.BallStartSize / 2
	if not ball then
		-- With StreamingEnabled the ball can reach us after this event; wait for it by name.
		task.spawn(function()
			local folder = workspace:WaitForChild("Snowballs", 3)
			local found = folder and folder:WaitForChild(data.BallName, 3) :: BasePart?
			if found then
				ball = found
				if landed and isMine then
					startRolling(found)
				end
			end
		end)
	end
	local spinAxis = data.Velocity:Cross(Vector3.yAxis)
	spinAxis = spinAxis.Magnitude > 0.01 and spinAxis.Unit or Vector3.xAxis

	-- our own ball is drawn by SmoothBall (see there); started once the ball instance is here
	local smooth: SmoothBall.Handle? = nil
	local function ensureSmooth(b: BasePart)
		if smooth or not isMine then return end
		smooth = SmoothBall.start(b)
	end

	if isMine then
		CameraRig.setRumble(0, 0.15)
		-- the blast hits harder the bigger the multiplier (BonusFeel), so x2 feels huge and x1 feels normal
		local feel = Config.BonusFeel
		local blast = feel.BlastAtMin + (feel.BlastAtMax - feel.BlastAtMin) * math.clamp(data.Bonus or 0, 0, 1)
		local kick = CAMERA.FireKick
		CameraRig.addTrauma(math.min(CAMERA.FireTrauma * blast, 1))
		CameraRig.kick({ Back = (kick.Back or 0) * blast, Up = (kick.Up or 0) * blast, Pitch = (kick.Pitch or 0) * blast })
		CameraRig.punchFov(CAMERA.FireFov * blast)
		-- pin the landing spot for the whole flight, so a far shot never leaves you guessing
		clearMarker()
		marker = LandingMarker.show(data.LandPosition, data.LandNormal, radius, function()
			return if ball and ball.Parent then ball.Position else nil
		end, data.LaunchTime + data.FlightTime)
		local lastPos: Vector3 = data.Origin
		CameraRig.follow(function()
			-- follow the ball as it's drawn (smoothed), not the raw physics steps
			if smooth then
				lastPos = smooth.position()
			elseif ball and ball.Parent then
				lastPos = ball.Position
			end
			return lastPos
		end, function()
			return ball and ball.Parent and ball.Size.X / 2 or radius
		end, data.Velocity, function()
			-- as the ball comes down, turn the chase cam partway toward where it will land
			-- then, after landing, ease back to looking straight ahead (no snap)
			local t = workspace:GetServerTimeNow() - data.LaunchTime
			local progress = t / data.FlightTime
			local weight = 0.6 * smoothstep(0.25, 0.8, progress) * (1 - smoothstep(0, 0.8, t - data.FlightTime))
			if weight <= 0 then return nil, 0 end
			return data.LandPosition, weight
		end)
	end

	-- Animate the arc locally (the server holds the ball anchored until it lands).
	-- This event arrives a little after the server fired, so the ball would start partway along the arc.
	-- Instead it leaves the muzzle and eases into server time over CatchUpTime: same landing, no jump.
	local received = os.clock()
	local behind = math.max(0, workspace:GetServerTimeNow() - data.LaunchTime)
	-- wind rings ride the same shown time as the ball, so they can never drift out of step with it
	local wind = WindRings.start(data.Velocity, radius * 2)

	-- faint black outline on the snowball from the launch on; it rides on the ball and goes with it
	local outlined = false
	local function addOutline(b: BasePart)
		if outlined or not Config.BallOutline.Enabled then return end
		outlined = true
		local h = Instance.new("Highlight")
		h.Name = "BallOutline"
		-- outline the visible mesh (the physics ball under it is invisible)
		h.Adornee = b:FindFirstChild("Mesh") or b
		h.FillTransparency = 1
		h.OutlineColor = Config.BallOutline.Color
		h.OutlineTransparency = Config.BallOutline.Transparency
		h.DepthMode = Enum.HighlightDepthMode.Occluded
		h.Parent = b
	end

	-- How the ball leaves the ground: the same velocity the server gives it when it hands it to physics.
	local landVelocity: Vector3
	do
		local v = LaunchTrajectory.velocityAt(data.Velocity, data.Gravity, data.FlightTime)
		local n: Vector3 = data.LandNormal
		landVelocity = (v - n * v:Dot(n)) * Config.LandingSpeedKeep
	end
	local landSpinRate = landVelocity.Magnitude / radius
	local landSpinAxis = data.LandNormal:Cross(landVelocity)
	landSpinAxis = if landSpinAxis.Magnitude > 1e-3 then landSpinAxis.Unit else spinAxis
	local landRotation = CFrame.fromAxisAngle(spinAxis, -data.FlightTime * 9) -- its turn at touchdown
	local groundParams = RaycastParams.new()
	groundParams.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = {}
	for _, name in { "Snowballs", "WindRingFX" } do
		local folder = workspace:FindFirstChild(name)
		if folder then table.insert(ignore, folder) end
	end
	for _, p in Players:GetPlayers() do
		if p.Character then table.insert(ignore, p.Character) end
	end
	groundParams.FilterDescendantsInstances = ignore

	local function onLanded()
		landed = true
		LaunchFX.impact(data.LandPosition - data.LandNormal * radius, data.LandNormal, radius * 2)
		if isMine then
			clearMarker()
			CameraRig.addTrauma(CAMERA.LandTrauma)
			CameraRig.kick(CAMERA.LandKick)
			-- the flight heading follows the cannon's aim; once rolling, the chase cam faces straight downhill
			CameraRig.setFollowForward(Config.Downhill)
			CameraRig.punchFov(CAMERA.LandFov)
			if ball then
				startRolling(ball)
			end
		else
			-- other players' slams are felt a little if they are close
			local cam = workspace.CurrentCamera
			if (cam.CFrame.Position - data.LandPosition).Magnitude < 120 then
				CameraRig.addTrauma(CAMERA.OtherLandTrauma)
			end
		end
	end

	local SMOOTH = Config.SmoothBall
	local shownT: number? = nil
	local lastShownT = 0
	flightCount += 1
	local bindName = "BallFlight" .. flightCount
	local function finishFlight()
		RunService:UnbindFromRenderStep(bindName)
	end
	-- Runs before the chase cam every frame, so the camera always aims at this frame's ball.
	RunService:BindToRenderStep(bindName, Enum.RenderPriority.Camera.Value - 2, function(dt: number)
		local t = workspace:GetServerTimeNow() - data.LaunchTime
		local ease = math.clamp(1 - (os.clock() - received) / CAMERA.CatchUpTime, 0, 1)
		local target = math.max(t - behind * ease * ease, 0)
		-- Step the shown time by the frame time and only lean it toward server time: a clock read lands at an
		-- uneven point inside each frame (and the server clock gets corrected in live games), the frame time doesn't.
		local s = shownT
		if s == nil then
			s = target
		else
			local stepped = s + dt
			s = math.max(stepped + (target - stepped) * (1 - math.exp(-SMOOTH.ClockPull * dt)), s)
		end
		shownT = s
		local b = ball
		if b and b.Parent then
			ensureSmooth(b)
			addOutline(b) -- here rather than at fire: with streaming, the ball can arrive a moment later
		end

		if not landed then
			-- the arc (with a safety stop in case the clock ever lags far behind the server's landing)
			if s < data.FlightTime and t < data.FlightTime + 0.25 then
				local pos = LaunchTrajectory.positionAt(data.Origin, data.Velocity, data.Gravity, s)
				local cf = CFrame.new(pos) * CFrame.fromAxisAngle(spinAxis, -s * 9)
				if b and b.Parent then
					b.CFrame = cf
				end
				if smooth then
					smooth.set(cf)
				end
				if wind then
					wind.update(pos, LaunchTrajectory.velocityAt(data.Velocity, data.Gravity, s), math.max(s - lastShownT, 0))
				end
				lastShownT = s
				return
			end
			if wind then
				wind.finish()
			end
			onLanded()
			if not isMine then
				if b and b.Parent then
					b.CFrame = CFrame.new(data.LandPosition)
				end
				finishFlight()
				return
			end
		end

		-- Our ball has touched down (exactly on the landing spot). The server hands it to physics a moment
		-- later, one trip over the network. Until then it keeps rolling on with its landing velocity, hugging
		-- the ground, so it never stalls; then that exact state goes to physics, which we own from here.
		local gap = math.clamp(s - data.FlightTime, 0, SMOOTH.MaxLandingGap)
		local pos = data.LandPosition + landVelocity * gap
		local hit = workspace:Raycast(pos + data.LandNormal * radius * 2, -data.LandNormal * radius * 4, groundParams)
		if hit then
			pos = hit.Position + hit.Normal * radius
		end
		local cf = CFrame.new(pos) * CFrame.fromAxisAngle(landSpinAxis, landSpinRate * gap) * landRotation
		if not (b and b.Parent) then
			if s - data.FlightTime > 3 then
				finishFlight() -- the ball never showed up
			end
			return
		end
		b.CFrame = cf
		if smooth then
			smooth.set(cf)
		end
		if b.Anchored then
			return -- not handed over yet
		end
		b.AssemblyLinearVelocity = landVelocity
		b.AssemblyAngularVelocity = landSpinAxis * landSpinRate
		finishFlight()
	end)
end

-- At the cannon: aim it (CannonAimer drives the cannon, the arc preview and the camera).
local function onLaunchBegin(data)
	local cannon = getCannon()
	if not cannon then return end
	CameraRig.takeOver()
	if aiming then aiming.stop() end
	clearPreview()
	local newPreview = TrajectoryPreview.new(cannon, data.Rig)
	preview = newPreview
	local newAiming = CannonAimer.start(cannon, data, newPreview)
	aiming = newAiming
	-- the camera follows the aim, or flies over the landing rings while "look" is held (until the shot)
	scout = ScoutView.start(newAiming.cameraShot, newPreview)
end

-- Aim locked (by us or the server's timeout): fuse burns, then the timing ring sets the power.
local function onLaunchFuse(data)
	if aiming then
		aiming.stop()
		aiming = nil
	end
	task.wait(data.FuseLeadTime)
	CameraRig.setRumble(CAMERA.FuseRumble, data.Timeout) -- builds slowly while the fuse burns down
	local angle = CannonQTE.run(data.Timeout, data.StartAngle)
	if angle then
		Remotes.LaunchResult:FireServer(data.Token, angle)
	end
end

local function onRunEnded(data)
	clearPreview()
	clearMarker()
	if rollConn then
		rollConn:Disconnect()
		rollConn = nil
	end
	showDistance(data.Distance or 0)
	fade(1, Config.EndFadeTime * 0.6)
	task.delay(Config.EndFadeTime + 0.15, function()
		CameraRig.release()
		fade(0, 0.5)
	end)
end

function LaunchController.start()
	Remotes.LaunchBegin.OnClientEvent:Connect(onLaunchBegin)
	Remotes.LaunchFuse.OnClientEvent:Connect(onLaunchFuse)
	Remotes.RunEnded.OnClientEvent:Connect(onRunEnded)
	Remotes.CannonFX.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Aim" then
			-- someone else turning the cannon (our own aim is posed locally while we aim)
			local cannon = getCannon()
			if cannon and not (data.Player == player and aiming) then
				CannonPose.setAim(cannon, data.Yaw, data.Pitch)
			end
		elseif kind == "Fuse" then
			local cannon = getCannon()
			if cannon then
				CannonPose.setAim(cannon, data.Yaw or 0, data.Pitch or 0)
				if fuses[data.Player] then fuses[data.Player]() end
				fuses[data.Player] = LaunchFX.fuse(cannon)
			end
		elseif kind == "Fire" then
			onFire(data)
		end
	end)
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or not rollConn then return end
		if input.KeyCode == Enum.KeyCode.R or input.KeyCode == Enum.KeyCode.ButtonY then
			Remotes.RequestReset:FireServer()
		end
	end)
	Players.PlayerRemoving:Connect(function(p)
		local stop = fuses[p]
		if stop then
			stop()
			fuses[p] = nil
		end
	end)
end

return LaunchController
