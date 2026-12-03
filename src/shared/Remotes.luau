-- One place that names every RemoteEvent. The server creates them; clients wait for them.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local NAMES = {
	"LaunchBegin", -- server -> owner: you're at the cannon, start aiming
	"LaunchAim", -- owner -> server: current aim (yaw, pitch) and whether it's locked in
	"LaunchFuse", -- server -> owner: fuse is lit, start the QTE
	"LaunchResult", -- owner -> server: needle angle when clicked
	"CannonFX", -- server -> all: "Aim" / "Fuse" / "Fire" events for effects
	"RunEnded", -- server -> owner: run over, distance
	"RequestReset", -- owner -> server: end my run now
}

local folder: Folder
if RunService:IsServer() then
	folder = ReplicatedStorage:FindFirstChild("Remotes") :: Folder
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Remotes"
		folder.Parent = ReplicatedStorage
	end
	for _, name in NAMES do
		if not folder:FindFirstChild(name) then
			local r = Instance.new("RemoteEvent")
			r.Name = name
			r.Parent = folder
		end
	end
else
	folder = ReplicatedStorage:WaitForChild("Remotes") :: Folder
end

local Remotes = {}
for _, name in NAMES do
	Remotes[name] = folder:WaitForChild(name) :: RemoteEvent
end

return Remotes
