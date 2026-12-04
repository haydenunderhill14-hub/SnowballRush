-- Aim phase: turn the cannon left/right, watch the arc preview, then press to light the fuse.
-- Aiming is optional: the cannon starts straight, and lighting it straight away is always a good shot.
-- Each cannon's turn is limited so no shot reaches the walls, and a lower tilt may turn further (rig.YawTable,
-- CannonAim.yawLimits); turning slows near a limit.
-- Keys: A/D or arrows turn. Gamepad: left stick (or d-pad). Mouse or touch: drag to aim.
-- Tilt (W/S, stick/drag up-down) only works when Config.Aim allows a pitch range (off for now; a future upgrade).
-- Lock in with Space / Enter / gamepad A, or a quick click or tap. Aim is sent to the server a few times a
-- second (so others see the cannon turn) and once more, locked, when the player commits.
-- The camera itself is driven by ScoutView, which asks this module for the aim framing (cameraShot).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local CannonAim = require(ReplicatedStorage.Shared.CannonAim)
local CannonPose = require(script.Parent.CannonPose)

local CannonAimer = {}

local AIM = Config.Aim
local FONT = Enum.Font.FredokaOne
local DARK = Color3.fromRGB(28, 32, 58)
local TAP_MAX_TIME = 0.3 -- a press shorter than this, that barely moved, is a tap (fire)
local TAP_MAX_MOVE = 10 -- pixels
local DEADZONE = 0.15

local LOCK_KEYS = {
	[Enum.KeyCode.Space] = true,
	[Enum.KeyCode.Return] = true,
	[Enum.KeyCode.ButtonA] = true,
	[Enum.KeyCode.ButtonR2] = true,
}

export type Handle = {
	stop: () -> (), -- end aiming (the server lit the fuse); leaves the cannon where it is
	getAim: () -> (number, number),
	cameraShot: () -> CFrame, -- framing that follows the aim; still valid after stop()
}

type Preview = {
	update: (any, number, number) -> (),
	landing: (any, string) -> Vector3?,
}

local CAN_TILT = AIM.PitchMax > AIM.PitchMin
local aimBindCount = 0

local function hintText(): string
	local last = UserInputService:GetLastInputType()
	if last == Enum.UserInputType.Touch then
		return "DRAG to aim  -  TAP to light the fuse  -  hold LOOK to see where you land"
	elseif last.Name:find("Gamepad") then
		return "STICK to aim  -  (A) to light the fuse  -  hold (Y) to look"
	end
	return (if CAN_TILT then "A/D turn - W/S distance" else "A/D to aim")
		.. "  -  SPACE to light the fuse  -  hold Q to look"
end

-- Turning toward a limit slows down over the last few degrees, so the cannon eases to a stop.
local function softTurn(yaw: number, delta: number, lo: number, hi: number): number
	local room = if delta > 0 then hi - yaw elseif delta < 0 then yaw - lo else 1
	local k = math.clamp(room / math.max(AIM.SoftStop, 1e-3), 0.15, 1)
	return math.clamp(yaw + delta * k, lo, hi)
end

