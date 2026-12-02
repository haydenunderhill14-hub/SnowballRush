-- Glues the launch sequence together on the client:
-- LaunchBegin -> cannon framing + QTE -> Fire (blast, chase cam, arc) -> Impact -> rolling control -> RunEnded.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local LaunchTrajectory = require(ReplicatedStorage.Shared.LaunchTrajectory)
local CameraRig = require(script.Parent.CameraRig)
local CannonQTE = require(script.Parent.CannonQTE)
local LaunchFX = require(script.Parent.LaunchFX)

local LaunchController = {}

local player = Players.LocalPlayer
local fuses: { [Player]: () -> () } = {}
local rollConn: RBXScriptConnection? = nil
local controls: any = nil

local function getCannon(): Model?
	return workspace:FindFirstChild(Config.CannonName) :: Model?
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

-- Steering and a speed cap while our ball rolls. We own its physics once it lands.
local function startRolling(ball: BasePart)
	if rollConn then rollConn:Disconnect() end
	rollConn = RunService.Heartbeat:Connect(function(dt)
		if not ball.Parent then
			if rollConn then rollConn:Disconnect() end
			rollConn = nil
			return
		end
		if ball.Anchored then return end -- still waiting for the server hand-off
		local v = ball.AssemblyLinearVelocity
		local steer = getSteer()
		if math.abs(steer) > 0.05 then
			local right = workspace.CurrentCamera.CFrame.RightVector * Vector3.new(1, 0, 1)
			if right.Magnitude > 0.01 then
				v += right.Unit * steer * Config.SteerAcceleration * dt
			end
		end
		if v.Magnitude > Config.RollMaxSpeed then
			v = v.Unit * (v.Magnitude + (Config.RollMaxSpeed - v.Magnitude) * math.min(1, 4 * dt))
		end
		ball.AssemblyLinearVelocity = v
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
	if cannon then
		LaunchFX.fire(cannon)
	end

	local isMine = shooter == player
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

	if isMine then
		CameraRig.shake(2.8, 0.5)
		CameraRig.punchFov(16)
		local lastPos: Vector3 = data.Origin
		CameraRig.follow(function()
			if ball and ball.Parent then
				lastPos = ball.Position
			end
			return lastPos
		end, function()
			return ball and ball.Parent and ball.Size.X / 2 or radius
		end, data.Velocity)
	end

	-- Animate the arc locally (the server holds the ball anchored until it lands).
	local flightConn: RBXScriptConnection
	flightConn = RunService.RenderStepped:Connect(function()
		local t = workspace:GetServerTimeNow() - data.LaunchTime
		if t < data.FlightTime then
			if ball and ball.Parent then
				local pos = LaunchTrajectory.positionAt(data.Origin, data.Velocity, data.Gravity, math.max(t, 0))
				ball.CFrame = CFrame.new(pos) * CFrame.fromAxisAngle(spinAxis, -t * 9)
			end
			return
		end
		flightConn:Disconnect()
		if landed then return end
		landed = true
		if ball and ball.Parent then
			ball.CFrame = CFrame.new(data.LandPosition)
		end
		LaunchFX.impact(data.LandPosition - data.LandNormal * radius, data.LandNormal, radius * 2)
		if isMine then
			CameraRig.shake(5.5, 0.7)
			CameraRig.punchFov(-8)
			if ball then
				startRolling(ball)
			end
		else
			-- other players' slams are felt a little if they are close
			local cam = workspace.CurrentCamera
			if (cam.CFrame.Position - data.LandPosition).Magnitude < 120 and CameraRig then
				CameraRig.shake(1, 0.3)
			end
		end
	end)
end

local function onLaunchBegin(data)
	local cannon = getCannon()
	if not cannon then return end
	CameraRig.takeOver()
	-- Frame the cannon from behind the opposite shoulder, looking down the slope.
	local pivot = cannon:GetPivot()
	local camPos = pivot:PointToWorldSpace(Vector3.new(-9, 8.5, -15))
	local focus = pivot:PointToWorldSpace(Vector3.new(2, 4, 30))
	CameraRig.shot(CFrame.lookAt(camPos, focus), 6)

	task.wait(data.FuseLeadTime)
	CameraRig.shake(0.6, data.Timeout) -- low rumble while the fuse burns
	local angle = CannonQTE.run(data.Timeout)
	if angle then
		Remotes.LaunchResult:FireServer(data.Token, angle)
	end
end

local function onRunEnded(data)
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
	Remotes.RunEnded.OnClientEvent:Connect(onRunEnded)
	Remotes.CannonFX.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Fuse" then
			local cannon = getCannon()
			if cannon then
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
