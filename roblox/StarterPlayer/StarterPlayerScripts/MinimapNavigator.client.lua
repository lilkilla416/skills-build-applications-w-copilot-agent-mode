--!strict

local Players = game:GetService("Players")
local PathfindingService = game:GetService("PathfindingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LOCAL_PLAYER = Players.LocalPlayer
local REMOTE_FOLDER = ReplicatedStorage:WaitForChild("RoadToFameRemotes")
local STATE_EVENT = REMOTE_FOLDER:WaitForChild("MissionStateUpdated") :: RemoteEvent
local STATE_FUNCTION = REMOTE_FOLDER:WaitForChild("GetMissionState") :: RemoteFunction

local MAP_DIAMETER = 224
local MAP_RADIUS = MAP_DIAMETER / 2
local MAP_WORLD_RANGE = 250
local EDGE_PADDING = 18
local DEFAULT_DRIVING_SPEED = 55
local PATH_REFRESH_SECONDS = 3

type MissionState = {
	missionName: string?,
	missionIndex: number,
	missionCount: number,
	missionPosition: Vector3?,
	reward: number?,
	fame: number,
	complete: boolean,
}

local currentMission: MissionState? = nil
local routePoints: {Vector3} = {}
local routeLines: {Frame} = {}
local pathRequestId = 0
local pathPending = false
local lastPathRequest = 0
local minimapVisible = true

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "RoadToFameNavigator"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 20
screenGui.Parent = LOCAL_PLAYER:WaitForChild("PlayerGui")

local root = Instance.new("Frame")
root.Name = "Navigator"
root.Size = UDim2.fromOffset(MAP_DIAMETER, MAP_DIAMETER + 74)
root.Position = UDim2.new(0, 20, 1, -18)
root.AnchorPoint = Vector2.new(0, 1)
root.BackgroundTransparency = 1
root.Parent = screenGui

local missionCard = Instance.new("Frame")
missionCard.Name = "MissionCard"
missionCard.Size = UDim2.new(1, 0, 0, 60)
missionCard.Position = UDim2.fromOffset(0, 0)
missionCard.BackgroundColor3 = Color3.fromRGB(19, 22, 29)
missionCard.BackgroundTransparency = 0.08
missionCard.Parent = root

local cardCorner = Instance.new("UICorner")
cardCorner.CornerRadius = UDim.new(0, 10)
cardCorner.Parent = missionCard

local cardStroke = Instance.new("UIStroke")
cardStroke.Color = Color3.fromRGB(255, 190, 45)
cardStroke.Transparency = 0.45
cardStroke.Thickness = 1
cardStroke.Parent = missionCard

local missionNameLabel = Instance.new("TextLabel")
missionNameLabel.Name = "MissionName"
missionNameLabel.Size = UDim2.new(1, -16, 0, 25)
missionNameLabel.Position = UDim2.fromOffset(9, 5)
missionNameLabel.BackgroundTransparency = 1
missionNameLabel.Font = Enum.Font.GothamBold
missionNameLabel.TextColor3 = Color3.fromRGB(255, 230, 170)
missionNameLabel.TextSize = 14
missionNameLabel.TextXAlignment = Enum.TextXAlignment.Left
missionNameLabel.TextTruncate = Enum.TextTruncate.AtEnd
missionNameLabel.Text = "Finding your next mission..."
missionNameLabel.Parent = missionCard

local distanceLabel = Instance.new("TextLabel")
distanceLabel.Name = "Distance"
distanceLabel.Size = UDim2.new(0.55, -10, 0, 20)
distanceLabel.Position = UDim2.fromOffset(9, 33)
distanceLabel.BackgroundTransparency = 1
distanceLabel.Font = Enum.Font.GothamMedium
distanceLabel.TextColor3 = Color3.fromRGB(220, 225, 235)
distanceLabel.TextSize = 12
distanceLabel.TextXAlignment = Enum.TextXAlignment.Left
distanceLabel.Text = "Distance: --"
distanceLabel.Parent = missionCard

local etaLabel = Instance.new("TextLabel")
etaLabel.Name = "ETA"
etaLabel.Size = UDim2.new(0.45, -10, 0, 20)
etaLabel.Position = UDim2.new(0.55, 0, 0, 33)
etaLabel.BackgroundTransparency = 1
etaLabel.Font = Enum.Font.GothamMedium
etaLabel.TextColor3 = Color3.fromRGB(220, 225, 235)
etaLabel.TextSize = 12
etaLabel.TextXAlignment = Enum.TextXAlignment.Right
etaLabel.Text = "ETA: --"
etaLabel.Parent = missionCard

local map = Instance.new("Frame")
map.Name = "Map"
map.Size = UDim2.fromOffset(MAP_DIAMETER, MAP_DIAMETER)
map.Position = UDim2.fromOffset(0, 70)
map.BackgroundColor3 = Color3.fromRGB(20, 28, 36)
map.BackgroundTransparency = 0.04
map.ClipsDescendants = true
map.Parent = root

local mapCorner = Instance.new("UICorner")
mapCorner.CornerRadius = UDim.new(1, 0)
mapCorner.Parent = map

local mapStroke = Instance.new("UIStroke")
mapStroke.Color = Color3.fromRGB(238, 241, 245)
mapStroke.Transparency = 0.28
mapStroke.Thickness = 2
mapStroke.Parent = map

local mapCenter = Vector2.new(MAP_RADIUS, MAP_RADIUS)

local function createRing(diameter: number)
	local ring = Instance.new("Frame")
	ring.Name = "RangeRing"
	ring.Size = UDim2.fromOffset(diameter, diameter)
	ring.Position = UDim2.fromOffset(MAP_RADIUS - diameter / 2, MAP_RADIUS - diameter / 2)
	ring.BackgroundTransparency = 1
	ring.ZIndex = 1
	ring.Parent = map

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = ring

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(160, 176, 190)
	stroke.Transparency = 0.7
	stroke.Thickness = 1
	stroke.Parent = ring
end

createRing(MAP_DIAMETER * 0.36)
createRing(MAP_DIAMETER * 0.68)

local northLabel = Instance.new("TextLabel")
northLabel.Name = "North"
northLabel.Size = UDim2.fromOffset(22, 20)
northLabel.AnchorPoint = Vector2.new(0.5, 0.5)
northLabel.BackgroundTransparency = 1
northLabel.Font = Enum.Font.GothamBold
northLabel.Text = "N"
northLabel.TextColor3 = Color3.fromRGB(245, 245, 245)
northLabel.TextSize = 12
northLabel.ZIndex = 4
northLabel.Parent = map

local playerDot = Instance.new("Frame")
playerDot.Name = "Player"
playerDot.Size = UDim2.fromOffset(12, 12)
playerDot.Position = UDim2.fromOffset(MAP_RADIUS - 6, MAP_RADIUS - 6)
playerDot.BackgroundColor3 = Color3.fromRGB(245, 248, 255)
playerDot.BorderSizePixel = 0
playerDot.ZIndex = 7
playerDot.Parent = map

local playerDotCorner = Instance.new("UICorner")
playerDotCorner.CornerRadius = UDim.new(1, 0)
playerDotCorner.Parent = playerDot

local playerDotStroke = Instance.new("UIStroke")
playerDotStroke.Color = Color3.fromRGB(35, 40, 50)
playerDotStroke.Thickness = 1
playerDotStroke.Parent = playerDot

local missionBlip = Instance.new("Frame")
missionBlip.Name = "Mission"
missionBlip.Size = UDim2.fromOffset(12, 12)
missionBlip.AnchorPoint = Vector2.new(0.5, 0.5)
missionBlip.BackgroundColor3 = Color3.fromRGB(248, 68, 68)
missionBlip.BorderSizePixel = 0
missionBlip.Visible = false
missionBlip.ZIndex = 8
missionBlip.Parent = map

local missionBlipCorner = Instance.new("UICorner")
missionBlipCorner.CornerRadius = UDim.new(1, 0)
missionBlipCorner.Parent = missionBlip

local missionBlipStroke = Instance.new("UIStroke")
missionBlipStroke.Color = Color3.fromRGB(255, 235, 235)
missionBlipStroke.Thickness = 1
missionBlipStroke.Parent = missionBlip

local function getCharacterRoot(): BasePart?
	local character = LOCAL_PLAYER.Character
	if not character then
		return nil
	end
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if rootPart and rootPart:IsA("BasePart") then
		return rootPart
	end
	return nil
end

local function getMapBasis(camera: Camera): (Vector3, Vector3)
	local look = camera.CFrame.LookVector
	local forward = Vector3.new(look.X, 0, look.Z)
	if forward.Magnitude < 0.001 then
		forward = Vector3.new(0, 0, -1)
	else
		forward = forward.Unit
	end

	local right = Vector3.new(-forward.Z, 0, forward.X)
	return forward, right
end

local function projectToMap(worldPosition: Vector3, rootPosition: Vector3, forward: Vector3, right: Vector3): Vector2
	local offset = worldPosition - rootPosition
	local pixelsPerStud = (MAP_RADIUS - EDGE_PADDING) / MAP_WORLD_RANGE
	return Vector2.new(offset:Dot(right) * pixelsPerStud, -offset:Dot(forward) * pixelsPerStud)
end

local function formatDistance(studs: number): string
	if studs >= 1000 then
		return string.format("%.1f k studs", studs / 1000)
	end
	return string.format("%d studs", math.floor(studs + 0.5))
end

local function formatEta(seconds: number): string
	local totalSeconds = math.max(0, math.floor(seconds + 0.5))
	if totalSeconds >= 3600 then
		return string.format("%d:%02d:%02d", math.floor(totalSeconds / 3600), math.floor(totalSeconds % 3600 / 60), totalSeconds % 60)
	end
	return string.format("%d:%02d", math.floor(totalSeconds / 60), totalSeconds % 60)
end

local function getNearestRoutePointIndex(position: Vector3): number
	local nearestIndex = 1
	local nearestDistance = math.huge
	for index, point in routePoints do
		local distance = (point - position).Magnitude
		if distance < nearestDistance then
			nearestIndex = index
			nearestDistance = distance
		end
	end
	return nearestIndex
end

local function syncRouteLineCount(segmentCount: number)
	while #routeLines < segmentCount do
		local line = Instance.new("Frame")
		line.Name = "RouteSegment"
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.BackgroundColor3 = Color3.fromRGB(255, 194, 66)
		line.BackgroundTransparency = 0.12
		line.BorderSizePixel = 0
		line.ZIndex = 5
		line.Parent = map
		table.insert(routeLines, line)
	end
	while #routeLines > segmentCount do
		local line = table.remove(routeLines)
		line:Destroy()
	end
end

local function requestRoute(force: boolean)
	local mission = currentMission
	local rootPart = getCharacterRoot()
	local targetPosition = if mission then mission.missionPosition else nil
	if not rootPart or not targetPosition or pathPending then
		return
	end

	local now = os.clock()
	if not force and now - lastPathRequest < PATH_REFRESH_SECONDS then
		return
	end
	lastPathRequest = now
	pathPending = true
	pathRequestId += 1
	local requestId = pathRequestId
	local startPosition = rootPart.Position

	task.spawn(function()
		local path = PathfindingService:CreatePath({
			AgentRadius = 2,
			AgentHeight = 5,
			AgentCanJump = true,
			WaypointSpacing = 5,
		})
		local ok, failure = pcall(function()
			path:ComputeAsync(startPosition, targetPosition)
		end)

		if requestId ~= pathRequestId then
			return
		end
		pathPending = false

		if not ok then
			warn("Mission route computation failed: " .. tostring(failure))
			routePoints = {startPosition, targetPosition}
			return
		end
		if path.Status == Enum.PathStatus.Success then
			local computedPoints: {Vector3} = {}
			for _, waypoint in path:GetWaypoints() do
				table.insert(computedPoints, waypoint.Position)
			end
			routePoints = if #computedPoints > 0 then computedPoints else {startPosition, targetPosition}
		else
			routePoints = {startPosition, targetPosition}
		end
	end)
end

local function applyMissionState(payload: MissionState?)
	currentMission = payload
	pathRequestId += 1
	pathPending = false
	routePoints = {}
	if not payload then
		missionNameLabel.Text = "Connecting to missions..."
		distanceLabel.Text = "Distance: --"
		etaLabel.Text = "ETA: --"
	elseif payload.complete then
		missionNameLabel.Text = "All missions complete!"
		distanceLabel.Text = string.format("Fame: %d", payload.fame)
		etaLabel.Text = "Complete"
	else
		local index = if payload.missionCount > 0 then string.format("%d/%d  ", payload.missionIndex, payload.missionCount) else ""
		missionNameLabel.Text = index .. (payload.missionName or "Next mission")
		distanceLabel.Text = "Distance: --"
		etaLabel.Text = "ETA: --"
		requestRoute(true)
	end
end

STATE_EVENT.OnClientEvent:Connect(function(payload: MissionState)
	applyMissionState(payload)
end)

local initialOk, initialState = pcall(function()
	return STATE_FUNCTION:InvokeServer()
end)
if initialOk then
	applyMissionState(initialState)
else
	warn("Unable to load mission state: " .. tostring(initialState))
end

LOCAL_PLAYER.CharacterAdded:Connect(function()
	pathRequestId += 1
	pathPending = false
	routePoints = {}
	task.delay(1, function()
		requestRoute(true)
	end)
end)

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.M then
		minimapVisible = not minimapVisible
		root.Visible = minimapVisible
	end
end)

