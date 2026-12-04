--!strict
-- Draws the local player's snowball smoothly.
-- Physics moves the ball in fixed steps (240 Hz) that don't line up with the frame rate, so a frame
-- shows 2 steps of movement, the next 3: the ball (and the camera chasing it) stutters. On this client
-- only, the visible mesh is unwelded from the physics ball and moved every frame before the camera:
-- set() places it exactly (scripted flight); otherwise it runs on with the ball's own velocity and
-- leans toward where physics has the ball, which irons out the uneven steps without lagging behind.
-- The server's weld is untouched, so everyone else still sees the mesh on the ball.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.LaunchConfig)

local SMOOTH = Config.SmoothBall
-- after the flight step (Camera - 2) and before the chase cam (Camera + 1), so the camera sees this frame's ball
local PRIORITY = Enum.RenderPriority.Camera.Value - 1

export type Handle = {
	set: (cf: CFrame) -> (), -- place the ball exactly this frame (scripted motion)
	position: () -> Vector3, -- where the ball is drawn
	stop: () -> (),
}

local SmoothBall = {}
local counter = 0

function SmoothBall.start(ball: BasePart): Handle?
	local mesh = ball:FindFirstChild("Mesh")
	if not (mesh and mesh:IsA("BasePart")) then
		return nil
	end
	local weld = mesh:FindFirstChildOfClass("WeldConstraint")
	if weld then
		weld.Enabled = false
	end
	mesh.Anchored = true

	counter += 1
	local bindName = "SmoothBall" .. counter
	local visual = ball.CFrame
	local scripted: CFrame? = nil
	local stopped = false

	local function stop()
		if stopped then return end
		stopped = true
		RunService:UnbindFromRenderStep(bindName)
		if ball.Parent and mesh.Parent == ball then
			-- hand the mesh back to the weld
			mesh.CFrame = ball.CFrame
			mesh.Anchored = false
			if weld then
				weld.Enabled = true
			end
		end
	end

	RunService:BindToRenderStep(bindName, PRIORITY, function(dt: number)
		if not ball.Parent or mesh.Parent ~= ball then
			stop()
			return
		end
		local exact = scripted
		if exact then
			scripted = nil
			visual = exact
		else
			local target = ball.CFrame
			local v = ball.AssemblyLinearVelocity
			local w = ball.AssemblyAngularVelocity
			local position = visual.Position + v * dt
			local rotation = visual.Rotation
			if w.Magnitude > 1e-3 then
				rotation = CFrame.fromAxisAngle(w.Unit, w.Magnitude * dt) * rotation
			end
			if (target.Position - position).Magnitude > SMOOTH.SnapDistance then
				visual = target -- reset or teleport: jump, don't glide
			else
				visual = (CFrame.new(position) * rotation):Lerp(target, 1 - math.exp(-SMOOTH.Pull * dt))
			end
		end
		mesh.CFrame = visual
	end)

	return {
		set = function(cf: CFrame)
			scripted = cf
		end,
		position = function(): Vector3
			return visual.Position
		end,
		stop = stop,
	}
end

return SmoothBall