local function buildUi()
	local gui = Instance.new("ScreenGui")
	gui.Name = "CannonAim"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5
	local root = Instance.new("Frame")
	root.Name = "Panel"
	root.AnchorPoint = Vector2.new(0.5, 1)
	root.Position = UDim2.fromScale(0.5, 0.95)
	root.Size = UDim2.fromScale(0.36, 0.075)
	root.BackgroundTransparency = 1
	root.Parent = gui
	local sizeLimit = Instance.new("UISizeConstraint")
	sizeLimit.MaxSize = Vector2.new(420, 58)
	sizeLimit.MinSize = Vector2.new(240, 44)
	sizeLimit.Parent = root
	local pop = Instance.new("UIScale")
	pop.Scale = 0
	pop.Parent = root

	local function label(name: string, text: string, y: number, h: number, color: Color3, stroke: number)
		local l = Instance.new("TextLabel")
		l.Name = name
		l.BackgroundTransparency = 1
		l.AnchorPoint = Vector2.new(0.5, 0)
		l.Position = UDim2.fromScale(0.5, y)
		l.Size = UDim2.fromScale(1, h)
		l.Font = FONT
		l.TextScaled = true
		l.Text = text
		l.TextColor3 = color
		l.Parent = root
		local s = Instance.new("UIStroke")
		s.Color = DARK
		s.Thickness = stroke
		s.Parent = l
		return l
	end
	label("Title", "AIM!", 0, 0.46, Color3.new(1, 1, 1), 2)
	local hint = label("Hint", hintText(), 0.5, 0.3, Color3.fromRGB(220, 235, 255), 1.5)
	hint.TextTransparency = 0.15

	-- time left to aim
	local track = Instance.new("Frame")
	track.Name = "Timer"
	track.AnchorPoint = Vector2.new(0.5, 0)
	track.Position = UDim2.fromScale(0.5, 0.9)
	track.Size = UDim2.new(0.3, 0, 0, 4)
	track.BackgroundColor3 = DARK
	track.BackgroundTransparency = 0.55
	track.Parent = root
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = track
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = Color3.fromRGB(200, 220, 245)
	fill.BackgroundTransparency = 0.25
	fill.BorderSizePixel = 0
	fill.Parent = track
	corner:Clone().Parent = fill

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	TweenService:Create(pop, TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	return { Gui = gui, Pop = pop, Hint = hint, Fill = fill }
end

local function readStick(): Vector2
	local x, y = 0, 0
	if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then x += 1 end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then x -= 1 end
	if CAN_TILT then
		if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then y += 1 end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then y -= 1 end
	end
	if UserInputService:GetGamepadConnected(Enum.UserInputType.Gamepad1) then
		for _, state in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
			local key = state.KeyCode
			if key == Enum.KeyCode.Thumbstick1 and state.Position.Magnitude > DEADZONE then
				x, y = state.Position.X, state.Position.Y
			elseif key == Enum.KeyCode.DPadRight and state.UserInputState == Enum.UserInputState.Begin then
				x = 1
			elseif key == Enum.KeyCode.DPadLeft and state.UserInputState == Enum.UserInputState.Begin then
				x = -1
			elseif key == Enum.KeyCode.DPadUp and state.UserInputState == Enum.UserInputState.Begin then
				y = 1
			elseif key == Enum.KeyCode.DPadDown and state.UserInputState == Enum.UserInputState.Begin then
				y = -1
			end
		end
	end
	if not CAN_TILT then y = 0 end
	return Vector2.new(math.clamp(x, -1, 1), math.clamp(y, -1, 1))
end

-- Camera over the opposite shoulder from the player, behind the cannon, turning with the aim and looking
-- out to roughly where the shot comes down.
local function aimShot(rig: CannonAim.Rig, size: number, yaw: number, pitch: number, preview: Preview): CFrame
	local origin, direction = CannonAim.launch(rig, yaw, pitch)
	local flat = direction * Vector3.new(1, 0, 1)
	flat = if flat.Magnitude > 0.01 then flat.Unit else Vector3.zAxis
	local right = flat:Cross(Vector3.yAxis)
	-- the player stands on the cannon's left (StandOffset +X; the muzzle faces +Z), so the camera goes right
	-- high enough to see over the lobby edge down onto the slope where the rings are
	local camPos = rig.Trunnion - flat * size * 1.1 + Vector3.yAxis * size * 1.3 + right * size * 0.45
	local landing = preview:landing("End")
	-- Look a quarter of the way to the landing. Take just its distance and height from the (coarse, slightly
	-- steppy) ground search and the direction from the live aim, so the camera turns smoothly with the cannon.
	local focus = origin + flat * size * 3
	if landing then
		local offset = landing - origin
		local reach = (offset * Vector3.new(1, 0, 1)).Magnitude
		focus = origin + flat * reach * 0.25 + Vector3.yAxis * offset.Y * 0.25
	end
	return CFrame.lookAt(camPos, focus)
end

-- Starts aiming for the launch described by LaunchBegin's data. Doesn't yield.
function CannonAimer.start(cannon: Model, data, preview: Preview): Handle
	local rig: CannonAim.Rig = data.Rig
	local size = cannon:GetExtentsSize().Magnitude
	local ui = buildUi()
	local t0 = os.clock()
	local yaw, pitch = 0, 0 -- starts straight: a quick press fires a good, safe shot

	local input = Vector2.zero -- smoothed key / stick input
	local locked = false
	local stopped = false
	local lastSent = 0
	local sentYaw, sentPitch = 0, 0
	local pointer: { Start: Vector2, Last: Vector2, At: number, Moved: number }? = nil
	local connections: { RBXScriptConnection } = {}

	local function send(lock: boolean)
		lastSent = os.clock()
		sentYaw, sentPitch = yaw, pitch
		Remotes.LaunchAim:FireServer(data.Token, yaw, pitch, lock)
	end

	local function lock()
		if locked or stopped then return end
		locked = true
		send(true)
		local title = ui.Gui.Panel:FindFirstChild("Title") :: TextLabel
		title.Text = "FUSE LIT!"
		title.TextColor3 = Color3.fromRGB(255, 190, 80)
	end

	-- A bound render step, not RenderStepped: each frame the aim moves first, then the shot preview
	-- (Camera - 9), the camera shot (ScoutView, Camera - 8) and the camera (Camera + 1), all on the same aim.
	-- RenderStepped runs after every bound step, so the preview and camera drew last frame's aim.
	aimBindCount += 1
	local bindName = "CannonAim" .. aimBindCount
	RunService:BindToRenderStep(bindName, Enum.RenderPriority.Camera.Value - 10, function(dt: number)
		if locked then return end
		local raw = readStick()
		input += (raw - input) * (1 - math.exp(-AIM.InputSmoothing * dt))
		-- tilt first: how far the cannon may turn depends on it (lower = further)
		pitch = math.clamp(pitch + input.Y * AIM.PitchSpeed * dt, AIM.PitchMin, AIM.PitchMax)
		local yawLo, yawHi = CannonAim.yawLimits(rig, pitch)
		yaw = softTurn(yaw, input.X * AIM.YawSpeed * dt, yawLo, yawHi)
		yaw, pitch = CannonAim.clamp(yaw, pitch, rig) -- raising the barrel near a limit eases the turn back in

		CannonPose.setAim(cannon, yaw, pitch)
		preview:update(yaw, pitch)

		local left = 1 - (os.clock() - t0) / data.AimTimeout
		ui.Fill.Size = UDim2.fromScale(math.clamp(left, 0, 1), 1)
		ui.Hint.Text = hintText()

		local changed = math.abs(yaw - sentYaw) > 0.05 or math.abs(pitch - sentPitch) > 0.05
		if changed and os.clock() - lastSent >= 1 / AIM.SendRate then
			send(false)
		end
	end)

	table.insert(connections, UserInputService.InputBegan:Connect(function(io, processed)
		if locked then return end
		local kind = io.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			if processed then return end
			local p = Vector2.new(io.Position.X, io.Position.Y)
			pointer = { Start = p, Last = p, At = os.clock(), Moved = 0 }
		elseif LOCK_KEYS[io.KeyCode] and not processed then
			lock()
		end
	end))

	table.insert(connections, UserInputService.InputChanged:Connect(function(io)
		if locked or not pointer then return end
		local kind = io.UserInputType
		if kind ~= Enum.UserInputType.MouseMovement and kind ~= Enum.UserInputType.Touch then return end
		local p = Vector2.new(io.Position.X, io.Position.Y)
		local delta = p - pointer.Last
		pointer.Last = p
		pointer.Moved = math.max(pointer.Moved, (p - pointer.Start).Magnitude)
		if pointer.Moved > TAP_MAX_MOVE then
			-- drag right turns right (and, with tilt unlocked, drag up raises the barrel)
			local yawLo, yawHi = CannonAim.yawLimits(rig, pitch)
			yaw = softTurn(yaw, delta.X * AIM.DragSensitivity, yawLo, yawHi)
			local tilt = if CAN_TILT then -delta.Y * AIM.DragSensitivity else 0
			yaw, pitch = CannonAim.clamp(yaw, pitch + tilt, rig)
		end
	end))

	table.insert(connections, UserInputService.InputEnded:Connect(function(io)
		local kind = io.UserInputType
		if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then return end
		local p = pointer
		pointer = nil
		if p and p.Moved <= TAP_MAX_MOVE and os.clock() - p.At <= TAP_MAX_TIME then
			lock()
		end
	end))

	local handle: Handle = {
		stop = function()
			if stopped then return end
			stopped = true
			RunService:UnbindFromRenderStep(bindName)
			for _, c in connections do
				c:Disconnect()
			end
			TweenService:Create(ui.Pop, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0 }):Play()
			local gui = ui.Gui
			task.delay(0.25, function()
				gui:Destroy()
			end)
		end,
		getAim = function()
			return yaw, pitch
		end,
		cameraShot = function()
			return aimShot(rig, size, yaw, pitch, preview)
		end,
	}
	return handle
end

return CannonAimer