RunService.RenderStepped:Connect(function()
	local rootPart = getCharacterRoot()
	local camera = Workspace.CurrentCamera
	if not rootPart or not camera then
		missionBlip.Visible = false
		syncRouteLineCount(0)
		return
	end

	requestRoute(false)
	local forward, right = getMapBasis(camera)
	local northOffset = projectToMap(Vector3.new(0, 0, -1), Vector3.zero, forward, right)
	if northOffset.Magnitude > 0 then
		local northPosition = mapCenter + northOffset.Unit * (MAP_RADIUS - 18)
		northLabel.Position = UDim2.fromOffset(northPosition.X, northPosition.Y)
	end

	local mission = currentMission
	local targetPosition = if mission then mission.missionPosition else nil
	if not targetPosition then
		missionBlip.Visible = false
		syncRouteLineCount(0)
		return
	end

	local destinationOffset = targetPosition - rootPart.Position
	local horizontalDistance = Vector3.new(destinationOffset.X, 0, destinationOffset.Z).Magnitude
	local blipOffset = projectToMap(targetPosition, rootPart.Position, forward, right)
	local blipLimit = MAP_RADIUS - EDGE_PADDING
	if blipOffset.Magnitude > blipLimit then
		blipOffset = blipOffset.Unit * blipLimit
	end
	local blipPosition = mapCenter + blipOffset
	missionBlip.Position = UDim2.fromOffset(blipPosition.X, blipPosition.Y)
	missionBlip.Visible = true

	local velocity = rootPart.AssemblyLinearVelocity
	local horizontalSpeed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	local estimatedSpeed = if horizontalSpeed > 8 then horizontalSpeed else DEFAULT_DRIVING_SPEED
	distanceLabel.Text = "Distance: " .. formatDistance(horizontalDistance)
	etaLabel.Text = "ETA: " .. formatEta(horizontalDistance / estimatedSpeed)

	if #routePoints == 0 then
		routePoints = {rootPart.Position, targetPosition}
	end
	local nearestIndex = getNearestRoutePointIndex(rootPart.Position)
	local visiblePoints: {Vector3} = {rootPart.Position}
	for index = nearestIndex, #routePoints do
		table.insert(visiblePoints, routePoints[index])
	end
	if #visiblePoints == 1 then
		table.insert(visiblePoints, targetPosition)
	end

	local segmentCount = #visiblePoints - 1
	syncRouteLineCount(segmentCount)
	for index = 1, segmentCount do
		local from = projectToMap(visiblePoints[index], rootPart.Position, forward, right)
		local to = projectToMap(visiblePoints[index + 1], rootPart.Position, forward, right)
		local delta = to - from
		local line = routeLines[index]
		line.Position = UDim2.fromOffset(mapCenter.X + (from.X + to.X) / 2, mapCenter.Y + (from.Y + to.Y) / 2)
		line.Size = UDim2.fromOffset(delta.Magnitude, 3)
		line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
		line.Visible = delta.Magnitude > 1
	end
end)
